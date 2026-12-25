import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import MacAssistantKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 浮窗壳（Liquid Glass / .popover）

/// 访达右键信息卡和二维码卡共用的无边框玻璃面板。Esc 走 `cancelOperation`，背景可拖。
@MainActor
private final class FinderFloatingPanelHost {
    private let width: CGFloat
    private var panel: FinderRightClickGlassPanel?
    private var closeGeneration = 0
    private var isDismissing = false
    var onDismiss: (() -> Void)?

    init(width: CGFloat) {
        self.width = width
    }

    func present<Content: View>(_ content: Content, height: CGFloat) {
        let panel = ensurePanel()
        let alreadyShown = panel.isVisible && panel.alphaValue > 0.4
        isDismissing = false
        closeGeneration += 1

        let host = FinderClearHostingView(
            rootView: content.frame(width: width, alignment: .top)
        )
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor

        let backdrop = FinderRightClickGlassBackdrop(content: host)
        panel.contentView = backdrop
        panel.onCancel = { [weak self] in
            self?.dismiss()
        }

        let screen = Self.activeScreen()
        let frame = Self.centeredFrame(size: NSSize(width: width, height: height), on: screen)
        panel.alphaValue = 1
        panel.setFrame(frame, display: alreadyShown)
        panel.clipRoundedCorners()

        NSApp.activate(ignoringOtherApps: true)
        if alreadyShown {
            panel.orderFrontRegardless()
            panel.makeKey()
            return
        }

        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    func updateHeight(_ height: CGFloat) {
        guard let panel, abs(panel.frame.height - height) > 1 else { return }
        var frame = panel.frame
        frame.origin.y += (frame.height - height) / 2
        frame.size.height = height
        let clamped = Self.clamped(frame, on: panel.screen ?? Self.activeScreen())
        panel.setFrame(clamped, display: true, animate: panel.isVisible)
        panel.clipRoundedCorners()
    }

    func dismiss() {
        guard !isDismissing, let panel, panel.isVisible else { return }
        isDismissing = true
        onDismiss?()
        closeGeneration += 1
        let token = closeGeneration
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                guard token == self.closeGeneration else { return }
                panel.orderOut(nil)
                panel.alphaValue = 1
                self.isDismissing = false
            }
        })
    }

    private func ensurePanel() -> FinderRightClickGlassPanel {
        if let panel { return panel }
        let panel = FinderRightClickGlassPanel()
        self.panel = panel
        return panel
    }

    private static func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private static func centeredFrame(size: NSSize, on screen: NSScreen?) -> NSRect {
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let frame = NSRect(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        return clamped(frame, on: screen)
    }

    private static func clamped(_ frame: NSRect, on screen: NSScreen?) -> NSRect {
        guard let visible = screen?.visibleFrame else { return frame }
        let margin: CGFloat = 16
        var result = frame
        let maxWidth = max(240, visible.width - margin * 2)
        let maxHeight = max(180, visible.height - margin * 2)
        if result.width > maxWidth { result.size.width = maxWidth }
        if result.height > maxHeight { result.size.height = maxHeight }
        if result.minX < visible.minX + margin { result.origin.x = visible.minX + margin }
        if result.maxX > visible.maxX - margin {
            result.origin.x = visible.maxX - margin - result.width
        }
        if result.minY < visible.minY + margin { result.origin.y = visible.minY + margin }
        if result.maxY > visible.maxY - margin {
            result.origin.y = visible.maxY - margin - result.height
        }
        return result
    }
}

private final class FinderRightClickGlassPanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 508),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = true
        isMovableByWindowBackground = true
        becomesKeyOnlyIfNeeded = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        clipRoundedCorners()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           event.keyCode == 53,
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            onCancel?()
            return
        }
        super.sendEvent(event)
    }

    func clipRoundedCorners() {
        isOpaque = false
        backgroundColor = .clear
        for view in [contentView?.superview, contentView].compactMap({ $0 }) {
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.clear.cgColor
            view.layer?.cornerRadius = FinderPanelMetrics.radius
            view.layer?.masksToBounds = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private enum FinderPanelMetrics {
    static let radius: CGFloat = 16
}

private final class FinderClearHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        (window as? FinderRightClickGlassPanel)?.clipRoundedCorners()
    }
}

private final class FinderRightClickGlassBackdrop: NSView {
    private let chrome: NSView
    private let content: NSView

