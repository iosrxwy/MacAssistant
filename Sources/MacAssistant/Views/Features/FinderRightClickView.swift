import AppKit
import MacAssistantKit
import SwiftUI

struct FinderRightClickView: View {
    private enum SectionTab: String, CaseIterable, Identifiable {
        case menuAndParent
        case templates
        case apps
        case foldersAndScope

        var id: String { rawValue }

        var title: String {
            L("rightclick.tab.\(rawValue)")
        }

        var icon: String {
            switch self {
            case .menuAndParent: return "arrow.up.to.line"
            case .templates: return "doc.badge.plus"
            case .apps: return "terminal"
            case .foldersAndScope: return "folder.badge.gearshape"
            }
        }
    }

    private enum PreviewContext: String, CaseIterable, Identifiable {
        case folder
        case deb
        case dylib
        case debFolder

        var id: String { rawValue }

        var title: String {
            L("rightclick.preview.ctx.\(rawValue)")
        }
    }

    @SwiftUI.Environment(\.colorScheme) private var colorScheme
    @SwiftUI.Environment(\.sceneBackdrop) private var sceneBackdrop
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject private var controller = FinderRightClickController.shared
    @ObservedObject private var appIcon = AppIconManager.shared
    @State private var selectedTab: SectionTab = .menuAndParent
    @State private var previewContext: PreviewContext = .folder
    @State private var showGuidePopover = false

    var body: some View {
        FeatureScaffold(
            title: SidebarItem.finderRightClick.title,
            subtitle: L("rightclick.subtitle")
        ) {
            statusBannerCard
            heroCard
            liveMenuPreviewCard
            sectionPicker
            sectionContent
        } trailing: {
            HStack(spacing: 8) {
                Button {
                    showGuidePopover.toggle()
                } label: {
                    Image(systemName: showGuidePopover ? "lightbulb.fill" : "lightbulb")
                        .foregroundStyle(.orange)
                }
                .softActionButtonStyle(.secondary)
                .help(L("rightclick.guide.title"))
                .popover(isPresented: $showGuidePopover, arrowEdge: .bottom) {
                    guidePopover
                }

                Button {
                    controller.refreshEnvironment()
                    controller.pushConfigToExtension()
                } label: {
                    Label(L("rightclick.action.refresh"), systemImage: "arrow.clockwise")
                }
                .softActionButtonStyle(.secondary)
            }
        }
        .onAppear {
            controller.refreshEnvironment()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.refreshEnvironment()
        }
    }

    // MARK: - 顶部提示条

    @ViewBuilder
    private var statusBannerCard: some View {
        if let message = controller.statusBanner, !message.isEmpty {
            let tint: Color = controller.statusBannerOK == false ? .red : (controller.statusBannerOK == true ? .green : .appAccent)
            let icon = controller.statusBannerOK == false ? "exclamationmark.triangle.fill" : (controller.statusBannerOK == true ? "checkmark.circle.fill" : "info.circle.fill")
            NoticeBanner(text: message, icon: icon, tint: tint) {
                controller.statusBanner = nil
                controller.statusBannerOK = nil
            }
        }
    }

    // MARK: - 总控与扩展状态卡片

