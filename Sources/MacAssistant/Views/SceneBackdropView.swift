import SwiftUI
import AppKit
import MacAssistantKit

private struct SceneBackdropEnvironmentKey: EnvironmentKey {
    static let defaultValue = SceneBackdropID.system
}

extension EnvironmentValues {
    var sceneBackdrop: SceneBackdropID {
        get { self[SceneBackdropEnvironmentKey.self] }
        set { self[SceneBackdropEnvironmentKey.self] = newValue }
    }
}

extension SceneColor {
    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }

    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }
}

private struct ScenePointerSample {
    var position: CGPoint
    var velocity: CGPoint

    static let idle = ScenePointerSample(position: CGPoint(x: 0.5, y: 0.5), velocity: .zero)
}

/// 鼠标在窗口里的归一化位置与速度。按需引用计数启停本地事件监听：
/// 切回系统背景、关闭动态背景、窗口隐藏或低电量模式时彻底卸掉监听器，零后台唤醒。
private final class ScenePointerMonitor {
    static let shared = ScenePointerMonitor()
    private let lock = NSLock()
    private var raw = CGPoint(x: 0.5, y: 0.5)
    private var eased = CGPoint(x: 0.5, y: 0.5)
    private var velocity = CGPoint.zero
    private var token: Any?
    private var consumers = 0
    /// 侧栏和内容区各有一条时间线，同一帧里会各取一次样。只推进一次缓动。
    private var lastSampleTime = -1.0
    private var lastActivityTime = -1.0
    private var lastActivityPost = -1.0

    func acquire() {
        var shouldInstall = false
        lock.lock()
        consumers += 1
        if consumers == 1 && token == nil {
            shouldInstall = true
        }
        lock.unlock()
        guard shouldInstall else { return }
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            self?.handle(event)
            return event
        }
        lock.lock()
        if consumers > 0 && token == nil {
            token = monitor
        } else if let monitor {
            lock.unlock()
            NSEvent.removeMonitor(monitor)
            return
        }
        lock.unlock()
    }

    func release() {
        var toRemove: Any?
        lock.lock()
        consumers = max(0, consumers - 1)
        if consumers == 0 {
            toRemove = token
            token = nil
            velocity = .zero
        }
        lock.unlock()
        if let toRemove {
            NSEvent.removeMonitor(toRemove)
        }
    }

    private func handle(_ event: NSEvent) {
        let window = event.window ?? NSApp.keyWindow
        // 忽略菜单栏面板或非主窗口事件，避免无谓唤醒主窗动画。
        guard let window, window.level == .normal, window.isVisible else { return }
        let size = window.frame.size
        guard size.width > 1, size.height > 1 else { return }
        let loc = event.locationInWindow
        let point = CGPoint(
            x: min(1, max(0, loc.x / size.width)),
            y: min(1, max(0, 1 - loc.y / size.height))
        )
        var shouldPost = false
        let now = Date().timeIntervalSinceReferenceDate
        lock.lock()
        let delta = hypot(point.x - raw.x, point.y - raw.y)
        if delta > 0.0012 {
            raw = point
            lastActivityTime = now
            if now - lastActivityPost > 0.14 {
                lastActivityPost = now
                shouldPost = true
            }
        }
        lock.unlock()
        if shouldPost {
            NotificationCenter.default.post(name: .scenePointerActivity, object: nil)
        }
    }

    func isStillMoving() -> Bool {
        let now = Date().timeIntervalSinceReferenceDate
        lock.lock()
        defer { lock.unlock() }
        if now - lastActivityTime < 0.65 { return true }
        let remaining = hypot(raw.x - eased.x, raw.y - eased.y)
        let speed = hypot(velocity.x, velocity.y)
        return remaining > 0.003 || speed > 0.0022
    }

    func sample() -> ScenePointerSample {
        let now = Date().timeIntervalSinceReferenceDate
        lock.lock()
        defer { lock.unlock() }
        let elapsed = now - lastSampleTime
        if elapsed < (1.0 / 30.0) {
            return ScenePointerSample(position: eased, velocity: velocity)
        }
        lastSampleTime = now
        let steps = min(8, max(elapsed, 0) / (1.0 / 12.0))
        let alpha = 1 - pow(0.84, steps)
        let retain = pow(0.72, steps)
        let next = CGPoint(
            x: eased.x + (raw.x - eased.x) * alpha,
            y: eased.y + (raw.y - eased.y) * alpha
        )
        let inst = CGPoint(x: next.x - eased.x, y: next.y - eased.y)
        velocity = CGPoint(
            x: velocity.x * retain + inst.x * (1 - retain),
            y: velocity.y * retain + inst.y * (1 - retain)
        )
        eased = next
        return ScenePointerSample(position: eased, velocity: velocity)
    }

    /// 粒子与光斑从指针处柔和避让，像光线掠过水面。
    static func part(_ point: CGPoint, around sample: ScenePointerSample?) -> CGPoint {
        guard let sample else { return point }
        let dx = point.x - sample.position.x
        let dy = point.y - sample.position.y
        let dist = max(0.0008, hypot(dx, dy))
        let radius = 0.24
        guard dist < radius else { return point }
        let falloff = pow(1 - dist / radius, 2)
        let nx = dx / dist
        let ny = dy / dist
        let speed = min(1.2, hypot(sample.velocity.x, sample.velocity.y) * 22)
        var ox = nx * falloff * (0.045 + 0.045 * speed)
        var oy = ny * falloff * (0.045 + 0.045 * speed)
        if speed > 0.015 {
            let vlen = max(0.0001, hypot(sample.velocity.x, sample.velocity.y))
            let tx = -sample.velocity.y / vlen
            let ty = sample.velocity.x / vlen
            let side = (dx * tx + dy * ty) >= 0 ? 1.0 : -1.0
            ox += tx * side * falloff * 0.036 * speed
            oy += ty * side * falloff * 0.036 * speed
            ox += (sample.velocity.x / vlen) * falloff * 0.016 * speed
            oy += (sample.velocity.y / vlen) * falloff * 0.016 * speed
        }
        return CGPoint(
            x: min(1.15, max(-0.15, point.x + ox)),
            y: min(1.15, max(-0.15, point.y + oy))
        )
    }
}

/// 这块视图在窗口里的位置。画布只分配可见区域那么大，再用窗口坐标对齐。
struct SceneCanvasFrame: Equatable {
    var windowSize: CGSize
    var origin: CGPoint
}

private extension Notification.Name {
    static let scenePointerActivity = Notification.Name("MacAssistant.scenePointerActivity")
}

/// 按窗口坐标系切片绘制，侧栏和内容区是同一张背景，而不是各自缩略一遍。
/// 画布尺寸是可见切片，不是整窗再偏移，避免每块都留一张全窗口 IOSurface。
struct WindowAlignedBackdrop: View {
    let recipe: SceneBackdropRecipe
    var animated = false
    var reduceTransparency = false
    var showsVeil = true

    @State private var windowSize: CGSize = .zero
    @State private var originInWindow: CGPoint = .zero

    var body: some View {
        GeometryReader { geo in
            let aligned = windowSize.width > 8 && windowSize.height > 8
            SceneBackdropCanvas(
                recipe: recipe,
                animated: animated,
                reduceTransparency: reduceTransparency,
                showsVeil: showsVeil,
                canvasFrame: aligned
                    ? SceneCanvasFrame(windowSize: windowSize, origin: originInWindow)
                    : nil
            )
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .clipped()
        .allowsHitTesting(false)
        .background(WindowFrameProbe(size: $windowSize, origin: $originInWindow))
    }
}

private struct WindowFrameProbe: NSViewRepresentable {
    @Binding var size: CGSize
    @Binding var origin: CGPoint

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onChange = { nextSize, nextOrigin in
            DispatchQueue.main.async {
                size = nextSize
                origin = nextOrigin
            }
        }
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.onChange = { nextSize, nextOrigin in
            DispatchQueue.main.async {
                size = nextSize
                origin = nextOrigin
            }
        }
        view.reportIfNeeded()
    }

