import AppKit
import ApplicationServices
import Combine
import Foundation
import MacAssistantKit
import SwiftUI

/// 右键增强（FinderSync 扩展协同 + 访达退格返回上一级）的宿主进程总控。
@MainActor
final class FinderRightClickController: ObservableObject {
    static let shared = FinderRightClickController()

    @Published var config: FinderRightClickConfig
    @Published private(set) var installedApps: [FinderExternalApp] = []
    @Published private(set) var extensionStatus = FinderExtensionStatus(
        isBundled: false,
        isRegistered: false,
        isEnabled: false,
        extensionPath: nil
    )
    @Published private(set) var cutPaths: [String] = []
    @Published private(set) var accessibilityTrusted = false
    @Published var statusBanner: String?
    @Published var statusBannerOK: Bool?
    @Published var lastActionSummary: String?
    @Published var pendingHandoff: FinderAppHandoffRequest?

    private var distributedObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var backspaceMonitor = FinderBackspaceNavigator()
    private var hudPresenter = FinderActionHUDPresenter()
    private var isInstalled = false
    private let sessionAuthToken: String

    private init() {
        self.sessionAuthToken = FinderRightClickService.generateSessionAuthToken()
        self.config = FinderRightClickService.loadConfig()
        self.installedApps = FinderRightClickService.detectInstalledApps(
            customApps: config.customApps,
            disabledAppIDs: config.disabledAppIDs
        )
        self.accessibilityTrusted = AXIsProcessTrusted()
    }

    var shouldKeepAliveInBackground: Bool {
        config.isEnabled && (extensionStatus.isEnabled || config.enableBackspaceToParent)
    }

    // MARK: - 生命周期

    func install() {
        guard !isInstalled else { return }
        isInstalled = true

        registerDistributedObservers()
        registerWorkspaceObservers()
        refreshEnvironment()
        pushConfigToExtension()
        syncBackspaceMonitor()
    }

