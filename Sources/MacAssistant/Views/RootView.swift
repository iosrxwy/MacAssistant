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
        NavigationSplitView {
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
                // 侧栏容器忽略顶部 safe area 后，按统一窗口坐标避开交通灯（20–31pt），
                // 避免 macOS 26 的 52pt 顶栏 safe area 再叠一层 padding 把品牌区压低，
                // 并与右侧页面主标题保持在同一视觉起跑线上。
                .padding(.top, isWindowFullScreen ? 14 : 46)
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
                            ForEach(SidebarSectionID.allCases) { section in
                                sidebarSection(section)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollContentBackground(scene.isDecorative ? .hidden : .automatic)
                    .focused($sidebarFocused)
                    .onMoveCommand(perform: moveSidebarSelection)
                    .modifier(SidebarFocusChrome())
                    .onChange(of: selection) { newSelection in
                        guard let item = newSelection else { return }
                        expandSection(containing: item)
                        withAnimation(.easeInOut(duration: 0.18)) {
                            proxy.scrollTo(item, anchor: .center)
                        }
                    }
                }
            }
            .ignoresSafeArea(.container, edges: .top)
            .background {
                if scene.isDecorative {
                    windowScene.ignoresSafeArea()
                }
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 228, max: 280)
        } detail: {
            detail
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
        // 启动后台静默检查:被节流拦住、失败或无更新时什么都不会发生。
        .task { await updates.runAutomaticCheckIfDue() }
        .alert(
            "发现新版本",
            isPresented: $updates.isShowingUpdateAlert,
            presenting: updates.pendingUpdate
        ) { _ in
            Button("下载更新") { updates.downloadPendingUpdate() }
            Button("跳过此版本") { updates.skipPendingVersion() }
            Button("稍后提醒", role: .cancel) { updates.remindLater() }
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
        .onChange(of: language) { _ in
            FinderRightClickController.shared.pushConfigToExtension()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openCommandPalette)) { _ in
            showPalette.toggle()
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
        .id(language)
    }

    @ViewBuilder
    private var windowScene: some View {
        if scene.isDecorative {
            WindowAlignedBackdrop(
                recipe: scene.recipe(dark: colorScheme == .dark || scene.prefersDarkAppearance),
                animated: sceneAnimated,
                reduceTransparency: reduceTransparency,
                showsVeil: false
            )
        }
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
        let iconTint: Color = {
            if let rgb = iconAppearance.rgb {
                return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
            }
            if iconAppearance == .color {
                let rgb = SidebarIconShuffle.rgb(for: item, seed: iconColorSeed)
                return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
            }
            return Color.primary
        }()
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

    private enum SidebarSectionID: String, CaseIterable, Identifiable {
        case system
        case apps
        case daily
        case developer
        case support

        var id: String { rawValue }

        var title: String {
            switch self {
            case .system: return L("root.section.system")
            case .apps: return L("root.section.apps")
            case .daily: return L("root.section.daily")
            case .developer: return L("root.section.developer")
            case .support: return L("root.section.support")
            }
        }

        var items: [SidebarItem] {
            switch self {
            case .system:
                return [.dashboard, .cleanup, .diskSpace, .memory, .battery, .launchItems, .network]
            case .apps:
                return [.repair, .appUninstall, .appClone, .defaultApps]
            case .daily:
                return [.menuBar, .menuBarManager, .finderRightClick, .desktopIcons, .aiQuota, .cheatsheet, .recipes]
            case .developer:
                #if DEV_APP_DECRYPT
                return [.deb, .dylib, .appDecrypt, .ipa, .macApp, .binary]
                #else
                return [.deb, .dylib, .ipa, .macApp, .binary]
                #endif
            case .support:
                return [.environment, .about, .opensource]
            }
        }

        static func section(containing item: SidebarItem) -> SidebarSectionID? {
            allCases.first { $0.items.contains(item) }
        }
    }

    private var collapsedSections: Set<String> {
        Set(collapsedSectionsRaw.split(separator: ",").map(String.init))
    }

    private func isSectionCollapsed(_ section: SidebarSectionID) -> Bool {
        collapsedSections.contains(section.rawValue)
    }

    private func toggleSection(_ section: SidebarSectionID) {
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

    private func expandSection(containing item: SidebarItem) {
        guard let section = SidebarSectionID.section(containing: item),
              isSectionCollapsed(section)
        else { return }
        toggleSection(section)
    }

    private var visibleSidebarItems: [SidebarItem] {
        SidebarSectionID.allCases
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

    private func sidebarSection(_ section: SidebarSectionID) -> some View {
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