    final class ProbeView: NSView {
        var onChange: ((CGSize, CGPoint) -> Void)?
        private var observers: [NSObjectProtocol] = []
        private var lastSize: CGSize = .zero
        private var lastOrigin: CGPoint = .zero
        private var hasReported = false

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            postsFrameChangedNotifications = true
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
            postsFrameChangedNotifications = true
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers.removeAll()
            if let window {
                observers.append(
                    NotificationCenter.default.addObserver(
                        forName: NSWindow.didResizeNotification,
                        object: window,
                        queue: .main
                    ) { [weak self] _ in
                        self?.reportIfNeeded()
                    }
                )
            }
            // 拖动侧栏分隔条时窗口尺寸不变，但切片原点变化，需即时对齐消除接缝。
            observers.append(
                NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: self,
                    queue: .main
                ) { [weak self] _ in
                    self?.reportIfNeeded()
                }
            )
            reportIfNeeded()
        }

        override func layout() {
            super.layout()
            reportIfNeeded()
        }

        deinit {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
        }

        func reportIfNeeded() {
            guard let window else { return }
            let rect = convert(bounds, to: nil)
            let size = window.frame.size
            let origin = CGPoint(x: rect.minX, y: size.height - rect.maxY)
            guard !hasReported
                || abs(lastSize.width - size.width) > 0.5
                || abs(lastSize.height - size.height) > 0.5
                || abs(lastOrigin.x - origin.x) > 0.5
                || abs(lastOrigin.y - origin.y) > 0.5
            else { return }
            hasReported = true
            lastSize = size
            lastOrigin = origin
            onChange?(size, origin)
        }
    }
}

struct WindowSceneChrome: NSViewRepresentable {
    var immersive: Bool
    var chrome = SidebarChromePolicy.resolve(
        appearance: .material,
        decorativeScene: false,
        reduceTransparency: false
    )
    var recipe: SceneBackdropRecipe?
    var animated = false
    var reduceTransparency = false

    func makeNSView(context: Context) -> ChromeView {
        ChromeView()
    }

    func updateNSView(_ view: ChromeView, context: Context) {
        let changed = view.immersive != immersive
            || view.chrome != chrome
            || view.recipe != recipe
            || view.animated != animated
            || view.reduceTransparency != reduceTransparency
        view.immersive = immersive
        view.chrome = chrome
        view.recipe = recipe
        view.animated = animated
        view.reduceTransparency = reduceTransparency
        if changed || !view.didApplyOnce {
            view.didApplyOnce = true
            view.scheduleApply()
        }
    }

    final class ChromeView: NSView {
        var immersive = false
        var chrome = SidebarChromePolicy.resolve(
            appearance: .material,
            decorativeScene: false,
            reduceTransparency: false
        )
        var recipe: SceneBackdropRecipe?
        var animated = false
        var reduceTransparency = false
        var didApplyOnce = false
        private var applying = false
        private var applyGeneration = 0
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleApply()
        }

        override func layout() {
            super.layout()
            guard let window else { return }
            // SwiftUI 会在布局后再把整窗 hosting view 放到标题栏前面。
            raiseTitlebar(in: window)
        }

        func scheduleApply() {
            applyGeneration += 1
            let generation = applyGeneration
            apply()
            // SwiftUI 会在这一帧之后才铺好侧栏玻璃，所以下一拍和短延迟再刷一次。
            DispatchQueue.main.async { [weak self] in
                guard let self, self.applyGeneration == generation else { return }
                self.apply()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self, self.applyGeneration == generation else { return }
                self.apply()
            }
        }

        func apply() {
            guard let window, !applying else { return }
            applying = true
            defer { applying = false }

            // 页面里已有大标题，顶栏再写一遍会和内容撞在一起。
            window.titleVisibility = .hidden
            window.title = L("root.appName")

            if !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
            window.titlebarAppearsTransparent = true
            if #available(macOS 11.0, *) {
                window.titlebarSeparatorStyle = .none
            }

            if chrome.windowOpaque {
                window.isOpaque = true
                window.backgroundColor = .windowBackgroundColor
            } else {
                window.isOpaque = false
                // 用配方底色兜住顶栏，避免 macOS 26 交通灯胶囊透出系统青。
                window.backgroundColor = recipe?.base.nsColor ?? .clear
            }

            removeFullWindowBackdrop()
            configureSplitItems(in: window)
            raiseTitlebar(in: window)