    func prepareForTermination() {
        cutPaths.removeAll()
        pushConfigToExtension(cutItemCount: 0)
        backspaceMonitor.stop()
        for token in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(token)
        }
        distributedObservers.removeAll()
        for token in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        workspaceObservers.removeAll()
        isInstalled = false
    }

    // MARK: - 环境刷新与扩展控制

    func refreshEnvironment() {
        accessibilityTrusted = AXIsProcessTrusted()
        config.templates = FinderRightClickTemplates.mergedTemplates(saved: config.templates)
        installedApps = FinderRightClickService.detectInstalledApps(
            customApps: config.customApps,
            disabledAppIDs: config.disabledAppIDs
        )
        Task.detached(priority: .utility) {
            let status = FinderRightClickService.probeExtensionStatus()
            await MainActor.run {
                self.extensionStatus = status
            }
        }
        syncBackspaceMonitor()
    }

    func enableExtensionNow() {
        setBanner(nil, ok: nil)
        Task.detached(priority: .userInitiated) {
            let outcome = FinderRightClickService.registerAndEnableExtension()
            let status = FinderRightClickService.probeExtensionStatus()
            await MainActor.run {
                self.extensionStatus = status
                if outcome.ok {
                    self.config.isEnabled = true
                    self.persistAndSync()
                }
                self.setBanner(outcome.message, ok: outcome.ok)
            }
        }
    }

    func disableExtensionNow() {
        Task.detached(priority: .userInitiated) {
            let outcome = FinderRightClickService.disableExtension()
            let status = FinderRightClickService.probeExtensionStatus()
            await MainActor.run {
                self.extensionStatus = status
                self.setBanner(outcome.message, ok: outcome.ok)
            }
        }
    }

    func restartFinder() {
        Task.detached(priority: .userInitiated) {
            FinderRightClickService.restartFinder()
            try? await Task.sleep(nanoseconds: 600_000_000)
            let status = FinderRightClickService.probeExtensionStatus()
            await MainActor.run {
                self.extensionStatus = status
                self.pushConfigToExtension()
                self.setBanner(L("rightclick.banner.finderRestarted"), ok: true)
            }
        }
    }

    func openFinderExtensionSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.ExtensionsPreferences?extensionPointIdentifier=com.apple.FinderSync",
            "x-apple.systempreferences:com.apple.LoginItems-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.extensions"
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    func requestAccessibilityPermission() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        accessibilityTrusted = AXIsProcessTrusted()
        syncBackspaceMonitor()
    }

    // MARK: - 配置变更

    func updateConfig(_ mutate: (inout FinderRightClickConfig) -> Void) {
        mutate(&config)
        persistAndSync()
    }

    func moveAction(_ action: FinderRightClickActionID, offset: Int) {
        updateConfig { cfg in
            cfg.moveAction(action, offset: offset)
        }
    }

    func setActionPlacement(_ action: FinderRightClickActionID, topLevel: Bool) {
        updateConfig { cfg in
            cfg.setPlacement(for: action, topLevel: topLevel)
        }
    }

    func toggleActionIcon(_ action: FinderRightClickActionID) {
        updateConfig { cfg in
            cfg.setActionIconHidden(!cfg.isActionIconHidden(action), for: action)
        }
    }

    func applyLayoutPreset(_ mode: FinderRightClickLayoutMode) {
        updateConfig { cfg in
            cfg.layoutMode = mode
            if mode == .hybrid {
                cfg.topLevelActions = FinderRightClickActionID.defaultPinnedTopLevel
            }
        }
    }

    func toggleExternalApp(_ app: FinderExternalApp, enabled: Bool) {
        updateConfig { cfg in
            if enabled {
                cfg.disabledAppIDs.removeAll { $0 == app.id }
            } else if !cfg.disabledAppIDs.contains(app.id) {
                cfg.disabledAppIDs.append(app.id)
            }
        }
        installedApps = FinderRightClickService.detectInstalledApps(
            customApps: config.customApps,
            disabledAppIDs: config.disabledAppIDs
        )
        pushConfigToExtension()
    }

    func addCustomApp(at url: URL, kind: FinderExternalAppKind) {
        let name = url.deletingPathExtension().lastPathComponent
        let bundleID = Bundle(url: url)?.bundleIdentifier ?? "custom.\(name.lowercased())"
        let id = "custom.\(kind.rawValue).\(url.path.hashValue)"
        let app = FinderExternalApp(
            id: id,
            name: name,
            bundleID: bundleID,
            appPath: url.path,
            kind: kind,
            isEnabled: true,
            isCustom: true
        )
        updateConfig { cfg in
            cfg.customApps.removeAll { $0.appPath == url.path }
            cfg.customApps.append(app)
            cfg.disabledAppIDs.removeAll { $0 == id }
        }
        installedApps = FinderRightClickService.detectInstalledApps(
            customApps: config.customApps,
            disabledAppIDs: config.disabledAppIDs
        )
        pushConfigToExtension()
    }

    func removeCustomApp(_ app: FinderExternalApp) {
        updateConfig { cfg in
            cfg.customApps.removeAll { $0.id == app.id }
            cfg.disabledAppIDs.removeAll { $0 == app.id }
        }
        installedApps = FinderRightClickService.detectInstalledApps(
            customApps: config.customApps,
            disabledAppIDs: config.disabledAppIDs
        )
        pushConfigToExtension()
    }

    func addPinnedFolder(at url: URL) {
        let name = url.path == "/" ? "/" : url.lastPathComponent
        updateConfig { cfg in
            guard !cfg.pinnedFolders.contains(where: { $0.path == url.path }) else { return }
            cfg.pinnedFolders.append(FinderPinnedFolder(name: name, path: url.path))
        }
    }

    func removePinnedFolder(id: String) {
        updateConfig { cfg in
            cfg.pinnedFolders.removeAll { $0.id == id }
        }
    }

    func movePinnedFolder(id: String, offset: Int) {
        updateConfig { cfg in
            guard let idx = cfg.pinnedFolders.firstIndex(where: { $0.id == id }) else { return }
            let target = idx + offset
            guard cfg.pinnedFolders.indices.contains(target) else { return }
            let item = cfg.pinnedFolders.remove(at: idx)
            cfg.pinnedFolders.insert(item, at: target)
        }
    }

    func addCustomMonitoredFolder(at url: URL) {
        updateConfig { cfg in
            if !cfg.customMonitoredFolders.contains(url.path) {
                cfg.customMonitoredFolders.append(url.path)
            }
        }
    }

    func removeCustomMonitoredFolder(_ path: String) {
        updateConfig { cfg in
            cfg.customMonitoredFolders.removeAll { $0 == path }
        }
    }

    func importCustomTemplate(from url: URL) {
        let dir = FinderRightClickTemplates.customTemplatesDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = FinderRightClickTemplates.nextAvailableURL(
            in: dir,
            baseName: url.deletingPathExtension().lastPathComponent,
            fileExtension: url.pathExtension
        )
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            config.templates = FinderRightClickTemplates.mergedTemplates(saved: config.templates)
            persistAndSync()
            setBanner(L("rightclick.banner.templateImported", dest.lastPathComponent), ok: true)
        } catch {
            setBanner(error.localizedDescription, ok: false)
        }
    }

    func openCustomTemplatesFolder() {
        let dir = FinderRightClickTemplates.customTemplatesDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func resetDefaults() {
        config = FinderRightClickConfig()
        installedApps = FinderRightClickService.detectInstalledApps(
            customApps: config.customApps,
            disabledAppIDs: config.disabledAppIDs
        )
        persistAndSync()
        setBanner(L("rightclick.banner.resetDone"), ok: true)
    }

    func clearCutBuffer() {
        cutPaths.removeAll()
        pushConfigToExtension()
    }

    func consumePendingHandoff() -> FinderAppHandoffRequest? {
        defer { pendingHandoff = nil }
        return pendingHandoff
    }

    // MARK: - 同步配置给 FinderSync 扩展

    func persistAndSync() {
        FinderRightClickService.saveConfig(config)
        pushConfigToExtension()
        syncBackspaceMonitor()
    }

    func pushConfigToExtension() {
        pushConfigToExtension(cutItemCount: cutPaths.count)
    }

    private func pushConfigToExtension(cutItemCount: Int) {
        let payload = FinderRightClickService.makePushPayload(
            config: config,
            installedApps: installedApps,
            cutItemCount: cutItemCount,
            authToken: sessionAuthToken
        )
        guard let encoded = payload.encodeBase64() else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(FinderRightClickIPC.configPushNotification),
            object: encoded,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    // MARK: - 接收扩展请求（分布式通知 & URL Scheme）

    @discardableResult
    func handleIncomingURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == FinderRightClickIPC.urlScheme,
              url.host?.lowercased() == FinderRightClickIPC.urlActionHost,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let encoded = components.queryItems?.first(where: { $0.name == "p" })?.value,
              let request = FinderSyncActionRequest.decodeBase64URL(encoded),
              FinderRightClickService.isAuthorizedRequest(request, expectedToken: sessionAuthToken)
        else {
            return false
        }
        handleActionRequest(request)
        return true
    }

    private func registerDistributedObservers() {
        let center = DistributedNotificationCenter.default()

        let helloToken = center.addObserver(
            forName: Notification.Name(FinderRightClickIPC.extensionHelloNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.pushConfigToExtension()
            }
        }

        let actionToken = center.addObserver(
            forName: Notification.Name(FinderRightClickIPC.actionRequestNotification),
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let encoded = note.object as? String,
                  let request = FinderSyncActionRequest.decodeBase64URL(encoded)
            else { return }
            Task { @MainActor in
                guard let self,
                      FinderRightClickService.isAuthorizedRequest(request, expectedToken: self.sessionAuthToken)
                else { return }
                self.handleActionRequest(request)
            }
        }

        distributedObservers = [helloToken, actionToken]
    }

    private func registerWorkspaceObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let mountToken = wsCenter.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.pushConfigToExtension()
            }
        }
        let unmountToken = wsCenter.addObserver(
            forName: NSWorkspace.didUnmountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.pushConfigToExtension()
            }
        }
        workspaceObservers = [mountToken, unmountToken]
    }

    func handleActionRequest(_ request: FinderSyncActionRequest) {
        guard FinderRightClickService.isAuthorizedRequest(request, expectedToken: sessionAuthToken) else {
            return
        }
        switch request.action {
        case "newCustomFilePrompt":
            presentCustomNewFilePrompt(targetPath: request.targetPath)
            return

        case "pinCurrentFolder":
            if let path = request.targetPath, FileManager.default.fileExists(atPath: path) {
                let url = URL(fileURLWithPath: path, isDirectory: true)
                addPinnedFolder(at: url)
                let msg = L("rightclick.banner.pinnedAdded", url.lastPathComponent)
                lastActionSummary = msg
                hudPresenter.show(message: msg, succeeded: true, revealedURLs: [])
            }
            return

        case "sendToPrompt", "copyToPrompt":
            let isCopy = request.action == "copyToPrompt"
            let initial = request.targetPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
            guard let dest = FinderRightClickDialogs.chooseDestinationFolder(
                title: isCopy ? L("rightclick.dialog.copyTo.title") : L("rightclick.dialog.sendTo.title"),
                prompt: isCopy ? L("rightclick.dialog.copyTo.prompt") : L("rightclick.dialog.sendTo.prompt"),
                initialDirectory: initial
            ) else { return }
            let forwarded = FinderSyncActionRequest(
                action: isCopy ? "copyTo" : "sendTo",
                targetPath: request.targetPath,
                itemPaths: request.itemPaths,
                argument: dest.path,
                authToken: sessionAuthToken
            )
            handleActionRequest(forwarded)
            return

        case "compressEncryptedZipPrompt":
            let paths = request.itemPaths.isEmpty ? (request.targetPath.map { [$0] } ?? []) : request.itemPaths
            guard !paths.isEmpty else {
                hudPresenter.show(message: L("rightclick.exec.selectFileFirst"), succeeded: false, revealedURLs: [])
                return
            }
            let label = paths.count == 1
                ? URL(fileURLWithPath: paths[0]).lastPathComponent
                : L("rightclick.dialog.zip.multiCount", paths.count)
            guard let password = FinderRightClickDialogs.promptZipPassword(targetLabel: label) else { return }
            let destDir = request.targetPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
            Task.detached(priority: .userInitiated) {
                let result = FinderRightClickArchiveOps.compressToZip(
                    paths: paths,
                    destinationDirectory: destDir,
                    password: password
                )
                await MainActor.run {
                    self.applyExecutionResult(result)
                }
            }
            return

        case "folderIconChooseImage":
            let targets = request.itemPaths.isEmpty ? (request.targetPath.map { [$0] } ?? []) : request.itemPaths
            guard !targets.isEmpty else { return }
            let initial = request.targetPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
            guard let imageURL = FinderRightClickDialogs.chooseIconImage(initialDirectory: initial) else { return }
            Task.detached(priority: .userInitiated) {
                let result = FinderRightClickMediaOps.applyCustomFolderIcon(imageURL: imageURL, to: targets)
                await MainActor.run {
                    self.applyExecutionResult(result)
                }
            }
            return

        case "airDrop":
            let paths = request.itemPaths.isEmpty ? (request.targetPath.map { [$0] } ?? []) : request.itemPaths
            if !FinderRightClickDialogs.performAirDrop(paths: paths) {
                let msg = L("rightclick.exec.airDropUnavailable")
                lastActionSummary = msg
                hudPresenter.show(message: msg, succeeded: false, revealedURLs: [])
            }
            return

        case "fileInfo":
            let path = request.itemPaths.first ?? request.targetPath
            guard let path, FileManager.default.fileExists(atPath: path) else {
                hudPresenter.show(message: L("rightclick.exec.selectFileFirst"), succeeded: false, revealedURLs: [])
                return
            }
            FinderFileInfoPanelController.shared.show(for: URL(fileURLWithPath: path))
            return

        case "qrCode":
            let initialText = resolveQRCodeInitialText(request: request)
            let targetDir = request.targetPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? request.itemPaths.first.map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
            FinderQRCodePanelController.shared.show(initialText: initialText, targetDirectory: targetDir)
            return

        default:
            break
        }

        let currentConfig = config
        let currentCut = cutPaths
        let currentInstalledApps = installedApps

        Task.detached(priority: .userInitiated) {
            let result = FinderRightClickService.execute(
                request: request,
                config: currentConfig,
                cutPaths: currentCut,
                installedApps: currentInstalledApps
            )
            await MainActor.run {
                self.applyExecutionResult(result)
            }
        }
    }

    /// 优先从选中的小文本/书签文件读取内容；其次读取剪贴板链接/文本；否则回退到选中文件路径。
    private func resolveQRCodeInitialText(request: FinderSyncActionRequest) -> String {
        if let firstPath = request.itemPaths.first {
            let url = URL(fileURLWithPath: firstPath)
            let ext = url.pathExtension.lowercased()
            if ext == "webloc",
               let data = try? Data(contentsOf: url),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let link = plist["URL"] as? String, !link.isEmpty {
                return link
            }
            if ["txt", "md", "url", "json", "csv"].contains(ext),
               let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? Int, size > 0, size <= 4096,
               let content = try? String(contentsOf: url, encoding: .utf8) {
                let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return String(trimmed.prefix(1024))
                }
            }
            return firstPath
        }
        if let clip = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !clip.isEmpty {
            return String(clip.prefix(1024))
        }
        return request.targetPath ?? ""
    }

    private func presentCustomNewFilePrompt(targetPath: String?) {
        guard let dirPath = targetPath, !dirPath.isEmpty else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L("rightclick.customFileAlert.title")
        alert.informativeText = L("rightclick.customFileAlert.body", URL(fileURLWithPath: dirPath).lastPathComponent)

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        let defaultStem = L("rightclick.customFileAlert.defaultName")
        let defaultName = "\(defaultStem).txt"
        field.stringValue = defaultName
        field.placeholderString = "README.md / notes.txt / demo.docx / .env"
        alert.accessoryView = field
        alert.addButton(withTitle: L("rightclick.customFileAlert.create"))
        alert.addButton(withTitle: L("common.cancel"))
        alert.window.initialFirstResponder = field

        // 默认只选中扩展名前的文件名，用户直接敲字即可保留或改后缀
        DispatchQueue.main.async {
            if let editor = field.currentEditor() {
                editor.selectedRange = NSRange(location: 0, length: (defaultStem as NSString).length)
            }
        }

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let entered = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entered.isEmpty else { return }

        let createReq = FinderSyncActionRequest(
            action: "newCustomFile",
            targetPath: dirPath,
            itemPaths: [],
            argument: entered,
            authToken: sessionAuthToken
        )
        handleActionRequest(createReq)
    }

    private func applyExecutionResult(_ result: FinderActionExecutionResult) {
        if !result.message.isEmpty {
            lastActionSummary = result.message
        }

        if let updatedCut = result.updatedCutPaths {
            cutPaths = updatedCut
            pushConfigToExtension()
        }

        if !result.pendingPermanentDeletePaths.isEmpty {
            presentPermanentDeleteAlert(paths: result.pendingPermanentDeletePaths)
        }

        if let handoff = result.handoff {
            pendingHandoff = handoff
            DuoStatusBarController.shared.showMainWindow()
            return
        }

        if (result.shouldShowHUD || !result.succeeded), !result.message.isEmpty {
            hudPresenter.show(
                message: result.message,
                succeeded: result.succeeded,
                revealedURLs: result.revealedURLs
            )
        }
    }

    private func presentPermanentDeleteAlert(paths: [String]) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = L("rightclick.deleteAlert.title", paths.count)
        let preview = paths.prefix(6).map { "• \(URL(fileURLWithPath: $0).lastPathComponent)" }.joined(separator: "\n")
        let suffix = paths.count > 6 ? "\n…" : ""
        alert.informativeText = L("rightclick.deleteAlert.body", preview + suffix)
        alert.addButton(withTitle: L("rightclick.deleteAlert.confirm"))
        alert.addButton(withTitle: L("common.cancel"))
        alert.buttons.first?.hasDestructiveAction = true

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        Task.detached(priority: .userInitiated) {
            let outcome = FinderRightClickService.confirmPermanentDelete(paths: paths)
            await MainActor.run {
                if outcome.failed == 0 {
                    self.lastActionSummary = L("rightclick.exec.deletedDone", outcome.deleted)
                } else {
                    self.lastActionSummary = L("rightclick.exec.deletedPartial", outcome.deleted, outcome.failed)
                }
            }
        }
    }

    private func syncBackspaceMonitor() {
        let shouldRun = config.isEnabled && config.enableBackspaceToParent && AXIsProcessTrusted()
        if shouldRun {
            backspaceMonitor.start()
        } else {
            backspaceMonitor.stop()
        }
    }

    private func setBanner(_ text: String?, ok: Bool?) {
        statusBanner = text
        statusBannerOK = ok
    }
}

