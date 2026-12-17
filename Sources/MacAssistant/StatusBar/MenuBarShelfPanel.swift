import AppKit
import MacAssistantKit
import SwiftUI

// MARK: - 浮窗图标栏（Bartender Bar / Ice Bar 风格）

@MainActor
final class MenuBarShelfPanelController: NSObject {
    private weak var manager: MenuBarManagerController?
    private var panel: MenuBarGlassPanel?
    private var host: NSHostingView<MenuBarShelfContentView>?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var keyMonitor: Any?
    private weak var anchor: NSStatusBarButton?

    var isShown: Bool { panel?.isVisible == true }

    init(manager: MenuBarManagerController) {
        self.manager = manager
    }

    func show(under button: NSStatusBarButton) {
        guard let manager else { return }
        let host = ensureHost(manager: manager)
        let panel = ensurePanel(host: host)
        anchor = button

        let screen = button.window?.screen ?? NSScreen.main
        let hiddenCount = manager.items.filter { $0.zone == .hidden || $0.zone == .alwaysHidden }.count
        let desiredHeight: CGFloat = {
            if !manager.accessibilityTrusted { return 230 }
            if hiddenCount == 0 { return 220 }
            let rows = ceil(Double(min(hiddenCount, 12)) / 2.0)
            return min(460, max(210, CGFloat(rows * 52 + 128)))
        }()
        let maxHeight = max(220, (screen?.visibleFrame.height ?? 680) - 24)
        let size = NSSize(width: 368, height: min(desiredHeight, maxHeight))
        panel.setContentSize(size)

        var origin = NSPoint.zero
        if let window = button.window {
            let buttonFrame = window.convertToScreen(button.convert(button.bounds, to: nil))
            origin.x = buttonFrame.midX - size.width / 2
            origin.y = buttonFrame.minY - size.height - 8
            if let visible = screen?.visibleFrame {
                let margin: CGFloat = 16
                if origin.x < visible.minX + margin { origin.x = visible.minX + margin }
                if origin.x + size.width > visible.maxX - margin {
                    origin.x = visible.maxX - margin - size.width
                }
                if origin.y < visible.minY + 12 {
                    origin.y = visible.minY + 12
                }
            }
        }

        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.clipRoundedCorners()
        button.isHighlighted = true
        panel.orderFrontRegardless()
        panel.makeKey()
        installMonitors()
    }

    func close() {
        removeMonitors()
        anchor?.isHighlighted = false
        panel?.orderOut(nil)
        anchor = nil
    }

    private func ensureHost(manager: MenuBarManagerController) -> NSHostingView<MenuBarShelfContentView> {
        if let host { return host }
        let view = MenuBarShelfContentView(manager: manager, onClose: { [weak self] in
            self?.close()
        })
        let host = MenuBarClearHostingView(rootView: view)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        self.host = host
        return host
    }

    private func ensurePanel(host: NSView) -> MenuBarGlassPanel {
        if let panel { return panel }
        let backdrop = MenuBarGlassBackdropView(content: host)
        let panel = MenuBarGlassPanel(contentView: backdrop)
        self.panel = panel
        return panel
    }

    private func installMonitors() {
        guard localMonitor == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.closeIfOutside()
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closeIfOutside()
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Esc
                self?.close()
                return nil
            }
            return event
        }
    }

    private func removeMonitors() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        localMonitor = nil
        globalMonitor = nil
        keyMonitor = nil
    }

    private func closeIfOutside() {
        guard isShown, let panel else { return }
        let point = NSEvent.mouseLocation
        if panel.frame.contains(point) { return }
        if let anchor, let window = anchor.window {
            let frame = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            if frame.contains(point) { return }
        }
        close()
    }
}

// MARK: - 浮窗内容视图