            if let theme = window.contentView?.superview {
                neutralize(theme)
            }
            if let content = window.contentView {
                neutralize(content)
            }
        }

        private func configureSplitItems(in window: NSWindow) {
            func walk(_ controller: NSViewController?) {
                guard let controller else { return }
                if let split = controller as? NSSplitViewController {
                    let sidebarItems = split.splitViewItems.filter { $0.behavior == .sidebar }
                    let resolvedSidebar = sidebarItems.isEmpty
                        ? Array(split.splitViewItems.prefix(1))
                        : sidebarItems
                    let sidebarIDs = Set(resolvedSidebar.map(ObjectIdentifier.init))
                    for item in split.splitViewItems {
                        item.allowsFullHeightLayout = true
                        if #available(macOS 11.0, *) {
                            item.titlebarSeparatorStyle = .none
                        }
                        let isSidebar = sidebarIDs.contains(ObjectIdentifier(item))
                        paintSplitPane(item.viewController.view, sidebar: isSidebar)
                    }
                }
                controller.children.forEach(walk)
            }
            walk(window.contentViewController)
        }

        private func paintSplitPane(_ view: NSView, sidebar: Bool) {
            view.wantsLayer = true
            if sidebar && (chrome.hidesSidebarMaterial || chrome.usesClearSidebarGlass) {
                view.layer?.backgroundColor = CGColor.clear
            } else if immersive {
                view.layer?.backgroundColor = CGColor.clear
            } else {
                view.layer?.backgroundColor = nil
            }
        }

        /// SwiftUI 的 hosting view 铺满整窗，并且排在标题栏容器前面。
        /// 交通灯和侧栏开关都在标题栏里，不抬上来就看不见。
        private func raiseTitlebar(in window: NSWindow) {
            guard let theme = window.contentView?.superview else { return }
            guard let titlebar = theme.subviews.first(where: {
                String(describing: type(of: $0)).contains("TitlebarContainer")
            }) else { return }
            if theme.subviews.last !== titlebar {
                theme.addSubview(titlebar)
            }
            if titlebar.layer?.zPosition != 1000 {
                titlebar.wantsLayer = true
                titlebar.layer?.zPosition = 1000
            }
            // 页面大标题已经占了内容区。空的标题视图仍横向铺满，会挡住右上角的控件。
            if window.titleVisibility != .hidden {
                window.titleVisibility = .hidden
            }
            hideEmptyTitleView(in: titlebar)
            for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(kind)?.isHidden = false
            }
        }

        private func hideEmptyTitleView(in root: NSView) {
            var stack = [root]
            while let view = stack.popLast() {
                if String(describing: type(of: view)).contains("ToolbarTitleView") {
                    view.isHidden = true
                }
                stack.append(contentsOf: view.subviews)
            }
        }

        /// 侧栏和内容区已经按可见切片画背景。再挂一张整窗 SwiftUI 画布会多留一份
        /// MeshGradient 和 IOSurface。缝隙用配方底色补，见 `window.backgroundColor`。
        private func removeFullWindowBackdrop() {
            guard let content = window?.contentView else { return }
            for subview in content.subviews where subview is NSHostingView<SceneBackdropCanvas> {
                subview.removeFromSuperview()
            }
        }

        private func neutralize(_ root: NSView) {
            var stack = [root]
            while let view = stack.popLast() {
                if let effect = view as? NSVisualEffectView {
                    tuneVisualEffect(effect)
                }
                tuneGlassEffect(view)
                if let split = view as? NSSplitView {
                    tuneSplitView(split)
                }
                if looksLikeSidebarChrome(view) {
                    let clearFill = chrome.hidesSidebarMaterial || chrome.usesClearSidebarGlass
                    if let scroll = view as? NSScrollView {
                        scroll.drawsBackground = !clearFill
                        if clearFill {
                            scroll.backgroundColor = .clear
                        }
                    }
                    if let table = view as? NSTableView, clearFill {
                        table.backgroundColor = .clear
                    }
                }
                stack.append(contentsOf: view.subviews)
            }
        }

        private func tuneSplitView(_ split: NSSplitView) {
            if !chrome.windowOpaque {
                split.wantsLayer = true
                split.layer?.backgroundColor = CGColor.clear
            } else {
                split.layer?.backgroundColor = nil
            }
            let panes = split.arrangedSubviews
            guard panes.count >= 2 else { return }
            paintSplitPane(panes[0], sidebar: true)
            for pane in panes.dropFirst() {
                paintSplitPane(pane, sidebar: false)
            }
        }

        private func tuneVisualEffect(_ effect: NSVisualEffectView) {
            if isInTitlebar(effect) || effect.material == .titlebar || effect.material == .headerView {
                effect.isHidden = immersive
                if !immersive {
                    effect.blendingMode = .behindWindow
                }
                return
            }

            let sidebarChrome = looksLikeSidebarChrome(effect) || effect.material == .sidebar
            if sidebarChrome {
                if chrome.hidesSidebarMaterial, canHideAsBackdrop(effect) {
                    effect.isHidden = true
                } else if chrome.hidesSidebarMaterial || chrome.usesClearSidebarGlass {
                    effect.isHidden = false
                    effect.blendingMode = .behindWindow
                    effect.material = .underWindowBackground
                    effect.state = .active
                } else {
                    effect.isHidden = false
                    effect.blendingMode = chrome.blendsMaterialWithinWindow ? .withinWindow : .behindWindow
                    if effect.material == .underWindowBackground {
                        effect.material = .sidebar
                    }
                }
                return
            }

            effect.isHidden = false
            effect.blendingMode = immersive ? .withinWindow : .behindWindow
        }

        private func tuneGlassEffect(_ view: NSView) {
            guard isGlassEffectView(view), looksLikeSidebarChrome(view) else { return }
            if chrome.hidesSidebarMaterial {
                setGlassStyle(view, clear: true)
                setGlassBackdropHidden(view, hidden: true)
            } else if chrome.usesClearSidebarGlass {
                setGlassStyle(view, clear: true)
                setGlassBackdropHidden(view, hidden: false)
            } else {
                setGlassStyle(view, clear: false)
                setGlassBackdropHidden(view, hidden: false)
            }
        }

        private func isGlassEffectView(_ view: NSView) -> Bool {
            NSClassFromString("NSGlassEffectView").map { view.isKind(of: $0) } ?? false
        }

        private func setGlassStyle(_ view: NSView, clear: Bool) {
            // macOS 14 SDK 没有 NSGlassEffectView。新编译器才走类型，旧编译器用 KVC。
#if compiler(>=6.2)
            if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView {
                glass.style = clear ? .clear : .regular
                glass.tintColor = nil
                return
            }
#endif
            guard view.responds(to: NSSelectorFromString("setStyle:")) else { return }
            view.setValue(clear ? 1 : 0, forKey: "style")
        }

        private func setGlassBackdropHidden(_ view: NSView, hidden: Bool) {
            let content: NSView?
#if compiler(>=6.2)
            if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView {
                content = glass.contentView
            } else if view.responds(to: NSSelectorFromString("contentView")) {
                content = view.value(forKey: "contentView") as? NSView
            } else {
                content = nil
            }
#else
            if view.responds(to: NSSelectorFromString("contentView")) {
                content = view.value(forKey: "contentView") as? NSView
            } else {
                content = nil
            }
#endif
            for sub in view.subviews where sub !== content {
                let name = String(describing: type(of: sub))
                let looksLikeMaterial = name.contains("Backdrop")
                    || name.contains("Material")
                    || name.contains("Glass")
                    || name.contains("Effect")
                    || name.contains("Visual")
                if content != nil || looksLikeMaterial {
                    sub.alphaValue = hidden ? 0 : 1
                }
            }
        }

        private func canHideAsBackdrop(_ effect: NSVisualEffectView) -> Bool {
            effect.subviews.isEmpty || effect.subviews.allSatisfy { sub in
                sub is NSVisualEffectView || String(describing: type(of: sub)).contains("Backdrop")
            }
        }

        private func looksLikeSidebarChrome(_ view: NSView) -> Bool {
            if isInSidebarColumn(view) { return true }
            guard isGlassEffectView(view) || (view as? NSVisualEffectView)?.material == .sidebar else {
                return false
            }
            guard let window else { return false }
            let frame = view.convert(view.bounds, to: nil)
            return frame.minX < 24
                && frame.width < window.frame.width * 0.45
                && frame.height > window.frame.height * 0.45
        }

        private func isInSidebarColumn(_ view: NSView) -> Bool {
            var current: NSView? = view
            while let node = current {
                if let split = node.superview as? NSSplitView, split.isVertical {
                    guard let first = split.arrangedSubviews.first else { return false }
                    return node === first || node.isDescendant(of: first)
                }
                current = node.superview
            }
            return false
        }

        private func isInTitlebar(_ view: NSView) -> Bool {
            var current: NSView? = view
            while let node = current {
                let name = String(describing: type(of: node))
                if name.contains("Titlebar") { return true }
                current = node.superview
            }
            return false
        }
    }
}

private struct SceneMotionEnvironment: Equatable {
    var appActive = false
    var windowVisible = false
    var windowMiniaturized = false
    var lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    var displayAsleep = false
}