// MARK: - 访达退格键（Backspace）返回上一级监视器（可选增强）

/// 仅在访达处于前台且焦点不在任何文本输入框（重命名/搜索框）时，将裸 Backspace 映射为 ⌘↑ 返回上一级。
private final class FinderBackspaceNavigator {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    func start() {
        guard eventTap == nil, AXIsProcessTrusted() else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<FinderBackspaceNavigator>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = monitor.eventTap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                    return Unmanaged.passUnretained(event)
                }
                if monitor.handleKeyDown(event) {
                    return nil
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else {
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }

    deinit {
        stop()
    }

    private func handleKeyDown(_ event: CGEvent) -> Bool {
        // 51 = Backspace (kVK_Delete)
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        guard keyCode == 51 else { return false }

        // 任何修饰键按下（如 ⌘⌫ 移到废纸篓）一律放行
        let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        guard event.flags.intersection(modifiers).isEmpty else { return false }

        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else {
            return false
        }

        // 正在重命名文件、搜索或弹输入框时绝不拦截
        if isFocusedElementTextInput() {
            return false
        }

        // 合成原生 ⌘↑（返回上一级文件夹）
        sendCommandUpArrow()
        return true
    }

    private func isFocusedElementTextInput() -> Bool {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        guard err == .success, let focusedRef else { return false }
        let element = focusedRef as! AXUIElement

        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
           let role = roleRef as? String {
            let textRoles: Set<String> = [
                kAXTextFieldRole as String,
                kAXTextAreaRole as String,
                kAXComboBoxRole as String,
                "AXSearchField",
                "AXWebArea"
            ]
            if textRoles.contains(role) {
                return true
            }
        }

        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let subrole = subroleRef as? String,
           subrole == "AXSearchField" || subrole == "AXSecureTextField" {
            return true
        }
        return false
    }

    private func sendCommandUpArrow() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        // 126 = Up Arrow (kVK_UpArrow)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: 126, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 126, keyDown: false)
        else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}

// MARK: - 访达后台动作轻量浮层提示（不抢焦点、免通知权限）

@MainActor
private final class FinderActionHUDPresenter {
    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?
    private var currentURLs: [URL] = []
    private var isHovered = false
    private var lastSucceeded = true

