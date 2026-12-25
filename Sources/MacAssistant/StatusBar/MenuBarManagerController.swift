import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import MacAssistantKit
import SwiftUI

// MARK: - 导航管理核心控制器

@MainActor
final class MenuBarManagerController: NSObject, ObservableObject {
    static let shared = MenuBarManagerController()

    @Published var config: MenuBarManagerConfig {
        didSet {
            guard config != oldValue else { return }
            persistConfig()
            applyConfigChange(from: oldValue)
        }
    }

    @Published private(set) var revealState: MenuBarRevealState = .collapsed
    @Published private(set) var items: [MenuBarItemDescriptor] = []
    @Published private(set) var appIcons: [String: NSImage] = [:]
    @Published private(set) var fallbackVisibleCount: Int = 0
    @Published private(set) var fallbackHiddenCount: Int = 0
    @Published private(set) var dividersOutOfOrder: Bool = false
    @Published private(set) var systemMenuBarBlocked: Bool = false
    @Published private(set) var accessibilityTrusted: Bool = false
    @Published private(set) var conflictApps: [MenuBarConflictApp] = []
    @Published private(set) var spacingState: MenuBarSpacingState = MenuBarSpacingService.currentState()
    @Published private(set) var hasNotch: Bool = false
    @Published private(set) var isScanning: Bool = false
    @Published private(set) var isMovingItem: Bool = false
    @Published var statusBanner: String?
    @Published var statusBannerOK: Bool?

    var isEnabled: Bool { config.isEnabled }
    var isShelfShown: Bool { shelfPanel.isShown }

    private var toggleItem: NSStatusItem?
    private var hiddenDividerItem: NSStatusItem?
    private var alwaysHiddenDividerItem: NSStatusItem?
    private var hoverOverlay: MenuBarHoverTrackingView?

    private var autoRehideTimer: Timer?
    private var hoverExpandTask: Task<Void, Never>?
    private var delayedRefreshTask: Task<Void, Never>?
    private var resetTask: Task<Void, Never>?
    private var dividerSyncTask: Task<Void, Never>?
    private var lastExpandTimestamp: Date = .distantPast
    private var lastAutoHealTimestamp: Date = .distantPast
    private var localScrollMonitor: Any?
    private var globalScrollMonitor: Any?
    private var outsideClickMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var installed = false
    private let hotKey = MenuBarGlobalHotKey()
    private lazy var shelfPanel = MenuBarShelfPanelController(manager: self)

    private static let configDefaultsKey = "MacAssistant.MenuBarManager.config"
    private static let layoutVersionKey = "MacAssistant.MenuBarManager.dividerLayoutVersion"
    private static let currentLayoutVersion = 3
    static let toggleAutosaveName = "MacAssistantBarToggle"
    static let hiddenDividerAutosaveName = "MacAssistantBarHiddenDivider"
    static let alwaysHiddenDividerAutosaveName = "MacAssistantBarAlwaysHiddenDivider"
    private static let collapsedSpacerLength: CGFloat = 10_000
    private static let expandedDividerLength: CGFloat = 6
    /// macOS 26 下 length = 0 会让 ControlCenter 把分隔符丢到屏幕外，再次折叠时向右拉伸失效；
    /// 使用 1pt 透明占位既保持无缝视觉，又能让分隔符始终锚定在菜单栏内并向左正确折叠。
    private static let seamlessExpandedDividerLength: CGFloat = 1
    private static let toggleItemLength: CGFloat = 20

    private override init() {
        config = Self.loadConfig()
        super.init()
        accessibilityTrusted = AXIsProcessTrusted()
        hasNotch = Self.detectNotch(on: NSScreen.main)
        spacingState = MenuBarSpacingService.currentState()
    }

    // MARK: - 生命周期

    func install() {
        guard !installed else { return }
        installed = true
        installWorkspaceObservers()
        refreshEnvironment()
        if config.isEnabled {
            setupStatusItems(initialExpanded: false)
            applyTriggers()
        }
        refreshItems()
    }

    /// 退出应用时必须彻底移除所有分隔符，保证没有任何图标留在隐藏态。
    func prepareForTermination() {
        shelfPanel.close()
        cancelAutoRehide()
        hoverExpandTask?.cancel()
        hoverExpandTask = nil
        delayedRefreshTask?.cancel()
        delayedRefreshTask = nil
        resetTask?.cancel()
        resetTask = nil
        dividerSyncTask?.cancel()
        dividerSyncTask = nil
        hotKey.unregister()
        removeEventMonitors()
        removeWorkspaceObservers()
        teardownStatusItems()
        installed = false
    }

    // MARK: - 开关与展开控制

    func setEnabled(_ enabled: Bool) {
        config.isEnabled = enabled
    }

    func toggleReveal(includeAlwaysHidden: Bool = false) {
        guard config.isEnabled else { return }
        if includeAlwaysHidden && config.enableAlwaysHiddenSection {
            if revealState == .expandedAll {
                collapse()
            } else {
                expand(includeAlwaysHidden: true)
            }
            return
        }

        if config.revealMode == .floatingBar {
            toggleShelf()
            return
        }

        switch revealState {
        case .collapsed:
            expand(includeAlwaysHidden: false)
        case .expanded, .expandedAll:
            collapse()
        }
    }

    func expand(includeAlwaysHidden: Bool = false) {
        guard config.isEnabled else { return }
        if shelfPanel.isShown {
            shelfPanel.close()
        }
        let next: MenuBarRevealState = (includeAlwaysHidden && config.enableAlwaysHiddenSection)
            ? .expandedAll
            : .expanded
        lastExpandTimestamp = Date()
        // 先同步更新菜单栏长度与图标，再触发 SwiftUI 状态刷新，避免视图重绘拖慢菜单栏响应。
        applyDividerLengths(for: next)
        renderControlIcons(for: next)
        revealState = next
        scheduleAutoRehideIfNeeded()
        scheduleDelayedRefresh(milliseconds: 220)
    }

    func collapse() {
        if shelfPanel.isShown {
            shelfPanel.close()
        }
        cancelAutoRehide()
        applyDividerLengths(for: .collapsed)
        renderControlIcons(for: .collapsed)
        revealState = .collapsed
        scheduleDelayedRefresh(milliseconds: 220)
    }

    func toggleShelf() {
        guard config.isEnabled else { return }
        if shelfPanel.isShown {
            shelfPanel.close()
            return
        }
        if revealState != .collapsed {
            revealState = .collapsed
            applyDividerLengths()
            renderControlIcons()
        }
        guard let button = toggleItem?.button else { return }
        refreshItems()
        shelfPanel.show(under: button)
    }

    func closeShelf() {
        shelfPanel.close()
    }