/// 窗口不在前台、被完全挡住、缩进程序坞、锁屏息屏或进入低电量模式时，停掉动态层并卸掉鼠标监听。
private struct SceneMotionPauseProbe: NSViewRepresentable {
    var onEnvironmentChange: (SceneMotionEnvironment) -> Void

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onEnvironmentChange = onEnvironmentChange
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.onEnvironmentChange = onEnvironmentChange
    }

    final class ProbeView: NSView {
        var onEnvironmentChange: ((SceneMotionEnvironment) -> Void)?
        private var defaultObservers: [NSObjectProtocol] = []
        private var workspaceObservers: [NSObjectProtocol] = []
        private var displayAsleep = false
        private var lastEnvironment: SceneMotionEnvironment?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            clearObservers()
            guard let window else {
                publish()
                return
            }
            observeDefault(NSApplication.didBecomeActiveNotification, object: NSApp)
            observeDefault(NSApplication.didResignActiveNotification, object: NSApp)
            observeDefault(NSApplication.didHideNotification, object: NSApp)
            observeDefault(NSApplication.didUnhideNotification, object: NSApp)
            observeDefault(.NSProcessInfoPowerStateDidChange, object: nil)
            observeDefault(NSWindow.didChangeOcclusionStateNotification, object: window)
            observeDefault(NSWindow.didMiniaturizeNotification, object: window)
            observeDefault(NSWindow.didDeminiaturizeNotification, object: window)
            observeWorkspace(NSWorkspace.screensDidSleepNotification) { [weak self] in
                self?.displayAsleep = true
                self?.publish()
            }
            observeWorkspace(NSWorkspace.screensDidWakeNotification) { [weak self] in
                self?.displayAsleep = false
                self?.publish()
            }
            observeWorkspace(NSWorkspace.sessionDidResignActiveNotification) { [weak self] in
                self?.displayAsleep = true
                self?.publish()
            }
            observeWorkspace(NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] in
                self?.displayAsleep = false
                self?.publish()
            }
            publish()
        }

        deinit {
            clearObservers()
        }

        private func clearObservers() {
            defaultObservers.forEach { NotificationCenter.default.removeObserver($0) }
            defaultObservers.removeAll()
            workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
            workspaceObservers.removeAll()
        }

        private func observeDefault(_ name: Notification.Name, object: Any?) {
            let token = NotificationCenter.default.addObserver(
                forName: name,
                object: object,
                queue: .main
            ) { [weak self] _ in
                self?.publish()
            }
            defaultObservers.append(token)
        }

        private func observeWorkspace(_ name: Notification.Name, action: @escaping () -> Void) {
            let token = NSWorkspace.shared.notificationCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { _ in
                action()
            }
            workspaceObservers.append(token)
        }

        private func publish() {
            let env = SceneMotionEnvironment(
                appActive: NSApp.isActive && !NSApp.isHidden,
                windowVisible: window?.occlusionState.contains(.visible) ?? false,
                windowMiniaturized: window?.isMiniaturized ?? false,
                lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                displayAsleep: displayAsleep
            )
            guard env != lastEnvironment else { return }
            lastEnvironment = env
            let callback = onEnvironmentChange
            DispatchQueue.main.async {
                callback?(env)
            }
        }
    }
}

/// 静态层已完全拆出；这里只驱动光斑、星点与指针涟漪。
/// 鼠标停下后自动停钟，窗口不可见或低电量模式时连带卸掉事件监听。
private struct SceneMotionClock<Content: View>: View {
    var animated: Bool
    var environment: SceneMotionEnvironment
    var reduceTransparency: Bool
    var reduceMotion: Bool
    var hasDynamicContent: Bool
    var hasAmbientMotion: Bool
    @ViewBuilder var content: (TimeInterval, ScenePointerSample?) -> Content

    @State private var pointerMoving = false
    @State private var trackingPointer = false
    @State private var settleTask: Task<Void, Never>?

    private var policy: SceneBackdropMotionPolicy {
        SceneBackdropMotionPolicy.resolve(
            animated: animated,
            reduceTransparency: reduceTransparency,
            reduceMotion: reduceMotion,
            lowPowerMode: environment.lowPowerMode,
            appActive: environment.appActive,
            windowVisible: environment.windowVisible,
            windowMiniaturized: environment.windowMiniaturized,
            displayAsleep: environment.displayAsleep,
            hasDynamicContent: hasDynamicContent,
            hasAmbientMotion: hasAmbientMotion,
            pointerMoving: pointerMoving
        )
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: policy.frameInterval, paused: !policy.shouldRunTimeline)) { timeline in
            let sample = policy.shouldTrackPointer ? ScenePointerMonitor.shared.sample() : nil
            content(timeline.date.timeIntervalSinceReferenceDate, sample)
        }
        .onReceive(NotificationCenter.default.publisher(for: .scenePointerActivity)) { _ in
            guard policy.shouldTrackPointer else { return }
            if !pointerMoving {
                pointerMoving = true
            }
            schedulePointerSettle()
        }
        .onAppear {
            syncPointerMonitor(policy.shouldTrackPointer)
        }
        .onChange(of: policy.shouldTrackPointer) { shouldTrack in
            syncPointerMonitor(shouldTrack)
            if !shouldTrack {
                settleTask?.cancel()
                settleTask = nil
                pointerMoving = false
            }
        }
        .onDisappear {
            settleTask?.cancel()
            settleTask = nil
            syncPointerMonitor(false)
        }
    }

    private func syncPointerMonitor(_ shouldTrack: Bool) {
        guard trackingPointer != shouldTrack else { return }
        trackingPointer = shouldTrack
        if shouldTrack {
            ScenePointerMonitor.shared.acquire()
        } else {
            ScenePointerMonitor.shared.release()
        }
    }

    private func schedulePointerSettle() {
        settleTask?.cancel()
        settleTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 350_000_000)
                if Task.isCancelled { return }
                if !ScenePointerMonitor.shared.isStillMoving() {
                    pointerMoving = false
                    return
                }
            }
        }
    }
}

/// 把 3×3 配方色用单调三次 Hermite 样条插成平滑无折痕的 sRGB 色卡，
/// 并做三角分布微抖动消除暗色 8-bit 色带。各页面与缩略图共用，只生成一次。
private enum SkyBitmap {
    private static let width = 96
    private static let height = 60
    private static let lock = NSLock()
    private static var cache: [String: CGImage] = [:]

    static func image(for mesh: [SceneColor]) -> CGImage? {
        guard mesh.count == 9 else { return nil }
        let key = mesh.map { "\($0.red),\($0.green),\($0.blue)" }.joined(separator: ";")
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        guard let created = make(mesh) else { return nil }
        lock.lock()
        cache[key] = created
        lock.unlock()
        return created
    }

    /// Fritsch-Carlson 单调三次插值：严格经过 (0, a), (0.5, b), (1, c)，
    /// 中点处 C¹ 连续无折痕，且保证不超调。
    private static func monotoneCubic(_ a: Double, _ b: Double, _ c: Double, t: Double) -> Double {
        let s0 = b - a
        let s1 = c - b
        let k1 = (s0 * s1 > 0) ? (2.0 * s0 * s1 / (s0 + s1)) : 0.0
        if t <= 0.5 {
            let u = t * 2.0
            let u2 = u * u
            let u3 = u2 * u
            let h00 = 2 * u3 - 3 * u2 + 1
            let h10 = u3 - 2 * u2 + u
            let h01 = -2 * u3 + 3 * u2
            let h11 = u3 - u2
            return h00 * a + h10 * s0 + h01 * b + h11 * k1
        } else {
            let u = (t - 0.5) * 2.0
            let u2 = u * u
            let u3 = u2 * u
            let h00 = 2 * u3 - 3 * u2 + 1
            let h10 = u3 - 2 * u2 + u
            let h01 = -2 * u3 + 3 * u2
            let h11 = u3 - u2
            return h00 * b + h10 * k1 + h01 * c + h11 * s1
        }
    }

    private static func make(_ mesh: [SceneColor]) -> CGImage? {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        func sampleRow(_ row: Int, t: Double) -> (Double, Double, Double) {
            let c0 = mesh[row * 3]
            let c1 = mesh[row * 3 + 1]
            let c2 = mesh[row * 3 + 2]
            return (
                monotoneCubic(c0.red, c1.red, c2.red, t: t),
                monotoneCubic(c0.green, c1.green, c2.green, t: t),
                monotoneCubic(c0.blue, c1.blue, c2.blue, t: t)
            )
        }

        for y in 0..<height {
            let v = Double(y) / Double(height - 1)
            for x in 0..<width {
                let u = Double(x) / Double(width - 1)
                let r0 = sampleRow(0, t: u)
                let r1 = sampleRow(1, t: u)
                let r2 = sampleRow(2, t: u)
                // 三角 PDF 抖动（±0.55/255），彻底消除深色暗场上的 8-bit 色带。
                let n1 = backdropHash(x &* 31 &+ y &* 17, x ^ y)
                let n2 = backdropHash(x &* 13 &+ y &* 43, (x &+ 7) ^ (y &* 3))
                let dither = (n1 - n2) * (0.55 / 255.0)
                let red = monotoneCubic(r0.0, r1.0, r2.0, t: v) + dither
                let green = monotoneCubic(r0.1, r1.1, r2.1, t: v) + dither
                let blue = monotoneCubic(r0.2, r1.2, r2.2, t: v) + dither
                let index = (y * width + x) * 4
                pixels[index] = UInt8((min(1, max(0, red)) * 255).rounded())
                pixels[index + 1] = UInt8((min(1, max(0, green)) * 255).rounded())
                pixels[index + 2] = UInt8((min(1, max(0, blue)) * 255).rounded())
            }
        }
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}

/// 128×128 无缝胶片微颗粒贴图（@2x 对应 64pt 平铺）。
/// 替代旧版每帧绘制 2000+ 个矢量圆点的 drawGrain：观感更细腻，CPU 开销降至近零。
private enum GrainTexture {
    private static let size = 128
    static let light: CGImage? = make(dark: false)
    static let dark: CGImage? = make(dark: true)