    func show(message: String, succeeded: Bool, revealedURLs: [URL]) {
        dismissWorkItem?.cancel()
        currentURLs = revealedURLs
        lastSucceeded = succeeded
        isHovered = false

        let content = FinderActionHUDContent.format(message: message, succeeded: succeeded)
        let cardView = FinderActionHUDView(
            content: content,
            succeeded: succeeded,
            hasRevealAction: !revealedURLs.isEmpty,
            onReveal: { [weak self] in self?.revealAction() },
            onClose: { [weak self] in self?.dismiss() },
            onHoverChanged: { [weak self] hovering in self?.handleHoverChanged(hovering) }
        )

        let host = NSHostingView(rootView: cardView)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor

        let minWidth: CGFloat = revealedURLs.isEmpty ? 288 : 336
        let maxWidth: CGFloat = 416
        let proposed = host.fittingSize
        let width = min(max(proposed.width, minWidth), maxWidth)
        host.frame = NSRect(x: 0, y: 0, width: width, height: 120)
        host.layoutSubtreeIfNeeded()
        let height = min(max(host.fittingSize.height, 54), 112)

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let finalOrigin = NSPoint(
            x: visibleFrame.maxX - width - 20,
            y: visibleFrame.maxY - height - 18
        )
        let finalFrame = NSRect(origin: finalOrigin, size: NSSize(width: width, height: height))

        let panel = ensurePanel(frame: finalFrame)
        let backdrop = FinderActionHUDBackdropView(content: host, succeeded: succeeded)
        backdrop.frame = NSRect(origin: .zero, size: finalFrame.size)
        panel.contentView = backdrop
        clipPanelCorners(panel, radius: 16)

        let wasVisible = panel.isVisible && panel.alphaValue > 0.1
        if wasVisible {
            panel.setFrame(finalFrame, display: true)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        } else {
            let startFrame = NSRect(
                x: finalOrigin.x,
                y: finalOrigin.y + 8,
                width: width,
                height: height
            )
            panel.setFrame(startFrame, display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
                panel.animator().setFrame(finalFrame, display: true)
            }
        }

        scheduleDismiss(after: succeeded ? 3.4 : 4.8)
    }