    private var heroCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.appAccent.opacity(controller.config.isEnabled ? 0.16 : 0.08))
                            .frame(width: 48, height: 48)
                        Image(systemName: "cursorarrow.click.2")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(controller.config.isEnabled ? Color.appAccent : Color.secondary)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(L("rightclick.hero.title"))
                                .font(.title3.weight(.semibold))
                            extensionStatusPill
                        }
                        Text(heroDetailText)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 12)

                    Toggle("", isOn: Binding(
                        get: { controller.config.isEnabled },
                        set: { value in
                            controller.updateConfig { $0.isEnabled = value }
                        }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .accessibilityLabel(L("rightclick.hero.enable"))
                }

                Divider().opacity(0.35)

                HStack(spacing: 10) {
                    if !controller.extensionStatus.isEnabled {
                        Button {
                            controller.enableExtensionNow()
                        } label: {
                            Label(L("rightclick.action.enableExtension"), systemImage: "checkmark.seal")
                        }
                        .softActionButtonStyle(.prominent)
                        .disabled(!controller.extensionStatus.isBundled)
                    } else {
                        Button {
                            controller.restartFinder()
                        } label: {
                            Label(L("rightclick.action.restartFinder"), systemImage: "arrow.triangle.2.circlepath")
                        }
                        .softActionButtonStyle(.prominent)
                    }

                    Button {
                        controller.openFinderExtensionSettings()
                    } label: {
                        Label(L("rightclick.action.openExtensionSettings"), systemImage: "gearshape")
                    }
                    .softActionButtonStyle(.secondary)

                    if controller.extensionStatus.isEnabled {
                        Button {
                            controller.disableExtensionNow()
                        } label: {
                            Label(L("rightclick.action.disableExtension"), systemImage: "pause.circle")
                        }
                        .softActionButtonStyle(.secondary)
                    } else {
                        Button {
                            controller.restartFinder()
                        } label: {
                            Label(L("rightclick.action.restartFinder"), systemImage: "arrow.triangle.2.circlepath")
                        }
                        .softActionButtonStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    if !controller.cutPaths.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "scissors")
                                .foregroundStyle(.orange)
                            Text(L("rightclick.cutBuffer.badge", controller.cutPaths.count))
                                .font(.caption.weight(.medium))
                            Button(L("rightclick.cutBuffer.clear")) {
                                controller.clearCutBuffer()
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                }

                if !controller.extensionStatus.isBundled {
                    NoticeBanner(
                        text: L("rightclick.notice.runFromAppBundle"),
                        icon: "info.circle.fill",
                        tint: .orange
                    )
                }

                if let summary = controller.lastActionSummary, !summary.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                            .font(.caption)
                            .foregroundStyle(Color.appAccent)
                        Text(L("rightclick.lastAction", summary))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var extensionStatusPill: some View {
        let (label, tint): (String, Color) = {
            if !controller.extensionStatus.isBundled {
                return (L("rightclick.pill.unbundled"), .secondary)
            }
            if controller.extensionStatus.isEnabled {
                return (L("rightclick.pill.enabled"), .green)
            }
            if controller.extensionStatus.isRegistered {
                return (L("rightclick.pill.disabled"), .orange)
            }
            return (L("rightclick.pill.unregistered"), .orange)
        }()
        return Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
    }

    private var heroDetailText: String {
        let enabledCount = controller.config.enabledActions.count
        let templateCount = controller.config.templates.filter(\.isEnabled).count
        let appCount = controller.installedApps.filter(\.isEnabled).count
        return L("rightclick.hero.summary", enabledCount, templateCount, appCount)
    }

    // MARK: - 实时菜单排布与预览卡片（精致拟真 macOS 菜单）

    private var liveMenuPreviewCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                // 顶行：标题 + 透明磨砂胶囊排布选择器（融入玻璃底板，告别生硬纯白）
                HStack(alignment: .center, spacing: 12) {
                    Text(L("rightclick.layout.title"))
                        .font(.headline)
                    Spacer(minLength: 8)
                    CapsuleModePicker(
                        options: FinderRightClickLayoutMode.allCases,
                        selection: Binding(
                            get: { controller.config.layoutMode },
                            set: { mode in
                                controller.updateConfig { $0.layoutMode = mode }
                            }
                        ),
                        title: { $0.title }
                    )
                }

                // 单独一行的完整描述，绝不裁切
                Text(controller.config.layoutMode.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().opacity(0.35)

                // 左右两栏严格顶对齐
                HStack(alignment: .top, spacing: 20) {
                    // 左栏：磨砂透色 macOS 访达浮层菜单预览（支持切换普通目录 / .deb / .dylib / DEBIAN 目录）
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 6) {
                            Image(systemName: "macwindow")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(L("rightclick.preview.caption"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.leading, 4)

                        // 情境切换胶囊条：即时预览不同文件类型的右键效果
                        HStack(spacing: 3) {
                            ForEach(PreviewContext.allCases) { ctx in
                                let active = previewContext == ctx
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        previewContext = ctx
                                    }
                                } label: {
                                    Text(ctx.title)
                                        .font(.system(size: 11, weight: active ? .semibold : .regular))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .foregroundStyle(active ? Color.appAccent : .secondary)
                                        .insetSurfaceBackground(
                                            Capsule(),
                                            legacyFill: active ? Color.appAccent.opacity(0.15) : .clear,
                                            glassFill: AnyShapeStyle(active ? Color.appAccent.opacity(0.20) : Color.clear),
                                            stroke: active ? Color.appAccent.opacity(0.32) : nil
                                        )
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(3)
                        .insetSurfaceBackground(
                            Capsule(),
                            legacyFill: Color.primary.opacity(0.04),
                            glassFill: AnyShapeStyle(Color.primary.opacity(0.05)),
                            stroke: Color.primary.opacity(0.07)
                        )

                        let preview = previewMenuModel
                        previewMenuSheet(rows: preview.topRows, cornerRadius: 12, elevated: true)

                        if !preview.submenuRows.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Image(systemName: "arrow.turn.down.right")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    Text(L("rightclick.preview.submenuCaption", L("rightclick.ext.submenuTitle")))
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.leading, 6)
                                .padding(.top, 2)

                                previewMenuSheet(rows: preview.submenuRows, cornerRadius: 11, elevated: false)
                            }
                        }
                    }

                    // 右栏：严格对齐的 macOS 设置开关列表 + 工具栏提示
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(spacing: 0) {
                            settingsSwitchRow(
                                title: L("rightclick.option.showIcons"),
                                isOn: Binding(
                                    get: { controller.config.showIcons },
                                    set: { val in controller.updateConfig { $0.showIcons = val } }
                                )
                            )
                            Divider().opacity(0.35).padding(.horizontal, 12)
                            settingsSwitchRow(
                                title: L("rightclick.option.expandFileTools"),
                                isOn: Binding(
                                    get: { controller.config.expandFileTools },
                                    set: { val in controller.updateConfig { $0.expandFileTools = val } }
                                )
                            )
                            Divider().opacity(0.35).padding(.horizontal, 12)
                            settingsSwitchRow(
                                title: L("rightclick.option.showParentName"),
                                isOn: Binding(
                                    get: { controller.config.showParentNameInMenu },
                                    set: { val in controller.updateConfig { $0.showParentNameInMenu = val } }
                                )
                            )
                            Divider().opacity(0.35).padding(.horizontal, 12)
                            settingsSwitchRow(
                                title: L("rightclick.option.selectPreviousFolder"),
                                isOn: Binding(
                                    get: { controller.config.selectPreviousFolderOnGoParent },
                                    set: { val in controller.updateConfig { $0.selectPreviousFolderOnGoParent = val } }
                                )
                            )
                        }
                        .insetSurfaceBackground(
                            RoundedRectangle(cornerRadius: 10, style: .continuous),
                            legacyFill: Color.primary.opacity(0.035),
                            stroke: Color.primary.opacity(0.06)
                        )

                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "menubar.dock.rectangle")
                                .font(.callout)
                                .foregroundStyle(Color.appAccent)
                                .padding(.top, 1)
                            Text(L("rightclick.toolbarHint"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .insetSurfaceBackground(
                            RoundedRectangle(cornerRadius: 9, style: .continuous),
                            legacyFill: Color.appAccent.opacity(0.06)
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func settingsSwitchRow(title: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private enum PreviewIconKind {
        case goParent
        case newFile
        case terminal
        case editor
        case disassembler(String?)
        case pinned
        case brand
        case symbol(String, Color)
    }

    private struct PreviewRow: Identifiable {
        let id: String
        let title: String
        let icon: PreviewIconKind?
        let hasSubmenu: Bool
        let highlight: Bool
    }

    private struct PreviewMenuModel {
        let topRows: [PreviewRow]
        let submenuRows: [PreviewRow]
    }

    private func previewMenuSheet(rows: [PreviewRow], cornerRadius: CGFloat, elevated: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = colorScheme == .dark || sceneBackdrop.prefersDarkAppearance
        let decorative = sceneBackdrop.isDecorative && !reduceTransparency

        // 柔和半透明层级底板：透出主题玻璃色而不刺眼发白，暗色/亮色下都与右侧开关区浑然一体
        let legacyFill: Color = {
            if isDark {
                return Color.white.opacity(elevated ? 0.065 : 0.04)
            }
            return Color.primary.opacity(elevated ? 0.045 : 0.03)
        }()
        let glassTint: Color = {
            if isDark {
                return Color.white.opacity(elevated ? 0.075 : 0.045)
            }
            return decorative
                ? Color.white.opacity(elevated ? 0.24 : 0.14)
                : Color.primary.opacity(elevated ? 0.045 : 0.03)
        }()
        let borderGradient = LinearGradient(
            colors: isDark
                ? [Color.white.opacity(elevated ? 0.16 : 0.10), Color.white.opacity(0.05)]
                : [Color.white.opacity(elevated ? 0.62 : 0.42), Color.primary.opacity(elevated ? 0.10 : 0.07)],
            startPoint: .top,
            endPoint: .bottom
        )

        return VStack(alignment: .leading, spacing: elevated ? 2 : 1.5) {
            ForEach(rows, id: \.id) { row in
                previewRowView(row)
            }
        }
        .padding(7)
        .frame(width: 288, alignment: .leading)
        .insetSurfaceBackground(
            shape,
            legacyFill: legacyFill,
            glassFill: AnyShapeStyle(glassTint)
        )
        .overlay(shape.strokeBorder(borderGradient, lineWidth: 0.9))
        .shadow(color: Color.black.opacity(elevated ? (isDark ? 0.20 : 0.05) : 0.02), radius: elevated ? 8 : 4, y: elevated ? 3 : 1)
    }

    private func previewRowView(_ row: PreviewRow) -> some View {
        HStack(alignment: .center, spacing: 9) {
            if controller.config.showIcons {
                if let icon = row.icon {
                    previewIconView(icon, highlighted: row.highlight)
                        .frame(width: 18, height: 18, alignment: .center)
                } else {
                    Color.clear
                        .frame(width: 18, height: 18)
                }
            }
            Text(row.title)
                .font(.system(size: 12.5, weight: row.highlight ? .semibold : .regular))
                .foregroundStyle(row.highlight ? Color.white : Color.primary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if row.hasSubmenu {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(row.highlight ? Color.white.opacity(0.85) : Color.secondary.opacity(0.7))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if row.highlight {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.appAccent, Color.appAccent.opacity(0.86)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
        }
    }

    @ViewBuilder
    private func previewIconView(_ kind: PreviewIconKind, highlighted: Bool = false) -> some View {
        switch kind {
        case .goParent:
            if highlighted {
                softPreviewBadge(symbol: "arrow.up.to.line", tint: .white, highlighted: true)
            } else {
                ZStack(alignment: .bottomTrailing) {
                    Image(nsImage: NSWorkspace.shared.icon(for: .folder))
                        .resizable()
                        .frame(width: 17, height: 17)
                    Circle()
                        .fill(Color.appAccent)
                        .frame(width: 9, height: 9)
                        .overlay(
                            Image(systemName: "arrow.up")
                                .font(.system(size: 5.5, weight: .bold))
                                .foregroundStyle(.white)
                        )
                }
            }
        case .newFile:
            softPreviewBadge(symbol: "doc.badge.plus", tint: .green, highlighted: highlighted)
        case .terminal:
            if let term = controller.installedApps.first(where: { $0.kind == .terminal && $0.isEnabled }) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: term.appPath))
                    .resizable()
                    .frame(width: 16, height: 16)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: "/System/Applications/Utilities/Terminal.app"))
                    .resizable()
                    .frame(width: 16, height: 16)
            }
        case .editor:
            if let editor = controller.installedApps.first(where: { $0.kind == .editor && $0.isEnabled }) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: editor.appPath))
                    .resizable()
                    .frame(width: 16, height: 16)
            } else {
                softPreviewBadge(symbol: "chevron.left.forwardslash.chevron.right", tint: .indigo, highlighted: highlighted)
            }
        case .disassembler(let customPath):
            if let customPath, FileManager.default.fileExists(atPath: customPath) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: customPath))
                    .resizable()
                    .frame(width: 16, height: 16)
            } else if let tool = controller.installedApps.first(where: { $0.kind == .disassembler && $0.isEnabled }) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: tool.appPath))
                    .resizable()
                    .frame(width: 16, height: 16)
            } else {
                softPreviewBadge(symbol: "cpu", tint: .purple, highlighted: highlighted)
            }
        case .pinned:
            softPreviewBadge(symbol: "heart.fill", tint: Color(red: 0.96, green: 0.28, blue: 0.38), highlighted: highlighted)
        case .brand:
            Image(nsImage: appIcon.currentImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 16, height: 16)
        case .symbol(let name, let tint):
            softPreviewBadge(symbol: name, tint: tint, highlighted: highlighted)
        }
    }

    private func softPreviewBadge(symbol: String, tint: Color, highlighted: Bool = false) -> some View {
        let bg = highlighted ? Color.white.opacity(0.22) : tint.opacity(0.15)
        let stroke = highlighted ? Color.white.opacity(0.32) : tint.opacity(0.26)
        let fg = highlighted ? Color.white : tint
        return ZStack {
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .fill(bg)
                .overlay(
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .strokeBorder(stroke, lineWidth: 0.6)
                )
                .frame(width: 17, height: 17)
            Image(systemName: symbol)
                .font(.system(size: 9.2, weight: .semibold))
                .foregroundStyle(fg)
        }
    }

    private func previewIcon(for action: FinderRightClickActionID) -> PreviewIconKind {
        switch action {
        case .goParent: return .goParent
        case .ancestorBreadcrumbs: return .symbol("arrow.turn.left.up", .blue)
        case .pinnedFolders: return .pinned
        case .newFile: return .newFile
        case .clipboardTools: return .symbol("doc.on.clipboard.fill", .cyan)
        case .openTerminal: return .terminal
        case .openEditor: return .editor
        case .openDisassembler: return .disassembler(nil)
        case .debTools: return .symbol("shippingbox.fill", .orange)
        case .dylibTools: return .symbol("link", .orange)
        case .sendTo: return .symbol("paperplane.fill", .blue)
        case .copyTo: return .symbol("doc.on.doc.fill", .teal)
        case .folderOps: return .symbol("folder.badge.plus", .indigo)
        case .archiveTools: return .symbol("archivebox.fill", .brown)
        case .folderIcon: return .symbol("paintpalette.fill", .pink)
        case .copyPath: return .symbol("point.topleft.down.curvedto.point.bottomright.up", .teal)
        case .copyEscapedPath: return .symbol("curlybraces", .indigo)
        case .copyFilename: return .symbol("textformat", .blue)
        case .copyChecksum: return .symbol("checkmark.shield.fill", .purple)
        case .fileInfo: return .symbol("info.circle.fill", .blue)
        case .cutPaste: return .symbol("scissors", .orange)
        case .airDrop: return .symbol("airplayaudio", .blue)
        case .qrCode: return .symbol("qrcode", .primary)
        case .permanentDelete: return .symbol("trash.fill", .red)
        case .toggleFileHidden: return .symbol("eye.slash.fill", .secondary)
        case .toggleSystemHidden: return .symbol("eye.fill", .primary)
        case .cleanDSStore: return .symbol("sparkles", .orange)
        case .smartContextTools: return .symbol("wand.and.stars", .purple)
        }
    }

    private func previewRows(for action: FinderRightClickActionID, expanded: Bool) -> [PreviewRow] {
        let cfg = controller.config
        let showIcon = cfg.showsIcon(for: action)
        func iconOrNil(_ kind: PreviewIconKind) -> PreviewIconKind? {
            showIcon ? kind : nil
        }
        let enabledDisassemblers = controller.installedApps.filter { $0.kind == .disassembler && $0.isEnabled }

        switch action {
        case .openDisassembler:
            guard previewContext == .dylib else { return [] }
            guard !enabledDisassemblers.isEmpty else {
                return [
                    PreviewRow(
                        id: "re.placeholder",
                        title: L("rightclick.preview.noDisassembler"),
                        icon: iconOrNil(.symbol("cpu", .secondary)),
                        hasSubmenu: false,
                        highlight: false
                    )
                ]
            }
            if enabledDisassemblers.count == 1, let single = enabledDisassemblers.first {
                return [
                    PreviewRow(
                        id: "re.\(single.id)",
                        title: String(format: L("rightclick.ext.openDisassemblerIn"), single.name),
                        icon: iconOrNil(.disassembler(single.appPath)),
                        hasSubmenu: false,
                        highlight: false
                    )
                ]
            }
            if expanded && enabledDisassemblers.count <= 4 {
                return enabledDisassemblers.map { app in
                    PreviewRow(
                        id: "re.\(app.id)",
                        title: String(format: L("rightclick.ext.openDisassemblerIn"), app.name),
                        icon: iconOrNil(.disassembler(app.appPath)),
                        hasSubmenu: false,
                        highlight: false
                    )
                }
            }
            return [
                PreviewRow(
                    id: "re.group",
                    title: L("rightclick.ext.openDisassembler"),
                    icon: iconOrNil(.disassembler(enabledDisassemblers.first?.appPath)),
                    hasSubmenu: true,
                    highlight: false
                )
            ]

        case .debTools:
            switch previewContext {
            case .deb:
                if expanded {
                    return [
                        PreviewRow(id: "deb.dylibs", title: L("rightclick.ext.debExtractDylibs"), icon: iconOrNil(.symbol("tray.and.arrow.down.fill", .blue)), hasSubmenu: false, highlight: false),
                        PreviewRow(id: "deb.payloads", title: L("rightclick.ext.debExtractPayloads"), icon: iconOrNil(.symbol("folder.badge.plus", .green)), hasSubmenu: false, highlight: false),
                        PreviewRow(id: "deb.full", title: L("rightclick.ext.debExtractFull"), icon: iconOrNil(.symbol("archivebox.fill", .teal)), hasSubmenu: false, highlight: false),
                        PreviewRow(id: "deb.inspect", title: L("rightclick.ext.inspectDEB"), icon: iconOrNil(.symbol("shippingbox.fill", .orange)), hasSubmenu: false, highlight: false),
                        PreviewRow(id: "deb.convert", title: L("rightclick.ext.debConvertLayout"), icon: iconOrNil(.symbol("arrow.triangle.2.circlepath", .purple)), hasSubmenu: false, highlight: false)
                    ]
                }
                return [PreviewRow(id: "deb.group", title: L("rightclick.ext.debTools"), icon: iconOrNil(.symbol("shippingbox.fill", .orange)), hasSubmenu: true, highlight: false)]
            case .debFolder:
                if expanded {
                    return [
                        PreviewRow(id: "deb.repack", title: L("rightclick.ext.debRepackFolder"), icon: iconOrNil(.symbol("shippingbox.fill", .orange)), hasSubmenu: false, highlight: false),
                        PreviewRow(id: "deb.repackApp", title: L("rightclick.ext.debRepackInApp"), icon: iconOrNil(.symbol("wrench.and.screwdriver.fill", .blue)), hasSubmenu: false, highlight: false)
                    ]
                }
                return [PreviewRow(id: "deb.group", title: L("rightclick.ext.debTools"), icon: iconOrNil(.symbol("shippingbox.fill", .orange)), hasSubmenu: true, highlight: false)]
            default:
                return []
            }

        case .dylibTools:
            guard previewContext == .dylib else { return [] }
            if expanded {
                return [
                    PreviewRow(id: "dylib.inspect", title: L("rightclick.ext.inspectDylib"), icon: iconOrNil(.symbol("link", .orange)), hasSubmenu: false, highlight: false),
                    PreviewRow(id: "dylib.pack", title: L("rightclick.ext.packDylibAsDeb"), icon: iconOrNil(.symbol("shippingbox.fill", .blue)), hasSubmenu: false, highlight: false),
                    PreviewRow(id: "dylib.resign", title: L("rightclick.ext.adhocResign"), icon: iconOrNil(.symbol("checkmark.seal.fill", .green)), hasSubmenu: false, highlight: false),
                    PreviewRow(id: "dylib.macho", title: L("rightclick.ext.inspectMachO"), icon: iconOrNil(.symbol("cpu.fill", .purple)), hasSubmenu: false, highlight: false)
                ]
            }
            return [PreviewRow(id: "dylib.group", title: L("rightclick.ext.dylibTools"), icon: iconOrNil(.symbol("link", .orange)), hasSubmenu: true, highlight: false)]

        case .folderIcon:
            guard previewContext == .folder || previewContext == .debFolder else { return [] }
            return [PreviewRow(id: action.rawValue, title: action.title, icon: iconOrNil(previewIcon(for: action)), hasSubmenu: true, highlight: false)]

        case .smartContextTools:
            if previewContext == .deb { return [] }
            let title = previewContext == .dylib ? L("rightclick.ext.clearQuarantine") : L("rightclick.ext.smartTools")
            return [PreviewRow(id: "smart", title: title, icon: iconOrNil(previewIcon(for: action)), hasSubmenu: previewContext != .dylib, highlight: false)]

        case .goParent:
            let title = cfg.showParentNameInMenu
                ? String(format: L("rightclick.ext.goParentNamed"), "Documents")
                : L("rightclick.ext.goParent")
            return [PreviewRow(id: action.rawValue, title: title, icon: iconOrNil(.goParent), hasSubmenu: false, highlight: false)]

        default:
            let hasSub = [
                .ancestorBreadcrumbs, .pinnedFolders, .newFile,
                .openTerminal, .openEditor, .sendTo, .copyTo,
                .folderOps, .archiveTools, .folderIcon, .copyChecksum
            ].contains(action)
            return [PreviewRow(id: action.rawValue, title: action.title, icon: iconOrNil(previewIcon(for: action)), hasSubmenu: hasSub, highlight: false)]
        }
    }

    private var previewMenuModel: PreviewMenuModel {
        let cfg = controller.config
        let enabled = cfg.orderedActions.filter { cfg.isActionEnabled($0) }
        guard !enabled.isEmpty else {
            return PreviewMenuModel(
                topRows: [PreviewRow(id: "empty", title: L("rightclick.preview.empty"), icon: .symbol("minus.circle", .secondary), hasSubmenu: false, highlight: false)],
                submenuRows: []
            )
        }

        func buildRowList(from actions: [FinderRightClickActionID], hoistContextual: Bool, limit: Int) -> [PreviewRow] {
            var rows: [PreviewRow] = []
            let expand = cfg.expandFileTools

            if hoistContextual && expand {
                let contextual = actions.filter(\.isContextualFileTool)
                let regular = actions.filter { !$0.isContextualFileTool }
                for act in contextual {
                    rows.append(contentsOf: previewRows(for: act, expanded: true))
                }
                for act in regular {
                    rows.append(contentsOf: previewRows(for: act, expanded: false))
                }
            } else {
                for act in actions {
                    rows.append(contentsOf: previewRows(for: act, expanded: expand && act.isContextualFileTool))
                }
            }

            if rows.count > limit {
                let overflow = rows.count - limit
                rows = Array(rows.prefix(limit)) + [
                    PreviewRow(id: "more.\(limit)", title: L("rightclick.preview.moreCount", overflow), icon: .symbol("ellipsis", .secondary), hasSubmenu: false, highlight: false)
                ]
            }
            return rows
        }

        func highlightFirst(_ rows: [PreviewRow]) -> [PreviewRow] {
            var copy = rows
            if let idx = copy.indices.first {
                let r = copy[idx]
                copy[idx] = PreviewRow(id: r.id, title: r.title, icon: r.icon, hasSubmenu: r.hasSubmenu, highlight: true)
            }
            return copy
        }

        switch cfg.layoutMode {
        case .submenu:
            let subRows = buildRowList(from: enabled, hoistContextual: true, limit: 7)
            let root = PreviewRow(
                id: "sub.root",
                title: "\(L("rightclick.ext.submenuTitle")) (\(enabled.count))",
                icon: .brand,
                hasSubmenu: true,
                highlight: true
            )
            return PreviewMenuModel(topRows: [root], submenuRows: subRows)

        case .flat:
            let rows = highlightFirst(buildRowList(from: enabled, hoistContextual: false, limit: 9))
            return PreviewMenuModel(topRows: rows, submenuRows: [])

        case .hybrid:
            let topActions = enabled.filter { cfg.isTopLevel($0) }
            let subActions = enabled.filter { !cfg.isTopLevel($0) }
            var topRows = buildRowList(from: topActions, hoistContextual: false, limit: 8)
            if !subActions.isEmpty {
                topRows.append(PreviewRow(
                    id: "sub.hybrid",
                    title: "\(L("rightclick.ext.submenuTitle")) (\(subActions.count))",
                    icon: .brand,
                    hasSubmenu: true,
                    highlight: false
                ))
            }
            let subRows = subActions.isEmpty ? [] : buildRowList(from: subActions, hoistContextual: true, limit: 6)
            return PreviewMenuModel(topRows: highlightFirst(topRows), submenuRows: subRows)
        }
    }

    // MARK: - 分组标签切换

    private var sectionPicker: some View {
        CapsuleModePicker(
            options: SectionTab.allCases,
            selection: $selectedTab,
            title: { $0.title },
            systemImage: { $0.icon }
        )
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch selectedTab {
        case .menuAndParent:
            parentNavigationEnhancementCard
            actionCatalogCard
        case .templates:
            templatesCard
        case .apps:
            terminalsAndEditorsCard
        case .foldersAndScope:
            pinnedFoldersCard
            monitorScopeAndMaintenanceCard
        }
    }

    // MARK: - Tab 1: 返回上一级增强 + 动作开关编排

    private var parentNavigationEnhancementCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.blue.opacity(0.14))
                            .frame(width: 32, height: 32)
                        Image(systemName: "arrow.up.to.line")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.blue)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("rightclick.parentCard.title"))
                            .font(.headline)
                        Text(L("rightclick.parentCard.subtitle"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                Divider().opacity(0.35)

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(L("rightclick.backspace.title"))
                                .font(.callout.weight(.medium))
                            Text("⌫")
                                .font(.caption2.monospaced().weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                        }
                        Text(L("rightclick.backspace.detail"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    if !controller.accessibilityTrusted {
                        Button(L("rightclick.backspace.grantAccessibility")) {
                            controller.requestAccessibilityPermission()
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                    }

                    Toggle("", isOn: Binding(
                        get: { controller.config.enableBackspaceToParent },
                        set: { value in
                            if value && !controller.accessibilityTrusted {
                                controller.requestAccessibilityPermission()
                            }
                            controller.updateConfig { $0.enableBackspaceToParent = value }
                        }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                }

                Divider().opacity(0.35)

                HStack(alignment: .center, spacing: 10) {
                    Button {
                        controller.openAutomationSettings()
                    } label: {
                        Label(L("rightclick.action.openAutomation"), systemImage: "hand.raised")
                    }
                    .softActionButtonStyle(.secondary)
                    .controlSize(.small)

                    Text(L("rightclick.automation.hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var actionCatalogCard: some View {
        let ordered = controller.config.orderedActions
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("rightclick.actions.title"))
                            .font(.headline)
                        Text(L("rightclick.actions.subtitle"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        Button(L("rightclick.preset.allFlat")) {
                            controller.applyLayoutPreset(.flat)
                        }
                        .softActionButtonStyle(controller.config.layoutMode == .flat ? .prominent : .secondary)
                        .controlSize(.small)

                        Button(L("rightclick.preset.recommendedHybrid")) {
                            controller.applyLayoutPreset(.hybrid)
                        }
                        .softActionButtonStyle(controller.config.layoutMode == .hybrid ? .prominent : .secondary)
                        .controlSize(.small)

                        Button(L("rightclick.preset.allSubmenu")) {
                            controller.applyLayoutPreset(.submenu)
                        }
                        .softActionButtonStyle(controller.config.layoutMode == .submenu ? .prominent : .secondary)
                        .controlSize(.small)
                    }
                }

                Divider().opacity(0.35)

                VStack(spacing: 6) {
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { idx, action in
                        let enabled = controller.config.isActionEnabled(action)
                        let isTop = controller.config.effectiveIsTopLevel(action)
                        let iconVisible = controller.config.showsIcon(for: action)
                        let iconHiddenByItem = controller.config.isActionIconHidden(action)
                        HStack(alignment: .center, spacing: 10) {
                            ZStack {
                                previewIconView(previewIcon(for: action))
                                    .opacity(enabled ? (iconVisible ? 1.0 : 0.28) : 0.35)
                                if enabled && !iconVisible {
                                    Image(systemName: "line.diagonal")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 24, height: 24)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(action.title)
                                        .font(.callout.weight(.medium))
                                    if action.isContextualFileTool {
                                        Text(L("rightclick.actions.contextBadge"))
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(Color.appAccent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Color.appAccent.opacity(0.12), in: Capsule())
                                    }
                                }
                                Text(action.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            Spacer(minLength: 8)

                            // 逐项控制该菜单项是否显示图标（受总开关联动）
                            if enabled {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.14)) {
                                        controller.toggleActionIcon(action)
                                    }
                                } label: {
                                    Image(systemName: iconVisible ? "photo" : "eye.slash")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(
                                            !controller.config.showIcons
                                                ? Color.secondary.opacity(0.45)
                                                : (iconHiddenByItem ? Color.secondary : Color.appAccent)
                                        )
                                        .frame(width: 24, height: 22)
                                        .insetSurfaceBackground(
                                            Capsule(),
                                            legacyFill: iconVisible ? Color.appAccent.opacity(0.12) : Color.primary.opacity(0.045),
                                            glassFill: AnyShapeStyle(iconVisible ? Color.appAccent.opacity(0.16) : Color.primary.opacity(0.055)),
                                            stroke: iconVisible ? Color.appAccent.opacity(0.28) : Color.primary.opacity(0.08)
                                        )
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(!controller.config.showIcons)
                                .help(
                                    !controller.config.showIcons
                                        ? L("rightclick.actions.iconDisabledByGlobal")
                                        : (iconHiddenByItem ? L("rightclick.actions.iconShow") : L("rightclick.actions.iconHide"))
                                )
                                .accessibilityLabel(
                                    iconHiddenByItem ? L("rightclick.actions.iconShow") : L("rightclick.actions.iconHide")
                                )
                            }

                            // 任意模式下都能逐项切换「平铺 / 收进小助手」，自动平滑切入混合排布
                            if enabled {
                                HStack(spacing: 2) {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.14)) {
                                            controller.setActionPlacement(action, topLevel: true)
                                        }
                                    } label: {
                                        Text(L("rightclick.actions.topLevel"))
                                            .font(.caption2.weight(isTop ? .semibold : .regular))
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 3.5)
                                            .foregroundStyle(isTop ? Color.appAccent : Color.secondary)
                                            .insetSurfaceBackground(
                                                Capsule(),
                                                legacyFill: isTop ? Color.appAccent.opacity(0.15) : .clear,
                                                glassFill: AnyShapeStyle(isTop ? Color.appAccent.opacity(0.20) : Color.clear),
                                                stroke: isTop ? Color.appAccent.opacity(0.32) : nil
                                            )
                                            .contentShape(Capsule())
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        withAnimation(.easeInOut(duration: 0.14)) {
                                            controller.setActionPlacement(action, topLevel: false)
                                        }
                                    } label: {
                                        Text(L("rightclick.actions.inSubmenu"))
                                            .font(.caption2.weight(!isTop ? .semibold : .regular))
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 3.5)
                                            .foregroundStyle(!isTop ? Color.appAccent : Color.secondary)
                                            .insetSurfaceBackground(
                                                Capsule(),
                                                legacyFill: !isTop ? Color.appAccent.opacity(0.15) : .clear,
                                                glassFill: AnyShapeStyle(!isTop ? Color.appAccent.opacity(0.20) : Color.clear),
                                                stroke: !isTop ? Color.appAccent.opacity(0.32) : nil
                                            )
                                            .contentShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(2.5)
                                .insetSurfaceBackground(
                                    Capsule(),
                                    legacyFill: Color.primary.opacity(0.045),
                                    glassFill: AnyShapeStyle(Color.primary.opacity(0.055)),
                                    stroke: Color.primary.opacity(0.08)
                                )
                                .help(L("rightclick.actions.pinHint"))
                            }

                            HStack(spacing: 2) {
                                Button {
                                    controller.moveAction(action, offset: -1)
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.caption2.weight(.semibold))
                                        .frame(width: 20, height: 20)
                                }
                                .buttonStyle(.borderless)
                                .disabled(idx == 0)

                                Button {
                                    controller.moveAction(action, offset: 1)
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.caption2.weight(.semibold))
                                        .frame(width: 20, height: 20)
                                }
                                .buttonStyle(.borderless)
                                .disabled(idx + 1 == ordered.count)
                            }

                            Toggle("", isOn: Binding(
                                get: { enabled },
                                set: { val in
                                    controller.updateConfig { $0.setAction(action, enabled: val) }
                                }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .insetSurfaceBackground(
                            RoundedRectangle(cornerRadius: 8, style: .continuous),
                            legacyFill: Color.primary.opacity(0.03)
                        )
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: 新建文件模板

    private var templatesCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("rightclick.templates.title"))
                            .font(.headline)
                        Text(L("rightclick.templates.subtitle"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button {
                        pickCustomTemplateFile()
                    } label: {
                        Label(L("rightclick.templates.import"), systemImage: "plus")
                    }
                    .softActionButtonStyle(.prominent)

                    Button {
                        controller.openCustomTemplatesFolder()
                    } label: {
                        Label(L("rightclick.templates.openFolder"), systemImage: "folder")
                    }
                    .softActionButtonStyle(.secondary)
                }

                VStack(spacing: 0) {
                    settingsSwitchRow(
                        title: L("rightclick.templates.revealAfter"),
                        isOn: Binding(
                            get: { controller.config.revealAfterCreate },
                            set: { val in controller.updateConfig { $0.revealAfterCreate = val } }
                        )
                    )
                    Divider().opacity(0.35).padding(.horizontal, 12)
                    settingsSwitchRow(
                        title: L("rightclick.templates.openAfter"),
                        isOn: Binding(
                            get: { controller.config.openAfterCreate },
                            set: { val in controller.updateConfig { $0.openAfterCreate = val } }
                        )
                    )
                }
                .insetSurfaceBackground(
                    RoundedRectangle(cornerRadius: 9, style: .continuous),
                    legacyFill: Color.primary.opacity(0.035),
                    stroke: Color.primary.opacity(0.06)
                )

                Divider().opacity(0.35)

                ForEach(FinderTemplateCategory.allCases, id: \.self) { category in
                    let group = controller.config.templates.filter { $0.category == category }
                    if !group.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(category.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 10)], spacing: 10) {
                                ForEach(group) { template in
                                    templateTile(template)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func templateBadgeStyle(for ext: String) -> (label: String, bg: Color) {
        switch ext.lowercased() {
        case "docx": return ("W", Color(red: 0.14, green: 0.43, blue: 0.86))
        case "xlsx": return ("X", Color(red: 0.14, green: 0.62, blue: 0.36))
        case "pptx": return ("P", Color(red: 0.88, green: 0.34, blue: 0.18))
        case "txt": return ("TXT", .gray)
        case "rtf": return ("RTF", .teal)
        case "md": return ("MD", .indigo)
        case "json": return ("{}", .orange)
        case "xml": return ("<>", .cyan)
        case "yaml", "yml": return ("YML", .pink)
        case "sh": return (">_", Color(red: 0.20, green: 0.23, blue: 0.27))
        case "py": return ("PY", .blue)
        case "swift": return ("SW", Color(red: 0.94, green: 0.32, blue: 0.20))
        case "html": return ("HTM", .orange)
        case "css": return ("CSS", .blue)
        case "js": return ("JS", .yellow)
        case "ts": return ("TS", .blue)
        case "csv": return ("CSV", .green)
        default: return (ext.isEmpty ? "F" : String(ext.prefix(3)).uppercased(), .secondary)
        }
    }

    private func templateTile(_ template: FinderFileTemplate) -> some View {
        let badge = templateBadgeStyle(for: template.fileExtension)
        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(badge.bg)
                    .frame(width: 28, height: 28)
                Text(badge.label)
                    .font(.system(size: badge.label.count >= 3 ? 8.5 : 10.5, weight: .heavy, design: .monospaced))
                    .foregroundStyle(template.fileExtension.lowercased() == "js" ? Color.black : Color.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(template.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(template.displayBadge)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(
                get: { template.isEnabled },
                set: { enabled in
                    controller.updateConfig { cfg in
                        if let idx = cfg.templates.firstIndex(where: { $0.id == template.id }) {
                            cfg.templates[idx].isEnabled = enabled
                        }
                    }
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(minHeight: 50)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 8, style: .continuous),
            legacyFill: template.isEnabled ? Color.appAccent.opacity(0.08) : Color.primary.opacity(0.03)
        )
    }

    // MARK: - Tab 3: 终端、编辑器与逆向工具

    private var terminalsAndEditorsCard: some View {
        VStack(spacing: 16) {
            externalAppGroupCard(
                title: L("rightclick.apps.disassemblersTitle"),
                subtitle: L("rightclick.apps.disassemblersSubtitle"),
                kind: .disassembler
            )
            externalAppGroupCard(
                title: L("rightclick.apps.terminalsTitle"),
                subtitle: L("rightclick.apps.terminalsSubtitle"),
                kind: .terminal
            )
            externalAppGroupCard(
                title: L("rightclick.apps.editorsTitle"),
                subtitle: L("rightclick.apps.editorsSubtitle"),
                kind: .editor
            )
        }
    }

    private func externalAppGroupCard(title: String, subtitle: String, kind: FinderExternalAppKind) -> some View {
        let apps = controller.installedApps.filter { $0.kind == kind }
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button {
                        pickCustomApp(kind: kind)
                    } label: {
                        Label(L("rightclick.apps.addCustom"), systemImage: "plus")
                    }
                    .softActionButtonStyle(.secondary)
                }

                if apps.isEmpty {
                    Text(L("rightclick.apps.noneDetected"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 6) {
                        ForEach(apps) { app in
                            HStack(alignment: .center, spacing: 10) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.appPath))
                                    .resizable()
                                    .frame(width: 26, height: 26)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name).font(.callout.weight(.medium))
                                    Text(app.appPath)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer(minLength: 8)

                                if app.isCustom {
                                    Button(role: .destructive) {
                                        controller.removeCustomApp(app)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.borderless)
                                }

                                Toggle("", isOn: Binding(
                                    get: { app.isEnabled },
                                    set: { val in controller.toggleExternalApp(app, enabled: val) }
                                ))
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .labelsHidden()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .insetSurfaceBackground(
                                RoundedRectangle(cornerRadius: 8, style: .continuous),
                                legacyFill: Color.primary.opacity(0.03)
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: 常用目录与监听范围

    private var pinnedFoldersCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("rightclick.pins.title"))
                            .font(.headline)
                        Text(L("rightclick.pins.subtitle"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button {
                        pickFolder { url in
                            controller.addPinnedFolder(at: url)
                        }
                    } label: {
                        Label(L("rightclick.pins.add"), systemImage: "folder.badge.plus")
                    }
                    .softActionButtonStyle(.prominent)
                }

                settingsSwitchRow(
                    title: L("rightclick.pins.openNewWindow"),
                    isOn: Binding(
                        get: { controller.config.openPinnedInNewTab },
                        set: { val in controller.updateConfig { $0.openPinnedInNewTab = val } }
                    )
                )
                .insetSurfaceBackground(
                    RoundedRectangle(cornerRadius: 9, style: .continuous),
                    legacyFill: Color.primary.opacity(0.035),
                    stroke: Color.primary.opacity(0.06)
                )

                if controller.config.pinnedFolders.isEmpty {
                    Text(L("rightclick.pins.empty"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(controller.config.pinnedFolders.enumerated()), id: \.element.id) { idx, pin in
                            HStack(alignment: .center, spacing: 10) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: pin.path))
                                    .resizable()
                                    .frame(width: 24, height: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pin.name).font(.callout.weight(.medium))
                                    Text(pin.path)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer(minLength: 8)
                                HStack(spacing: 6) {
                                    Button {
                                        controller.movePinnedFolder(id: pin.id, offset: -1)
                                    } label: {
                                        Image(systemName: "chevron.up")
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(idx == 0)

                                    Button {
                                        controller.movePinnedFolder(id: pin.id, offset: 1)
                                    } label: {
                                        Image(systemName: "chevron.down")
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(idx + 1 == controller.config.pinnedFolders.count)

                                    Button(role: .destructive) {
                                        controller.removePinnedFolder(id: pin.id)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .insetSurfaceBackground(
                                RoundedRectangle(cornerRadius: 8, style: .continuous),
                                legacyFill: Color.primary.opacity(0.03)
                            )
                        }
                    }
                }
            }
        }
    }

    private var monitorScopeAndMaintenanceCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("rightclick.scope.title"))
                        .font(.headline)
                    Text(controller.config.monitorScope.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                CapsuleModePicker(
                    options: FinderMonitorScope.allCases,
                    selection: Binding(
                        get: { controller.config.monitorScope },
                        set: { scope in controller.updateConfig { $0.monitorScope = scope } }
                    ),
                    title: { $0.title }
                )

                if controller.config.monitorScope == .customFolders {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(L("rightclick.scope.customList"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                pickFolder { url in
                                    controller.addCustomMonitoredFolder(at: url)
                                }
                            } label: {
                                Label(L("rightclick.scope.addFolder"), systemImage: "plus")
                            }
                            .softActionButtonStyle(.secondary)
                        }

                        if controller.config.customMonitoredFolders.isEmpty {
                            Text(L("rightclick.scope.customEmpty"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(controller.config.customMonitoredFolders, id: \.self) { path in
                                HStack {
                                    Text(path)
                                        .font(.caption.monospaced())
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Button(role: .destructive) {
                                        controller.removeCustomMonitoredFolder(path)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .insetSurfaceBackground(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous),
                                    legacyFill: Color.primary.opacity(0.03)
                                )
                            }
                        }
                    }
                }

                Divider().opacity(0.35)

                HStack {
                    Button(role: .destructive) {
                        controller.resetDefaults()
                    } label: {
                        Label(L("rightclick.action.resetDefaults"), systemImage: "arrow.counterclockwise")
                    }
                    .softActionButtonStyle(.secondary)

                    Spacer()
                }
            }
        }
    }

    // MARK: - 引导气泡

    private var guidePopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("rightclick.guide.title"))
                .font(.headline)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Label(L("rightclick.guide.step1"), systemImage: "1.circle.fill")
                Label(L("rightclick.guide.step2"), systemImage: "2.circle.fill")
                Label(L("rightclick.guide.step3"), systemImage: "3.circle.fill")
                Label(L("rightclick.guide.step4"), systemImage: "4.circle.fill")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 360)
    }

    // MARK: - 文件/应用选择器

    private func pickFolder(onPick: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            onPick(url)
        }
    }

    private func pickCustomTemplateFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            controller.importCustomTemplate(from: url)
        }
    }

    private func pickCustomApp(kind: FinderExternalAppKind) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url {
            controller.addCustomApp(at: url, kind: kind)
        }
    }
}