    /// 重置分隔符位置：清除系统记忆的旧坐标，让折叠箭头紧贴隐藏分隔符右侧、位于所有常驻图标的最左侧。
    func resetDividerPositions() {
        shelfPanel.close()
        cancelAutoRehide()
        resetTask?.cancel()
        resetTask = nil
        dividerSyncTask?.cancel()
        dividerSyncTask = nil
        teardownStatusItems()

        let defaults = UserDefaults.standard
        let names = [
            Self.toggleAutosaveName,
            Self.hiddenDividerAutosaveName,
            Self.alwaysHiddenDividerAutosaveName
        ]
        for name in names {
            defaults.removeObject(forKey: "NSStatusItem Preferred Position \(name)")
            defaults.set(true, forKey: "NSStatusItem Visible \(name)")
        }
        // Preferred Position 越大越靠左：
        // 始终隐藏分隔符(最左) < 普通隐藏分隔符(紧贴箭头左侧) < 折叠箭头(位于所有常驻图标最左侧) < 常驻图标们
        let positions = defaultDividerPositions()
        defaults.set(positions.toggle, forKey: "NSStatusItem Preferred Position \(Self.toggleAutosaveName)")
        defaults.set(positions.hiddenDivider, forKey: "NSStatusItem Preferred Position \(Self.hiddenDividerAutosaveName)")
        defaults.set(positions.alwaysHiddenDivider, forKey: "NSStatusItem Preferred Position \(Self.alwaysHiddenDividerAutosaveName)")
        defaults.set(Self.currentLayoutVersion, forKey: Self.layoutVersionKey)

        setBanner(L("menubar.banner.dividersReset"), ok: true)

        if config.isEnabled {
            // macOS 26 下同一 RunLoop 周期内移除并重建同名 NSStatusItem 会导致 ControlCenter 漏排将其停到最右侧时钟后方；
            // 留出 200ms 注销间隔后再重建，确保折叠按钮与分隔符稳定落位。
            resetTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled, let self, self.config.isEnabled else { return }
                self.resetTask = nil
                self.setupStatusItems(initialExpanded: true)
                self.applyTriggers()
                self.scheduleAutoRehideIfNeeded()
                self.scheduleDelayedRefresh(milliseconds: 500)
            }
        } else {
            scheduleDelayedRefresh(milliseconds: 300)
        }
    }

    func resetAllSettings() {
        let wasEnabled = config.isEnabled
        var fresh = MenuBarManagerConfig.default
        fresh.isEnabled = wasEnabled
        config = fresh
        if wasEnabled {
            resetDividerPositions()
        }
        setBanner(L("menubar.banner.settingsReset"), ok: true)
    }

    // MARK: - 权限与环境检测

    func refreshEnvironment() {
        accessibilityTrusted = AXIsProcessTrusted()
        hasNotch = Self.detectNotch(on: activeScreen)
        spacingState = MenuBarSpacingService.currentState()
        let runningBundleIDs = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        conflictApps = MenuBarConflictDetector.detect(runningBundleIdentifiers: runningBundleIDs)
    }

    func requestAccessibilityPermission() {
        if !AXIsProcessTrusted() {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }
        accessibilityTrusted = AXIsProcessTrusted()
        if !accessibilityTrusted {
            PrivacySettingsOpener.open(anchor: "Privacy_Accessibility")
        } else {
            refreshItems()
        }
    }

    func applySpacingPreset(_ preset: MenuBarSpacingPreset) {
        MenuBarSpacingService.apply(preset: preset)
        spacingState = MenuBarSpacingService.currentState()
        DuoPrefs.relaunch("ControlCenter", force: true)
        setBanner(L("menubar.banner.spacingApplied", preset.title), ok: true)
        scheduleDelayedRefresh(milliseconds: 600)
    }

    func applyCustomSpacing(spacing: Int, padding: Int) {
        MenuBarSpacingService.apply(spacing: spacing, selectionPadding: padding)
        spacingState = MenuBarSpacingService.currentState()
        DuoPrefs.relaunch("ControlCenter", force: true)
        setBanner(L("menubar.banner.spacingCustomApplied", spacing, padding), ok: true)
        scheduleDelayedRefresh(milliseconds: 600)
    }

    // MARK: - 扫描与图标分区操作

    func refreshItems() {
        guard !isScanning else { return }
        isScanning = true
        refreshEnvironment()

        let geometry = currentDividerGeometry()
        let excludedFrames = currentOwnControlFrames()
        let toggleRect = screenFrame(of: toggleItem)
        let screenBounds = activeScreen?.frame
        let screenTopY = activeMenuBarTopYInQuartz()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let managerEnabled = config.isEnabled
        let alwaysHiddenEnabled = config.enableAlwaysHiddenSection
        let screenMinX = geometry.screenMinX

        Task { @MainActor [weak self] in
            let (snapshot, classified, isSystemBlocked) = await Task.detached(priority: .userInitiated) {
                let snapshot = MenuBarAppScanner.scan(
                    excludedFrames: excludedFrames,
                    ownPID: ownPID,
                    screenMinX: screenMinX,
                    screenTopY: screenTopY
                )
                let classified = MenuBarLayoutClassifier.classify(
                    rawItems: snapshot.rawItems,
                    geometry: geometry,
                    managerEnabled: managerEnabled,
                    alwaysHiddenEnabled: alwaysHiddenEnabled,
                    ownPID: ownPID
                )
                let blocked = Self.detectSystemMenuBarBlocked(
                    managerEnabled: managerEnabled,
                    toggleRect: toggleRect,
                    screenBounds: screenBounds,
                    rawItems: snapshot.rawItems,
                    ownPID: ownPID
                )
                return (snapshot, classified, blocked)
            }.value

            guard let self else { return }
            self.accessibilityTrusted = snapshot.accessibilityTrusted
            self.fallbackVisibleCount = snapshot.fallbackVisibleCount
            self.fallbackHiddenCount = snapshot.fallbackHiddenCount
            self.items = classified.items
            self.dividersOutOfOrder = classified.dividersOutOfOrder
            self.systemMenuBarBlocked = isSystemBlocked
            self.updateIconCache(for: classified.items)
            self.isScanning = false

            // 若系统菜单栏设置已屏蔽本应用，不再触发自动重置循环，直接由界面提示用户前往系统设置重新开启。
            guard !isSystemBlocked else { return }

            // 若折叠态下检测到隐藏分隔符乱序或与开关之间夹进图标，自动纠偏一次（带冷却防循环）。
            let currentGeometry = self.currentDividerGeometry()
            if self.config.isEnabled,
               self.revealState == .collapsed,
               self.dividerSyncTask == nil,
               self.resetTask == nil,
               (classified.dividersOutOfOrder || currentGeometry.hasGapBetweenHiddenDividerAndToggle),
               Date().timeIntervalSince(self.lastAutoHealTimestamp) > 4.0
            {
                self.lastAutoHealTimestamp = Date()
                self.syncHiddenDividerToToggleIfNeeded()
                self.applyDividerLengths(for: .collapsed, allowSync: false)
                self.renderControlIcons(for: .collapsed)
                self.scheduleDelayedRefresh(milliseconds: 500)
            }
        }
    }

    func icon(for item: MenuBarItemDescriptor) -> NSImage {
        let key = Self.iconCacheKey(for: item)
        if let cached = appIcons[key] {
            return cached
        }
        if let app = NSRunningApplication(processIdentifier: item.pid), let icon = app.icon {
            return icon
        }
        return NSWorkspace.shared.icon(for: .application)
    }

    func items(in zone: MenuBarZone) -> [MenuBarItemDescriptor] {
        items.filter { $0.zone == zone }
    }

    var visibleCount: Int {
        if accessibilityTrusted {
            return items.filter { $0.zone == .visible }.count
        }
        return fallbackVisibleCount
    }

    var hiddenCount: Int {
        if accessibilityTrusted {
            return items.filter { $0.zone == .hidden || $0.zone == .alwaysHidden }.count
        }
        return fallbackHiddenCount
    }

    /// 把指定图标一键移动到目标分区（常驻 / 折叠隐藏 / 始终隐藏）。
    func moveItem(_ item: MenuBarItemDescriptor, to destination: MenuBarZone) {
        guard !isMovingItem else { return }
        guard item.isMovable else {
            setBanner(L("menubar.banner.systemFixed"), ok: false)
            return
        }
        guard config.isEnabled else {
            setBanner(L("menubar.banner.enableFirst"), ok: false)
            return
        }
        guard AXIsProcessTrusted() else {
            accessibilityTrusted = false
            setBanner(L("menubar.banner.needAccessibilityMove"), ok: false)
            return
        }
        if destination == .alwaysHidden && !config.enableAlwaysHiddenSection {
            config.enableAlwaysHiddenSection = true
        }

        isMovingItem = true
        let previousReveal = revealState
        let needsAll = destination == .alwaysHidden || item.zone == .alwaysHidden
        let wasCollapsed = revealState == .collapsed || (needsAll && revealState != .expandedAll)

        Task { @MainActor in
            defer { self.isMovingItem = false }

            // 先确保目标图标与对应分隔符都在屏幕上可见
            if wasCollapsed {
                self.revealState = needsAll ? .expandedAll : .expanded
                self.applyDividerLengths()
                self.renderControlIcons()
            }
            // 无缝模式下展开分隔符仅 1pt，拖动期间临时加宽为 10pt，确保 macOS 26 ControlCenter 有清晰可跨过的落点边界。
            if destination == .hidden || item.zone == .hidden {
                self.setStatusItem(self.hiddenDividerItem, length: 10, interactive: false)
            }

            // 轮询等待巨型分隔符真正收缩完成（最多约 800ms），避免在收缩前错用 toggleMinX 或巨型占位坐标。
            var geometry = self.currentDividerGeometry()
            for _ in 0..<10 {
                let hiddenReady = (self.hiddenDividerItem == nil && self.dividerSyncTask == nil)
                    || (geometry.hiddenDividerMinX != nil && geometry.hiddenDividerWidth <= 500)
                let alwaysReady = !needsAll
                    || self.alwaysHiddenDividerItem == nil
                    || (geometry.alwaysHiddenDividerMinX != nil && geometry.alwaysHiddenDividerWidth <= 500)
                if hiddenReady && alwaysReady {
                    break
                }
                try? await Task.sleep(nanoseconds: 80_000_000)
                geometry = self.currentDividerGeometry()
            }
            try? await Task.sleep(nanoseconds: 160_000_000)
            geometry = self.currentDividerGeometry()

            let minUsableX = self.activeMenuBarMinX()
            let maxUsableX = self.activeScreen.map { Double($0.frame.maxX) }

            var outcome: MenuBarActionOutcome = .failed
            for extraOffset in [0.0, 28.0] {
                guard let targetX = self.computeTargetX(
                    for: destination,
                    geometry: geometry,
                    itemWidth: item.frameWidth,
                    extraOffset: extraOffset
                ) else {
                    outcome = .dividerUnavailable
                    break
                }

                let dragOutcome: MenuBarActionOutcome = await Task.detached(priority: .userInitiated) {
                    guard let found = MenuBarAppScanner.findElement(for: item) else {
                        return .itemNotFound
                    }
                    let start = CGPoint(x: found.rect.midX, y: found.rect.midY)
                    guard Double(start.x) >= minUsableX,
                          maxUsableX.map({ Double(start.x) <= $0 }) ?? true
                    else {
                        return .blockedByNotch
                    }
                    let end = CGPoint(x: targetX, y: start.y)
                    let ok = MenuBarActionExecutor.performCommandDrag(from: start, to: end)
                    return ok ? .succeeded : .failed
                }.value

                guard dragOutcome == .succeeded else {
                    outcome = dragOutcome
                    break
                }

                try? await Task.sleep(nanoseconds: 220_000_000)
                let postGeometry = self.currentDividerGeometry()
                let verified: Bool = await Task.detached(priority: .userInitiated) {
                    guard let found = MenuBarAppScanner.findElement(for: item) else { return false }
                    return MenuBarDividerGeometry.isItem(
                        Double(found.rect.midX),
                        inDestination: destination,
                        geometry: postGeometry
                    )
                }.value

                if verified {
                    outcome = .succeeded
                    break
                }
                geometry = postGeometry
                outcome = .failed
            }

            self.restoreRevealStateAfterAction(previousReveal)
            try? await Task.sleep(nanoseconds: 180_000_000)
            self.refreshItems()

            switch outcome {
            case .succeeded:
                self.setBanner(L("menubar.banner.moved", item.displayName, destination.title), ok: true)
            case .blockedByNotch:
                self.setBanner(L("menubar.banner.blockedByNotch"), ok: false)
            case .itemNotFound:
                self.setBanner(L("menubar.banner.itemNotFound", item.displayName), ok: false)
            case .needsAccessibility:
                self.setBanner(L("menubar.banner.needAccessibilityMove"), ok: false)
            case .dividerUnavailable:
                self.setBanner(L("menubar.banner.dividerMissing"), ok: false)
            case .notMovable, .failed:
                self.setBanner(L("menubar.banner.moveFailed", item.displayName), ok: false)
            }
        }
    }

    /// 触发隐藏或常驻图标的真实菜单栏点击，让其弹出原生菜单。
    func activateItem(_ item: MenuBarItemDescriptor) {
        shelfPanel.close()
        guard AXIsProcessTrusted() else {
            accessibilityTrusted = false
            // 无辅助功能时，若启用了原生展开，退化为直接展开菜单栏让用户自己点击。
            if config.isEnabled {
                expand(includeAlwaysHidden: item.zone == .alwaysHidden)
            }
            setBanner(L("menubar.banner.needAccessibilityClick"), ok: false)
            return
        }

        Task { @MainActor in
            let needsExpand = item.isOffscreen || (config.isEnabled && revealState == .collapsed && item.zone != .visible)
            if needsExpand && config.isEnabled {
                self.expand(includeAlwaysHidden: item.zone == .alwaysHidden)
                try? await Task.sleep(nanoseconds: 220_000_000)
            }

            let minValidX = self.activeMenuBarMinX()
            let maxValidX = self.activeScreen.map { Double($0.frame.maxX) }
            let triggered = await Task.detached(priority: .userInitiated) {
                MenuBarActionExecutor.triggerMenuBarItem(
                    item,
                    minValidX: minValidX,
                    maxValidX: maxValidX
                )
            }.value

            if !triggered {
                self.setBanner(L("menubar.banner.clickFallback", item.displayName), ok: false)
            }
        }
    }

    func activateOwningApp(_ item: MenuBarItemDescriptor) {
        shelfPanel.close()
        if let app = NSRunningApplication(processIdentifier: item.pid) {
            if #available(macOS 14.0, *) {
                app.activate()
            } else {
                app.activate(options: [.activateIgnoringOtherApps])
            }
        }
    }

    func openManagerPage() {
        shelfPanel.close()
        DuoStatusBarController.shared.showDestination(.menuBarManager)
    }

    /// 打开 macOS「系统设置 → 菜单栏 / 控制中心」，方便用户按官方方式关闭或恢复菜单栏图标。
    func openSystemMenuBarSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.controlcenter"
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    // MARK: - 内部配置同步

    private func applyConfigChange(from old: MenuBarManagerConfig) {
        if config.isEnabled != old.isEnabled {
            if config.isEnabled {
                setupStatusItems(initialExpanded: !config.onboardingDismissed)
                applyTriggers()
                if revealState != .collapsed {
                    scheduleAutoRehideIfNeeded()
                }
            } else {
                shelfPanel.close()
                cancelAutoRehide()
                resetTask?.cancel()
                resetTask = nil
                dividerSyncTask?.cancel()
                dividerSyncTask = nil
                hotKey.unregister()
                removeEventMonitors()
                teardownStatusItems()
                revealState = .collapsed
            }
            scheduleDelayedRefresh(milliseconds: 250)
            return
        }

        guard config.isEnabled else { return }

        if config.enableAlwaysHiddenSection != old.enableAlwaysHiddenSection {
            if config.enableAlwaysHiddenSection {
                createAlwaysHiddenDividerItem()
            } else {
                removeAlwaysHiddenDividerItem()
                if revealState == .expandedAll {
                    revealState = .expanded
                }
            }
            applyDividerLengths()
            scheduleDelayedRefresh(milliseconds: 250)
        }

        if config.toggleIconStyle != old.toggleIconStyle || config.dividerStyle != old.dividerStyle {
            applyDividerLengths()
            renderControlIcons()
        }

        if config.showOnHover != old.showOnHover
            || config.scrollToToggle != old.scrollToToggle
            || config.globalHotkeyEnabled != old.globalHotkeyEnabled
            || config.rehideOnAppSwitch != old.rehideOnAppSwitch
        {
            applyTriggers()
        }

        if config.autoRehide != old.autoRehide {
            if revealState != .collapsed {
                scheduleAutoRehideIfNeeded()
            } else {
                cancelAutoRehide()
            }
        }
    }

    // MARK: - NSStatusItem 创建与布局

    private func setupStatusItems(initialExpanded: Bool) {
        ensureDefaultPreferredPositions()
        createToggleItem()
        createHiddenDividerItem()
        if config.enableAlwaysHiddenSection {
            createAlwaysHiddenDividerItem()
        } else {
            removeAlwaysHiddenDividerItem()
        }
        revealState = initialExpanded ? .expanded : .collapsed
        applyDividerLengths()
        renderControlIcons()
    }

    private func teardownStatusItems() {
        hoverOverlay?.removeFromSuperview()
        hoverOverlay = nil

        if let alwaysHiddenDividerItem {
            NSStatusBar.system.removeStatusItem(alwaysHiddenDividerItem)
            self.alwaysHiddenDividerItem = nil
        }
        if let hiddenDividerItem {
            NSStatusBar.system.removeStatusItem(hiddenDividerItem)
            self.hiddenDividerItem = nil
        }
        if let toggleItem {
            NSStatusBar.system.removeStatusItem(toggleItem)
            self.toggleItem = nil
        }
    }

    private func defaultDividerPositions() -> (toggle: Double, hiddenDivider: Double, alwaysHiddenDivider: Double) {
        let duoPos = UserDefaults.standard.double(forKey: "NSStatusItem Preferred Position \(DuoStatusBarController.autosaveName)")
        let toggle = max(276.0, duoPos > 0 ? duoPos + 46.0 : 276.0)
        // hiddenDivider 仅比 toggle 多 2pt，确保二者紧邻、中间不会夹进其他常驻图标，箭头始终在可见区最左侧。
        return (toggle: toggle, hiddenDivider: toggle + 2.0, alwaysHiddenDivider: toggle + 66.0)
    }

    private func ensureDefaultPreferredPositions() {
        let defaults = UserDefaults.standard
        let toggleKey = "NSStatusItem Preferred Position \(Self.toggleAutosaveName)"
        let hiddenKey = "NSStatusItem Preferred Position \(Self.hiddenDividerAutosaveName)"
        let alwaysKey = "NSStatusItem Preferred Position \(Self.alwaysHiddenDividerAutosaveName)"
        let positions = defaultDividerPositions()

        // 从旧版布局迁移：
        // v2 把折叠箭头对齐到隐藏分隔符紧右侧；v3 把旧版默认的有间隙竖线切为无缝展开，彻底消除多余空档。
        let storedVersion = defaults.integer(forKey: Self.layoutVersionKey)
        if storedVersion < Self.currentLayoutVersion {
            if storedVersion < 2 {
                let existingHidden = defaults.object(forKey: hiddenKey) != nil ? defaults.double(forKey: hiddenKey) : positions.hiddenDivider
                let alignedToggle = max(positions.toggle, existingHidden - 2.0)
                let alignedHidden = alignedToggle + 2.0
                let alignedAlways = max(alignedHidden + 60.0, defaults.double(forKey: alwaysKey))
                defaults.set(alignedToggle, forKey: toggleKey)
                defaults.set(alignedHidden, forKey: hiddenKey)
                defaults.set(alignedAlways, forKey: alwaysKey)
            }
            if storedVersion < 3 && config.dividerStyle == .line {
                config.dividerStyle = .none
            }
            defaults.set(Self.currentLayoutVersion, forKey: Self.layoutVersionKey)
        } else {
            if defaults.object(forKey: toggleKey) == nil {
                defaults.set(positions.toggle, forKey: toggleKey)
            }
            if defaults.object(forKey: hiddenKey) == nil {
                defaults.set(positions.hiddenDivider, forKey: hiddenKey)
            }
            if defaults.object(forKey: alwaysKey) == nil {
                defaults.set(positions.alwaysHiddenDivider, forKey: alwaysKey)
            }
        }
        defaults.set(true, forKey: "NSStatusItem Visible \(Self.toggleAutosaveName)")
        defaults.set(true, forKey: "NSStatusItem Visible \(Self.hiddenDividerAutosaveName)")
        if config.enableAlwaysHiddenSection {
            defaults.set(true, forKey: "NSStatusItem Visible \(Self.alwaysHiddenDividerAutosaveName)")
        }
    }

    private func createToggleItem() {
        if let toggleItem {
            toggleItem.isVisible = true
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: Self.toggleItemLength)
        item.autosaveName = Self.toggleAutosaveName
        item.isVisible = true
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(handleToggleClick(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.setAccessibilityIdentifier(Self.toggleAutosaveName)
        }
        toggleItem = item
        installHoverOverlayIfNeeded()
    }

    private func createHiddenDividerItem() {
        if let hiddenDividerItem {
            if !hiddenDividerItem.isVisible {
                hiddenDividerItem.isVisible = true
            }
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: Self.expandedDividerLength)
        item.autosaveName = Self.hiddenDividerAutosaveName
        item.isVisible = true
        if let button = item.button {
            button.target = self
            button.action = #selector(handleDividerClick(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.setAccessibilityIdentifier(Self.hiddenDividerAutosaveName)
        }
        hiddenDividerItem = item
    }

    private func createAlwaysHiddenDividerItem() {
        UserDefaults.standard.set(true, forKey: "NSStatusItem Visible \(Self.alwaysHiddenDividerAutosaveName)")
        if let alwaysHiddenDividerItem {
            if !alwaysHiddenDividerItem.isVisible {
                alwaysHiddenDividerItem.isVisible = true
            }
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: Self.collapsedSpacerLength)
        item.autosaveName = Self.alwaysHiddenDividerAutosaveName
        item.isVisible = true
        if let button = item.button {
            button.target = self
            button.action = #selector(handleDividerClick(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.setAccessibilityIdentifier(Self.alwaysHiddenDividerAutosaveName)
        }
        alwaysHiddenDividerItem = item
    }

    private func removeAlwaysHiddenDividerItem() {
        if let alwaysHiddenDividerItem {
            NSStatusBar.system.removeStatusItem(alwaysHiddenDividerItem)
            self.alwaysHiddenDividerItem = nil
        }
    }

    /// 若折叠按钮与隐藏分隔符出现乱序或坐标漂移（例如 macOS 26 下分隔符被甩到最右侧），
    /// 异步防抖重建到按钮紧左侧（至少等待 220ms，与 resetDividerPositions 一致，避免 ControlCenter 同周期错位循环）。
    private func syncHiddenDividerToToggleIfNeeded() {
        guard dividerSyncTask == nil else { return }

        let defaults = UserDefaults.standard
        let toggleKey = "NSStatusItem Preferred Position \(Self.toggleAutosaveName)"
        let hiddenKey = "NSStatusItem Preferred Position \(Self.hiddenDividerAutosaveName)"

        let toggleRect = screenFrame(of: toggleItem)
        let hiddenRect = screenFrame(of: hiddenDividerItem)
        let screen = activeScreen
        let screenMaxX = Double(screen?.frame.maxX ?? 0)
        let screenMaxY = screen.map { Double($0.frame.maxY) }

        var needsRebuild = false
        if let toggleRect, let hiddenRect {
            let hiddenRightEdge = hiddenRect.maxX
            let offMenuBarY = screenMaxY.map { Double(hiddenRect.maxY) < $0 - 80 } ?? (hiddenRect.maxY <= 0)
            // 1. 分隔符飘到开关右侧或高度异常；2. 分隔符与开关之间存在超过 12pt 空隙（夹进了聚焦搜索等图标）。
            if hiddenRightEdge > toggleRect.minX + 12
                || (toggleRect.minX - hiddenRightEdge) > 12
                || offMenuBarY
            {
                needsRebuild = true
            }
        }

        if !needsRebuild, defaults.object(forKey: toggleKey) != nil {
            let togglePos = defaults.double(forKey: toggleKey)
            let currentHiddenPos = defaults.double(forKey: hiddenKey)
            // 正常情况下 toggle 宽度约 20~26pt，紧邻时 hiddenPos - togglePos 约 2~30pt；超过 34pt 说明中间夹进了其他图标。
            if currentHiddenPos <= togglePos || currentHiddenPos - togglePos > 34.0 {
                needsRebuild = true
            }
        }

        guard needsRebuild else { return }

        let defaultsTogglePos = defaults.object(forKey: toggleKey) != nil
            ? defaults.double(forKey: toggleKey)
            : defaultDividerPositions().toggle
        let expectedHiddenPos = MenuBarDividerGeometry.expectedHiddenDividerPreferredPosition(
            toggleFrameMaxX: screen != nil ? toggleRect.map { Double($0.maxX) } : nil,
            screenMaxX: screenMaxX,
            defaultsTogglePos: defaultsTogglePos
        )

        if let existing = hiddenDividerItem {
            NSStatusBar.system.removeStatusItem(existing)
            hiddenDividerItem = nil
        }
        defaults.set(expectedHiddenPos, forKey: hiddenKey)
        defaults.set(true, forKey: "NSStatusItem Visible \(Self.hiddenDividerAutosaveName)")

        dividerSyncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled, let self else { return }
            self.dividerSyncTask = nil
            guard self.config.isEnabled else { return }
            self.createHiddenDividerItem()
            self.applyDividerLengths(allowSync: false)
            self.renderControlIcons()
            self.scheduleDelayedRefresh(milliseconds: 300)
        }
    }

    private func applyDividerLengths(for state: MenuBarRevealState? = nil, allowSync: Bool = true) {
        guard config.isEnabled else { return }
        let effectiveState = state ?? revealState
        // 始终保持分隔符 isVisible = true，仅切换 length（1 / 6 / 10_000）：
        // 切换 NSStatusItem.isVisible 会触发 ControlCenter 注销/重建与动画，产生明显延迟；
        // 且 macOS 26 下 length = 0 会让分隔符失锚并在下次折叠时向右拉伸，因此无缝模式使用 1pt 透明占位。
        let isVisibleDivider = config.dividerStyle != .none
        let expandedHiddenLength: CGFloat = isVisibleDivider ? Self.expandedDividerLength : Self.seamlessExpandedDividerLength
        switch effectiveState {
        case .collapsed:
            if allowSync {
                syncHiddenDividerToToggleIfNeeded()
            }
            setStatusItem(hiddenDividerItem, length: Self.collapsedSpacerLength, interactive: false)
            setStatusItem(alwaysHiddenDividerItem, length: Self.collapsedSpacerLength, interactive: false)
        case .expanded:
            setStatusItem(hiddenDividerItem, length: expandedHiddenLength, interactive: isVisibleDivider)
            setStatusItem(alwaysHiddenDividerItem, length: Self.collapsedSpacerLength, interactive: false)
        case .expandedAll:
            setStatusItem(hiddenDividerItem, length: expandedHiddenLength, interactive: isVisibleDivider)
            setStatusItem(alwaysHiddenDividerItem, length: Self.expandedDividerLength, interactive: true)
        }
    }

    private func setStatusItem(_ item: NSStatusItem?, length: CGFloat, interactive: Bool) {
        guard let item else { return }
        if !item.isVisible {
            item.isVisible = true
        }
        if item.length != length {
            item.length = length
        }
        if let button = item.button, button.isEnabled != interactive {
            button.isEnabled = interactive
        }
    }

    private func renderControlIcons(for state: MenuBarRevealState? = nil) {
        let effectiveState = state ?? revealState
        let isExpanded = effectiveState != .collapsed

        if let button = toggleItem?.button {
            button.image = Self.makeToggleIcon(style: config.toggleIconStyle, expanded: isExpanded)
            button.title = ""
            button.toolTip = isExpanded ? L("menubar.tooltip.expanded") : L("menubar.tooltip.collapsed")
            button.setAccessibilityLabel(button.toolTip)
        }

        if let dividerButton = hiddenDividerItem?.button {
            if isExpanded && config.dividerStyle != .none {
                dividerButton.image = Self.makeDividerIcon(style: config.dividerStyle, alwaysHidden: false)
                dividerButton.imagePosition = .imageOnly
                dividerButton.title = ""
                dividerButton.toolTip = L("menubar.divider.tooltip")
            } else {
                dividerButton.image = nil
                dividerButton.title = ""
                dividerButton.toolTip = nil
            }
        }

        if let alwaysButton = alwaysHiddenDividerItem?.button {
            if effectiveState == .expandedAll {
                alwaysButton.image = Self.makeDividerIcon(style: config.dividerStyle, alwaysHidden: true)
                alwaysButton.imagePosition = .imageOnly
                alwaysButton.title = ""
                alwaysButton.toolTip = L("menubar.alwaysDivider.tooltip")
            } else {
                alwaysButton.image = nil
                alwaysButton.title = ""
                alwaysButton.toolTip = nil
            }
        }
    }

    private static func makeToggleIcon(style: MenuBarToggleIconStyle, expanded: Bool) -> NSImage? {
        if style == .dot {
            let size = NSSize(width: 14, height: 14)
            let img = NSImage(size: size, flipped: false) { _ in
                NSColor.labelColor.set()
                if expanded {
                    let ring = NSBezierPath(ovalIn: NSRect(x: 3.5, y: 3.5, width: 7, height: 7))
                    ring.lineWidth = 1.5
                    ring.stroke()
                } else {
                    let dot = NSBezierPath(ovalIn: NSRect(x: 4, y: 4, width: 6, height: 6))
                    dot.fill()
                }
                return true
            }
            img.isTemplate = true
            return img
        }

        let symbol = style.symbolName(expanded: expanded)
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: L("menubar.title"))?
            .withSymbolConfiguration(symbolConfig)
        image?.isTemplate = true
        return image
    }

    private static func makeDividerIcon(style: MenuBarDividerStyle, alwaysHidden: Bool) -> NSImage? {
        let effectiveStyle: MenuBarDividerStyle = (style == .none && alwaysHidden) ? .dot : style
        switch effectiveStyle {
        case .none:
            return nil
        case .line:
            let width: CGFloat = alwaysHidden ? 6 : 4
            let img = NSImage(size: NSSize(width: width, height: 14), flipped: false) { _ in
                NSColor.labelColor.withAlphaComponent(0.6).setFill()
                if alwaysHidden {
                    NSBezierPath(roundedRect: NSRect(x: 1.0, y: 2.0, width: 1.0, height: 10.0), xRadius: 0.5, yRadius: 0.5).fill()
                    NSBezierPath(roundedRect: NSRect(x: 4.0, y: 2.0, width: 1.0, height: 10.0), xRadius: 0.5, yRadius: 0.5).fill()
                } else {
                    NSBezierPath(roundedRect: NSRect(x: 1.5, y: 2.0, width: 1.0, height: 10.0), xRadius: 0.5, yRadius: 0.5).fill()
                }
                return true
            }
            img.isTemplate = true
            return img
        case .dot:
            let img = NSImage(size: NSSize(width: 6, height: 14), flipped: false) { _ in
                NSColor.labelColor.withAlphaComponent(0.65).setFill()
                if alwaysHidden {
                    NSBezierPath(ovalIn: NSRect(x: 1.5, y: 3.5, width: 3.0, height: 3.0)).fill()
                    NSBezierPath(ovalIn: NSRect(x: 1.5, y: 7.5, width: 3.0, height: 3.0)).fill()
                } else {
                    NSBezierPath(ovalIn: NSRect(x: 1.5, y: 5.5, width: 3.0, height: 3.0)).fill()
                }
                return true
            }
            img.isTemplate = true
            return img
        case .chevron:
            let symbol = alwaysHidden ? "chevron.left.2" : "chevron.left"
            let cfg = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .semibold)
            let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
            img?.isTemplate = true
            return img
        }
    }

    // MARK: - 交互事件处理

    @objc private func handleToggleClick(_ sender: Any?) {
        let event = NSApp.currentEvent
        // ⌘ 拖动重排图标时不触发折叠/展开
        if event?.modifierFlags.contains(.command) == true {
            return
        }
        let isRight = event?.type == .rightMouseDown
            || event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
        if isRight {
            showContextMenu()
            return
        }
        let isOption = event?.modifierFlags.contains(.option) == true
        toggleReveal(includeAlwaysHidden: isOption)
    }

    @objc private func handleDividerClick(_ sender: Any?) {
        let event = NSApp.currentEvent
        if event?.modifierFlags.contains(.command) == true {
            return
        }
        let isRight = event?.type == .rightMouseDown
            || event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
        if isRight {
            showContextMenu()
            return
        }
        if revealState != .collapsed {
            collapse()
        }
    }

    private func showContextMenu() {
        shelfPanel.close()
        guard let button = toggleItem?.button else { return }

        let menu = NSMenu()
        let expandTitle = revealState == .collapsed
            ? L("menubar.menu.expand")
            : L("menubar.menu.collapse")
        menu.addItem(menuItem(expandTitle, action: #selector(menuToggleInline)))
        menu.addItem(menuItem(L("menubar.menu.openShelf"), action: #selector(menuOpenShelf)))

        if config.enableAlwaysHiddenSection {
            let allTitle = revealState == .expandedAll
                ? L("menubar.menu.hideAlwaysHidden")
                : L("menubar.menu.showAlwaysHidden")
            menu.addItem(menuItem(allTitle, action: #selector(menuToggleAll)))
        }

        menu.addItem(.separator())
        menu.addItem(menuItem(L("menubar.menu.openSettings"), action: #selector(menuOpenSettings)))
        menu.addItem(menuItem(L("menubar.menu.resetDividers"), action: #selector(menuResetDividers)))
        menu.addItem(.separator())
        menu.addItem(menuItem(L("menubar.menu.disable"), action: #selector(menuDisableManager)))

        if let event = NSApp.currentEvent {
            NSMenu.popUpContextMenu(menu, with: event, for: button)
        } else {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
        }
    }

    private func menuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func menuToggleInline() {
        if revealState == .collapsed {
            expand(includeAlwaysHidden: false)
        } else {
            collapse()
        }
    }

    @objc private func menuOpenShelf() {
        toggleShelf()
    }

    @objc private func menuToggleAll() {
        toggleReveal(includeAlwaysHidden: true)
    }

    @objc private func menuOpenSettings() {
        openManagerPage()
    }

    @objc private func menuResetDividers() {
        resetDividerPositions()
    }

    @objc private func menuDisableManager() {
        setEnabled(false)
    }

    // MARK: - 悬停、滚轮、快捷键与自动折叠

    private func applyTriggers() {
        installHoverOverlayIfNeeded()
        removeEventMonitors()

        if config.scrollToToggle {
            localScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.pointerIsOverToggleButton() else { return event }
                self.handleScrollToggle(event)
                return nil
            }
            globalScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.pointerIsOverToggleButton() else { return }
                self.handleScrollToggle(event)
            }
        }

        if config.rehideOnAppSwitch {
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                guard let self else { return }
                guard self.revealState != .collapsed else { return }
                // 给刚点击展开留出宽限期，且点击在顶部菜单栏内不折叠（用户正在操作展开出来的图标）
                guard Date().timeIntervalSince(self.lastExpandTimestamp) > 0.6 else { return }
                guard !self.pointerIsInMenuBar() else { return }
                self.collapse()
            }
        }

        if config.globalHotkeyEnabled {
            hotKey.register { [weak self] in
                Task { @MainActor in
                    self?.toggleReveal(includeAlwaysHidden: false)
                }
            }
        } else {
            hotKey.unregister()
        }
    }

    private func removeEventMonitors() {
        if let localScrollMonitor {
            NSEvent.removeMonitor(localScrollMonitor)
            self.localScrollMonitor = nil
        }
        if let globalScrollMonitor {
            NSEvent.removeMonitor(globalScrollMonitor)
            self.globalScrollMonitor = nil
        }
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
    }

    private func installHoverOverlayIfNeeded() {
        hoverOverlay?.removeFromSuperview()
        hoverOverlay = nil
        guard config.isEnabled, config.showOnHover, let button = toggleItem?.button else { return }
        let overlay = MenuBarHoverTrackingView(frame: button.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.onHoverChange = { [weak self] hovering in
            Task { @MainActor in
                self?.handleHoverChanged(hovering)
            }
        }
        button.addSubview(overlay)
        hoverOverlay = overlay
    }

    private func handleHoverChanged(_ hovering: Bool) {
        hoverExpandTask?.cancel()
        hoverExpandTask = nil
        guard hovering, config.isEnabled, config.showOnHover else { return }
        guard revealState == .collapsed && !shelfPanel.isShown else { return }
        hoverExpandTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.pointerIsOverToggleButton() else { return }
            self.toggleReveal(includeAlwaysHidden: false)
        }
    }

    private func handleScrollToggle(_ event: NSEvent) {
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            ? event.scrollingDeltaX
            : event.scrollingDeltaY
        guard abs(delta) >= 1.5 else { return }
        if delta > 0 {
            if revealState == .collapsed {
                expand(includeAlwaysHidden: false)
            }
        } else {
            if revealState != .collapsed {
                collapse()
            }
        }
    }

    private func scheduleAutoRehideIfNeeded() {
        cancelAutoRehide()
        guard revealState != .collapsed, let interval = config.autoRehide.interval else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.revealState != .collapsed else { return }
                // 如果鼠标还停留在顶部菜单栏，延后 2 秒再检查，绝不中途夹断用户操作。
                if self.pointerIsInMenuBar() {
                    self.scheduleAutoRehideDelay(2.0)
                } else {
                    self.collapse()
                }
            }
        }
        timer.tolerance = 0.25
        autoRehideTimer = timer
    }

    private func scheduleAutoRehideDelay(_ seconds: TimeInterval) {
        cancelAutoRehide()
        let timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.revealState != .collapsed else { return }
                if self.pointerIsInMenuBar() {
                    self.scheduleAutoRehideDelay(2.0)
                } else {
                    self.collapse()
                }
            }
        }
        timer.tolerance = 0.25
        autoRehideTimer = timer
    }

    private func cancelAutoRehide() {
        autoRehideTimer?.invalidate()
        autoRehideTimer = nil
    }

    private func installWorkspaceObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    guard self.config.isEnabled, self.config.rehideOnAppSwitch, self.revealState != .collapsed else { return }
                    guard Date().timeIntervalSince(self.lastExpandTimestamp) > 0.7 else { return }
                    guard !self.pointerIsInMenuBar() else { return }
                    self.collapse()
                }
            }
        )
        workspaceObservers.append(
            ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.scheduleDelayedRefresh(milliseconds: 500)
                }
            }
        )
        workspaceObservers.append(
            ws.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.scheduleDelayedRefresh(milliseconds: 400)
                }
            }
        )
        workspaceObservers.append(
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshEnvironment()
                    self?.scheduleDelayedRefresh(milliseconds: 300)
                }
            }
        )
    }

    private func removeWorkspaceObservers() {
        for token in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
            NotificationCenter.default.removeObserver(token)
        }
        workspaceObservers.removeAll()
    }

    // MARK: - 坐标与辅助方法

    private var activeScreen: NSScreen? {
        toggleItem?.button?.window?.screen ?? NSScreen.main
    }

    private func activeMenuBarMinX() -> Double {
        guard let screen = activeScreen else { return 0 }
        if let rightArea = screen.auxiliaryTopRightArea {
            return Double(rightArea.minX)
        }
        return Double(screen.frame.minX)
    }

    private func activeMenuBarTopYInQuartz() -> Double {
        guard let screen = activeScreen else { return 0 }
        let primaryHeight = Double(
            (NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first)?.frame.height ?? 0
        )
        return primaryHeight - Double(screen.frame.maxY)
    }

    private func currentDividerGeometry() -> MenuBarDividerGeometry {
        let screenMinX = activeMenuBarMinX()
        let toggleRect = screenFrame(of: toggleItem)
        let hiddenRect = screenFrame(of: hiddenDividerItem)
        let alwaysRect = screenFrame(of: alwaysHiddenDividerItem)

        return MenuBarDividerGeometry(
            toggleMinX: toggleRect.map { Double($0.minX) },
            toggleMaxX: toggleRect.map { Double($0.maxX) },
            hiddenDividerMinX: hiddenRect.map { Double($0.minX) },
            hiddenDividerMaxX: hiddenRect.map { Double($0.maxX) },
            hiddenDividerWidth: Double(hiddenRect?.width ?? 0),
            alwaysHiddenDividerMinX: alwaysRect.map { Double($0.minX) },
            alwaysHiddenDividerMaxX: alwaysRect.map { Double($0.maxX) },
            alwaysHiddenDividerWidth: Double(alwaysRect?.width ?? 0),
            screenMinX: screenMinX
        )
    }

    private func currentOwnControlFrames() -> [CGRect] {
        [toggleItem, hiddenDividerItem, alwaysHiddenDividerItem].compactMap { item -> CGRect? in
            guard let rect = screenFrame(of: item) else { return nil }
            // AX 坐标系原点在主屏左上角，这里只做 X/Width 对比，origin.x 与 width 在两个坐标系一致。
            return rect
        }
    }

    /// 检测当前应用的状态栏图标是否被 macOS 26「系统设置 → 菜单栏 → 允许在菜单栏中显示」屏蔽。
    /// 屏蔽时，ControlCenter 仍会给 AppKit 返回幽灵坐标：要么被停到最右侧时钟后方（minX > screenMaxX - 80），
    /// 要么与其他应用的真实在屏菜单栏图标发生明显水平重叠，且 CGWindowList 上不存在对应窗口。
    private nonisolated static func detectSystemMenuBarBlocked(
        managerEnabled: Bool,
        toggleRect: CGRect?,
        screenBounds: CGRect?,
        rawItems: [RawMenuBarItem],
        ownPID: Int32
    ) -> Bool {
        guard managerEnabled, let toggleRect, let screenBounds, screenBounds.width > 0 else { return false }
        let tMinX = Double(toggleRect.minX)
        let tMaxX = Double(toggleRect.maxX)
        let screenMinX = Double(screenBounds.minX)
        let screenMaxX = Double(screenBounds.maxX)
        let screenMaxY = Double(screenBounds.maxY)

        // 1. 按钮被系统停靠到屏幕外或时钟后方（兼容位于主屏左侧或下方的副屏负坐标）
        if Double(toggleRect.maxY) < screenMaxY - 80
            || Double(toggleRect.minY) > screenMaxY + 20
            || tMinX > screenMaxX - 80
        {
            return true
        }

        // 2. 与其他应用的在屏图标发生明显重叠（正常排布的状态栏图标绝不会互相重叠）
        for item in rawItems {
            guard item.pid != ownPID, item.frameWidth > 4, item.frameWidth < 400 else { continue }
            guard item.frameX > screenMinX + 60 else { continue }
            let overlap = min(tMaxX, item.frameX + item.frameWidth) - max(tMinX, item.frameX)
            if overlap >= 6 {
                return true
            }
        }
        return false
    }

    private func screenFrame(of item: NSStatusItem?) -> CGRect? {
        guard let item, item.isVisible, let button = item.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private func computeTargetX(
        for destination: MenuBarZone,
        geometry: MenuBarDividerGeometry,
        itemWidth: Double,
        extraOffset: Double = 0
    ) -> CGFloat? {
        MenuBarDividerGeometry.computeMoveTargetX(
            for: destination,
            geometry: geometry,
            itemWidth: itemWidth,
            extraOffset: extraOffset
        ).map { CGFloat($0) }
    }

    private func restoreRevealStateAfterAction(_ previous: MenuBarRevealState) {
        revealState = previous
        applyDividerLengths()
        renderControlIcons()
        if previous != .collapsed {
            scheduleAutoRehideIfNeeded()
        } else {
            cancelAutoRehide()
        }
    }

    private func pointerIsOverToggleButton() -> Bool {
        guard let rect = screenFrame(of: toggleItem) else { return false }
        return rect.contains(NSEvent.mouseLocation)
    }

    private func pointerIsInMenuBar() -> Bool {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? activeScreen
        guard let screen else { return false }
        return mouse.y >= screen.frame.maxY - 40
    }

    private func updateIconCache(for descriptors: [MenuBarItemDescriptor]) {
        var next = appIcons
        for descriptor in descriptors {
            let key = Self.iconCacheKey(for: descriptor)
            if next[key] == nil, let app = NSRunningApplication(processIdentifier: descriptor.pid), let icon = app.icon {
                next[key] = icon
            }
        }
        appIcons = next
    }

    private static func iconCacheKey(for item: MenuBarItemDescriptor) -> String {
        item.bundleIdentifier ?? "pid:\(item.pid)"
    }

    private func scheduleDelayedRefresh(milliseconds: UInt64) {
        delayedRefreshTask?.cancel()
        delayedRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: milliseconds * 1_000_000)
            guard !Task.isCancelled else { return }
            self?.refreshItems()
        }
    }

    private func setBanner(_ text: String, ok: Bool) {
        statusBanner = text
        statusBannerOK = ok
    }

    private static func detectNotch(on screen: NSScreen?) -> Bool {
        guard let screen else { return false }
        return screen.auxiliaryTopLeftArea != nil && screen.auxiliaryTopRightArea != nil
    }

    private static func loadConfig() -> MenuBarManagerConfig {
        guard let data = UserDefaults.standard.data(forKey: configDefaultsKey),
              let decoded = try? JSONDecoder().decode(MenuBarManagerConfig.self, from: data)
        else {
            return .default
        }
        return decoded
    }

    private func persistConfig() {
        guard let data = try? JSONEncoder().encode(config) else { return }
        UserDefaults.standard.set(data, forKey: Self.configDefaultsKey)
    }
}