    private func handleHoverChanged(_ hovering: Bool) {
        isHovered = hovering
        if hovering {
            dismissWorkItem?.cancel()
        } else {
            scheduleDismiss(after: lastSucceeded ? 1.5 : 2.2)
        }
    }

    private func scheduleDismiss(after delay: TimeInterval) {
        dismissWorkItem?.cancel()
        guard !isHovered else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.dismiss()
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func revealAction() {
        guard !currentURLs.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(currentURLs)
        dismiss()
    }

    private func dismiss() {
        dismissWorkItem?.cancel()
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                panel.orderOut(nil)
            }
        })
    }

    private func ensurePanel(frame: NSRect) -> NSPanel {
        if let existing = panel {
            return existing
        }
        let p = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.isMovableByWindowBackground = false
        panel = p
        return p
    }

    private func clipPanelCorners(_ panel: NSPanel, radius: CGFloat) {
        for view in [panel.contentView?.superview, panel.contentView].compactMap({ $0 }) {
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.clear.cgColor
            view.layer?.cornerRadius = radius
            view.layer?.masksToBounds = true
        }
    }
}

private final class FinderActionHUDBackdropView: NSView {
    private let chrome: NSView
    private let content: NSView

    init(content: NSView, succeeded: Bool) {
        self.content = content
        if let glass = Self.makeGlass(content: content, succeeded: succeeded) {
            self.chrome = glass
        } else {
            let effect = NSVisualEffectView()
            effect.material = .popover
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.addSubview(content)
            self.chrome = effect
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(chrome)
    }

    override var isOpaque: Bool { false }

    private static func makeGlass(content: NSView, succeeded: Bool) -> NSView? {
#if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = 16
            let tint: NSColor = succeeded ? .systemGreen : .systemOrange
            glass.tintColor = tint.withAlphaComponent(0.06)
            glass.contentView = content
            return glass
        }
#endif
        return nil
    }