    private static func make(dark: Bool) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let n1 = backdropHash(x &* 73 &+ y &* 19, x &* 31 ^ y &* 97)
                let n2 = backdropHash(x &* 17 &+ y &* 53, (x &+ 11) ^ (y &* 7))
                // 偏向中性的细粒胶片噪声，明暗微粒并存但克制，不显脏点。
                let signed = (n1 - n2)
                let magnitude = abs(signed)
                guard magnitude > 0.14 else { continue }
                let tone: UInt8
                let alpha: Double
                if dark {
                    tone = signed > 0 ? 255 : 0
                    alpha = (signed > 0 ? 0.042 : 0.032) * min(1.0, (magnitude - 0.14) / 0.72)
                } else {
                    tone = signed > 0 ? 255 : 24
                    alpha = (signed > 0 ? 0.032 : 0.036) * min(1.0, (magnitude - 0.14) / 0.72)
                }
                let a = UInt8((alpha * 255).rounded())
                let premul = UInt8((Double(tone) * alpha).rounded())
                let idx = (y * size + x) * 4
                pixels[idx] = premul
                pixels[idx + 1] = premul
                pixels[idx + 2] = premul
                pixels[idx + 3] = a
            }
        }
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGImage(
            width: size,
            height: size,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}

/// 无边记 22pt 点阵贴图（44×44 @2x），一次 GPU 平铺替代 2000+ 个独立矢量圆。
private enum DotGridTexture {
    private static let pixelSize = 44
    static let light: CGImage? = make(dark: false)
    static let dark: CGImage? = make(dark: true)

    private static func make(dark: Bool) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: pixelSize * pixelSize * 4)
        let cx = 22.0
        let cy = 22.0
        let radius = 1.9
        let maxAlpha = dark ? 0.13 : 0.12
        let tone: Double = dark ? 255.0 : 28.0
        for y in 0..<pixelSize {
            for x in 0..<pixelSize {
                let d = hypot(Double(x) + 0.5 - cx, Double(y) + 0.5 - cy)
                let coverage = max(0, min(1, radius + 0.65 - d))
                guard coverage > 0.001 else { continue }
                let alpha = maxAlpha * coverage
                let a = UInt8((alpha * 255).rounded())
                let premul = UInt8((tone * alpha).rounded())
                let idx = (y * pixelSize + x) * 4
                pixels[idx] = premul
                pixels[idx + 1] = premul
                pixels[idx + 2] = premul
                pixels[idx + 3] = a
            }
        }
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGImage(
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: pixelSize * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}

/// 预计算的低差异序列（Halton）星空星表：无规则网格感，带自然色温（冷白、冰蓝、暖金、淡紫）。
/// 拆成静态微弱背景星（只画一次）与少量亮星闪烁层（动态层低成本重绘）。
private struct StarDescriptor {
    let x: Double
    let y: Double
    let radius: Double
    let baseOpacity: Double
    let twinkleSpeed: Double
    let phase: Double
    let tint: Color
    let glowRadius: Double
    let hasCrossGlint: Bool
}

private enum StarCatalog {
    static let staticDust: [StarDescriptor] = build(count: 105, offset: 41, brightTier: false)
    static let twinkling: [StarDescriptor] = build(count: 42, offset: 1, brightTier: true)

    private static func halton(_ index: Int, base: Int) -> Double {
        var f = 1.0
        var r = 0.0
        var i = index
        while i > 0 {
            f /= Double(base)
            r += f * Double(i % base)
            i /= base
        }
        return r
    }

    private static func build(count: Int, offset: Int, brightTier: Bool) -> [StarDescriptor] {
        let tints: [Color] = [
            Color(.sRGB, red: 1.00, green: 1.00, blue: 1.00, opacity: 1),
            Color(.sRGB, red: 0.82, green: 0.91, blue: 1.00, opacity: 1),
            Color(.sRGB, red: 1.00, green: 0.93, blue: 0.80, opacity: 1),
            Color(.sRGB, red: 0.90, green: 0.85, blue: 1.00, opacity: 1)
        ]
        return (0..<count).map { idx in
            let n = idx + offset
            let x = halton(n, base: 2)
            let y = halton(n, base: 3)
            let h1 = backdropHash(n &* 19, n &* 37)
            let h2 = backdropHash(n &* 53, n &* 11)
            let tintIndex: Int
            if h2 < 0.56 {
                tintIndex = 0
            } else if h2 < 0.78 {
                tintIndex = 1
            } else if h2 < 0.92 {
                tintIndex = 2
            } else {
                tintIndex = 3
            }
            if brightTier {
                let isHero = idx < 6
                return StarDescriptor(
                    x: x,
                    y: y,
                    radius: isHero ? (1.45 + h1 * 0.55) : (0.85 + h1 * 0.75),
                    baseOpacity: isHero ? 0.92 : (0.48 + h1 * 0.36),
                    twinkleSpeed: 0.55 + h1 * 0.85,
                    phase: h2 * 6.2831853,
                    tint: tints[tintIndex],
                    glowRadius: isHero ? 5.2 : (h1 > 0.62 ? 2.8 : 0),
                    hasCrossGlint: isHero
                )
            } else {
                return StarDescriptor(
                    x: x,
                    y: y,
                    radius: 0.45 + h1 * 0.55,
                    baseOpacity: 0.16 + h1 * 0.28,
                    twinkleSpeed: 0,
                    phase: 0,
                    tint: tints[tintIndex],
                    glowRadius: 0,
                    hasCrossGlint: false
                )
            }
        }
    }
}

private func backdropHash(_ a: Int, _ b: Int) -> Double {
    var hash = UInt64(bitPattern: Int64(a &* 374_761_393 &+ b &* 668_265_263))
    hash = (hash ^ (hash >> 13)) &* 1_274_126_177
    return Double(hash % 10_000) / 10_000.0
}

/// 按配方绘制页面背景。
/// 静态底图（天空色卡、点阵、纸线、声波环、暗角、背景微星）与胶片颗粒层均独立于时钟，
/// 动态层只负责随指针/时间微动的光斑与亮星，在静止、后台或低电量模式下彻底零重绘。
struct SceneBackdropCanvas: View {
    let recipe: SceneBackdropRecipe
    var animated = false
    var reduceTransparency = false
    var showsVeil = true
    var canvasFrame: SceneCanvasFrame? = nil

    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motionEnvironment = SceneMotionEnvironment()

    private var isLiveAnimated: Bool {
        animated && !reduceTransparency && !reduceMotion && recipe.hasDynamicElements
    }