    init(content: NSView) {
        self.content = content
        if let glass = Self.makeGlass(content: content) {
            self.chrome = glass
        } else {
            let effect = NSVisualEffectView()
            effect.material = .popover
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = FinderPanelMetrics.radius
            effect.layer?.masksToBounds = true
            effect.addSubview(content)
            self.chrome = effect
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(chrome)
    }

    override var isOpaque: Bool { false }

    /// macOS 14 的 SDK 没有 NSGlassEffectView。只有带 macOS 26 SDK 的编译器才创建它。
    private static func makeGlass(content: NSView) -> NSView? {
#if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = FinderPanelMetrics.radius
            glass.tintColor = NSColor.appAccent.withAlphaComponent(0.14)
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
        (window as? FinderRightClickGlassPanel)?.clipRoundedCorners()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? FinderRightClickGlassPanel)?.clipRoundedCorners()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// 空白玻璃区域把鼠标交给窗口拖拽，按钮和输入框仍在它上面。
private struct FinderPanelDragSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = FinderPanelDragView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class FinderPanelDragView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
}

private struct FinderPanelChrome: ViewModifier {
    @SwiftUI.Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.overlay(
            RoundedRectangle(cornerRadius: FinderPanelMetrics.radius, style: .continuous)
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
    }
}

private struct FinderPanelCloseButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .background(
                    Circle().fill(Color.primary.opacity(hovering ? 0.10 : 0))
                )
        }
        .buttonStyle(.plain)
        .help(L("common.close"))
        .onHover { hovering = $0 }
    }
}

// MARK: - 文件信息与校验

/// 访达右键「文件信息与哈希校验」浮窗。
@MainActor
final class FinderFileInfoPanelController {
    static let shared = FinderFileInfoPanelController()

    private static let panelWidth: CGFloat = 460
    private static let expandedHeight: CGFloat = 508
    private static let compactHeight: CGFloat = 400

    private let host = FinderFloatingPanelHost(width: panelWidth)
    private var model: FinderFileInfoModel?

    private init() {
        host.onDismiss = { [weak self] in
            self?.model?.cancel()
        }
    }

    func show(for url: URL) {
        self.model?.cancel()
        let model = FinderFileInfoModel(url: url)
        self.model = model
        model.onCompactChange = { [weak self] compact in
            guard let self else { return }
            self.host.updateHeight(compact ? Self.compactHeight : Self.expandedHeight)
        }
        let height = model.prefersCompactHeight ? Self.compactHeight : Self.expandedHeight
        host.present(
            FinderFileInfoCard(model: model, onClose: { [weak self] in
                self?.model?.cancel()
                self?.host.dismiss()
            }),
            height: height
        )
        model.load()
    }

    fileprivate func applyMetadata(_ snapshot: FinderFileDetailSnapshot, loadID: UUID) {
        model?.applyMetadata(snapshot, loadID: loadID)
    }

    fileprivate func applyMetadataFailure(_ message: String, loadID: UUID) {
        model?.applyMetadataFailure(message, loadID: loadID)
    }

    fileprivate func applyDigests(_ digests: FinderFileDigests, loadID: UUID) {
        model?.applyDigests(digests, loadID: loadID)
    }

    fileprivate func applyDigestFailure(_ message: String, loadID: UUID) {
        model?.applyDigestFailure(message, loadID: loadID)
    }
}

@MainActor
private final class FinderFileInfoModel: ObservableObject {
    let url: URL
    @Published private(set) var snapshot: FinderFileDetailSnapshot?
    @Published private(set) var metadataError: String?
    @Published private(set) var digests: FinderFileDigests?
    @Published private(set) var digestError: String?
    @Published private(set) var isComputingDigests: Bool
    @Published private(set) var isDirectory: Bool
    @Published var compareText: String
    @Published private(set) var copiedToken: String?

    var onCompactChange: ((Bool) -> Void)?

    private let loadID = UUID()
    private var metadataTask: Task<Void, Never>?
    private var digestTask: Task<Void, Never>?
    private var copyFeedbackTask: Task<Void, Never>?

    init(url: URL) {
        self.url = url
        var directory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
        let isDirectory = exists && directory.boolValue
        self.isDirectory = isDirectory
        self.isComputingDigests = exists && !isDirectory
        self.compareText = Self.clipboardHash()
    }