    override func layout() {
        super.layout()
        chrome.frame = bounds
        content.frame = chrome.bounds
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private struct FinderActionHUDView: View {
    let content: FinderActionHUDContent
    let succeeded: Bool
    let hasRevealAction: Bool
    let onReveal: () -> Void
    let onClose: () -> Void
    let onHoverChanged: (Bool) -> Void

    @SwiftUI.Environment(\.colorScheme) private var colorScheme
    @State private var closeHovered = false
    @State private var revealHovered = false

    private var accentColor: Color {
        succeeded ? .green : .orange
    }

    private var symbolName: String {
        succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
    }

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(colorScheme == .dark ? 0.20 : 0.14))
                    .frame(width: 30, height: 30)
                Image(systemName: symbolName)
                    .font(.system(size: succeeded ? 15.5 : 14, weight: .semibold))
                    .foregroundStyle(accentColor)
            }
            .fixedSize()

            VStack(alignment: .leading, spacing: 2) {
                Text(content.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(content.detail == nil ? 2 : 1)
                    .truncationMode(.middle)

                if let detail = content.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                if hasRevealAction {
                    Button(action: onReveal) {
                        Text(L("rightclick.hud.reveal"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(
                                Capsule()
                                    .fill(Color.accentColor.opacity(revealHovered ? 0.22 : 0.13))
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { revealHovered = $0 }
                }

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .background(
                            Circle()
                                .fill(Color.primary.opacity(closeHovered ? 0.10 : 0.0))
                        )
                }
                .buttonStyle(.plain)
                .onHover { closeHovered = $0 }
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: 416)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color.white.opacity(0.18), Color.white.opacity(0.06)]
                            : [Color.white.opacity(0.85), Color.black.opacity(0.08)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
        )
        .onHover { hovering in
            onHoverChanged(hovering)
        }
    }
}