    var body: some View {
        ZStack {
            if reduceTransparency {
                LinearGradient(
                    colors: [recipe.base.color, recipe.secondary.color],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                staticBaseLayer
                if isLiveAnimated {
                    dynamicMotionLayer
                }
                if recipe.overlays.contains(.grain) {
                    staticGrainOverlay
                }
            }
            if showsVeil {
                readabilityVeil
            }
        }
        .background {
            if isLiveAnimated {
                SceneMotionPauseProbe { env in
                    if motionEnvironment != env {
                        motionEnvironment = env
                    }
                }
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 静态底图：永不因 TimelineView 触发重绘。
    private var staticBaseLayer: some View {
        Canvas { context, size in
            drawInWindow(&context, viewSize: size) { context, drawSize, visible in
                drawSky(context: &context, size: drawSize, visible: visible)
                if !isLiveAnimated {
                    drawBlobs(context: &context, size: drawSize, time: 0, pointer: nil)
                }
                if recipe.overlays.contains(.stars) {
                    drawNebulaBand(context: &context, size: drawSize)
                    drawStarGroup(
                        context: &context,
                        size: drawSize,
                        stars: StarCatalog.staticDust,
                        time: 0,
                        pointer: nil,
                        visible: visible,
                        twinkle: false
                    )
                    if !isLiveAnimated {
                        drawStarGroup(
                            context: &context,
                            size: drawSize,
                            stars: StarCatalog.twinkling,
                            time: 0,
                            pointer: nil,
                            visible: visible,
                            twinkle: false
                        )
                    }
                }
                if !isLiveAnimated && recipe.overlays.contains(.hills) {
                    drawHills(context: &context, size: drawSize, time: 0)
                }
                if recipe.overlays.contains(.paperLines) {
                    drawPaperLines(context: &context, size: drawSize, visible: visible)
                }
                if recipe.overlays.contains(.dots) {
                    drawDots(context: &context, size: drawSize, visible: visible)
                }
                if recipe.overlays.contains(.rings) {
                    drawRings(context: &context, size: drawSize)
                }
                if recipe.overlays.contains(.spotlight) {
                    if !isLiveAnimated {
                        drawSpotlightSheen(context: &context, size: drawSize, pointer: nil, visible: visible)
                    }
                    drawSpotlightVignette(context: &context, size: drawSize, visible: visible)
                }
            }
        }
    }

    /// 动态层：仅绘制光斑、亮星、顶部微光和柔和微粒，不包含任何静态底图或纹理。
    private var dynamicMotionLayer: some View {
        SceneMotionClock(
            animated: animated,
            environment: motionEnvironment,
            reduceTransparency: reduceTransparency,
            reduceMotion: reduceMotion,
            hasDynamicContent: recipe.hasDynamicElements,
            hasAmbientMotion: recipe.hasAmbientMotion
        ) { time, pointer in
            Canvas { context, size in
                drawInWindow(&context, viewSize: size) { context, drawSize, visible in
                    drawBlobs(context: &context, size: drawSize, time: time, pointer: pointer)
                    if recipe.overlays.contains(.hills) {
                        drawHills(context: &context, size: drawSize, time: time)
                    }
                    if recipe.overlays.contains(.stars) {
                        drawStarGroup(
                            context: &context,
                            size: drawSize,
                            stars: StarCatalog.twinkling,
                            time: time,
                            pointer: pointer,
                            visible: visible,
                            twinkle: true
                        )
                    }
                    if recipe.overlays.contains(.spotlight) {
                        drawSpotlightSheen(context: &context, size: drawSize, pointer: pointer, visible: visible)
                    }
                    if let pointer {
                        if recipe.allowsMotes {
                            drawMotes(context: &context, size: drawSize, time: time, pointer: pointer)
                        }
                        drawWake(context: &context, size: drawSize, pointer: pointer)
                    }
                }
            }
        }
    }

    /// 共享 128×128 胶片微颗粒贴图：由 GPU 直接平铺合成，无额外 IOSurface、零逐帧重绘。
    @ViewBuilder
    private var staticGrainOverlay: some View {
        if let cgImage = recipe.looksDark ? GrainTexture.dark : GrainTexture.light {
            Image(decorative: cgImage, scale: 2)
                .resizable(resizingMode: .tile)
                .allowsHitTesting(false)
        }
    }

    /// 把绘制挪到窗口坐标系，位图仍只有这块切片那么大。
    private func drawInWindow(
        _ context: inout GraphicsContext,
        viewSize: CGSize,
        _ body: (inout GraphicsContext, CGSize, CGRect) -> Void
    ) {
        let drawSize: CGSize
        let visible: CGRect
        if let frame = canvasFrame, frame.windowSize.width > 1, frame.windowSize.height > 1 {
            context.translateBy(x: -frame.origin.x, y: -frame.origin.y)
            drawSize = frame.windowSize
            visible = CGRect(origin: frame.origin, size: viewSize)
        } else {
            drawSize = viewSize
            visible = CGRect(origin: .zero, size: viewSize)
        }
        body(&context, drawSize, visible)
    }

    private var readabilityVeil: some View {
        LinearGradient(
            stops: [
                .init(color: recipe.base.color.opacity(0.18), location: 0),
                .init(color: recipe.base.color.opacity(0.05), location: 0.16),
                .init(color: .clear, location: 0.34)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private func drawSky(context: inout GraphicsContext, size: CGSize, visible: CGRect) {
        let patch = visible.intersection(CGRect(origin: .zero, size: size))
        guard patch.width > 1, patch.height > 1 else { return }
        if recipe.mesh.count == 9, let image = SkyBitmap.image(for: recipe.mesh) {
            context.draw(Image(decorative: image, scale: 1), in: CGRect(origin: .zero, size: size))
            return
        }
        context.fill(
            Path(patch),
            with: .linearGradient(
                Gradient(colors: [recipe.base.color, recipe.secondary.color]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height)
            )
        )
    }

    /// 4 段高斯衰减光斑 + 轻微椭圆形态，边缘自然羽化无硬圆环。
    private func drawBlobs(context: inout GraphicsContext, size: CGSize, time: TimeInterval, pointer: ScenePointerSample?) {
        guard !recipe.blobs.isEmpty else { return }
        let baseRadius = min(size.width, size.height)
        for (index, blob) in recipe.blobs.enumerated() {
            let phase = time * (0.065 + Double(index) * 0.011) + Double(index) * 1.37
            let rest = CGPoint(
                x: blob.x + sin(phase) * 0.024,
                y: blob.y + cos(phase * 0.85) * 0.020
            )
            let parted = ScenePointerMonitor.part(rest, around: pointer)
            let center = CGPoint(x: size.width * parted.x, y: size.height * parted.y)
            let radius = baseRadius * blob.radius
            let color = blob.color.color
            let peak = blob.opacity * 0.88
            let gradient = Gradient(stops: [
                .init(color: color.opacity(peak), location: 0.0),
                .init(color: color.opacity(peak * 0.56), location: 0.34),
                .init(color: color.opacity(peak * 0.16), location: 0.68),
                .init(color: color.opacity(0.0), location: 1.0)
            ])

            let tilt = (index.isMultiple(of: 2) ? 0.22 : -0.18) + Double(index) * 0.07
            context.drawLayer { layer in
                if recipe.looksDark {
                    layer.blendMode = .screen
                }
                layer.translateBy(x: center.x, y: center.y)
                layer.rotate(by: .radians(tilt))
                layer.scaleBy(x: 1.16, y: 0.88)
                let rect = CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)
                layer.fill(
                    Path(ellipseIn: rect),
                    with: .radialGradient(
                        gradient,
                        center: .zero,
                        startRadius: 0,
                        endRadius: radius
                    )
                )
            }
        }
    }

    private func drawMotes(context: inout GraphicsContext, size: CGSize, time: TimeInterval, pointer: ScenePointerSample?) {
        let ink = recipe.looksDark ? Color.white : Color.white
        let baseAlpha = recipe.looksDark ? 0.20 : 0.34
        let count = 12
        for index in 0..<count {
            let seed = backdropHash(index &* 11, index &* 19)
            let rest = CGPoint(
                x: 0.08 + (Double(index % 4) / 3.0) * 0.84 + (seed - 0.5) * 0.12,
                y: 0.12 + (Double(index / 4) / 2.0) * 0.76 + (backdropHash(index, 3) - 0.5) * 0.14
            )
            let drift = CGPoint(
                x: rest.x + sin(time * 0.10 + seed * 6) * 0.032,
                y: rest.y + cos(time * 0.085 + seed * 5) * 0.028
            )
            let parted = ScenePointerMonitor.part(drift, around: pointer)
            let radius = 2.0 + seed * 3.0
            let center = CGPoint(x: size.width * parted.x, y: size.height * parted.y)
            let alpha = baseAlpha * (0.4 + seed * 0.5)
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: ink.opacity(alpha), location: 0.0),
                        .init(color: ink.opacity(alpha * 0.35), location: 0.5),
                        .init(color: ink.opacity(0), location: 1.0)
                    ]),
                    center: center,
                    startRadius: 0,
                    endRadius: radius
                )
            )
        }
    }

    private func drawWake(context: inout GraphicsContext, size: CGSize, pointer: ScenePointerSample?) {
        guard let pointer else { return }
        let speed = hypot(pointer.velocity.x, pointer.velocity.y)
        guard speed > 0.0035 else { return }
        let intensity = min(1.0, (speed - 0.0035) * 28.0)
        let center = CGPoint(x: size.width * pointer.position.x, y: size.height * pointer.position.y)
        let radius = min(size.width, size.height) * (0.15 + min(0.11, speed * 7))
        let peak = (recipe.looksDark ? 0.045 : 0.085) * intensity
        context.fill(
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: Color.white.opacity(peak), location: 0.0),
                    .init(color: Color.white.opacity(peak * 0.32), location: 0.45),
                    .init(color: Color.clear, location: 1.0)
                ]),
                center: center,
                startRadius: 0,
                endRadius: radius
            )
        )
    }

    private func drawHills(context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let colors = recipe.hillColors
        guard !colors.isEmpty else { return }
        let bands: [(y: Double, amp: Double)] = [
            (0.30, 0.075),
            (0.48, 0.060),
            (0.66, 0.048)
        ]
        for (index, band) in bands.enumerated() {
            let color = colors[min(index, colors.count - 1)].color.opacity(0.72 - Double(index) * 0.08)
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            let y0 = size.height * band.y
            path.addLine(to: CGPoint(x: 0, y: y0))
            let steps = 10
            for step in 0...steps {
                let t = Double(step) / Double(steps)
                let x = size.width * t
                let wave = sin(t * 2.4 + Double(index) * 1.15 + time * 0.12) * band.amp
                path.addLine(to: CGPoint(x: x, y: size.height * (band.y + wave)))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
            context.fill(path, with: .color(color))
        }
    }

    /// 星空斜向淡银星云薄纱（静态层只画一次）。
    private func drawNebulaBand(context: inout GraphicsContext, size: CGSize) {
        let center = CGPoint(x: size.width * 0.56, y: size.height * 0.44)
        let rx = max(size.width, size.height) * 0.62
        let ry = min(size.width, size.height) * 0.24
        context.drawLayer { layer in
            layer.blendMode = .screen
            layer.translateBy(x: center.x, y: center.y)
            layer.rotate(by: .degrees(-24))
            layer.scaleBy(x: 1.0, y: ry / max(rx, 1))
            let rect = CGRect(x: -rx, y: -rx, width: rx * 2, height: rx * 2)
            layer.fill(
                Path(ellipseIn: rect),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: Color(.sRGB, red: 0.45, green: 0.52, blue: 0.92, opacity: 0.09), location: 0.0),
                        .init(color: Color(.sRGB, red: 0.30, green: 0.42, blue: 0.78, opacity: 0.035), location: 0.5),
                        .init(color: .clear, location: 1.0)
                    ]),
                    center: .zero,
                    startRadius: 0,
                    endRadius: rx
                )
            )
        }
    }

    private func drawStarGroup(
        context: inout GraphicsContext,
        size: CGSize,
        stars: [StarDescriptor],
        time: TimeInterval,
        pointer: ScenePointerSample?,
        visible: CGRect,
        twinkle: Bool
    ) {
        let bounds = visible.insetBy(dx: -12, dy: -12)
        for star in stars {
            let basePoint = CGPoint(x: star.x, y: star.y)
            let parted = twinkle ? ScenePointerMonitor.part(basePoint, around: pointer) : basePoint
            let x = size.width * parted.x
            let y = size.height * parted.y
            guard bounds.contains(CGPoint(x: x, y: y)) else { continue }

            let pulse = twinkle
                ? (0.58 + 0.42 * sin(time * star.twinkleSpeed + star.phase))
                : 1.0
            let alpha = star.baseOpacity * pulse

            if star.glowRadius > 0 {
                let g = star.glowRadius
                let center = CGPoint(x: x, y: y)
                context.fill(
                    Path(ellipseIn: CGRect(x: x - g, y: y - g, width: g * 2, height: g * 2)),
                    with: .radialGradient(
                        Gradient(colors: [
                            star.tint.opacity(0.24 * pulse),
                            star.tint.opacity(0.0)
                        ]),
                        center: center,
                        startRadius: 0,
                        endRadius: g
                    )
                )
            }

            if star.hasCrossGlint {
                let arm = star.radius * 3.2 * (0.75 + 0.25 * pulse)
                var glint = Path()
                glint.move(to: CGPoint(x: x - arm, y: y))
                glint.addLine(to: CGPoint(x: x + arm, y: y))
                glint.move(to: CGPoint(x: x, y: y - arm))
                glint.addLine(to: CGPoint(x: x, y: y + arm))
                context.stroke(glint, with: .color(star.tint.opacity(0.32 * pulse)), lineWidth: 0.6)
            }

            let d = star.radius * 2
            context.fill(
                Path(ellipseIn: CGRect(x: x - star.radius, y: y - star.radius, width: d, height: d)),
                with: .color(star.tint.opacity(alpha))
            )
        }
    }

    /// 备忘录纸线：合并为单条 Path 一次性描边，像素对齐保持锐利。
    private func drawPaperLines(context: inout GraphicsContext, size: CGSize, visible: CGRect) {
        let ink = recipe.looksDark
            ? Color(.sRGB, red: 0.96, green: 0.88, blue: 0.68, opacity: 0.065)
            : Color(.sRGB, red: 0.56, green: 0.43, blue: 0.24, opacity: 0.095)
        let minX = max(0, visible.minX)
        let maxX = min(size.width, visible.maxX)
        guard maxX > minX else { return }
        var y = max(28, floor(visible.minY / 28) * 28)
        let limit = min(size.height, visible.maxY + 28)
        var lines = Path()
        while y < limit {
            let alignedY = floor(y) + 0.5
            lines.move(to: CGPoint(x: minX, y: alignedY))
            lines.addLine(to: CGPoint(x: maxX, y: alignedY))
            y += 28
        }
        context.stroke(lines, with: .color(ink), lineWidth: 0.65)
    }

    /// 无边记点阵：使用预烘培 44×44 (@2x) 贴图一次平铺完成。
    private func drawDots(context: inout GraphicsContext, size: CGSize, visible: CGRect) {
        let patch = visible.intersection(CGRect(origin: .zero, size: size))
        guard patch.width > 1, patch.height > 1 else { return }
        if let cgImage = recipe.looksDark ? DotGridTexture.dark : DotGridTexture.light {
            let tile = Image(decorative: cgImage, scale: 2)
            context.fill(
                Path(patch),
                with: .tiledImage(
                    tile,
                    origin: .zero,
                    sourceRect: CGRect(x: 0, y: 0, width: 1, height: 1),
                    scale: 1
                )
            )
            return
        }
        let ink = recipe.looksDark ? Color.white.opacity(0.10) : Color.black.opacity(0.10)
        let step: CGFloat = 22
        var x = max(12, floor(visible.minX / step) * step)
        let maxX = min(size.width, visible.maxX + step)
        let maxY = min(size.height, visible.maxY + step)
        var dots = Path()
        while x < maxX {
            var y = max(12, floor(visible.minY / step) * step)
            while y < maxY {
                dots.addEllipse(in: CGRect(x: x, y: y, width: 2.0, height: 2.0))
                y += step
            }
            x += step
        }
        context.fill(dots, with: .color(ink))
    }

    /// 播客同心声波环：由内向外自然渐隐，既有辨识度又不抢内容。
    private func drawRings(context: inout GraphicsContext, size: CGSize) {
        let center = CGPoint(x: size.width * 0.80, y: size.height * 0.20)
        let baseTint = recipe.looksDark
            ? Color(.sRGB, red: 0.84, green: 0.72, blue: 1.0, opacity: 1)
            : Color(.sRGB, red: 0.48, green: 0.22, blue: 0.86, opacity: 1)
        let minDim = min(size.width, size.height)
        let maxRadius = max(size.width, size.height) * 0.76
        let step = max(24, minDim * 0.095)
        var radius = max(18, minDim * 0.09)
        var index = 0
        while radius < maxRadius && index < 9 {
            let progress = Double(radius / max(maxRadius, 1))
            let fade = pow(max(0, 1.0 - progress), 1.35)
            let opacity = (recipe.looksDark ? 0.13 : 0.12) * fade
            let rect = CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            )
            context.stroke(
                Path(ellipseIn: rect),
                with: .color(baseTint.opacity(opacity)),
                lineWidth: index < 2 ? 1.15 : 0.85
            )
            radius += step
            index += 1
        }
    }

    /// 顶部柔和聚光（仅此部分轻微随指针偏移）。
    private func drawSpotlightSheen(
        context: inout GraphicsContext,
        size: CGSize,
        pointer: ScenePointerSample?,
        visible: CGRect
    ) {
        let px = pointer?.position.x ?? 0.5
        let py = pointer?.position.y ?? 0.5
        let center = CGPoint(
            x: size.width * (0.42 + px * 0.16),
            y: size.height * (0.04 + py * 0.08)
        )
        let radius = max(size.width, size.height) * 0.68
        let patch = visible.intersection(CGRect(origin: .zero, size: size))
        guard !patch.isNull else { return }
        let peak = recipe.looksDark ? 0.095 : 0.16
        context.fill(
            Path(patch),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: Color.white.opacity(peak), location: 0.0),
                    .init(color: Color.white.opacity(peak * 0.35), location: 0.45),
                    .init(color: Color.clear, location: 1.0)
                ]),
                center: center,
                startRadius: 0,
                endRadius: radius
            )
        )
    }

    /// 四周暗角（静态层只画一次）。
    private func drawSpotlightVignette(
        context: inout GraphicsContext,
        size: CGSize,
        visible: CGRect
    ) {
        let patch = visible.intersection(CGRect(origin: .zero, size: size))
        guard !patch.isNull else { return }
        context.fill(
            Path(patch),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: Color.clear, location: 0.0),
                    .init(color: Color.black.opacity(recipe.looksDark ? 0.10 : 0.02), location: 0.62),
                    .init(color: Color.black.opacity(recipe.looksDark ? 0.28 : 0.055), location: 1.0)
                ]),
                center: CGPoint(x: size.width / 2, y: size.height / 2),
                startRadius: min(size.width, size.height) * 0.32,
                endRadius: max(size.width, size.height) * 0.76
            )
        )
    }
}