    var prefersCompactHeight: Bool {
        isDirectory && digests == nil && !isComputingDigests
    }

    var compareState: FinderHashCompareState {
        let candidate = Self.normalizedHash(compareText)
        guard !candidate.isEmpty, let digests else { return .idle }
        let pairs = [
            ("MD5", digests.md5),
            ("SHA-1", digests.sha1),
            ("SHA-256", digests.sha256),
            ("SHA-512", digests.sha512)
        ]
        if let hit = pairs.first(where: { Self.normalizedHash($0.1) == candidate }) {
            return .matched(hit.0)
        }
        return .unmatched
    }

    func cancel() {
        metadataTask?.cancel()
        metadataTask = nil
        digestTask?.cancel()
        digestTask = nil
        copyFeedbackTask?.cancel()
        copyFeedbackTask = nil
    }

    func load() {
        cancel()
        let loadID = self.loadID
        let url = self.url
        let shouldHash = !isDirectory

        metadataTask = Task.detached(priority: .userInitiated) {
            do {
                let snapshot = try FinderRightClickFileOps.inspectFileMetadata(at: url, includeDirectorySize: false)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    FinderFileInfoPanelController.shared.applyMetadata(snapshot, loadID: loadID)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let message = error.localizedDescription
                await MainActor.run {
                    FinderFileInfoPanelController.shared.applyMetadataFailure(message, loadID: loadID)
                }
            }
        }

        guard shouldHash else { return }
        startDigests(loadID: loadID)
    }

