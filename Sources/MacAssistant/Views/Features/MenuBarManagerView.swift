import AppKit
import MacAssistantKit
import SwiftUI

struct MenuBarManagerView: View {
    @ObservedObject private var manager = MenuBarManagerController.shared
    @State private var searchQuery = ""
    @State private var selectedZone: MenuBarZone = .visible
    @State private var showQuickStart = false
    @State private var hoveredItemID: String?

    var body: some View {
        FeatureScaffold(
            title: SidebarItem.menuBarManager.title,
            subtitle: L("menubar.subtitle")
        ) {
            statusBannerCard
            alertBanners
            heroCard
            organizerCard
            behaviorCard
            appearanceAndSpacingCard
            maintenanceCard
        } trailing: {
            HStack(spacing: 8) {
                Button {
                    showQuickStart.toggle()
                } label: {
                    Image(systemName: showQuickStart ? "lightbulb.fill" : "lightbulb")
                        .foregroundStyle(.orange)
                }
                .softActionButtonStyle(.secondary)
                .help(L("menubar.guide.title"))
                .accessibilityLabel(L("menubar.guide.title"))
                .popover(isPresented: $showQuickStart, arrowEdge: .bottom) {
                    quickStartPopover
                }

                Button {
                    manager.refreshItems()
                } label: {
                    Label(L("menubar.action.refresh"), systemImage: "arrow.clockwise")
                }
                .softActionButtonStyle(.secondary)
                .disabled(manager.isScanning || manager.isMovingItem)
            }
        }
        .onAppear {
            manager.refreshItems()
        }
        .onChange(of: manager.config.enableAlwaysHiddenSection) { enabled in
            if !enabled && selectedZone == .alwaysHidden {
                selectedZone = .hidden
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            manager.refreshEnvironment()
            manager.refreshItems()
        }
    }

    // MARK: - 状态提示条

    @ViewBuilder
    private var statusBannerCard: some View {
        if let message = manager.statusBanner, !message.isEmpty {
            let tint: Color = manager.statusBannerOK == false ? .red : (manager.statusBannerOK == true ? .green : .appAccent)
            let icon = manager.statusBannerOK == false ? "exclamationmark.triangle.fill" : (manager.statusBannerOK == true ? "checkmark.circle.fill" : "info.circle.fill")
            NoticeBanner(text: message, icon: icon, tint: tint) {
                manager.statusBanner = nil
                manager.statusBannerOK = nil
            } accessory: {
                if manager.isMovingItem {
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    // MARK: - 智能告警（系统菜单栏屏蔽 / 分隔符乱序 / 同类工具冲突 / 刘海屏优化建议）

    @ViewBuilder
    private var alertBanners: some View {
        if manager.systemMenuBarBlocked {
            Card {
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.orange.opacity(0.14))
                            .frame(width: 36, height: 36)
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("menubar.alert.systemBlocked.title"))
                            .font(.callout.weight(.semibold))
                        Text(L("menubar.alert.systemBlocked.detail"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 10)
                    Button(L("menubar.alert.systemBlocked.action")) {
                        manager.openSystemMenuBarSettings()
                    }
                    .softActionButtonStyle(.prominent)
                    .controlSize(.small)
                }
            }
        }

        if manager.dividersOutOfOrder && !manager.systemMenuBarBlocked {
            Card {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title3)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("menubar.alert.outOfOrder.title"))
                            .font(.callout.weight(.semibold))
                        Text(L("menubar.alert.outOfOrder.detail"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button(L("menubar.action.resetDividers")) {
                        manager.resetDividerPositions()
                    }
                    .softActionButtonStyle(.prominent)
                    .controlSize(.small)
                }
            }
        }

        if !manager.conflictApps.isEmpty {
            let names = manager.conflictApps.map(\.displayName).joined(separator: "、")
            Card {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "info.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("menubar.alert.conflict.title", names))
                            .font(.callout.weight(.semibold))
                        Text(L("menubar.alert.conflict.detail"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }

        if manager.hasNotch && manager.config.revealMode != .floatingBar && manager.spacingState.matchedPreset != .compact {
            Card {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "laptopcomputer")
                        .font(.title3)
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("menubar.alert.notch.title"))
                            .font(.callout.weight(.semibold))
                        Text(L("menubar.alert.notch.detail"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 8) {
                        Button(L("menubar.alert.notch.useShelf")) {
                            manager.config.revealMode = .floatingBar
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)

                        Button(L("menubar.alert.notch.useCompact")) {
                            manager.applySpacingPreset(.compact)
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - 顶部总控与菜单栏模拟预览

    private var heroCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(manager.isEnabled ? Color.appAccent.opacity(0.14) : Color.primary.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(
                                        manager.isEnabled ? Color.appAccent.opacity(0.24) : Color.primary.opacity(0.08),
                                        lineWidth: 0.75
                                    )
                            )
                            .frame(width: 44, height: 44)
                        Image(systemName: manager.config.toggleIconStyle.symbolName(expanded: manager.revealState != .collapsed))
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(manager.isEnabled ? Color.appAccent : Color.secondary)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(L("menubar.hero.title"))
                                .font(.headline)
                            statePill
                        }
                        Text(heroSummaryText)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 12)

                    Toggle("", isOn: Binding(
                        get: { manager.config.isEnabled },
                        set: { manager.setEnabled($0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .accessibilityLabel(L("menubar.hero.enable"))
                    .accessibilityIdentifier("menubarmanager.enabled")
                }

                menuBarPreviewStrip

                if manager.isEnabled {
                    HStack(spacing: 10) {
                        Button {
                            if manager.revealState == .collapsed {
                                manager.expand(includeAlwaysHidden: false)
                            } else {
                                manager.collapse()
                            }
                        } label: {
                            Label(
                                manager.revealState == .collapsed
                                    ? L("menubar.action.expandNow")
                                    : L("menubar.action.collapseNow"),
                                systemImage: manager.revealState == .collapsed
                                    ? "arrow.left.to.line"
                                    : "arrow.right.to.line"
                            )
                        }
                        .softActionButtonStyle(.prominent)

                        Button {
                            manager.toggleShelf()
                        } label: {
                            Label(L("menubar.action.openShelf"), systemImage: "macwindow.on.rectangle")
                        }
                        .softActionButtonStyle(.secondary)

                        if manager.config.enableAlwaysHiddenSection {
                            Button {
                                manager.toggleReveal(includeAlwaysHidden: true)
                            } label: {
                                Label(
                                    manager.revealState == .expandedAll
                                        ? L("menubar.menu.hideAlwaysHidden")
                                        : L("menubar.menu.showAlwaysHidden"),
                                    systemImage: "archivebox"
                                )
                            }
                            .softActionButtonStyle(.secondary)
                        }

                        Spacer()

                        if manager.config.globalHotkeyEnabled {
                            Text("⌥⌘B")
                                .font(.caption.monospaced().weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color.primary.opacity(0.04))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                                        )
                                )
                        }
                    }
                }
            }
        }
    }

    private var statePill: some View {
        let (label, tint): (String, Color) = {
            if !manager.isEnabled {
                return (L("menubar.state.off"), .secondary)
            }
            switch manager.revealState {
            case .collapsed: return (L("menubar.state.collapsed"), .green)
            case .expanded: return (L("menubar.state.expanded"), .blue)
            case .expandedAll: return (L("menubar.state.expandedAll"), .orange)
            }
        }()
        return Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.14), in: Capsule())
    }

    private var heroSummaryText: String {
        if !manager.isEnabled {
            return L("menubar.hero.offDetail")
        }
        return L("menubar.hero.counts", manager.visibleCount, manager.hiddenCount)
    }

    /// 轻量模拟顶部菜单栏分区结构（无厚重灰块），让规则一目了然。
    private var menuBarPreviewStrip: some View {
        let isExpanded = manager.revealState != .collapsed
        let showAlways = manager.config.enableAlwaysHiddenSection
        let hiddenItemsCount = manager.items(in: .hidden).count
        let alwaysCount = manager.items(in: .alwaysHidden).count
        let visibleItemsCount = manager.items(in: .visible).count

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if showAlways {
                    previewZoneChip(
                        title: MenuBarZone.alwaysHidden.title,
                        count: manager.accessibilityTrusted ? alwaysCount : nil,
                        active: manager.isEnabled && manager.revealState == .expandedAll,
                        tint: .purple
                    )
                    Text(manager.config.dividerStyle.alwaysHiddenGlyph)
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(.tertiary)
                }

                previewZoneChip(
                    title: MenuBarZone.hidden.title,
                    count: manager.accessibilityTrusted ? hiddenItemsCount : (manager.isEnabled ? manager.fallbackHiddenCount : nil),
                    active: !manager.isEnabled || isExpanded,
                    tint: .orange
                )

                if manager.config.dividerStyle != .none {
                    Text(manager.config.dividerStyle.glyph)
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(manager.isEnabled ? Color.appAccent : Color.secondary)
                        .help(L("menubar.divider.tooltip"))
                }

                Image(systemName: manager.config.toggleIconStyle.symbolName(expanded: isExpanded))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(manager.isEnabled ? Color.appAccent : Color.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(manager.isEnabled ? Color.appAccent.opacity(0.12) : Color.primary.opacity(0.05))
                    )

                previewZoneChip(
                    title: MenuBarZone.visible.title,
                    count: manager.accessibilityTrusted ? visibleItemsCount : (manager.isEnabled ? manager.fallbackVisibleCount : nil),
                    active: true,
                    tint: .green
                )

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    Image(systemName: "switch.2")
                    Text("12:00")
                        .monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.03))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                    )
            )