struct SceneBackdropPicker: View {
    @AppStorage(SceneBackdropSettings.defaultsKey) private var sceneRaw = SceneBackdropID.system.rawValue
    @AppStorage(SceneBackdropSettings.motionDefaultsKey) private var sceneMotion = true
    @SwiftUI.Environment(\.colorScheme) private var colorScheme
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredScene: SceneBackdropID?

    private var selection: SceneBackdropID {
        SceneBackdropID.resolved(sceneRaw)
    }

    private let columns = [GridItem(.adaptive(minimum: 124), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "paintpalette")
                    .frame(width: 16, alignment: .center)
                    .foregroundStyle(.secondary)
                Text(L("about.scene.title"))
                    .font(.body.weight(.medium))
            }
            Text(L("about.scene.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .frame(width: 16, alignment: .center)
                    .foregroundStyle(.secondary)
                Text(L("about.scene.motion"))
                    .font(.body.weight(.medium))
                Spacer(minLength: 12)
                Toggle("", isOn: $sceneMotion)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .disabled(selection == .system || reduceTransparency || reduceMotion)
                    .accessibilityLabel(L("about.scene.motion"))
                    .accessibilityIdentifier("about.scene.motion")
            }
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(SceneBackdropID.allCases) { scene in
                    sceneButton(scene)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("about.scene.title"))
    }