// MARK: - 悬停跟踪视图

private final class MenuBarHoverTrackingView: NSView {
    var onHoverChange: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? {
        // 透传所有点击事件给底层 NSStatusBarButton
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChange?(false)
    }
}

// MARK: - 零权限全局快捷键（⌥⌘B）

private final class MenuBarGlobalHotKey {
    private static let signature: OSType = 0x4D42_4152 // 'MBAR'
    private static let hotKeyIDValue: UInt32 = 1

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var action: (() -> Void)?

    @discardableResult
    func register(action: @escaping () -> Void) -> Bool {
        unregister()
        self.action = action

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else {
                    return OSStatus(eventNotHandledErr)
                }
                var pressedID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &pressedID
                )
                guard err == noErr,
                      pressedID.signature == MenuBarGlobalHotKey.signature,
                      pressedID.id == MenuBarGlobalHotKey.hotKeyIDValue
                else {
                    return OSStatus(eventNotHandledErr)
                }
                let instance = Unmanaged<MenuBarGlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                instance.action?()
                return noErr
            },
            1,
            &eventSpec,
            selfPointer,
            &handlerRef
        )
        guard status == noErr else {
            self.action = nil
            return false
        }

        // 'MBAR' signature, ID 1, KeyCode 11 (B), Modifiers: Option + Command
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.hotKeyIDValue)
        let modifiers = UInt32(cmdKey | optionKey)
        let registerStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_B),
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        guard registerStatus == noErr else {
            unregister()
            return false
        }
        return true
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        action = nil
    }

    deinit {
        unregister()
    }
}