    func copy(_ text: String, token: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { return }
        copiedToken = token
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            guard !Task.isCancelled, let self, self.copiedToken == token else { return }
            self.copiedToken = nil
        }
    }

    fileprivate func applyMetadata(_ snapshot: FinderFileDetailSnapshot, loadID: UUID) {
        guard self.loadID == loadID else { return }
        let wasCompact = prefersCompactHeight
        self.snapshot = snapshot
        metadataError = nil
        isDirectory = snapshot.isDirectory
        if snapshot.isDirectory {
            digestTask?.cancel()
            digestTask = nil
            digests = nil
            digestError = nil
            isComputingDigests = false
        } else if digests == nil && digestError == nil && !isComputingDigests {
            startDigests(loadID: loadID)
        }
        publishCompactChange(wasCompact: wasCompact)
    }

    fileprivate func applyMetadataFailure(_ message: String, loadID: UUID) {
        guard self.loadID == loadID else { return }
        metadataError = message
    }

    fileprivate func applyDigests(_ digests: FinderFileDigests, loadID: UUID) {
        guard self.loadID == loadID, !isDirectory else { return }
        let wasCompact = prefersCompactHeight
        self.digests = digests
        digestError = nil
        isComputingDigests = false
        publishCompactChange(wasCompact: wasCompact)
    }

    fileprivate func applyDigestFailure(_ message: String, loadID: UUID) {
        guard self.loadID == loadID, !isDirectory else { return }
        digestError = message
        isComputingDigests = false
    }

    private func startDigests(loadID: UUID) {
        let url = url
        isComputingDigests = true
        digestError = nil
        digestTask?.cancel()
        digestTask = Task.detached(priority: .userInitiated) {
            do {
                let digests = try FinderRightClickFileOps.computeAllDigests(at: url)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    FinderFileInfoPanelController.shared.applyDigests(digests, loadID: loadID)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let message = error.localizedDescription
                await MainActor.run {
                    FinderFileInfoPanelController.shared.applyDigestFailure(message, loadID: loadID)
                }
            }
        }
    }

    private func publishCompactChange(wasCompact: Bool) {
        let compact = prefersCompactHeight
        guard compact != wasCompact else { return }
        onCompactChange?(compact)
    }

    private static func clipboardHash() -> String {
        let raw = NSPasteboard.general.string(forType: .string) ?? ""
        let normalized = normalizedHash(raw)
        return looksLikeHash(normalized) ? normalized : ""
    }

    /// 去掉空白、引号、`0x` 和 `SHA-256:` 这类前缀，再按小写十六进制比较。
    static func normalizedHash(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`"))
        if text.lowercased().hasPrefix("0x") {
            text = String(text.dropFirst(2))
        }
        if let colon = text.lastIndex(of: ":") {
            let suffix = text[text.index(after: colon)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !suffix.isEmpty {
                text = suffix
            }
        }
        let compact = text.filter { !$0.isWhitespace }
        return compact.lowercased()
    }

    static func looksLikeHash(_ hex: String) -> Bool {
        guard [32, 40, 64, 128].contains(hex.count) else { return false }
        return hex.allSatisfy(\.isHexDigit)
    }
}

private enum FinderHashCompareState: Equatable {
    case idle
    case matched(String)
    case unmatched
}

private struct FinderFileInfoCard: View {
    @ObservedObject var model: FinderFileInfoModel
    let onClose: () -> Void

    @SwiftUI.Environment(\.colorScheme) private var colorScheme
    @State private var revealHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            metadataCard
            if model.isDirectory {
                directoryNote
            } else {
                hashSection
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(FinderPanelChrome())
        .background(FinderPanelDragSurface())
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: model.url.path))
                .resizable()
                .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 3) {
                Text(displayName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)

                HStack(spacing: 6) {
                    if let kind = model.snapshot?.kindDescription, !kind.isEmpty {
                        Text(kind)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    if model.snapshot == nil && model.metadataError == nil {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: reveal) {
                Text(L("rightclick.fileinfo.reveal"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule().fill(Color.accentColor.opacity(revealHovered ? 0.22 : 0.13))
                    )
            }
            .buttonStyle(.plain)
            .onHover { revealHovered = $0 }

            FinderPanelCloseButton(action: onClose)
        }
    }

    private var metadataCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let metadataError = model.metadataError, model.snapshot == nil {
                Text(L("rightclick.fileinfo.metadataFailed", metadataError))
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if model.snapshot == nil {
                Text(L("rightclick.fileinfo.loading"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            metaRow(L("rightclick.fileinfo.size"), text: sizeText)
            pathRow
            metaRow(L("rightclick.fileinfo.created"), text: FinderPanelDateFormat.string(from: model.snapshot?.createdAt))
            metaRow(L("rightclick.fileinfo.modified"), text: FinderPanelDateFormat.string(from: model.snapshot?.modifiedAt))
            metaRow(L("rightclick.fileinfo.permissions"), text: permissionsText)

            if !capsules.isEmpty {
                HStack(spacing: 6) {
                    ForEach(capsules) { capsule in
                        Text(capsule.title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(capsule.tint)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(capsule.tint.opacity(0.16)))
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 12, style: .continuous),
            legacyFill: Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.05))
        )
    }

    private var directoryNote: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "folder")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text(L("rightclick.fileinfo.hash.directory"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 12, style: .continuous),
            legacyFill: Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.05))
        )
    }

    private var hashSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(L("rightclick.fileinfo.hash.title"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                if model.isComputingDigests {
                    ProgressView()
                        .controlSize(.small)
                    Text(L("rightclick.fileinfo.hash.computing"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 8) {
                if let digestError = model.digestError, model.digests == nil {
                    Text(L("rightclick.fileinfo.hash.failed", digestError))
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(digestRows, id: \.token) { row in
                        hashRow(token: row.token, title: row.title, value: row.value)
                    }
                }
                compareBar
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .insetSurfaceBackground(
                RoundedRectangle(cornerRadius: 12, style: .continuous),
                legacyFill: Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04),
                glassFill: AnyShapeStyle(Color.primary.opacity(0.05))
            )
        }
    }

    private var compareBar: some View {
        HStack(spacing: 8) {
            Image(systemName: compareSymbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(compareTint)
            TextField(L("rightclick.fileinfo.hash.placeholder"), text: $model.compareText)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .regular, design: .monospaced))
                .disableAutocorrection(true)
            comparePill
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(compareTint.opacity(model.compareState == .idle ? 0.18 : 0.55), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var comparePill: some View {
        switch model.compareState {
        case .idle:
            EmptyView()
        case .matched(let name):
            Text(L("rightclick.fileinfo.hash.matched", name))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.green)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.green.opacity(0.16)))
                .fixedSize()
        case .unmatched:
            Text(L("rightclick.fileinfo.hash.unmatched"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.orange.opacity(0.16)))
                .fixedSize()
        }
    }

    private var displayName: String {
        if let name = model.snapshot?.name, !name.isEmpty { return name }
        return model.url.lastPathComponent
    }

    private var sizeText: String {
        guard let snapshot = model.snapshot else { return "—" }
        if snapshot.isDirectory, let count = snapshot.directoryItemCount {
            return L("rightclick.fileinfo.size.items", count)
        }
        return FinderPanelNumberFormat.byteLine(snapshot.fileSizeBytes)
    }

    private var permissionsText: String {
        guard let snapshot = model.snapshot else { return "—" }
        let octal = snapshot.posixPermissionsOctal.trimmingCharacters(in: .whitespaces)
        let symbolic = snapshot.posixPermissionsSymbolic.trimmingCharacters(in: .whitespaces)
        let shownOctal: String
        if octal.count == 3, octal.allSatisfy(\.isNumber) {
            shownOctal = "0" + octal
        } else {
            shownOctal = octal
        }
        if symbolic.isEmpty { return shownOctal.isEmpty ? "—" : shownOctal }
        if shownOctal.isEmpty { return symbolic }
        return "\(shownOctal) (\(symbolic))"
    }

    private var pathValue: String {
        if let path = model.snapshot?.path, !path.isEmpty { return path }
        return model.url.path
    }

    private var capsules: [FinderStatusCapsule] {
        guard let snapshot = model.snapshot else { return [] }
        var items: [FinderStatusCapsule] = []
        if snapshot.isHidden {
            items.append(FinderStatusCapsule(id: "hidden", title: L("rightclick.fileinfo.hidden"), tint: .secondary))
        }
        if snapshot.isLocked {
            items.append(FinderStatusCapsule(id: "locked", title: L("rightclick.fileinfo.locked"), tint: .orange))
        }
        if snapshot.hasQuarantine {
            items.append(FinderStatusCapsule(id: "quarantine", title: L("rightclick.fileinfo.quarantine"), tint: .red))
        }
        if !snapshot.extendedAttributes.isEmpty {
            items.append(
                FinderStatusCapsule(
                    id: "xattr",
                    title: L("rightclick.fileinfo.xattr", snapshot.extendedAttributes.count),
                    tint: .appAccent
                )
            )
        }
        return items
    }

    private var digestRows: [(token: String, title: String, value: String)] {
        if let digests = model.digests {
            return [
                ("md5", "MD5", digests.md5),
                ("sha1", "SHA-1", digests.sha1),
                ("sha256", "SHA-256", digests.sha256),
                ("sha512", "SHA-512", digests.sha512)
            ]
        }
        guard model.isComputingDigests else { return [] }
        return [
            ("md5", "MD5", ""),
            ("sha1", "SHA-1", ""),
            ("sha256", "SHA-256", ""),
            ("sha512", "SHA-512", "")
        ]
    }

    private var compareTint: Color {
        switch model.compareState {
        case .idle: return .secondary
        case .matched: return .green
        case .unmatched: return .orange
        }
    }

    private var compareSymbol: String {
        switch model.compareState {
        case .idle: return "checkmark.shield"
        case .matched: return "checkmark.shield.fill"
        case .unmatched: return "exclamationmark.shield.fill"
        }
    }

    private func metaRow(_ label: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var pathRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(L("rightclick.fileinfo.path"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)
            Button {
                model.copy(pathValue, token: "path")
            } label: {
                HStack(spacing: 4) {
                    Text(pathValue)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: model.copiedToken == "path" ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(model.copiedToken == "path" ? Color.green : Color.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .help(model.copiedToken == "path" ? L("rightclick.fileinfo.copied") : L("rightclick.fileinfo.copy"))
        }
    }

    private func hashRow(token: String, title: String, value: String) -> some View {
        let shown = value.isEmpty ? (model.isComputingDigests ? "…" : "—") : value
        let copied = model.copiedToken == token
        return HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            Text(shown)
                .font(.system(size: 11, weight: .regular, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                guard !value.isEmpty else { return }
                model.copy(value, token: token)
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(copied ? Color.green : Color.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .disabled(value.isEmpty)
            .help(copied ? L("rightclick.fileinfo.copied") : L("rightclick.fileinfo.copy"))
        }
    }

    private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([model.url])
    }
}

private struct FinderStatusCapsule: Identifiable {
    let id: String
    let title: String
    let tint: Color
}

// MARK: - 二维码

/// 访达右键「二维码生成」浮窗。
@MainActor
final class FinderQRCodePanelController {
    static let shared = FinderQRCodePanelController()

    private static let panelWidth: CGFloat = 360
    private static let panelHeight: CGFloat = 476

    private let host = FinderFloatingPanelHost(width: panelWidth)

    private init() {}

    func show(initialText: String, targetDirectory: URL?) {
        host.present(
            FinderQRCodeCard(
                initialText: initialText,
                targetDirectory: targetDirectory,
                onClose: { [weak self] in
                    self?.host.dismiss()
                }
            ),
            height: Self.panelHeight
        )
    }
}

private struct FinderQRCodeCard: View {
    let targetDirectory: URL?
    let onClose: () -> Void

    @SwiftUI.Environment(\.colorScheme) private var colorScheme
    @FocusState private var editorFocused: Bool
    @State private var text: String
    @State private var preview: NSImage?
    @State private var canEncode = false
    @State private var copied = false
    @State private var status: String?
    @State private var copyTask: Task<Void, Never>?

    init(initialText: String, targetDirectory: URL?, onClose: @escaping () -> Void) {
        self.targetDirectory = targetDirectory
        self.onClose = onClose
        _text = State(initialValue: initialText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            previewCard
            editor
            if let status, !status.isEmpty {
                Text(status)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            footer
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(FinderPanelChrome())
        .background(FinderPanelDragSurface())
        .onAppear {
            refreshPreview()
            DispatchQueue.main.async {
                editorFocused = true
            }
        }
        .onChange(of: text) { _ in
            copied = false
            status = nil
            refreshPreview()
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.appAccent.opacity(colorScheme == .dark ? 0.22 : 0.14))
                    .frame(width: 28, height: 28)
                Image(systemName: "qrcode")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.appAccent)
            }
            Text(L("rightclick.qr.title"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            FinderPanelCloseButton(action: onClose)
        }
    }

    private var previewCard: some View {
        ZStack {
            if let preview {
                Image(nsImage: preview)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 196, height: 196)
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "qrcode")
                        .font(.system(size: 22, weight: .medium))
                    Text(text.isEmpty ? L("rightclick.qr.empty") : L("rightclick.qr.tooLong"))
                        .font(.system(size: 11.5))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color.black.opacity(0.45))
                .padding(.horizontal, 12)
            }
        }
        .frame(width: 196, height: 196)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white)
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08), radius: 8, y: 2)
        )
        .frame(maxWidth: .infinity)
        .accessibilityLabel(L("rightclick.qr.title"))
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(L("rightclick.qr.placeholder"), text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .lineLimit(2...4)
                .focused($editorFocused)
            HStack {
                Spacer(minLength: 0)
                Text(L("rightclick.qr.count", text.count))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(10)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 12, style: .continuous),
            legacyFill: Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.05))
        )
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button(action: copyImage) {
                Label(
                    copied ? L("rightclick.qr.copied") : L("rightclick.qr.copyImage"),
                    systemImage: copied ? "checkmark" : "doc.on.doc"
                )
            }
            .controlSize(.small)
            .glassActionButtonStyle()
            .disabled(!canEncode)

            Spacer(minLength: 0)

            Button(action: savePNG) {
                Label(L("rightclick.qr.savePNG"), systemImage: "square.and.arrow.down")
            }
            .controlSize(.small)
            .glassActionButtonStyle(prominent: true)
            .disabled(!canEncode)
        }
    }

    private func refreshPreview() {
        guard !text.isEmpty else {
            preview = nil
            canEncode = false
            return
        }
        if let image = FinderQRCodeRenderer.preview(for: text) {
            preview = image
            canEncode = true
        } else {
            preview = nil
            canEncode = false
        }
    }

    private func copyImage() {
        guard let product = FinderQRCodeRenderer.export(for: text) else {
            status = L("rightclick.qr.tooLong")
            return
        }
        guard FinderQRCodeRenderer.copyToPasteboard(product) else {
            status = L("rightclick.qr.copyFailed")
            return
        }
        status = nil
        copied = true
        copyTask?.cancel()
        copyTask = Task {
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            guard !Task.isCancelled else { return }
            copied = false
        }
    }

    private func savePNG() {
        guard let product = FinderQRCodeRenderer.export(for: text) else {
            status = L("rightclick.qr.tooLong")
            return
        }
        let destination: URL
        if let targetDirectory {
            destination = FinderRightClickTemplates.nextAvailableURL(
                in: targetDirectory,
                baseName: "QRCode",
                fileExtension: "png"
            )
        } else {
            NSApp.activate(ignoringOtherApps: true)
            let panel = NSSavePanel()
            panel.title = L("rightclick.qr.saveTitle")
            panel.prompt = L("rightclick.qr.savePNG")
            panel.nameFieldStringValue = "QRCode.png"
            panel.allowedContentTypes = [.png]
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            destination = url
        }
        do {
            try product.pngData.write(to: destination, options: .atomic)
            status = nil
            NSWorkspace.shared.activateFileViewerSelecting([destination])
        } catch {
            status = L("rightclick.qr.saveFailed", error.localizedDescription)
        }
    }
}

/// 用整数倍放大 CIQRCodeGenerator 的模块，避免 Retina 上被插值糊掉。
private enum FinderQRCodeRenderer {
    struct Product {
        let image: NSImage
        let pngData: Data
    }

    private static let context = CIContext()

    static func preview(for text: String) -> NSImage? {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let points: CGFloat = 196
        let pixels = max(1, Int((points * scale).rounded()))
        return make(text: text, pixelSide: pixels, pointSide: points, quietPixels: 0)?.image
    }

    static func export(for text: String) -> Product? {
        make(text: text, pixelSide: 600, pointSide: 600, quietPixels: 32)
    }

    static func copyToPasteboard(_ product: Product) -> Bool {
        let item = NSPasteboardItem()
        item.setData(product.pngData, forType: .png)
        if let tiff = product.image.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.writeObjects([item]) {
            return true
        }
        pasteboard.clearContents()
        return pasteboard.writeObjects([product.image])
    }

    private static func make(
        text: String,
        pixelSide: Int,
        pointSide: CGFloat,
        quietPixels: CGFloat
    ) -> Product? {
        guard !text.isEmpty, pixelSide > 0 else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M" // inputCorrectionLevel
        guard let code = filter.outputImage else { return nil }
        let modules = code.extent.width
        guard modules > 0 else { return nil }

        let available = CGFloat(pixelSide) - quietPixels * 2
        let moduleScale = floor(available / modules)
        guard moduleScale >= 1 else { return nil }
        let qrPixels = modules * moduleScale
        let origin = ((CGFloat(pixelSide) - qrPixels) / 2).rounded(.down)
        let canvasRect = CGRect(x: 0, y: 0, width: pixelSide, height: pixelSide)

        // 整数倍 + samplingNearest，模块保持整像素，避免 CG 绘制把二维码镜像或插值。
        let scaled = code.samplingNearest().transformed(by: CGAffineTransform(scaleX: moduleScale, y: moduleScale))
        let normalized = scaled.transformed(by: CGAffineTransform(
            translationX: -scaled.extent.minX + origin,
            y: -scaled.extent.minY + origin
        ))
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: canvasRect)
        let composited = normalized.composited(over: white)
        guard let full = context.createCGImage(composited, from: canvasRect) else { return nil }

        let rep = NSBitmapImageRep(cgImage: full)
        rep.size = NSSize(width: pointSide, height: pointSide)
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let image = NSImage(size: NSSize(width: pointSide, height: pointSide))
        image.addRepresentation(rep)
        image.isTemplate = false
        return Product(image: image, pngData: png)
    }
}

// MARK: - 对话框与系统服务

/// 访达右键流程里的选目录、选图标、压缩密码和隔空投送。
@MainActor
enum FinderRightClickDialogs {
    static func chooseDestinationFolder(title: String, prompt: String, initialDirectory: URL?) -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if !title.isEmpty {
            panel.message = title
        }
        if !prompt.isEmpty {
            panel.prompt = prompt
        }
        if let initialDirectory {
            panel.directoryURL = directoryURL(for: initialDirectory)
        }
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    static func chooseIconImage(initialDirectory: URL?) -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = L("rightclick.dialog.icon.title")
        panel.message = L("rightclick.dialog.icon.message")
        panel.prompt = L("rightclick.dialog.icon.prompt")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = iconTypes
        if let initialDirectory {
            panel.directoryURL = directoryURL(for: initialDirectory)
        }
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    static func promptZipPassword(targetLabel: String) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L("rightclick.dialog.zip.title")
        alert.informativeText = targetLabel.isEmpty
            ? L("rightclick.dialog.zip.bodyGeneric")
            : L("rightclick.dialog.zip.body", targetLabel)

        let accessory = FinderZipPasswordAccessory()
        alert.accessoryView = accessory.makeView()
        let ok = alert.addButton(withTitle: L("rightclick.dialog.zip.ok"))
        alert.addButton(withTitle: L("common.cancel"))
        ok.target = accessory
        ok.action = #selector(FinderZipPasswordAccessory.submit(_:))
        alert.window.initialFirstResponder = accessory.passwordField

        defer { alert.window.orderOut(nil) }
        while true {
            DispatchQueue.main.async {
                accessory.passwordField.becomeFirstResponder()
            }
            let response = alert.runModal()
            guard response == .alertFirstButtonReturn else { return nil }
            if let password = accessory.validatedPassword(), !password.isEmpty {
                return password
            }
        }
    }

    static func performAirDrop(paths: [String]) -> Bool {
        var seen = Set<String>()
        let urls: [URL] = paths.compactMap { raw in
            let path = (raw as NSString).expandingTildeInPath
            guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return nil }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            guard seen.insert(url.path).inserted else { return nil }
            return url
        }
        guard !urls.isEmpty,
              let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: urls)
        else { return false }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
        return true
    }

    private static let iconTypes: [UTType] = [
        .png, .jpeg, .heic, .tiff, .gif, .bmp, .icns, .webP
    ]

    private static func directoryURL(for url: URL) -> URL {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return url
        }
        return url.deletingLastPathComponent()
    }
}

@MainActor
private final class FinderZipPasswordAccessory: NSObject, NSTextFieldDelegate {
    let passwordField = NSSecureTextField()
    let confirmField = NSSecureTextField()
    private let mismatchLabel = NSTextField(labelWithString: " ")

    func makeView() -> NSView {
        passwordField.placeholderString = L("rightclick.dialog.zip.password")
        confirmField.placeholderString = L("rightclick.dialog.zip.confirm")
        passwordField.delegate = self
        confirmField.delegate = self
        mismatchLabel.font = .systemFont(ofSize: 11)
        mismatchLabel.textColor = .clear
        mismatchLabel.maximumNumberOfLines = 2
        mismatchLabel.lineBreakMode = .byWordWrapping
        mismatchLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        let stack = NSStackView(views: [passwordField, confirmField, mismatchLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        passwordField.translatesAutoresizingMaskIntoConstraints = false
        confirmField.translatesAutoresizingMaskIntoConstraints = false
        mismatchLabel.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            container.widthAnchor.constraint(equalToConstant: 300),
            passwordField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            confirmField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            mismatchLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        passwordField.nextKeyView = confirmField
        return container
    }

    func controlTextDidChange(_ obj: Notification) {
        let password = passwordField.stringValue
        let confirm = confirmField.stringValue
        if !confirm.isEmpty && password != confirm {
            showValidation(L("rightclick.dialog.zip.mismatch"))
        } else {
            showValidation(nil)
        }
    }

    /// 密码不一致或为空时不结束模态，错误留在附件视图里。
    @objc func submit(_ sender: Any?) {
        guard validatedPassword() != nil else {
            NSSound.beep()
            return
        }
        NSApp.stopModal(withCode: .alertFirstButtonReturn)
    }

    func validatedPassword() -> String? {
        let password = passwordField.stringValue
        let confirm = confirmField.stringValue
        if password.isEmpty {
            showValidation(L("rightclick.dialog.zip.empty"))
            return nil
        }
        if password != confirm {
            showValidation(L("rightclick.dialog.zip.mismatch"))
            return nil
        }
        showValidation(nil)
        return password
    }

    private func showValidation(_ message: String?) {
        if let message {
            mismatchLabel.stringValue = message
            mismatchLabel.textColor = .systemRed
        } else {
            mismatchLabel.stringValue = " "
            mismatchLabel.textColor = .clear
        }
    }
}

// MARK: - 格式

private enum FinderPanelLocale {
    static var current: Locale {
        switch LocalizationSettings.current {
        case .system:
            return .autoupdatingCurrent
        default:
            return Locale(identifier: LocalizationSettings.current.rawValue)
        }
    }
}

private enum FinderPanelDateFormat {
    static func string(from date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = FinderPanelLocale.current
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

private enum FinderPanelNumberFormat {
    static func byteLine(_ bytes: Int64) -> String {
        let pretty = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = FinderPanelLocale.current
        let exact = formatter.string(from: NSNumber(value: bytes)) ?? String(bytes)
        return L("rightclick.fileinfo.size.exact", pretty, exact)
    }
}
