import SwiftUI
import AppKit
import MacAssistantKit

struct RootView: View {
    @State private var selection: SidebarItem?
    @FocusState private var sidebarFocused: Bool
    @StateObject private var workspace: WorkspaceStore
    @StateObject private var updates = UpdateCoordinator()
    @StateObject private var ipaInjectionJob = IpaInjectionJob()
    @StateObject private var classDumpSession = ClassDumpSession()
    @State private var ipaTab: IpaView.Tab = .transfer
    @State private var showPalette = false
    @State private var paletteToast: String?
    @State private var isWindowFullScreen = false
    @ObservedObject private var appIcon = AppIconManager.shared
    @ObservedObject private var battery = BatteryChargeController.shared
    /// 语言一变就换掉整棵子树的 identity,让所有 `L(...)` 重新取词条。
    @AppStorage(LocalizationSettings.defaultsKey) private var language = AppLanguage.system.rawValue
    @AppStorage(SceneBackdropSettings.defaultsKey) private var sceneRaw = SceneBackdropID.system.rawValue
    @AppStorage(SceneBackdropSettings.motionDefaultsKey) private var sceneMotion = true
    @AppStorage(AppearancePreference.defaultsKey) private var appearanceRaw = AppearancePreference.system.rawValue
    @AppStorage(SidebarAppearance.defaultsKey) private var sidebarRaw = SidebarAppearance.material.rawValue
    @AppStorage(IconAppearance.defaultsKey) private var iconRaw = IconAppearance.monochrome.rawValue
    @AppStorage(IconAppearance.colorSeedDefaultsKey) private var iconColorSeed = 0
    /// 记住用户主动收起的侧栏分组；默认空字符串（全部展开，避免功能被隐藏找不到）。
    @AppStorage("MacAssistant.collapsedSidebarSections") private var collapsedSectionsRaw = ""
    @AppStorage("MacAssistant.sidebarCollapsed") private var isSidebarCollapsed = false
    @AppStorage("MacAssistant.sidebarWidth") private var storedSidebarWidth: Double = 228
    @State private var dragStartSidebarWidth: CGFloat?
    @SwiftUI.Environment(\.colorScheme) private var colorScheme
    @SwiftUI.Environment(\.openWindow) private var openWindow
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var scene: SceneBackdropID {
        SceneBackdropID.resolved(sceneRaw)
    }

    private var sidebarAppearance: SidebarAppearance {
        SidebarAppearance.resolved(sidebarRaw)
    }

    private var iconAppearance: IconAppearance {
        IconAppearance.resolved(iconRaw)
    }

    private var recipe: SceneBackdropRecipe {
        scene.recipe(dark: colorScheme == .dark || scene.prefersDarkAppearance)
    }

    private var sceneAnimated: Bool {
        sceneMotion && scene.isDecorative && !reduceMotion && !reduceTransparency
    }

    private var preferredScheme: ColorScheme? {
        if scene.prefersDarkAppearance { return .dark }
        switch AppearancePreference.resolved(appearanceRaw).prefersDark {
        case .none: return nil
        case .some(true): return .dark
        case .some(false): return .light
        }
    }

    private var sidebarChrome: SidebarChromePolicy {
        sidebarAppearance.chrome(
            decorativeScene: scene.isDecorative,
            reduceTransparency: reduceTransparency
        )
    }

    init(initialSelection: SidebarItem = .dashboard) {
        _selection = State(initialValue: initialSelection)
        _workspace = StateObject(wrappedValue: WorkspaceStore())
    }

    var body: some View {
        Group {
            mainContent
                .id(language)
        }
        // 启动后台静默检查:被节流拦住、失败或无更新时什么都不会发生。
        .task { await updates.runAutomaticCheckIfDue() }
        .onChange(of: language) { _ in
            FinderRightClickController.shared.pushConfigToExtension()
        }
        .alert(
            L("battery.authPrompt.title"),
            isPresented: $battery.needsStartupAuthPrompt
        ) {
            Button(L("battery.authPrompt.authorize")) {
                battery.dismissStartupAuthPrompt()
                battery.authorizeHelper()
            }
            Button(L("battery.authPrompt.later"), role: .cancel) {
                battery.dismissStartupAuthPrompt()
            }
            Button(L("battery.authPrompt.disable"), role: .destructive) {
                battery.dismissStartupAuthPrompt()
                battery.setLimitEnabled(false)
            }
        } message: {
            Text(L("battery.authPrompt.message", battery.settings.chargeLimitPercent))
        }
    }