private struct MenuBarShelfContentView: View {
    @ObservedObject var manager: MenuBarManagerController
    let onClose: () -> Void
    @State private var query = ""
    @State private var includeAlwaysHidden = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    private var candidateItems: [MenuBarItemDescriptor] {
        let base = manager.items.filter { item in
            if includeAlwaysHidden && manager.config.enableAlwaysHiddenSection {
                return item.zone == .hidden || item.zone == .alwaysHidden
            }
            return item.zone == .hidden
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return base }
        return base.filter { item in
            TextSearch.matches(item.displayName, needle: needle)
                || TextSearch.matches(item.ownerName, needle: needle)
                || (item.subtitle.map { TextSearch.matches($0, needle: needle) } ?? false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            if manager.accessibilityTrusted {
                if manager.config.enableAlwaysHiddenSection {
                    Picker("", selection: $includeAlwaysHidden) {
                        Text(MenuBarZone.hidden.title).tag(false)
                        Text(L("menubar.shelf.allHidden")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                }

                if manager.hiddenCount >= 5 || !query.isEmpty {
                    SoftSearchField(
                        placeholder: L("menubar.shelf.search"),
                        text: $query,
                        font: .caption
                    )
                }

                if candidateItems.isEmpty {
                    emptyHiddenState
                } else {
                    ScrollView {
                        LazyVGrid(columns: gridColumns, spacing: 8) {
                            ForEach(candidateItems) { item in
                                shelfItemTile(item)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            } else {
                noPermissionState
            }

            Divider()
            footer
        }
        .padding(14)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "menubar.rectangle")
                .foregroundStyle(.tint)
            Text(L("menubar.shelf.title"))
                .font(.headline)
            if manager.hiddenCount > 0 {
                Text("\(manager.hiddenCount)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.appAccent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .insetSurfaceBackground(
                        Capsule(),
                        legacyFill: Color.appAccent.opacity(0.16),
                        glassFill: AnyShapeStyle(Color.appAccent.opacity(0.22))
                    )
            }
            Spacer()
            Button {
                manager.refreshItems()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help(L("menubar.action.refresh"))
        }
    }

    private func shelfItemTile(_ item: MenuBarItemDescriptor) -> some View {
        ShelfItemTileButton(
            item: item,
            icon: manager.icon(for: item),
            onActivate: { manager.activateItem(item) }
        )
        .contextMenu {
            Button(L("menubar.item.clickOpen")) {
                manager.activateItem(item)
            }
            Button(L("menubar.item.moveToVisible")) {
                onClose()
                manager.moveItem(item, to: .visible)
            }
            if manager.config.enableAlwaysHiddenSection {
                if item.zone == .alwaysHidden {
                    Button(L("menubar.item.moveToHidden")) {
                        onClose()
                        manager.moveItem(item, to: .hidden)
                    }
                } else {
                    Button(L("menubar.item.moveToAlwaysHidden")) {
                        onClose()
                        manager.moveItem(item, to: .alwaysHidden)
                    }
                }
            }
            Divider()
            Button(L("menubar.item.activateApp")) {
                manager.activateOwningApp(item)
            }
        }
    }

    private var emptyHiddenState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(query.isEmpty ? L("menubar.shelf.empty.title") : L("menubar.shelf.noMatch"))
                .font(.callout.weight(.medium))
            Text(L("menubar.shelf.empty.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .padding(.vertical, 12)
    }

    private var noPermissionState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("menubar.shelf.permission.title"))
                .font(.callout.weight(.semibold))
            Text(L("menubar.shelf.permission.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(L("menubar.action.grantAccessibility")) {
                    onClose()
                    manager.requestAccessibilityPermission()
                }
                .controlSize(.small)
                Button(L("menubar.shelf.expandInline")) {
                    onClose()
                    manager.expand(includeAlwaysHidden: false)
                }
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .padding(.vertical, 6)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                onClose()
                manager.expand(includeAlwaysHidden: includeAlwaysHidden)
            } label: {
                Label(L("menubar.shelf.expandInline"), systemImage: "menubar.rectangle")
                    .font(.caption)
            }
            .buttonStyle(.borderless)

            Spacer()

            Button {
                manager.openManagerPage()
            } label: {
                Label(L("menubar.shelf.openSettings"), systemImage: "slider.horizontal.3")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
        }
    }
}

// MARK: - 浮窗毛玻璃容器

private struct ShelfItemTileButton: View {
    let item: MenuBarItemDescriptor
    let icon: NSImage
    let onActivate: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onActivate) {
            HStack(spacing: 8) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 22, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.displayName)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let subtitle = item.subtitle {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if item.zone == .alwaysHidden {
                        Text(MenuBarZone.alwaysHidden.title)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .insetSurfaceBackground(
                RoundedRectangle(cornerRadius: 9, style: .continuous),
                legacyFill: Color.primary.opacity(isHovering ? 0.11 : 0.06),
                glassFill: AnyShapeStyle(Color.primary.opacity(isHovering ? 0.14 : 0.07))
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

private final class MenuBarClearHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        (window as? MenuBarGlassPanel)?.clipRoundedCorners()
    }
}

private final class MenuBarGlassBackdropView: NSView {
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
            effect.addSubview(content)
            self.chrome = effect
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(chrome)
    }

    override var isOpaque: Bool { false }

    private static func makeGlass(content: NSView) -> NSView? {
#if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = 18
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
        (window as? MenuBarGlassPanel)?.clipRoundedCorners()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class MenuBarGlassPanel: NSPanel {
    private static let radius: CGFloat = 18

    init(contentView: NSView) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 368, height: 260),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.contentView = contentView
        isFloatingPanel = true
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        clipRoundedCorners()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func clipRoundedCorners() {
        isOpaque = false
        backgroundColor = .clear
        for view in [contentView?.superview, contentView].compactMap({ $0 }) {
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.clear.cgColor
            view.layer?.cornerRadius = Self.radius
            view.layer?.masksToBounds = true
        }
    }
}