    private func sceneButton(_ scene: SceneBackdropID) -> some View {
        let selected = selection == scene
        let hovered = hoveredScene == scene
        return Button {
            sceneRaw = scene.rawValue
        } label: {
            VStack(spacing: 7) {
                preview(scene)
                    .frame(height: 76)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                selected
                                    ? Color.appAccent
                                    : Color.primary.opacity(hovered ? 0.24 : 0.11),
                                lineWidth: selected ? 2 : 1
                            )
                    }
                    .shadow(
                        color: .black.opacity(selected ? 0.14 : (hovered ? 0.10 : 0.04)),
                        radius: selected || hovered ? 5 : 2,
                        y: selected || hovered ? 2 : 1
                    )
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.appAccent)
                                .font(.body)
                                .padding(6)
                        }
                    }
                Text(scene.title)
                    .font(.caption.weight(selected ? .medium : .regular))
                    .foregroundStyle(selected ? Color.appAccent : .primary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering in
            hoveredScene = isHovering ? scene : (hoveredScene == scene ? nil : hoveredScene)
        }
        .accessibilityLabel(scene.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("about.scene.\(scene.rawValue)")
    }

    @ViewBuilder
    private func preview(_ scene: SceneBackdropID) -> some View {
        if scene == .system {
            ZStack(alignment: .bottom) {
                Color(nsColor: .windowBackgroundColor)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    }
                    .frame(height: 24)
                    .padding(8)
                    .opacity(0.92)
            }
        } else {
            let recipe = scene.recipe(dark: colorScheme == .dark || scene.prefersDarkAppearance)
            ZStack(alignment: .bottom) {
                SceneBackdropCanvas(
                    recipe: recipe,
                    animated: false,
                    reduceTransparency: reduceTransparency,
                    showsVeil: false
                )
                // 迷你卡片轮廓，方便直观预览内容卡片在不同背景上的对比度与玻璃层次。
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(recipe.looksDark ? Color.white.opacity(0.11) : Color.white.opacity(0.56))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                recipe.looksDark ? Color.white.opacity(0.18) : Color.white.opacity(0.68),
                                lineWidth: 0.75
                            )
                    }
                    .frame(height: 22)
                    .padding(8)
            }
        }
    }
}