    private let minSidebarWidth: CGFloat = 210
    private let idealSidebarWidth: CGFloat = 228
    private let maxSidebarWidth: CGFloat = 280

    private var sidebarWidth: CGFloat {
        min(max(CGFloat(storedSidebarWidth), minSidebarWidth), maxSidebarWidth)
    }

    private var sidebarAnimation: Animation {
        reduceMotion
            ? .easeInOut(duration: 0.14)
            : .spring(response: 0.28, dampingFraction: 0.94)
    }

    private func toggleSidebar() {
        withAnimation(sidebarAnimation) {
            isSidebarCollapsed.toggle()
        }
    }

    private var mainContent: some View {
        ZStack(alignment: .topLeading) {
            if scene.isDecorative {
                SceneBackdropCanvas(
                    recipe: recipe,
                    animated: sceneAnimated,
                    reduceTransparency: reduceTransparency,
                    showsVeil: false
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }

            HStack(spacing: 0) {
                // 侧栏内容始终以固定宽度排版，外层按 .trailing 裁剪，
                // 展开/收起时整块从窗口左缘顺滑平移进出，杜绝挤压重排、反向错位和尾帧跳变。
                ZStack(alignment: .trailing) {
                    sidebarColumn
                        .frame(width: sidebarWidth, alignment: .leading)
                }
                .frame(width: isSidebarCollapsed ? 0 : sidebarWidth, alignment: .trailing)
                .ignoresSafeArea(.container, edges: .top)
                .clipped()
                .allowsHitTesting(!isSidebarCollapsed)
                .accessibilityHidden(isSidebarCollapsed)

                if !isSidebarCollapsed {
                    sidebarDivider
                        .transition(.opacity)
                }

                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .leading) {
                        if isSidebarCollapsed && !showPalette {
                            CollapsedNavigationRail(
                                selectedItem: selection ?? .dashboard,
                                iconAppearance: iconAppearance,
                                iconColorSeed: iconColorSeed,
                                onSelect: { item in
                                    selection = item
                                }
                            )
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .opacity.combined(with: .move(edge: .leading))
                            )
                        }
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
            WindowSceneChrome(
                immersive: scene.isDecorative,
                chrome: sidebarChrome,
                recipe: scene.isDecorative ? recipe : nil,
                // 整窗只留 RootView 背景里的一张画布。这里不再挂第二份。
                animated: false,
                reduceTransparency: reduceTransparency
            )
            WindowFullScreenProbe { fullScreen in
                if isWindowFullScreen != fullScreen {
                    isWindowFullScreen = fullScreen
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    toggleSidebar()
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .help(isSidebarCollapsed ? L("root.sidebar.show") : L("root.sidebar.hide"))
                .accessibilityLabel(isSidebarCollapsed ? L("root.sidebar.show") : L("root.sidebar.hide"))
                .accessibilityIdentifier("toolbar.toggleSidebar")
            }
        }
        .toolbarBackground(.hidden, for: .windowToolbar)
        .hideWindowToolbarTitle()
        .onReceive(workspace.$requestedDestination) { destination in
            guard let destination else { return }
            selection = destination.sidebarItem
            #if DEV_APP_DECRYPT
            if let subtab = workspace.pendingIPASubtab,
               let tab = IpaView.Tab.allCases.first(where: { $0.rawValue == subtab }) {
                ipaTab = tab
            }
            #endif
            workspace.acknowledgeNavigation()
        }
        .alert(
            L("update.alert.title"),
            isPresented: $updates.isShowingUpdateAlert,
            presenting: updates.pendingUpdate
        ) { _ in
            Button(L("update.alert.download")) { updates.downloadPendingUpdate() }
            Button(L("update.alert.skip")) { updates.skipPendingVersion() }
            Button(L("update.alert.later"), role: .cancel) { updates.remindLater() }
        } message: { info in
            Text(updates.alertMessage(for: info))
        }
        .environment(\.sceneBackdrop, scene)
        .preferredColorScheme(preferredScheme)
        .onAppear {
            let opener = openWindow
            DuoStatusBarController.shared.openMainWindow = {
                opener(id: "main")
            }
            pullDuoDestination()
            pullFinderRightClickHandoff()
        }
        .onReceive(NotificationCenter.default.publisher(for: .duoOpenDestination)) { _ in
            pullDuoDestination()
        }
        .onReceive(FinderRightClickController.shared.$pendingHandoff) { handoff in
            guard handoff != nil else { return }
            pullFinderRightClickHandoff()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openCommandPalette)) { _ in
            showPalette.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleMainSidebar)) { _ in
            toggleSidebar()
        }
        .overlay {
            if showPalette {
                CommandPaletteView(
                    isPresented: $showPalette,
                    workspace: workspace,
                    onSelectDestination: { item in
                        selection = item
                    },
                    onFeedback: { message in
                        showPaletteToast(message)
                    }
                )
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = paletteToast {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(toast)
                        .font(.caption.weight(.medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .contentSurfaceBackground(
                    Capsule(),
                    fill: Color(nsColor: .windowBackgroundColor)
                )
                .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
                .padding(.bottom, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private var sidebarColumn: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 9) {
                Image(nsImage: appIcon.currentImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 34, height: 34)
                    .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(L("root.appName"))
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text(L("root.tagline"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.86)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
            .padding(.trailing, 12)
            // 侧栏容器忽略顶部 safe area 后，按统一窗口坐标避开交通灯与工具栏按钮，
            // 与右侧页面主标题保持在同一视觉起跑线上。
            .padding(.top, isWindowFullScreen ? 14 : 52)
            .padding(.bottom, 10)

            Button {
                showPalette = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(L("palette.sidebarButton"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("⌘K")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .insetSurfaceBackground(
                    RoundedRectangle(cornerRadius: 8, style: .continuous),
                    legacyFill: .primary.opacity(0.05)
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
            .help(L("palette.placeholder"))

            // 不用 List：即使关掉 selection，源列表点下去仍会跟手铺一层非圆角系统蓝。
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(SidebarSection.allCases) { section in
                            sidebarSection(section)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollContentBackground(.hidden)
                .focused($sidebarFocused)
                .onMoveCommand(perform: moveSidebarSelection)
                .modifier(SidebarFocusChrome())
                .onChange(of: selection) { newSelection in
                    guard let item = newSelection else { return }
                    if expandSection(containing: item) {
                        DispatchQueue.main.async {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                proxy.scrollTo(item, anchor: .center)
                            }
                        }
                    } else {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            proxy.scrollTo(item, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.container, edges: .top)
        .background { sidebarBackground }
    }

    @ViewBuilder
    private var sidebarBackground: some View {
        if reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea(.container, edges: .top)
        } else if scene.isDecorative {
            if sidebarChrome.hidesSidebarMaterial {
                Color.clear
            } else {
                SidebarMaterialBackdrop(material: .sidebar, blendingMode: .withinWindow)
                    .ignoresSafeArea(.container, edges: .top)
            }
        } else if sidebarChrome.usesClearSidebarGlass {
            SidebarMaterialBackdrop(material: .underWindowBackground, blendingMode: .behindWindow)
                .ignoresSafeArea(.container, edges: .top)
        } else {
            SidebarMaterialBackdrop(material: .sidebar, blendingMode: .behindWindow)
                .ignoresSafeArea(.container, edges: .top)
        }
    }

    private var sidebarDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08))
            .frame(width: 1)
            .ignoresSafeArea(.container, edges: .top)
            .overlay {
                SidebarResizeHandle(
                    onDragChanged: { translationX in
                        if dragStartSidebarWidth == nil {
                            dragStartSidebarWidth = sidebarWidth
                        }
                        let base = dragStartSidebarWidth ?? sidebarWidth
                        let next = min(max(base + translationX, minSidebarWidth), maxSidebarWidth)
                        var tx = Transaction()
                        tx.animation = nil
                        withTransaction(tx) {
                            storedSidebarWidth = Double(next)
                        }
                    },
                    onDragEnded: {
                        dragStartSidebarWidth = nil
                    },
                    onDoubleClick: {
                        withAnimation(sidebarAnimation) {
                            storedSidebarWidth = Double(idealSidebarWidth)
                        }
                    }
                )
                .frame(width: 7)
                .ignoresSafeArea(.container, edges: .top)
            }
            .zIndex(5)
    }

    private func showPaletteToast(_ message: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            paletteToast = message
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            await MainActor.run {
                if paletteToast == message {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        paletteToast = nil
                    }
                }
            }
        }
    }

    private func pullDuoDestination() {
        guard let destination = DuoNavigation.pending else { return }
        DuoNavigation.pending = nil
        selection = destination.sidebarItem
    }

    private func pullFinderRightClickHandoff() {
        guard let handoff = FinderRightClickController.shared.consumePendingHandoff() else { return }
        switch handoff.action {
        case .dylibInspect:
            _ = workspace.openInDylib(fileURL: handoff.fileURL)
            selection = .dylib
        case .debInspect:
            workspace.openDebInspector(fileURL: handoff.fileURL)
            selection = .deb
        case .debConvert:
            workspace.openDebConverter(fileURL: handoff.fileURL)
            selection = .deb
        case .debPackDylibs:
            workspace.createDebDraft(fileURLs: handoff.fileURLs)
            selection = .deb
        case .debRepackDirectory:
            workspace.openDebRepack(directoryURL: handoff.fileURL)
            selection = .deb
        case .binaryInspect:
            workspace.openInBinary(fileURL: handoff.fileURL)
            selection = .binary
        case .openDefault:
            if handoff.destination == .dylib {
                _ = workspace.openInDylib(fileURL: handoff.fileURL)
                selection = .dylib
                return
            }
            workspace.request(handoff.destination, searchQuery: handoff.searchQuery)
            selection = handoff.destination.sidebarItem
        }
    }

    private func row(_ item: SidebarItem) -> some View {
        let selected = (selection ?? .dashboard) == item
        let iconTint = SidebarIconStyle.tint(
            for: item,
            appearance: iconAppearance,
            colorSeed: iconColorSeed
        )
        return Button {
            selection = item
            sidebarFocused = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: item.icon)
                    .symbolRenderingMode(iconAppearance.usesHierarchicalColor ? .hierarchical : .monochrome)
                    .foregroundStyle(iconTint)
                    .frame(width: 18, alignment: .center)
                Text(item.title)
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 4)
            }
            .font(.body)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(QuietRowButtonStyle(selected: selected))
        .accessibilityLabel(item.title)
        .accessibilityHint(L("root.accessibility.open", item.title))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityValue(selected ? L("root.accessibility.selected") : "")
        .accessibilityIdentifier("sidebar.\(item.rawValue)")
        .id(item)
    }

    private var collapsedSections: Set<String> {
        Set(collapsedSectionsRaw.split(separator: ",").map(String.init))
    }

    private func isSectionCollapsed(_ section: SidebarSection) -> Bool {
        collapsedSections.contains(section.rawValue)
    }

    private func toggleSection(_ section: SidebarSection) {
        var current = collapsedSections
        if current.contains(section.rawValue) {
            current.remove(section.rawValue)
        } else {
            current.insert(section.rawValue)
        }
        withAnimation(.easeInOut(duration: 0.16)) {
            collapsedSectionsRaw = current.sorted().joined(separator: ",")
        }
    }

    @discardableResult
    private func expandSection(containing item: SidebarItem) -> Bool {
        guard let section = SidebarSection.section(containing: item),
              isSectionCollapsed(section)
        else { return false }
        toggleSection(section)
        return true
    }

    private var visibleSidebarItems: [SidebarItem] {
        SidebarSection.allCases
            .filter { !isSectionCollapsed($0) }
            .flatMap(\.items)
    }

    private func moveSidebarSelection(_ direction: MoveCommandDirection) {
        let items = visibleSidebarItems
        guard !items.isEmpty else { return }
        let current = selection ?? .dashboard
        guard let index = items.firstIndex(of: current) else {
            selection = items.first
            return
        }
        switch direction {
        case .up where index > 0:
            selection = items[index - 1]
        case .down where index + 1 < items.count:
            selection = items[index + 1]
        default:
            break
        }
    }

    private func sidebarSection(_ section: SidebarSection) -> some View {
        let collapsed = isSectionCollapsed(section)
        return VStack(alignment: .leading, spacing: 2) {
            Button {
                toggleSection(section)
            } label: {
                HStack(spacing: 4) {
                    Text(section.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if collapsed {
                        Text("\(section.items.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sidebar.section.\(section.rawValue)")

            if !collapsed {
                ForEach(section.items) { item in
                    row(item)
                }
                .animation(nil, value: selection)
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch (selection ?? .dashboard).destination {
        case .dashboard: DashboardView(workspace: workspace)
        case .menuBar: MenuBarStatusView()
        case .menuBarManager: MenuBarManagerView()
        case .finderRightClick: FinderRightClickView()
        case .repair: RepairView(workspace: workspace)
        case .cleanup: CleanupView(onNavigate: { selection = $0 })
        case .diskSpace: DiskSpaceView()
        case .battery: BatteryView()
        case .launchItems: LaunchItemsView()
        case .appUninstall: AppUninstallView()
        case .desktopIcons: DesktopIconView()
        case .defaultApps: DefaultAppView()
        case .appClone: AppCloneView(workspace: workspace)
        case .memory: MemoryView()
        case .aiQuota: AIQuotaView()
        case .network: NetworkView()
        case .cheatsheet: CheatsheetView(workspace: workspace)
        case .recipes: RecipesView(workspace: workspace)
        case .deb: DebView(workspace: workspace)
        case .dylib: DylibView(workspace: workspace)
        #if DEV_APP_DECRYPT
        case .appDecrypt: AppDecryptView(workspace: workspace)
        #endif
        case .ipa: IpaView(
            injectionJob: ipaInjectionJob,
            classDumpSession: classDumpSession,
            workspace: workspace,
            tab: $ipaTab
        )
        case .macApp: MacAppView(workspace: workspace)
        case .binary: BinaryView(workspace: workspace)
        case .environment: EnvironmentView()
        case .about: AboutView(updates: updates)
        case .opensource: OpenSourceView()
        }
    }
}

private extension View {
    /// 左侧品牌区和右侧页面大标题都已清晰表达层级，移除顶栏重复出现的窗口标题（保留侧栏折叠按钮）。
    @ViewBuilder
    func hideWindowToolbarTitle() -> some View {
#if compiler(>=6.0)
        if #available(macOS 15.0, *) {
            toolbar(removing: .title)
        } else {
            self
        }
#else
        self
#endif
    }
}

private struct WindowFullScreenProbe: NSViewRepresentable {
    var onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.onChange = onChange
        view.publish()
    }

    final class ProbeView: NSView {
        var onChange: ((Bool) -> Void)?
        private var observers: [NSObjectProtocol] = []
        private var lastFullScreen: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            clearObservers()
            if let window {
                let center = NotificationCenter.default
                for name in [
                    NSWindow.willEnterFullScreenNotification,
                    NSWindow.didEnterFullScreenNotification,
                    NSWindow.willExitFullScreenNotification,
                    NSWindow.didExitFullScreenNotification
                ] {
                    observers.append(
                        center.addObserver(forName: name, object: window, queue: .main) { [weak self] note in
                            if note.name == NSWindow.willEnterFullScreenNotification {
                                self?.publish(override: true)
                            } else if note.name == NSWindow.willExitFullScreenNotification {
                                self?.publish(override: false)
                            } else {
                                self?.publish()
                            }
                        }
                    )
                }
            }
            publish()
        }

        deinit {
            clearObservers()
        }

        private func clearObservers() {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers.removeAll()
        }

        func publish(override explicit: Bool? = nil) {
            let fullScreen = explicit ?? (window?.styleMask.contains(.fullScreen) ?? false)
            guard fullScreen != lastFullScreen else { return }
            lastFullScreen = fullScreen
            let callback = onChange
            DispatchQueue.main.async {
                callback?(fullScreen)
            }
        }
    }
}

private struct SidebarMaterialBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        if view.material != material {
            view.material = material
        }
        if view.blendingMode != blendingMode {
            view.blendingMode = blendingMode
        }
    }
}

private struct SidebarResizeHandle: View {
    var onDragChanged: (CGFloat) -> Void
    var onDragEnded: () -> Void
    var onDoubleClick: () -> Void

    @State private var isHovering = false

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onHover { hovering in
                if hovering != isHovering {
                    isHovering = hovering
                    if hovering {
                        NSCursor.resizeLeftRight.push()
                    } else {
                        NSCursor.pop()
                    }
                }
            }
            .onDisappear {
                if isHovering {
                    isHovering = false
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        onDragChanged(value.translation.width)
                    }
                    .onEnded { _ in
                        onDragEnded()
                    }
            )
            .onTapGesture(count: 2) {
                onDoubleClick()
            }
    }
}

extension Notification.Name {
    static let toggleMainSidebar = Notification.Name("MacAssistant.toggleMainSidebar")
}