            Text(L("menubar.preview.caption"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func previewZoneChip(title: String, count: Int?, active: Bool, tint: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(active ? tint : Color.secondary.opacity(0.4))
                .frame(width: 6, height: 6)
            Text(title)
                .font(.caption2.weight(.medium))
            if let count {
                Text("\(count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background((active ? tint : Color.secondary).opacity(active ? 0.10 : 0.05), in: Capsule())
        .opacity(active ? 1.0 : 0.7)
    }

    // MARK: - 新手三步上手引导（右上角 💡 浮层）

    private var quickStartPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "lightbulb.fill")
                    .foregroundStyle(.orange)
                Text(L("menubar.guide.title"))
                    .font(.headline)
                Spacer()
                Button(L("menubar.guide.dismiss")) {
                    showQuickStart = false
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                guideRow(number: "1", title: L("menubar.guide.step1.title"), detail: L("menubar.guide.step1.detail"))
                guideRow(number: "2", title: L("menubar.guide.step2.title"), detail: L("menubar.guide.step2.detail"))
                guideRow(number: "3", title: L("menubar.guide.step3.title"), detail: L("menubar.guide.step3.detail"))
            }

            Divider()

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "command.square")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("menubar.nativeRemove.title"))
                        .font(.caption.weight(.semibold))
                    Text(L("menubar.nativeRemove.detail"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(width: 360, alignment: .leading)
    }

    private func guideRow(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Color.appAccent, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 可视化图标分区管理（原生分组细线列表 + 分区标签切换）

    private var availableZones: [MenuBarZone] {
        var zones: [MenuBarZone] = [.visible, .hidden]
        if manager.config.enableAlwaysHiddenSection {
            zones.append(.alwaysHidden)
        }
        if !manager.items(in: .systemFixed).isEmpty {
            zones.append(.systemFixed)
        }
        return zones
    }

    private var organizerCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("menubar.organizer.title"))
                            .font(.headline)
                        Text(L("menubar.organizer.subtitle"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if manager.isScanning || manager.isMovingItem {
                        ProgressView().controlSize(.small)
                    }
                }

                if !manager.accessibilityTrusted {
                    accessibilityGuideBox
                } else {
                    HStack(spacing: 10) {
                        zoneTabBar
                        Spacer(minLength: 8)
                        SoftSearchField(
                            placeholder: L("menubar.organizer.search"),
                            text: $searchQuery
                        )
                        .frame(maxWidth: 230)
                    }

                    zoneListContainer
                }

                Divider()

                nativeRemoveFooterRow
            }
        }
    }

    private var zoneTabBar: some View {
        HStack(spacing: 6) {
            ForEach(availableZones) { zone in
                let active = selectedZone == zone
                let count = filteredItems(in: zone).count
                let tint = zoneTint(zone)
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        selectedZone = zone
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(active ? tint : tint.opacity(0.5))
                            .frame(width: 6, height: 6)
                        Text(zone.title)
                            .font(.caption.weight(active ? .semibold : .medium))
                        Text("\(count)")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(active ? tint : .secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(active ? tint.opacity(0.13) : Color.primary.opacity(0.035))
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        active ? tint.opacity(0.32) : Color.primary.opacity(0.07),
                                        lineWidth: 0.75
                                    )
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var zoneListContainer: some View {
        let activeZone = availableZones.contains(selectedZone) ? selectedZone : .visible
        let list = filteredItems(in: activeZone)

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(activeZone.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if list.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: activeZone.icon)
                        .foregroundStyle(.tertiary)
                    Text(emptyZoneText(activeZone))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.025))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75)
                        )
                )
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                        itemRow(item)
                        if index < list.count - 1 {
                            Divider()
                                .padding(.leading, 44)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.022))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private var nativeRemoveFooterRow: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "command.square")
                .font(.callout)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("menubar.nativeRemove.title"))
                    .font(.caption.weight(.medium))
                Text(L("menubar.nativeRemove.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            Button(L("menubar.nativeRemove.openSettings")) {
                manager.openSystemMenuBarSettings()
            }
            .softActionButtonStyle(.secondary)
            .controlSize(.small)
        }
    }

    private var accessibilityGuideBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "hand.raised.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("menubar.permission.title"))
                        .font(.callout.weight(.semibold))
                    Text(L("menubar.permission.detail"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L("menubar.permission.zeroHint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 10) {
                Button {
                    manager.requestAccessibilityPermission()
                } label: {
                    Label(L("menubar.action.grantAccessibility"), systemImage: "lock.open")
                }
                .softActionButtonStyle(.prominent)

                Button(L("menubar.action.recheckPermission")) {
                    manager.refreshItems()
                }
                .softActionButtonStyle(.secondary)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                )
        )
    }

    private func filteredItems(in zone: MenuBarZone) -> [MenuBarItemDescriptor] {
        let base = manager.items(in: zone)
        let needle = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return base }
        return base.filter { item in
            TextSearch.matches(item.displayName, needle: needle)
                || TextSearch.matches(item.ownerName, needle: needle)
                || (item.subtitle.map { TextSearch.matches($0, needle: needle) } ?? false)
        }
    }

    private func itemRow(_ item: MenuBarItemDescriptor) -> some View {
        let isHovered = hoveredItemID == item.id
        return HStack(spacing: 10) {
            Image(nsImage: manager.icon(for: item))
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(item.displayName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if item.isMovable {
                HStack(spacing: 6) {
                    Button {
                        manager.activateItem(item)
                    } label: {
                        Image(systemName: "cursorarrow.click")
                            .font(.caption)
                    }
                    .softActionButtonStyle(.secondary)
                    .controlSize(.small)
                    .help(L("menubar.item.clickOpen"))
                    .disabled(manager.isMovingItem)

                    if item.zone != .visible {
                        Button(L("menubar.item.btnVisible")) {
                            manager.moveItem(item, to: .visible)
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                        .disabled(!manager.isEnabled || manager.isMovingItem)
                    }

                    if item.zone != .hidden {
                        Button(L("menubar.item.btnHidden")) {
                            manager.moveItem(item, to: .hidden)
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                        .disabled(!manager.isEnabled || manager.isMovingItem)
                    }

                    if manager.config.enableAlwaysHiddenSection && item.zone != .alwaysHidden {
                        Button(L("menubar.item.btnAlwaysHidden")) {
                            manager.moveItem(item, to: .alwaysHidden)
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                        .disabled(!manager.isEnabled || manager.isMovingItem)
                    }
                }
            } else {
                Text(L("menubar.item.lockedTag"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.05), in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isHovered ? Color.primary.opacity(0.035) : Color.clear)
        .onHover { hovering in
            hoveredItemID = hovering ? item.id : (hoveredItemID == item.id ? nil : hoveredItemID)
        }
    }

    private func zoneTint(_ zone: MenuBarZone) -> Color {
        switch zone {
        case .visible: return .green
        case .hidden: return .orange
        case .alwaysHidden: return .purple
        case .systemFixed: return .secondary
        }
    }

    private func emptyZoneText(_ zone: MenuBarZone) -> String {
        if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L("menubar.shelf.noMatch")
        }
        switch zone {
        case .visible: return L("menubar.organizer.emptyVisible")
        case .hidden: return L("menubar.organizer.emptyHidden")
        case .alwaysHidden: return L("menubar.organizer.emptyAlwaysHidden")
        case .systemFixed: return ""
        }
    }

    // MARK: - 交互与触发设置

    private var behaviorCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("menubar.behavior.title"))
                    .font(.headline)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("menubar.behavior.revealMode"))
                            .font(.callout.weight(.medium))
                        Spacer()
                        Picker("", selection: $manager.config.revealMode) {
                            ForEach(MenuBarRevealMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 240)
                    }
                    Text(manager.config.revealMode.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()

                settingToggleRow(
                    title: L("menubar.behavior.alwaysHidden"),
                    detail: L("menubar.behavior.alwaysHidden.detail"),
                    isOn: $manager.config.enableAlwaysHiddenSection
                )

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("menubar.behavior.autoRehide"))
                            .font(.callout.weight(.medium))
                        Text(L("menubar.behavior.autoRehide.detail"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("", selection: $manager.config.autoRehide) {
                        ForEach(MenuBarAutoRehideOption.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }

                Divider()

                settingToggleRow(
                    title: L("menubar.behavior.rehideOnSwitch"),
                    detail: L("menubar.behavior.rehideOnSwitch.detail"),
                    isOn: $manager.config.rehideOnAppSwitch
                )

                Divider()

                settingToggleRow(
                    title: L("menubar.behavior.showOnHover"),
                    detail: L("menubar.behavior.showOnHover.detail"),
                    isOn: $manager.config.showOnHover
                )

                Divider()

                settingToggleRow(
                    title: L("menubar.behavior.scrollToToggle"),
                    detail: L("menubar.behavior.scrollToToggle.detail"),
                    isOn: $manager.config.scrollToToggle
                )

                Divider()

                settingToggleRow(
                    title: L("menubar.behavior.hotkey"),
                    detail: L("menubar.behavior.hotkey.detail"),
                    isOn: $manager.config.globalHotkeyEnabled
                )
            }
        }
    }

    private func settingToggleRow(title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    // MARK: - 外观样式与菜单栏图标间距

    private var appearanceAndSpacingCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("menubar.appearance.title"))
                    .font(.headline)

                VStack(alignment: .leading, spacing: 8) {
                    Text(L("menubar.appearance.toggleIcon"))
                        .font(.callout.weight(.medium))
                    HStack(spacing: 8) {
                        ForEach(MenuBarToggleIconStyle.allCases) { style in
                            let selected = manager.config.toggleIconStyle == style
                            Button {
                                manager.config.toggleIconStyle = style
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: style.symbolName(expanded: false))
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(selected ? Color.appAccent : .primary)
                                        .frame(height: 18)
                                    Text(style.title)
                                        .font(.caption2)
                                        .foregroundStyle(selected ? Color.appAccent : .secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selected ? Color.appAccent.opacity(0.12) : Color.primary.opacity(0.03))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(
                                                    selected ? Color.appAccent.opacity(0.55) : Color.primary.opacity(0.07),
                                                    lineWidth: selected ? 1.0 : 0.75
                                                )
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Divider()

                HStack {
                    Text(L("menubar.appearance.dividerStyle"))
                        .font(.callout.weight(.medium))
                    Spacer()
                    Picker("", selection: $manager.config.dividerStyle) {
                        ForEach(MenuBarDividerStyle.allCases) { style in
                            Text(style.glyph.isEmpty ? style.title : "\(style.glyph) \(style.title)").tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 320)
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("menubar.spacing.title"))
                                .font(.callout.weight(.medium))
                            Text(L("menubar.spacing.subtitle"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(spacingSummaryText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 8) {
                        ForEach(MenuBarSpacingPreset.allCases) { preset in
                            let selected = manager.spacingState.matchedPreset == preset
                            Button {
                                manager.applySpacingPreset(preset)
                            } label: {
                                Text(preset.title)
                                    .font(.callout.weight(selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? Color.appAccent : .primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(selected ? Color.appAccent.opacity(0.12) : Color.primary.opacity(0.03))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .strokeBorder(
                                                        selected ? Color.appAccent.opacity(0.55) : Color.primary.opacity(0.07),
                                                        lineWidth: selected ? 1.0 : 0.75
                                                    )
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text(L("menubar.spacing.note"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var spacingSummaryText: String {
        if let spacing = manager.spacingState.spacing, let padding = manager.spacingState.selectionPadding {
            return L("menubar.spacing.currentCustom", spacing, padding)
        }
        return MenuBarSpacingPreset.systemDefault.title
    }

    // MARK: - 维护与安全说明

    private var maintenanceCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        manager.resetDividerPositions()
                    } label: {
                        Label(L("menubar.action.resetDividers"), systemImage: "arrow.counterclockwise")
                    }
                    .softActionButtonStyle(.secondary)
                    .disabled(!manager.isEnabled)

                    Button(L("menubar.action.resetAll")) {
                        manager.resetAllSettings()
                    }
                    .softActionButtonStyle(.secondary)

                    Spacer()
                }

                Text(L("menubar.safety.note"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
