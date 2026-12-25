import SwiftUI
import AppKit
import MacAssistantKit

// MARK: - 分类视觉色板

private extension CleanupCategory {
    var accentColor: Color {
        switch self {
        case .systemData: return Color(red: 0.42, green: 0.44, blue: 0.94)     // 靛蓝
        case .system: return Color(red: 0.13, green: 0.66, blue: 0.72)         // 碧青
        case .apps: return Color(red: 0.24, green: 0.56, blue: 0.96)           // 晴蓝
        case .xcode: return Color(red: 0.94, green: 0.54, blue: 0.20)          // 暖橘
        case .packageManager: return Color(red: 0.18, green: 0.74, blue: 0.54) // 翡翠绿
        }
    }
}

private enum CleanupListFilter: String, CaseIterable, Identifiable {
    case nonEmpty
    case all
    case safeOnly
    case cautionOnly
    case ignored

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nonEmpty: return L("cleanupview.filter.nonEmpty")
        case .all: return L("cleanupview.filter.all")
        case .safeOnly: return L("cleanupview.filter.safeOnly")
        case .cautionOnly: return L("cleanupview.filter.cautionOnly")
        case .ignored: return L("cleanupview.filter.ignored")
        }
    }
}

private enum CleanupSortOrder: String, CaseIterable, Identifiable {
    case sizeDescending
    case nameAscending

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sizeDescending: return L("cleanupview.sort.size")
        case .nameAscending: return L("cleanupview.sort.name")
        }
    }

    var systemImage: String {
        switch self {
        case .sizeDescending: return "arrow.down.wide.short"
        case .nameAscending: return "textformat.abc"
        }
    }
}

private enum CleanupPageTab: String, CaseIterable, Identifiable {
    case smart
    case standalone

    var id: String { rawValue }
}

struct CleanupView: View {
    var onNavigate: ((SidebarItem) -> Void)? = nil

    /// 共享模型：切换侧边栏页面后扫描结果、选择与进行中的任务全部保留。
    @ObservedObject private var model = CleanupViewModel.shared
    @State private var showCleanConfirmation = false
    @State private var showHistorySheet = false
    @State private var showPreferencesSheet = false
    @State private var activeTab: CleanupPageTab = .smart
    @State private var listFilter: CleanupListFilter = .nonEmpty
    @State private var sortOrder: CleanupSortOrder = .sizeDescending
    @State private var activeCategoryFilter: CleanupCategory? = nil
    @State private var searchQuery = ""
    @State private var hoveredCategory: CleanupCategory? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            pinnedChrome
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if activeTab == .smart {
                        if model.showsPermissionBanner {
                            permissionBanner
                        }

                        if let summary = model.summary {
                            CleanupSummaryView(
                                summary: summary,
                                volumeAvailableBefore: model.lastVolumeAvailableBefore,
                                volumeAvailableAfter: model.lastVolumeAvailableAfter,
                                openHistory: { showHistorySheet = true }
                            )
                        }

                        overviewDashboardCard

                        targetsCard

                        if onNavigate != nil {
                            relatedToolsBar
                        }

                        footnoteCard
                    } else {
                        CleanupStandaloneActionsView(model: model)
                        if onNavigate != nil {
                            relatedToolsBar
                        }
                        footnoteCard
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .softScrollEdgeEffect()
            .defaultScrollAnchorTopIfAvailable()
        }
        .featureSurfaceBackground()
        .sheet(isPresented: $showHistorySheet) {
            CleanupHistorySheet(
                revealLogFile: { model.revealHistory() },
                onRestored: {
                    if model.session.canScan {
                        model.scan()
                    }
                }
            )
        }
        .sheet(isPresented: $showPreferencesSheet) {
            CleanupPreferencesSheet(
                preferences: model.preferences,
                itemNamesByID: model.itemNamesByID,
                onToggleAutoSelectSafe: { model.setAutoSelectSafeItems($0) },
                onUpdateAgeDays: { model.setMinimumAgeDays($0) },
                onRemoveIgnored: { model.removeIgnored($0) },
                onClearIgnored: { model.clearIgnored() },
                onAddCustomProjectRoot: { model.addCustomProjectRoot($0) },
                onRemoveCustomProjectRoot: { model.removeCustomProjectRoot($0) }
            )
        }
        .sheet(isPresented: $showCleanConfirmation) {
            CleanupConfirmSheet(
                selectedItems: model.selectedItems,
                totalBytes: model.selectedBytes,
                onConfirm: { allowPermanentTrash in
                    model.clean(allowPermanentTrash: allowPermanentTrash)
                }
            )
        }
        .task { model.scanIfNeeded() }
    }

    private var scanButtonTitle: String {
        if model.session.phase == .scanning { return L("cleanupview.scanning") }
        return model.hasScanned ? L("cleanupview.rescan") : L("cleanupview.scan")
    }

    // MARK: - 固定页头

    private var pinnedChrome: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(SidebarItem.cleanup.title).font(.largeTitle.bold())
                        Text(L("cleanupview.subtitle"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)

                    Picker("", selection: $activeTab) {
                        Text(L("cleanupview.tab.smart")).tag(CleanupPageTab.smart)
                        Text(L("cleanupview.tab.standalone")).tag(CleanupPageTab.standalone)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)

                    headerActions
                }

                if model.session.isBusy {
                    busyProgressStrip
                }
            }
            .padding(.horizontal, PageHeaderLayout.horizontalPadding)
            .padding(.top, PageHeaderLayout.topPadding)
            .padding(.bottom, 12)
            Divider().opacity(0.4)
        }
    }

    private var headerActions: some View {
        HStack(spacing: 8) {
            scanButton
            cleanButton
        }
        .labelStyle(.titleAndIcon)
    }

    private var scanButton: some View {
        Button {
            model.scan()
        } label: {
            Label(scanButtonTitle, systemImage: model.hasScanned ? "arrow.clockwise" : "magnifyingglass")
        }
        .disabled(!model.session.canScan)
        .keyboardShortcut("r", modifiers: [.command])
        .help(L("cleanupview.scan.help"))
        .accessibilityHint("只扫描，不会删除文件")
        .accessibilityIdentifier("cleanup.scan")
        .softActionButtonStyle(.secondary)
    }

    private var cleanButton: some View {
        Button(role: .destructive) {
            showCleanConfirmation = true
        } label: {
            if model.session.canClean && model.selectedBytes > 0 {
                Label(
                    "\(L("cleanupview.clean")) · \(model.estimatedFreeText)",
                    systemImage: "trash"
                )
            } else {
                Label(L("cleanupview.clean"), systemImage: "trash")
            }
        }
        .disabled(!model.session.canClean)
        .help(L("cleanupview.clean.help"))
        .accessibilityHint("先确认，再处理当前所选项目")
        .accessibilityIdentifier("cleanup.clean")
        .softActionButtonStyle(.destructive)
    }

    private var busyProgressStrip: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(model.progressText)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    if let fraction = model.progressFraction {
                        Text("\(Int((fraction * 100).rounded()))%")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.appAccent)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color.appAccent.opacity(0.75), Color.appAccent],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(8, geo.size.width * CGFloat(model.progressFraction ?? 0.15)))
                            .animation(.easeOut(duration: 0.2), value: model.progressFraction)
                    }
                }
                .frame(height: 5)
            }

            Button(L("common.cancel"), role: .cancel) { model.cancel() }
                .keyboardShortcut(.cancelAction)
                .softActionButtonStyle(.secondary)
                .controlSize(.small)
                .accessibilityHint("已完成的清理操作不会回滚")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 11, style: .continuous),
            legacyFill: Color.appAccent.opacity(0.08),
            glassFill: AnyShapeStyle(Color.appAccent.opacity(0.11)),
            stroke: Color.appAccent.opacity(0.24)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(model.progressText)
    }

    // MARK: - 可清理空间仪表盘卡

    private var overviewDashboardCard: some View {
        let totalSelectable = model.totalSelectableMeasuredBytes
        let selectedBytes = model.selectedBytes
        let selectionRatio = totalSelectable > 0
            ? min(1.0, max(0.0, Double(selectedBytes) / Double(totalSelectable)))
            : 0

        return Card(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 18) {
                    // 左侧环形选区仪表
                    cleanupRingGauge(
                        ratio: selectionRatio,
                        hasScanned: model.hasScanned,
                        isClean: model.hasScanned && totalSelectable == 0
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("cleanupview.estimated"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(model.estimatedFreeText)
                                        .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(selectedBytes > 0 ? Color.appAccent : .primary)
                                        .accessibilityIdentifier("cleanup.estimatedFree")

                                    if model.hasScanned && totalSelectable > 0 {
                                        Text(
                                            L(
                                                "cleanupview.dashboard.totalDiscoverable",
                                                FileSystemHelper.humanReadableSize(totalSelectable)
                                            )
                                        )
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .insetSurfaceBackground(
                                            Capsule(),
                                            legacyFill: Color.primary.opacity(0.05),
                                            glassFill: AnyShapeStyle(Color.primary.opacity(0.06))
                                        )
                                    } else if model.hasScanned && totalSelectable == 0 {
                                        Label(L("cleanupview.dashboard.sparkling"), systemImage: "sparkles")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.green)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .insetSurfaceBackground(
                                                Capsule(),
                                                legacyFill: Color.green.opacity(0.12),
                                                glassFill: AnyShapeStyle(Color.green.opacity(0.16))
                                            )
                                    }
                                }
                            }

                            Spacer(minLength: 8)

                            HStack(spacing: 6) {
                                Button {
                                    showPreferencesSheet = true
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "slider.horizontal.3")
                                            .font(.caption.weight(.medium))
                                        Text(L("cleanupview.prefs.button"))
                                            .font(.caption.weight(.medium))
                                        if model.hasCustomPreferences {
                                            Circle()
                                                .fill(Color.appAccent)
                                                .frame(width: 6, height: 6)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(model.hasCustomPreferences ? Color.appAccent : Color.secondary)
                                .insetSurfaceBackground(
                                    Capsule(),
                                    legacyFill: model.hasCustomPreferences ? Color.appAccent.opacity(0.10) : Color.primary.opacity(0.045),
                                    glassFill: AnyShapeStyle(model.hasCustomPreferences ? Color.appAccent.opacity(0.15) : Color.primary.opacity(0.055))
                                )
                                .help(L("cleanupview.prefs.help"))

                                Button {
                                    showHistorySheet = true
                                } label: {
                                    Label(L("cleanupview.history"), systemImage: "clock.arrow.circlepath")
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(model.hasHistory ? Color.secondary : Color.secondary.opacity(0.55))
                                .insetSurfaceBackground(
                                    Capsule(),
                                    legacyFill: Color.primary.opacity(0.045),
                                    glassFill: AnyShapeStyle(Color.primary.opacity(0.055))
                                )
                            }
                        }

                        Text(model.headerSelectionSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("cleanup.selectionSummary")

                        // 分类占比条 + 可点击筛选图例
                        if !model.categoryBreakdown.isEmpty {
                            categoryBreakdownStrip
                        }
                    }
                }

                Divider().opacity(0.35)

                // 快捷选择操作条
                HStack(spacing: 10) {
                    Button {
                        model.toggleSelectSafe()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: selectSafeSymbol)
                                .font(.body)
                                .foregroundStyle(Color.appAccent)
                                .symbolRenderingMode(.hierarchical)
                            Text(selectSafeTitle)
                                .font(.callout.weight(.semibold))
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Text(L("cleanupview.selectSafe.caption"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .insetSurfaceBackground(
                            Capsule(),
                            legacyFill: Color.appAccent.opacity(0.10),
                            glassFill: AnyShapeStyle(Color.appAccent.opacity(0.15)),
                            stroke: Color.appAccent.opacity(0.28)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(model.session.isBusy || model.safeSelectableIDs.isEmpty)
                    .accessibilityIdentifier("cleanup.selectSafe")
                    .accessibilityLabel(selectSafeTitle)
                    .accessibilityValue(selectSafeAccessibilityValue)
                    .accessibilityHint(L("cleanupview.selectSafe.caption"))

                    Spacer(minLength: 8)

                    let visibleGroups = filteredGroups
                    let visibleSelectableCount = model.selectableIDs(in: visibleGroups).count
                    Button {
                        model.selectVisible(in: visibleGroups)
                    } label: {
                        Text(L("cleanupview.selectVisible"))
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.session.isBusy || visibleSelectableCount == 0)
                    .foregroundStyle(visibleSelectableCount == 0 ? Color.secondary.opacity(0.45) : Color.primary)
                    .insetSurfaceBackground(
                        Capsule(),
                        legacyFill: Color.primary.opacity(0.05),
                        glassFill: AnyShapeStyle(Color.primary.opacity(0.06))
                    )
                    .help(L("cleanupview.selectVisible.help"))
                    .accessibilityIdentifier("cleanup.selectVisible")

                    Button {
                        model.selectNone()
                    } label: {
                        Text(L("cleanupview.deselectAll"))
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.session.isBusy || model.session.selectedCount == 0)
                    .foregroundStyle(model.session.selectedCount == 0 ? Color.secondary.opacity(0.45) : Color.secondary)
                    .insetSurfaceBackground(
                        Capsule(),
                        legacyFill: Color.primary.opacity(0.04),
                        glassFill: AnyShapeStyle(Color.primary.opacity(0.05))
                    )
                    .accessibilityIdentifier("cleanup.selectNone")
                }
            }
        }
    }

    private func cleanupRingGauge(ratio: Double, hasScanned: Bool, isClean: Bool) -> some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 9)

            if isClean {
                Circle()
                    .stroke(Color.green.opacity(0.75), lineWidth: 9)
            } else if ratio > 0 {
                Circle()
                    .trim(from: 0, to: ratio)
                    .stroke(
                        AngularGradient(
                            gradient: Gradient(colors: [Color.appAccent.opacity(0.6), Color.appAccent]),
                            center: .center,
                            startAngle: .degrees(0),
                            endAngle: .degrees(360 * ratio)
                        ),
                        style: StrokeStyle(lineWidth: 9, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.5, dampingFraction: 0.85), value: ratio)
            }

            VStack(spacing: 2) {
                if isClean {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                } else if !hasScanned {
                    Image(systemName: "sparkles")
                        .font(.title3)
                        .foregroundStyle(Color.appAccent)
                    Text("—")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(Int((ratio * 100).rounded()))%")
                        .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                    Text(L("cleanupview.dashboard.selectedRatio"))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 82, height: 82)
    }

    private var categoryBreakdownStrip: some View {
        let items = model.categoryBreakdown
        let total = max(Int64(1), items.reduce(Int64(0)) { $0 + $1.bytes })

        return VStack(alignment: .leading, spacing: 7) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(items, id: \.category) { entry in
                        let frac = Double(entry.bytes) / Double(total)
                        let availW = max(1, geo.size.width - CGFloat(max(0, items.count - 1) * 2))
                        let dimmed = (hoveredCategory != nil && hoveredCategory != entry.category)
                            || (activeCategoryFilter != nil && activeCategoryFilter != entry.category)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(entry.category.accentColor.opacity(dimmed ? 0.30 : 0.90))
                            .frame(width: max(5, availW * frac))
                            .animation(.easeOut(duration: 0.14), value: hoveredCategory)
                    }
                }
            }
            .frame(height: 9)
            .clipShape(Capsule())

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items, id: \.category) { entry in
                        let color = entry.category.accentColor
                        let active = activeCategoryFilter == entry.category
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                activeCategoryFilter = active ? nil : entry.category
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Circle().fill(color).frame(width: 6, height: 6)
                                Text(entry.category.label)
                                    .font(.caption2)
                                    .foregroundStyle(active ? color : .secondary)
                                Text(FileSystemHelper.humanReadableSize(entry.bytes))
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(active ? color : .primary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .insetSurfaceBackground(
                                Capsule(),
                                legacyFill: active ? color.opacity(0.15) : Color.primary.opacity(0.035),
                                glassFill: AnyShapeStyle(active ? color.opacity(0.20) : Color.primary.opacity(0.045)),
                                stroke: active ? color.opacity(0.45) : nil
                            )
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            hoveredCategory = hovering ? entry.category : nil
                        }
                    }
                }
            }
        }
    }

    private var selectSafeTitle: String {
        model.safeSelectionState == .all
            ? L("cleanupview.deselectAll")
            : L("cleanupview.selectSafe")
    }

    private var selectSafeSymbol: String {
        switch model.safeSelectionState {
        case .empty: return "square"
        case .mixed: return "minus.square.fill"
        case .all: return "checkmark.square.fill"
        }
    }

    private var selectSafeAccessibilityValue: String {
        switch model.safeSelectionState {
        case .empty: return L("cleanupview.selectSafe.value.off")
        case .mixed: return L("cleanupview.selectSafe.value.mixed")
        case .all: return L("cleanupview.selectSafe.value.on")
        }
    }

    // MARK: - 权限提示条

    private var permissionBanner: some View {
        Card(padding: 14) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                    .frame(width: 40, height: 40)
                    .insetSurfaceBackground(
                        RoundedRectangle(cornerRadius: 10, style: .continuous),
                        legacyFill: Color.orange.opacity(0.14),
                        glassFill: AnyShapeStyle(Color.orange.opacity(0.18))
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text("没有读取权限，不是空目录")
                        .font(.callout.weight(.semibold))
                    Text(model.fullDiskAccessSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("macOS 挡住了部分用户目录。未授权时不会显示成 0 B 或「空」。打开「完全磁盘访问」后，Finder 会露出本 App，勾选后回来会自动重新扫描。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 10)

                Button {
                    model.requestFullDiskAccess()
                } label: {
                    Label("打开完全磁盘访问", systemImage: "gearshape")
                }
                .softActionButtonStyle(.secondary)
            }
        }
    }

    // MARK: - 目标列表

    private func matchesFilter(_ item: CleanupScanItem, filter: CleanupListFilter) -> Bool {
        let ignored = model.isIgnored(item.id)
        if filter == .ignored {
            return ignored
        }
        guard !ignored else { return false }
        switch filter {
        case .all:
            return true
        case .nonEmpty:
            // 扫描前还没数据，先全部展示；扫描完成后自动隐藏 0 B 与不存在项，聚焦真正的空间大户
            guard model.hasScanned else { return true }
            if case .permissionDenied = item.status { return true }
            guard let bytes = item.status.measuredBytes else { return false }
            return bytes > 0
        case .safeOnly:
            return item.definition.risk == .safe
                && (!model.hasScanned || (item.status.measuredBytes ?? 0) > 0)
        case .cautionOnly:
            return (item.definition.risk == .caution || item.definition.risk == .permanent)
                && (!model.hasScanned || (item.status.measuredBytes ?? 0) > 0)
        case .ignored:
            return ignored
        }
    }

    private var visibleFilterCases: [CleanupListFilter] {
        let hasIgnored = !model.preferences.ignoredTargetIDs.isEmpty
        return CleanupListFilter.allCases.filter { filter in
            filter != .ignored || hasIgnored || listFilter == .ignored
        }
    }

    private func filterCount(for filter: CleanupListFilter) -> Int {
        model.items.filter { item in
            if let activeCategoryFilter, item.definition.category != activeCategoryFilter {
                return false
            }
            return matchesFilter(item, filter: filter)
        }.count
    }

    private var filteredGroups: [CleanupItemGroup] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.groups.compactMap { group in
            if let activeCategoryFilter, group.category != activeCategoryFilter {
                return nil
            }
            let matched = group.items.filter { item in
                guard matchesFilter(item, filter: listFilter) else { return false }
                if !q.isEmpty {
                    return item.definition.name.localizedCaseInsensitiveContains(q)
                        || item.definition.detail.localizedCaseInsensitiveContains(q)
                }
                return true
            }
            guard !matched.isEmpty else { return nil }
            let sorted = matched.sorted { lhs, rhs in
                switch sortOrder {
                case .sizeDescending:
                    let lBytes = lhs.status.measuredBytes ?? -1
                    let rBytes = rhs.status.measuredBytes ?? -1
                    if lBytes != rBytes { return lBytes > rBytes }
                    return lhs.definition.name.localizedStandardCompare(rhs.definition.name) == .orderedAscending
                case .nameAscending:
                    return lhs.definition.name.localizedStandardCompare(rhs.definition.name) == .orderedAscending
                }
            }
            return CleanupItemGroup(category: group.category, items: sorted)
        }
    }

    private var targetsCard: some View {
        let groups = filteredGroups
        let grandTotal = max(Int64(1), model.totalMeasuredBytes)
        let allCollapsed = !groups.isEmpty && groups.allSatisfy { !model.isGroupExpanded($0) }

        return Card(padding: 0) {
            VStack(spacing: 0) {
                // 列表顶栏：标题 + 筛选胶囊 + 搜索 + 排序 + 展开/折叠全部
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Text(L("cleanupview.results"))
                            .font(.headline)

                        if let cat = activeCategoryFilter {
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    activeCategoryFilter = nil
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Circle().fill(cat.accentColor).frame(width: 6, height: 6)
                                    Text(cat.label)
                                        .font(.caption2.weight(.semibold))
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8, weight: .bold))
                                }
                                .foregroundStyle(cat.accentColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .insetSurfaceBackground(
                                    Capsule(),
                                    legacyFill: cat.accentColor.opacity(0.14),
                                    glassFill: AnyShapeStyle(cat.accentColor.opacity(0.18)),
                                    stroke: cat.accentColor.opacity(0.35)
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        if model.preferences.minimumAgeDays > 0 {
                            Button {
                                showPreferencesSheet = true
                            } label: {
                                Label(
                                    L("cleanupview.prefs.age.badge", model.preferences.minimumAgeDays),
                                    systemImage: "calendar.badge.clock"
                                )
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .insetSurfaceBackground(
                                    Capsule(),
                                    legacyFill: Color.orange.opacity(0.12),
                                    glassFill: AnyShapeStyle(Color.orange.opacity(0.16))
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer(minLength: 8)

                        SoftSearchField(
                            placeholder: L("cleanupview.search.placeholder"),
                            text: $searchQuery
                        )
                        .frame(width: 210)

                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                sortOrder = sortOrder == .sizeDescending ? .nameAscending : .sizeDescending
                            }
                        } label: {
                            Label(sortOrder.title, systemImage: sortOrder.systemImage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .insetSurfaceBackground(
                                    Capsule(),
                                    legacyFill: Color.primary.opacity(0.045),
                                    glassFill: AnyShapeStyle(Color.primary.opacity(0.055))
                                )
                        }
                        .buttonStyle(.plain)
                        .help(L("cleanupview.sort.help"))

                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                if allCollapsed {
                                    model.expandAllGroups()
                                } else {
                                    model.collapseAllGroups()
                                }
                            }
                        } label: {
                            Image(systemName: allCollapsed ? "chevron.down.circle" : "chevron.up.circle")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(allCollapsed ? L("cleanupview.groups.expandAll") : L("cleanupview.groups.collapseAll"))
                    }

                    // 快捷过滤胶囊（带实时计数）
                    HStack(spacing: 6) {
                        ForEach(visibleFilterCases) { filter in
                            let active = listFilter == filter
                            let count = filterCount(for: filter)
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    listFilter = filter
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(filter.title)
                                        .font(.caption.weight(active ? .semibold : .regular))
                                    Text("\(count)")
                                        .font(.caption2.monospacedDigit().weight(.medium))
                                        .opacity(0.75)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .insetSurfaceBackground(
                                    Capsule(),
                                    legacyFill: active ? Color.appAccent.opacity(0.15) : Color.primary.opacity(0.04),
                                    glassFill: AnyShapeStyle(active ? Color.appAccent.opacity(0.20) : Color.primary.opacity(0.05)),
                                    stroke: active ? Color.appAccent.opacity(0.38) : nil
                                )
                                .foregroundStyle(active ? Color.appAccent : Color.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)

                if groups.isEmpty {
                    Divider().opacity(0.4)
                    VStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text(L("cleanupview.filter.empty"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button(L("cleanupview.filter.reset")) {
                            listFilter = .all
                            activeCategoryFilter = nil
                            searchQuery = ""
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                } else {
                    ForEach(groups) { group in
                        groupSection(group, grandTotalBytes: grandTotal)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityIdentifier("cleanup.targetList")
        }
    }

    @ViewBuilder
    private func groupSection(_ group: CleanupItemGroup, grandTotalBytes: Int64) -> some View {
        let expanded = model.isGroupExpanded(group)
        let groupMaxItemBytes = max(
            Int64(1),
            group.items.compactMap(\.status.measuredBytes).max() ?? 1
        )

        Divider().opacity(0.45)
        CleanupGroupHeader(
            group: group,
            expanded: expanded,
            selectionState: model.groupSelectionState(for: group),
            selectableCount: model.selectableIDs(in: group).count,
            selectedCount: model.selectedCount(in: group),
            grandTotalBytes: grandTotalBytes,
            isBusy: model.session.isBusy,
            toggleExpanded: {
                withAnimation(.easeInOut(duration: 0.16)) {
                    model.toggleGroupExpanded(group)
                }
            },
            toggleSelection: { model.toggleGroupSelection(group) }
        )
        if expanded {
            ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                if index > 0, showsDivider(before: index, in: group) {
                    Divider()
                        .opacity(0.35)
                        .padding(.leading, 56)
                        .padding(.trailing, 16)
                }
                CleanupRow(
                    item: item,
                    accentColor: group.category.accentColor,
                    groupMaxBytes: groupMaxItemBytes,
                    isSelected: model.selectionBinding(for: item.id),
                    selectionEnabled: model.selectionEnabled(for: item),
                    isIgnored: model.isIgnored(item.id),
                    reveal: { model.reveal(item) },
                    toggleIgnored: { model.toggleIgnored(item.id) },
                    requestAccess: { model.requestFullDiskAccess() },
                    runExternal: model.externalRunner(for: item),
                    externalEnabled: model.canRunStandalone
                )
            }
            Spacer().frame(height: 4)
        }
    }

    /// 相邻两行只要有一行被选中就不画分隔线，否则高亮块之间会夹出斑马纹。
    private func showsDivider(before index: Int, in group: CleanupItemGroup) -> Bool {
        let selected = model.session.selectedIDs
        return !selected.contains(group.items[index - 1].id)
            && !selected.contains(group.items[index].id)
    }

    // MARK: - 关联空间工具快捷入口

    private var relatedToolsBar: some View {
        Card(padding: 12) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.callout)
                    .foregroundStyle(Color.appAccent)
                Text(L("cleanupview.related.title"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 8)

                Button {
                    onNavigate?(.appUninstall)
                } label: {
                    Label(L("cleanupview.related.orphans"), systemImage: "xmark.app")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .insetSurfaceBackground(
                    Capsule(),
                    legacyFill: Color.primary.opacity(0.05),
                    glassFill: AnyShapeStyle(Color.primary.opacity(0.06))
                )

                Button {
                    onNavigate?(.diskSpace)
                } label: {
                    Label(L("cleanupview.related.diskSpace"), systemImage: "chart.pie.fill")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .insetSurfaceBackground(
                    Capsule(),
                    legacyFill: Color.primary.opacity(0.05),
                    glassFill: AnyShapeStyle(Color.primary.opacity(0.06))
                )
            }
        }
    }

    // MARK: - 安全说明尾卡

    private var footnoteCard: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.caption)
                        .foregroundStyle(Color.appAccent)
                    Text(L("cleanupview.safety.title"))
                        .font(.caption.weight(.semibold))
                    Spacer()
                    if model.fullDiskAccess == .granted {
                        Label("已授予完全磁盘访问", systemImage: "checkmark.shield.fill")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.green)
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10)], alignment: .leading, spacing: 6) {
                    safetyNoteRow("arrow.uturn.backward", "普通项目逐项移入废纸篓，可在 Finder 中恢复。")
                    safetyNoteRow("exclamationmark.triangle", "废纸篓清空是永久操作，需要独立的二次确认。")
                    safetyNoteRow("internaldrive.fill", "「系统数据」只列访达会算进这一栏的用户目录，不扫系统分区，也不 sudo。")
                    safetyNoteRow("terminal", "Homebrew、模拟器 runtime、Docker 与 Time Machine 快照单独预览与执行，不与普通缓存混跑。")
                }
            }
        }
    }

    private func safetyNoteRow(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 14, alignment: .center)
                .padding(.top, 1)
            Text(text)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 分组标题

/// 每组独立折叠。不用嵌套 Button，避免 macOS 上只有文字能点中。
private struct CleanupGroupHeader: View {
    let group: CleanupItemGroup
    let expanded: Bool
    let selectionState: CleanupBulkSelectionState
    let selectableCount: Int
    let selectedCount: Int
    let grandTotalBytes: Int64
    let isBusy: Bool
    let toggleExpanded: () -> Void
    let toggleSelection: () -> Void

    @State private var isHovering = false

    private var shareFraction: Double {
        guard let bytes = group.totalBytes, bytes > 0, grandTotalBytes > 0 else { return 0 }
        return min(1.0, max(0.02, Double(bytes) / Double(grandTotalBytes)))
    }

    private var safeItemCount: Int {
        group.items.filter { $0.definition.risk == .safe }.count
    }

    private var cautionItemCount: Int {
        group.items.filter { $0.definition.risk == .caution || $0.definition.risk == .permanent }.count
    }

    var body: some View {
        let tint = group.category.accentColor

        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)

                Image(systemName: group.category.systemImage)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .insetSurfaceBackground(
                        RoundedRectangle(cornerRadius: 7, style: .continuous),
                        legacyFill: tint.opacity(0.13),
                        glassFill: AnyShapeStyle(tint.opacity(0.18))
                    )

                Text(group.category.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Text("\(group.items.count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .insetSurfaceBackground(
                        Capsule(),
                        legacyFill: Color.primary.opacity(0.06),
                        glassFill: AnyShapeStyle(Color.primary.opacity(0.07))
                    )

                if safeItemCount > 0 && cautionItemCount > 0 {
                    Text(L("cleanupview.group.riskSplit", safeItemCount, cautionItemCount))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if selectedCount > 0 {
                    Text(L("cleanupview.group.selected", selectedCount))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.appAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .insetSurfaceBackground(
                            Capsule(),
                            legacyFill: Color.appAccent.opacity(0.12),
                            glassFill: AnyShapeStyle(Color.appAccent.opacity(0.18))
                        )
                }

                Spacer(minLength: 8)

                // 组占用比例微条
                if shareFraction > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.07))
                            Capsule()
                                .fill(tint.opacity(0.85))
                                .frame(width: max(4, geo.size.width * shareFraction))
                        }
                    }
                    .frame(width: 68, height: 5)
                }

                if let total = group.totalText {
                    Text(total)
                        .font(.callout.monospacedDigit().weight(.bold))
                        .foregroundStyle((group.totalBytes ?? 0) > 0 ? .primary : .secondary)
                        .frame(minWidth: 68, alignment: .trailing)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: toggleExpanded)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("cleanup.group.\(group.id).toggle")
            .accessibilityLabel(
                expanded
                    ? L("cleanupview.group.collapse", group.category.label)
                    : L("cleanupview.group.expand", group.category.label)
            )

            if selectableCount > 0 {
                Button(action: toggleSelection) {
                    HStack(spacing: 4) {
                        Image(systemName: selectSymbol)
                            .font(.caption)
                            .foregroundStyle(Color.appAccent)
                            .symbolRenderingMode(.hierarchical)
                        Text(
                            selectionState == .all
                                ? L("cleanupview.group.deselect")
                                : L("cleanupview.group.select")
                        )
                        .font(.caption2.weight(.semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .insetSurfaceBackground(
                        Capsule(),
                        legacyFill: Color.appAccent.opacity(0.09),
                        glassFill: AnyShapeStyle(Color.appAccent.opacity(0.14)),
                        stroke: Color.appAccent.opacity(0.22)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .help(L("cleanupview.group.select.help"))
                .accessibilityIdentifier("cleanup.group.\(group.id).select")
                .accessibilityLabel(
                    selectionState == .all
                        ? L("cleanupview.group.deselect")
                        : L("cleanupview.group.select")
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .insetSurfaceBackground(
            Rectangle(),
            legacyFill: Color.primary.opacity(isHovering ? 0.05 : 0.028),
            glassFill: AnyShapeStyle(Color.primary.opacity(isHovering ? 0.06 : 0.032))
        )
    }

    private var selectSymbol: String {
        switch selectionState {
        case .empty: return "square"
        case .mixed: return "minus.square.fill"
        case .all: return "checkmark.square.fill"
        }
    }
}

// MARK: - 行

private struct CleanupRow: View {
    let item: CleanupScanItem
    let accentColor: Color
    let groupMaxBytes: Int64
    @Binding var isSelected: Bool
    let selectionEnabled: Bool
    let isIgnored: Bool
    let reveal: () -> Void
    let toggleIgnored: () -> Void
    let requestAccess: () -> Void
    var runExternal: (() -> Void)? = nil
    var externalEnabled: Bool = false

    @State private var isHovering = false
    @State private var confirmExternal = false
    @State private var isExpanded = false
    @State private var breakdown: [CleanupBreakdownEntry]?

    private var measuredBytes: Int64 { item.status.measuredBytes ?? 0 }
    private var isQuietRow: Bool {
        switch item.status {
        case .missing:
            return true
        case .measured(let bytes) where bytes == 0:
            return true
        default:
            return false
        }
    }

    var body: some View {
        Group {
            if let highlight {
                rowContent.insetSurfaceBackground(
                    RoundedRectangle(cornerRadius: 10, style: .continuous),
                    legacyFill: highlight.legacyFill,
                    glassFill: AnyShapeStyle(highlight.glassFill),
                    stroke: highlight.stroke
                )
            } else {
                rowContent
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .opacity(isQuietRow && !isHovering ? 0.62 : 1.0)
        .contentShape(Rectangle())
        .onTapGesture {
            guard selectionEnabled else { return }
            isSelected.toggle()
        }
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .contextMenu {
            if !item.definition.paths.isEmpty {
                Button {
                    reveal()
                } label: {
                    Label(L("diskspace.revealInFinder"), systemImage: "folder")
                }
            }
            Button {
                toggleIgnored()
            } label: {
                Label(
                    isIgnored ? L("cleanupview.row.unignore") : L("cleanupview.row.ignore"),
                    systemImage: isIgnored ? "eye" : "eye.slash"
                )
            }
        }
    }

    private var rowContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                Toggle(item.definition.name, isOn: $isSelected)
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .controlSize(.large)
                    .disabled(!selectionEnabled)
                    .accessibilityLabel(Text(item.definition.name))
                    .accessibilityValue(
                        Text(
                            "\(isSelected ? "已选择" : "未选择")，"
                            + "\(item.definition.risk.label)，\(statusText)"
                        )
                    )
                    .accessibilityHint(Text(item.definition.detail))

                Image(systemName: item.definition.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(
                        isSelected
                            ? AnyShapeStyle(accentColor)
                            : (selectionEnabled ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                    )
                    .frame(width: 26, height: 26)
                    .insetSurfaceBackground(
                        RoundedRectangle(cornerRadius: 7, style: .continuous),
                        legacyFill: isSelected ? accentColor.opacity(0.14) : Color.primary.opacity(0.045),
                        glassFill: AnyShapeStyle(isSelected ? accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.definition.name)
                            .font(.callout.weight(isSelected ? .semibold : .medium))
                            .lineLimit(1)
                        if item.definition.risk != .safe {
                            CleanupRiskBadge(risk: item.definition.risk)
                        }
                    }
                    Text(item.definition.detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if measuredBytes > 0 && groupMaxBytes > 0 {
                        let frac = min(1.0, max(0.03, Double(measuredBytes) / Double(groupMaxBytes)))
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.055))
                                Capsule()
                                    .fill(accentColor.opacity(isSelected ? 0.90 : 0.55))
                                    .frame(width: max(4, geo.size.width * frac))
                            }
                        }
                        .frame(maxWidth: 200, minHeight: 3.5, maxHeight: 3.5)
                        .padding(.top, 1)
                    }
                }
                .accessibilityHidden(true)

                Spacer(minLength: 10)

                if canExpand {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            isExpanded.toggle()
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .insetSurfaceBackground(
                                Circle(),
                                legacyFill: Color.primary.opacity(isExpanded ? 0.08 : 0.04),
                                glassFill: AnyShapeStyle(Color.primary.opacity(isExpanded ? 0.10 : 0.05))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isExpanded ? "收起详情" : "展开详情")
                }

                if item.definition.action == .viewOnly {
                    Button("在 Finder 中查看", action: reveal)
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .accessibilityLabel("在 Finder 中查看 \(item.definition.name)")
                }

                if let runExternal {
                    Button(L("cleanupview.external.run")) { confirmExternal = true }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .disabled(!externalEnabled)
                        .accessibilityLabel(L("cleanupview.external.run.accessibility", item.definition.name))
                        .confirmationDialog(
                            L("cleanupview.external.confirm.title", item.definition.name),
                            isPresented: $confirmExternal,
                            titleVisibility: .visible
                        ) {
                            Button(L("cleanupview.external.run"), role: .destructive, action: runExternal)
                            Button(L("common.cancel"), role: .cancel) {}
                        } message: {
                            Text(CleanupExternalTool(targetID: item.id)?.commandPreview ?? item.definition.detail)
                        }
                }

                if case .permissionDenied = item.status {
                    Button("去授权", action: requestAccess)
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .help(
                            "该目录受 macOS 保护，无法在 App 内直接申请。"
                            + "点击后会打开“系统设置 > 隐私与安全性 > 完全磁盘访问”，"
                            + "启用本 App 后切回来会自动重新扫描。"
                        )
                        .accessibilityLabel("为 \(item.definition.name) 前往系统设置授权")
                }

                statusColumn
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)

            if isExpanded {
                expandedDetails
                    .padding(.leading, 50)
                    .padding(.trailing, 14)
                    .padding(.bottom, 10)
                    .task(id: item.id) {
                        let scanItem = item
                        breakdown = await Task.detached(priority: .utility) {
                            CleanupService.largestChildren(of: scanItem)
                        }.value
                    }
            }
        }
    }

    private var canExpand: Bool {
        item.status.isActionable || item.definition.safetyDetails != nil
    }

    @ViewBuilder
    private var expandedDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let safety = item.definition.safetyDetails {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "trash.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Text("会去掉：\(safety.removes)")
                    }
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                        Text("会留下：\(safety.keeps)")
                    }
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(safety.note)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let breakdown {
                if breakdown.isEmpty {
                    Text("没有可展示的子项")
                        .foregroundStyle(.tertiary)
                } else {
                    Divider().opacity(0.35)
                    let maxEntryBytes = max(Int64(1), breakdown.first?.bytes ?? 1)
                    VStack(spacing: 5) {
                        ForEach(breakdown) { entry in
                            let frac = min(1.0, max(0.04, Double(entry.bytes) / Double(maxEntryBytes)))
                            HStack(spacing: 8) {
                                Text(entry.name)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 6)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.primary.opacity(0.06))
                                        Capsule()
                                            .fill(accentColor.opacity(0.65))
                                            .frame(width: max(4, geo.size.width * frac))
                                    }
                                }
                                .frame(width: 64, height: 4)
                                Text(FileSystemHelper.humanReadableSize(entry.bytes))
                                    .monospacedDigit()
                                    .fontWeight(.medium)
                                    .foregroundStyle(.primary)
                                    .frame(minWidth: 62, alignment: .trailing)
                                Button {
                                    revealInFinder(entry.url)
                                } label: {
                                    Image(systemName: "arrow.up.forward.square")
                                        .font(.caption2)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .help(L("diskspace.revealInFinder"))
                            }
                        }
                    }
                }
            } else if item.status.isActionable {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("正在量最大的几个子项…")
                }
                .foregroundStyle(.secondary)
            }

            Divider().opacity(0.35)
            HStack(spacing: 12) {
                if !item.definition.paths.isEmpty {
                    Button {
                        reveal()
                    } label: {
                        Label(L("diskspace.revealInFinder"), systemImage: "folder")
                            .font(.caption2.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
                Button {
                    toggleIgnored()
                } label: {
                    Label(
                        isIgnored ? L("cleanupview.row.unignore") : L("cleanupview.row.ignore"),
                        systemImage: isIgnored ? "eye" : "eye.slash"
                    )
                    .font(.caption2.weight(.medium))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(isIgnored ? Color.appAccent : Color.secondary)
                Spacer()
            }
        }
        .font(.caption)
        .foregroundStyle(.primary.opacity(0.88))
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 9, style: .continuous),
            legacyFill: Color.primary.opacity(0.035),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.045)),
            stroke: Color.primary.opacity(0.06)
        )
    }

    /// 尺寸单独占一列并固定宽度，右侧数字才不会被「在 Finder 中查看」按钮挤歪。
    private var statusColumn: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(sizeText)
                .font(.callout.monospacedDigit().weight(measuredBytes > 0 ? .bold : .medium))
                .foregroundStyle(
                    measuredBytes >= 500_000_000
                        ? AnyShapeStyle(accentColor)
                        : (hasSize && measuredBytes > 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                )
            if let note = statusNote {
                Text(note.text)
                    .font(.caption2)
                    .foregroundStyle(note.isWarning ? Color.orange : Color.secondary)
            }
        }
        .frame(width: 96, alignment: .trailing)
        .accessibilityHidden(true)
    }

    private struct RowHighlight {
        let legacyFill: Color
        let glassFill: Color
        let stroke: Color?
    }

    private var highlight: RowHighlight? {
        if isSelected {
            return RowHighlight(
                legacyFill: accentColor.opacity(0.07),
                glassFill: accentColor.opacity(0.10),
                stroke: accentColor.opacity(0.30)
            )
        }
        if isHovering && selectionEnabled {
            return RowHighlight(
                legacyFill: .primary.opacity(0.04),
                glassFill: .primary.opacity(0.055),
                stroke: nil
            )
        }
        return nil
    }

    private var hasSize: Bool { item.status.measuredBytes != nil }

    private var sizeText: String {
        guard let bytes = item.status.measuredBytes else { return "—" }
        return bytes == 0 ? "空" : FileSystemHelper.humanReadableSize(bytes)
    }

    private var statusNote: (text: String, isWarning: Bool)? {
        switch item.status {
        case .notScanned, .measured:
            return nil
        case .missing:
            return ("不存在", false)
        case .permissionDenied:
            return ("无权限", true)
        case .partial:
            return ("部分可读", true)
        case .excluded:
            return ("独立操作", false)
        case .cancelled:
            return ("已取消", true)
        }
    }

    /// 读屏用的完整状态描述，把分成两行显示的尺寸与备注重新合并。
    private var statusText: String {
        switch (sizeText, statusNote) {
        case let (size, .some(note)) where item.status.measuredBytes != nil:
            return "\(size)，\(note.text)"
        case let (_, .some(note)):
            return note.text
        case let (size, .none):
            return size
        }
    }
}

private struct CleanupRiskBadge: View {
    let risk: CleanupRisk

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
            Text(risk.label)
                .font(.caption2.weight(.medium))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .insetSurfaceBackground(
            Capsule(),
            legacyFill: color.opacity(0.11),
            glassFill: AnyShapeStyle(color.opacity(0.18)),
            stroke: color.opacity(0.28)
        )
        .accessibilityHidden(true)
    }

    private var icon: String {
        switch risk {
        case .safe: return "checkmark.shield"
        case .caution: return "exclamationmark.triangle"
        case .permanent: return "trash.slash"
        case .viewOnly: return "eye"
        case .external: return "terminal"
        }
    }

    private var color: Color {
        switch risk {
        case .safe: return .green
        case .caution: return .orange
        case .permanent: return .red
        case .viewOnly: return .blue
        case .external: return .purple
        }
    }
}

// MARK: - 执行结果

private struct CleanupSummaryView: View {
    let summary: CleanupExecutionSummary
    let volumeAvailableBefore: Int64?
    let volumeAvailableAfter: Int64?
    let openHistory: () -> Void

    private var accent: Color {
        summary.failureCount > 0 ? .orange : .green
    }

    private var trashedItemCount: Int {
        summary.results.reduce(0) { $0 + $1.trashedItems.count }
    }

    var body: some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: summaryIcon)
                        .font(.title2)
                        .foregroundStyle(accent)
                        .frame(width: 40, height: 40)
                        .insetSurfaceBackground(
                            RoundedRectangle(cornerRadius: 10, style: .continuous),
                            legacyFill: accent.opacity(0.14),
                            glassFill: AnyShapeStyle(accent.opacity(0.18))
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(summaryTitle)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        HStack(spacing: 8) {
                            statChip("成功", summary.successCount, .green)
                            statChip("跳过", summary.skippedCount, .secondary)
                            statChip("失败 / 部分失败", summary.failureCount, summary.failureCount > 0 ? .orange : .secondary)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("cleanup.resultSummary")
                        .accessibilityLabel(
                            "成功 \(summary.successCount) 项，跳过 \(summary.skippedCount) 项，"
                            + "失败/部分失败 \(summary.failureCount) 项；实际处理 "
                            + FileSystemHelper.humanReadableSize(summary.processedBytes)
                        )
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(L("cleanupview.summary.processedLabel"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(FileSystemHelper.humanReadableSize(summary.processedBytes))
                            .font(.title3.bold().monospacedDigit())
                            .foregroundStyle(accent)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .insetSurfaceBackground(
                        RoundedRectangle(cornerRadius: 10, style: .continuous),
                        legacyFill: accent.opacity(0.10),
                        glassFill: AnyShapeStyle(accent.opacity(0.14)),
                        stroke: accent.opacity(0.26)
                    )
                }

                if !summary.results.isEmpty {
                    Divider().opacity(0.35)
                    VStack(spacing: 4) {
                        ForEach(summary.results) { result in
                            DisclosureGroup {
                                VStack(alignment: .leading, spacing: 3) {
                                    if result.messages.isEmpty {
                                        Text("无额外信息")
                                    } else {
                                        ForEach(Array(result.messages.enumerated()), id: \.offset) { _, message in
                                            Text(message)
                                        }
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                            } label: {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(outcomeColor(result.outcome))
                                        .frame(width: 7, height: 7)
                                    Text(result.targetName)
                                        .font(.callout.weight(.medium))
                                    Text(outcomeLabel(result.outcome))
                                        .font(.caption)
                                        .foregroundStyle(outcomeColor(result.outcome))
                                    Spacer()
                                    if result.processedBytes > 0 {
                                        Text(FileSystemHelper.humanReadableSize(result.processedBytes))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }

                if trashedItemCount > 0 || volumeAvailableAfter != nil {
                    Divider().opacity(0.35)
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            if trashedItemCount > 0 {
                                Text(L("cleanupview.summary.trashNote"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let after = volumeAvailableAfter {
                                if let before = volumeAvailableBefore {
                                    let delta = after - before
                                    if delta > 0 {
                                        Text(
                                            L(
                                                "cleanupview.summary.volumeGain",
                                                FileSystemHelper.humanReadableSize(after),
                                                FileSystemHelper.humanReadableSize(delta)
                                            )
                                        )
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    } else {
                                        Text(
                                            L(
                                                "cleanupview.summary.volumeCurrent",
                                                FileSystemHelper.humanReadableSize(after)
                                            )
                                        )
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    }
                                } else {
                                    Text(
                                        L(
                                            "cleanupview.summary.volumeCurrent",
                                            FileSystemHelper.humanReadableSize(after)
                                        )
                                    )
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer(minLength: 8)
                        if trashedItemCount > 0 {
                            Button {
                                openHistory()
                            } label: {
                                Label(L("cleanupview.summary.openRestore"), systemImage: "arrow.uturn.backward")
                                    .font(.caption2.weight(.medium))
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
    }

    private func statChip(_ title: String, _ count: Int, _ tint: Color) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .foregroundStyle(.secondary)
            Text("\(count)")
                .monospacedDigit()
                .fontWeight(.semibold)
                .foregroundStyle(tint)
        }
        .font(.caption2)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .insetSurfaceBackground(
            Capsule(),
            legacyFill: Color.primary.opacity(0.05),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.06))
        )
    }

    private var summaryTitle: String {
        if summary.cancelled { return "操作已取消，结果已保留" }
        if summary.failureCount > 0 { return "操作完成，但有项目未成功" }
        return "操作完成"
    }

    private var summaryIcon: String {
        summary.failureCount > 0 ? "exclamationmark.triangle.fill" : "checkmark.seal.fill"
    }

    private func outcomeLabel(_ outcome: CleanupItemOutcome) -> String {
        switch outcome {
        case .success: return "成功"
        case .partial: return "部分成功"
        case .skipped: return "已跳过"
        case .failed: return "失败"
        case .cancelled: return "已取消"
        }
    }

    private func outcomeColor(_ outcome: CleanupItemOutcome) -> Color {
        switch outcome {
        case .success: return .green
        case .partial: return .orange
        case .skipped, .cancelled: return .secondary
        case .failed: return .red
        }
    }
}

// MARK: - 分组

/// 页头全选与分组全选共用的三态。
enum CleanupBulkSelectionState: Equatable {
    case empty
    case mixed
    case all
}

/// 按 `CleanupCategory` 归并后的展示单元。
struct CleanupItemGroup: Identifiable {
    let category: CleanupCategory
    let items: [CleanupScanItem]

    var id: String { category.rawValue }

    var totalBytes: Int64? {
        let measured = items.compactMap(\.status.measuredBytes)
        guard !measured.isEmpty else { return nil }
        return measured.reduce(0, +)
    }

    /// 组内已量出大小的合计；一项都没量出来时不显示，避免把「未扫描」说成 0。
    var totalText: String? {
        guard let total = totalBytes else { return nil }
        return total == 0 ? "空" : FileSystemHelper.humanReadableSize(total)
    }
}

@MainActor
private final class CleanupViewModel: ObservableObject {
    /// 单例：页面切换不丢状态，后台任务持续运行。
    static let shared = CleanupViewModel()

    @Published private(set) var session: CleanupSessionState
    @Published private(set) var items: [CleanupScanItem]
    @Published private(set) var summary: CleanupExecutionSummary?
    @Published private(set) var progressText = ""
    @Published private(set) var progressFraction: Double? = nil
    @Published private(set) var fullDiskAccess: CleanupFullDiskAccessStatus = .unknown
    @Published private(set) var standaloneLog = ""
    @Published private(set) var standaloneOK: Bool?
    @Published private(set) var standaloneRunning = false
    /// 外部工具是否在 PATH 里。渲染期只读这份快照，绝不现场 `which`。
    @Published private(set) var availableExternalToolIDs: Set<String>
    /// 已折叠的分组。切页仍保留；写入 UserDefaults 以便下次启动还在。
    @Published private(set) var collapsedCategoryIDs: Set<String>
    /// 用户清理偏好（忽略白名单、时间保护窗口、自定义工程扫描目录）。
    @Published private(set) var preferences: CleanupPreferences
    @Published private(set) var lastVolumeAvailableBefore: Int64?
    @Published private(set) var lastVolumeAvailableAfter: Int64?

    private let seedDefinitions: [CleanupTargetDefinition]
    private var activePolicy: CleanupPathPolicy
    private var report: CleanupScanReport?
    private var operation: Task<Void, Never>?
    private var activationObserver: NSObjectProtocol?
    private var hasUserCollapsePreference: Bool

    init() {
        let definitions = CleanupService.definitions()
        self.seedDefinitions = definitions
        activePolicy = CleanupService.makePolicy(definitions: definitions)
        preferences = CleanupPreferences.load()
        let selectableIDs = Set(definitions.filter(\.isSelectable).map(\.id))
        session = CleanupSessionState(
            targetIDs: selectableIDs,
            defaultSelectedIDs: Set(
                definitions.filter { $0.isSelectable && $0.defaultSelected }.map(\.id)
            )
        )
        items = definitions.map {
            CleanupScanItem(definition: $0, status: .notScanned, validatedPaths: [])
        }
        // Homebrew / 模拟器不查 PATH，可先露出按钮；其余等后台探测。
        availableExternalToolIDs = Set(
            CleanupExternalTool.allCases.compactMap { tool in
                switch tool {
                case .homebrew, .simulatorRuntimes, .simulatorUnavailableDevices: return tool.targetID
                default: return nil
                }
            }
        )
        let savedCollapsed = UserDefaults.standard.stringArray(forKey: Self.collapsedDefaultsKey)
        hasUserCollapsePreference = (savedCollapsed != nil)
        collapsedCategoryIDs = Set(savedCollapsed ?? [])
        Task { await self.probeExternalTools() }
    }

    private static let collapsedDefaultsKey = "cleanup.collapsedCategories"

    var hasCustomPreferences: Bool {
        preferences.minimumAgeDays > 0
            || !preferences.ignoredTargetIDs.isEmpty
            || !preferences.customProjectRoots.isEmpty
    }

    var itemNamesByID: [String: String] {
        Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.definition.name) })
    }

    func isIgnored(_ id: String) -> Bool {
        preferences.ignoredTargetIDs.contains(id)
    }

    func toggleIgnored(_ id: String) {
        if preferences.ignoredTargetIDs.contains(id) {
            preferences.ignoredTargetIDs.remove(id)
        } else {
            preferences.ignoredTargetIDs.insert(id)
            session.setSelected(id, false)
        }
        persistPreferences()
    }

    func removeIgnored(_ id: String) {
        preferences.ignoredTargetIDs.remove(id)
        persistPreferences()
    }

    func clearIgnored() {
        preferences.ignoredTargetIDs.removeAll()
        persistPreferences()
    }

    func setAutoSelectSafeItems(_ enabled: Bool) {
        guard preferences.autoSelectSafeItems != enabled else { return }
        preferences.autoSelectSafeItems = enabled
        persistPreferences()
        if enabled && session.phase == .ready && session.selectedCount == 0 {
            selectSafe()
        }
    }

    func setMinimumAgeDays(_ days: Int) {
        let clamped = max(0, days)
        guard preferences.minimumAgeDays != clamped else { return }
        preferences.minimumAgeDays = clamped
        persistPreferences()
        if session.canScan {
            scan()
        }
    }

    func addCustomProjectRoot(_ url: URL) -> String? {
        do {
            let valid = try CleanupPreferences.validateCustomProjectRoot(url)
            if !preferences.customProjectRoots.contains(valid.path) {
                preferences.customProjectRoots.append(valid.path)
                preferences.customProjectRoots.sort()
                persistPreferences()
                if session.canScan {
                    scan()
                }
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func removeCustomProjectRoot(_ path: String) {
        preferences.customProjectRoots.removeAll { $0 == path }
        persistPreferences()
        if session.canScan {
            scan()
        }
    }

    private func persistPreferences() {
        _ = try? CleanupPreferences.save(preferences)
    }

    func isGroupExpanded(_ group: CleanupItemGroup) -> Bool {
        !collapsedCategoryIDs.contains(group.id)
    }

    func toggleGroupExpanded(_ group: CleanupItemGroup) {
        hasUserCollapsePreference = true
        if collapsedCategoryIDs.contains(group.id) {
            collapsedCategoryIDs.remove(group.id)
        } else {
            collapsedCategoryIDs.insert(group.id)
        }
        UserDefaults.standard.set(
            Array(collapsedCategoryIDs).sorted(),
            forKey: Self.collapsedDefaultsKey
        )
    }

    func expandAllGroups() {
        hasUserCollapsePreference = true
        collapsedCategoryIDs.removeAll()
        UserDefaults.standard.set([], forKey: Self.collapsedDefaultsKey)
    }

    func collapseAllGroups() {
        hasUserCollapsePreference = true
        collapsedCategoryIDs = Set(groups.map(\.id))
        UserDefaults.standard.set(
            Array(collapsedCategoryIDs).sorted(),
            forKey: Self.collapsedDefaultsKey
        )
    }

    func selectableIDs(in group: CleanupItemGroup) -> Set<String> {
        Set(
            group.items
                .filter {
                    !isIgnored($0.id)
                        && $0.definition.isSelectable
                        && (report == nil || $0.status.isActionable)
                }
                .map(\.id)
        )
    }

    func selectableIDs(in groups: [CleanupItemGroup]) -> Set<String> {
        groups.reduce(into: Set<String>()) { acc, group in
            acc.formUnion(selectableIDs(in: group))
        }
    }

    func selectVisible(in groups: [CleanupItemGroup]) {
        let visible = selectableIDs(in: groups)
        guard !visible.isEmpty else { return }
        session.replaceSelection(with: visible)
    }

    func selectedCount(in group: CleanupItemGroup) -> Int {
        session.selectedIDs.intersection(Set(group.items.map(\.id))).count
    }

    func groupSelectionState(for group: CleanupItemGroup) -> CleanupBulkSelectionState {
        let ids = selectableIDs(in: group)
        guard !ids.isEmpty else { return .empty }
        let selected = session.selectedIDs.intersection(ids)
        if selected.isEmpty { return .empty }
        if selected == ids { return .all }
        return .mixed
    }

    func toggleGroupSelection(_ group: CleanupItemGroup) {
        let ids = selectableIDs(in: group)
        guard !ids.isEmpty else { return }
        if session.selectedIDs.intersection(ids) == ids {
            session.replaceSelection(with: session.selectedIDs.subtracting(ids))
        } else {
            session.replaceSelection(with: session.selectedIDs.union(ids))
        }
    }

    /// 行上的「单独执行」。只认已探测到的工具，避免 ForEach 渲染时跑 `which`。
    func externalRunner(for item: CleanupScanItem) -> (() -> Void)? {
        guard let tool = CleanupExternalTool(targetID: item.id),
              availableExternalToolIDs.contains(tool.targetID)
        else {
            return nil
        }
        return { self.runStandalone { try tool.run() } }
    }

    private func probeExternalTools() async {
        let ids = await Task.detached(priority: .utility) {
            Set(CleanupExternalTool.allCases.filter(\.isAvailable).map(\.rawValue))
        }.value
        availableExternalToolIDs = ids
    }

    var groups: [CleanupItemGroup] {
        CleanupCategory.allCases.compactMap { category in
            let matched = items.filter { $0.definition.category == category }
            return matched.isEmpty ? nil : CleanupItemGroup(category: category, items: matched)
        }
    }

    var selectedItems: [CleanupScanItem] {
        items.filter { session.selectedIDs.contains($0.id) }
    }

    var selectedBytes: Int64 {
        items
            .filter { session.selectedIDs.contains($0.id) }
            .compactMap(\.status.measuredBytes)
            .reduce(0, +)
    }

    var totalMeasuredBytes: Int64 {
        items
            .filter { !isIgnored($0.id) }
            .compactMap(\.status.measuredBytes)
            .reduce(0, +)
    }

    var totalSelectableMeasuredBytes: Int64 {
        items
            .filter { !isIgnored($0.id) && $0.definition.isSelectable && $0.status.isActionable }
            .compactMap(\.status.measuredBytes)
            .reduce(0, +)
    }

    var categoryBreakdown: [(category: CleanupCategory, bytes: Int64)] {
        CleanupCategory.allCases.compactMap { category in
            let bytes = items
                .filter { !isIgnored($0.id) && $0.definition.category == category }
                .compactMap(\.status.measuredBytes)
                .reduce(0, +)
            return bytes > 0 ? (category, bytes) : nil
        }
    }

    var estimatedFreeText: String {
        let bytes = selectedBytes
        return bytes > 0 ? FileSystemHelper.humanReadableSize(bytes) : "—"
    }

    var selectionSummary: String { headerSelectionSummary }

    var headerSelectionSummary: String {
        guard hasScanned else { return L("cleanupview.notScanned") }
        let actionable = nonEmptyActionableSelectableIDs.count
        if session.selectedCount == 0 {
            return L("cleanupview.selection.none", actionable)
        }
        return L(
            "cleanupview.selection.summary",
            session.selectedCount,
            estimatedFreeText,
            actionable
        )
    }

    var safeSelectableIDs: Set<String> {
        Set(
            items
                .filter {
                    !isIgnored($0.id)
                        && $0.definition.risk == .safe
                        && $0.definition.isSelectable
                        && (report == nil || ($0.status.isActionable && ($0.status.measuredBytes ?? 0) > 0))
                }
                .map(\.id)
        )
    }

    var safeSelectionState: CleanupBulkSelectionState {
        let safe = safeSelectableIDs
        guard !safe.isEmpty else { return .empty }
        let selectedSafe = session.selectedIDs.intersection(safe)
        if selectedSafe.isEmpty { return .empty }
        if selectedSafe == safe { return .all }
        return .mixed
    }

    func toggleSelectSafe() {
        if safeSelectionState == .all {
            selectNone()
        } else {
            selectSafe()
        }
    }

    var hasPermanentSelection: Bool {
        items.contains {
            session.selectedIDs.contains($0.id) && $0.definition.action == .emptyTrashPermanently
        }
    }

    var hasScanned: Bool { report != nil }
    var hasHistory: Bool { FileManager.default.fileExists(atPath: CleanupService.historyURL.path) }
    var hasPermissionDeniedItems: Bool {
        items.contains {
            if case .permissionDenied = $0.status { return true }
            return false
        }
    }

    var showsPermissionBanner: Bool {
        hasPermissionDeniedItems || fullDiskAccess == .denied
    }

    var fullDiskAccessSummary: String {
        switch fullDiskAccess {
        case .granted:
            return "完全磁盘访问：已授予"
        case .denied:
            return "完全磁盘访问：未授予。容器缓存不会显示成空目录。"
        case .unknown:
            return "完全磁盘访问：未能确认。未授权时不会把受保护目录显示成空。"
        }
    }

    func selectionBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { self.session.selectedIDs.contains(id) },
            set: { self.session.setSelected(id, $0) }
        )
    }

    func selectionEnabled(for item: CleanupScanItem) -> Bool {
        !isIgnored(item.id)
            && item.definition.isSelectable
            && session.phase == .ready
            && item.status.isActionable
    }

    func selectAll() {
        if report != nil {
            session.replaceSelection(with: actionableSelectableIDs)
        } else {
            session.selectAll()
        }
    }

    func selectSafe() {
        session.selectSafe(safeSelectableIDs)
    }

    func selectNone() {
        session.selectNone()
    }

    func reveal(_ item: CleanupScanItem) {
        if let path = item.definition.paths.first(where: {
            FileManager.default.fileExists(atPath: $0.path)
        }) {
            NSWorkspace.shared.activateFileViewerSelecting([path])
        }
    }

    func revealHistory() {
        guard hasHistory else { return }
        NSWorkspace.shared.activateFileViewerSelecting([CleanupService.historyURL])
    }

    /// 「完全磁盘访问」属于 TCC 权限，系统没有可编程的申请弹窗，
    /// 只能打开设置面板引导用户手动启用；用户切回 App 后自动重新扫描。
    func requestFullDiskAccess() {
        let appURL = Bundle.main.bundleURL
        if FileManager.default.fileExists(atPath: appURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([appURL])
        }
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
        ]
        for value in candidates {
            if let url = URL(string: value), NSWorkspace.shared.open(url) { break }
        }
        armRescanOnActivation()
    }

    deinit {
        operation?.cancel()
        if let observer = activationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// 等待用户从系统设置切回本 App，回来后重扫一次并解除监听。
    private func armRescanOnActivation() {
        guard activationObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let observer = self.activationObserver {
                    NotificationCenter.default.removeObserver(observer)
                    self.activationObserver = nil
                }
                if self.session.canScan {
                    self.scan()
                }
            }
        }
    }

    /// 页面出现时自动扫描一次；已有结果或正在运行则不重复。
    func scanIfNeeded() {
        guard session.phase == .idle else { return }
        scan()
    }

    func scan() {
        guard session.startScanning() else { return }
        progressText = "正在扫描允许范围内的文件…"
        progressFraction = 0
        items = seedDefinitions.map {
            CleanupScanItem(definition: $0, status: .notScanned, validatedPaths: [])
        }
        let seedDefinitions = self.seedDefinitions
        let preferencesSnapshot = self.preferences

        operation = Task { [weak self] in
            let (plan, report) = await Self.scanOffMain(
                seedDefinitions: seedDefinitions,
                preferences: preferencesSnapshot,
                onProgress: Self.progressUpdater(verb: "扫描")
            )
            guard let self else { return }
            self.applyScanReport(report, plan: plan, applyAutoSelect: true)
            self.progressText = report.cancelled ? "扫描已取消" : "扫描完成"
            self.progressFraction = nil
            self.operation = nil
        }
    }

    func clean(allowPermanentTrash: Bool) {
        guard let report, session.startCleaning() else { return }
        progressText = "正在逐项检查并处理所选内容…"
        progressFraction = 0
        summary = nil
        lastVolumeAvailableBefore = CleanupService.availableVolumeBytes()
        lastVolumeAvailableAfter = nil
        let selectedIDs = session.selectedIDs
        let policy = self.activePolicy
        let minimumLogAgeDays = preferences.minimumAgeDays
        let ignoredTargetIDs = preferences.ignoredTargetIDs

        operation = Task { [weak self] in
            let summary = await Self.executeOffMain(
                report: report,
                selectedIDs: selectedIDs,
                policy: policy,
                allowPermanentTrash: allowPermanentTrash,
                minimumLogAgeDays: minimumLogAgeDays,
                ignoredTargetIDs: ignoredTargetIDs,
                onProgress: Self.progressUpdater(verb: "处理")
            )
            guard let self else { return }
            self.summary = summary
            self.lastVolumeAvailableAfter = CleanupService.availableVolumeBytes()
            _ = try? CleanupService.appendHistory(summary)
            self.objectWillChange.send()
            self.session.finishCleaning(cancelled: summary.cancelled || Task.isCancelled)
            self.progressText = summary.cancelled ? "清理已取消，正在重新扫描…" : "清理完成，正在重新扫描…"
            self.progressFraction = 0
            self.beginRequiredRescan()
        }
    }

    func cancel() {
        operation?.cancel()
    }

    var canRunStandalone: Bool { !standaloneRunning && !session.isBusy }

    func resetStandaloneLog() {
        standaloneLog = ""
        standaloneOK = nil
    }

    func runStandalone(
        _ work: @escaping @Sendable () throws -> CommandResult,
        onComplete: (@MainActor () -> Void)? = nil
    ) {
        guard canRunStandalone else { return }
        standaloneRunning = true
        standaloneOK = nil
        Task {
            do {
                let r = try await Task.detached(priority: .userInitiated) { try work() }.value
                var text = r.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty {
                    text = r.succeeded
                        ? L("cleanupview.doneNoOutput")
                        : L("cleanupview.exitCode", Int(r.exitCode))
                }
                if !r.succeeded {
                    throw NSError(
                        domain: "Cleanup",
                        code: Int(r.exitCode),
                        userInfo: [NSLocalizedDescriptionKey: text]
                    )
                }
                standaloneLog = text
                standaloneOK = true
            } catch {
                standaloneLog = error.localizedDescription
                standaloneOK = false
            }
            standaloneRunning = false
            onComplete?()
        }
    }

    private func applyScanReport(
        _ report: CleanupScanReport,
        plan: CleanupScanPlan,
        applyAutoSelect: Bool
    ) {
        self.report = report
        items = report.items
        activePolicy = plan.policy
        fullDiskAccess = plan.fullDiskAccess
        session.finishScanning(cancelled: report.cancelled || Task.isCancelled)
        session.updateKnownTargets(Set(report.items.filter(\.definition.isSelectable).map(\.id)))
        // 扫描成功后收敛选择：不存在/无权限/已忽略的项目勾着也清不了东西。
        if !report.cancelled {
            if applyAutoSelect && preferences.autoSelectSafeItems {
                // 默认自动勾选「安全可再生」且有占用的项；需谨慎项、废纸篓与外部工具永不自动勾选。
                session.replaceSelection(with: safeSelectableIDs)
            } else if !applyAutoSelect {
                // 清理后的自动重扫不再自动勾选剩余项，呈现清爽的清理后状态。
                session.selectNone()
            } else {
                session.replaceSelection(
                    with: session.selectedIDs.intersection(actionableSelectableIDs)
                )
            }
            // 首次扫描且用户没有手动设置折叠偏好时，自动展开占用最大的 2 组，减少进入后一排折叠需要逐个点开。
            if !hasUserCollapsePreference {
                let ranked = categoryBreakdown
                    .sorted { $0.bytes > $1.bytes }
                    .map { $0.category.rawValue }
                let autoExpand = Set(ranked.prefix(2))
                if !autoExpand.isEmpty {
                    let allCategories = Set(CleanupCategory.allCases.map(\.rawValue))
                    collapsedCategoryIDs = allCategories.subtracting(autoExpand)
                }
            }
        }
    }

    private var actionableSelectableIDs: Set<String> {
        Set(
            items
                .filter { !isIgnored($0.id) && $0.definition.isSelectable && $0.status.isActionable }
                .map(\.id)
        )
    }

    /// 顶部计数口径与「有占用」胶囊对齐：只统计真实有占用（> 0 B）且未被忽略的可清理项。
    private var nonEmptyActionableSelectableIDs: Set<String> {
        Set(
            items
                .filter {
                    !isIgnored($0.id)
                        && $0.definition.isSelectable
                        && $0.status.isActionable
                        && ($0.status.measuredBytes ?? 0) > 0
                }
                .map(\.id)
        )
    }

    private func beginRequiredRescan() {
        guard session.startRequiredRescan() else {
            operation = nil
            progressFraction = nil
            return
        }
        let seedDefinitions = self.seedDefinitions
        let preferencesSnapshot = self.preferences
        operation = Task { [weak self] in
            let (plan, report) = await Self.scanOffMain(
                seedDefinitions: seedDefinitions,
                preferences: preferencesSnapshot,
                onProgress: Self.progressUpdater(verb: "重新扫描")
            )
            guard let self else { return }
            self.applyScanReport(report, plan: plan, applyAutoSelect: false)
            self.progressText = report.cancelled ? "重新扫描已取消" : "已按最新文件状态重新扫描"
            self.progressFraction = nil
            self.operation = nil
        }
    }

    /// 生成把逐项进度回传到主线程的回调（在后台线程被调用）。
    nonisolated private static func progressUpdater(
        verb: String
    ) -> @Sendable (CleanupProgress) -> Void {
        { event in
            Task { @MainActor in
                let model = CleanupViewModel.shared
                guard model.session.isBusy else { return }
                model.progressText = "正在\(verb) \(event.targetName)（\(event.index)/\(event.total)）…"
                if event.total > 0 {
                    model.progressFraction = min(1.0, max(0.0, Double(event.index) / Double(event.total)))
                }
            }
        }
    }

    nonisolated private static func scanOffMain(
        seedDefinitions: [CleanupTargetDefinition],
        preferences: CleanupPreferences,
        onProgress: @escaping @Sendable (CleanupProgress) -> Void
    ) async -> (CleanupScanPlan, CleanupScanReport) {
        let worker = Task.detached(priority: .userInitiated) {
            let plan = CleanupService.makeScanPlan(
                seedDefinitions: seedDefinitions,
                preferences: preferences
            )
            let report = CleanupService.scan(
                plan: plan,
                cancellation: { Task.isCancelled },
                progress: onProgress
            )
            return (plan, report)
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    nonisolated private static func executeOffMain(
        report: CleanupScanReport,
        selectedIDs: Set<String>,
        policy: CleanupPathPolicy,
        allowPermanentTrash: Bool,
        minimumLogAgeDays: Int,
        ignoredTargetIDs: Set<String>,
        onProgress: @escaping @Sendable (CleanupProgress) -> Void
    ) async -> CleanupExecutionSummary {
        let worker = Task.detached(priority: .userInitiated) {
            CleanupService.execute(
                report: report,
                selectedIDs: selectedIDs,
                policy: policy,
                allowPermanentTrash: allowPermanentTrash,
                minimumLogAgeDays: minimumLogAgeDays,
                ignoredTargetIDs: ignoredTargetIDs,
                cancellation: { Task.isCancelled },
                progress: onProgress
            )
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}

// MARK: - 独立工具操作区（两列响应式卡片）

private struct CleanupStandaloneActionsView: View {
    @ObservedObject var model: CleanupViewModel
    @State private var snapshots: [SnapshotEntry] = []
    @State private var snapshotQuerying = false
    @State private var confirmDocker = false
    @State private var confirmThin = false
    @State private var confirmHomebrew = false
    @State private var confirmSimulator = false
    @State private var confirmSimulatorDevices = false
    @State private var homebrewReclaimable: String?
    @State private var dockerReclaimable: String?
    @State private var simulatorListing = CleanupSimulatorListing.empty

    private var snapshotRetention: SnapshotRetentionPlan {
        RepairService.retentionPlan(for: snapshots)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "wrench.and.screwdriver.fill")
                    .font(.callout)
                    .foregroundStyle(Color.appAccent)
                Text(L("cleanupview.standalone.title"))
                    .font(.title3.bold())
                Text(L("cleanupview.standalone.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
            }
            .padding(.top, 4)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 14)], alignment: .leading, spacing: 14) {
                homebrewCard
                simulatorCard
                dockerCard
                snapshotsCard
            }

            if !model.standaloneLog.isEmpty || model.standaloneRunning {
                Card(padding: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(L("cleanupview.console"), systemImage: "terminal")
                                .font(.callout.weight(.semibold))
                            if model.standaloneRunning { ProgressView().controlSize(.small) }
                            Spacer()
                            StatusBadge(ok: model.standaloneOK)
                            if !model.standaloneLog.isEmpty {
                                Button { model.resetStandaloneLog() } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        ConsoleView(text: model.standaloneLog, minHeight: 72)
                    }
                }
            }
        }
        .task {
            await refreshInventory()
        }
    }

    private func refreshInventory() async {
        let brewBytes = await Task.detached(priority: .utility) {
            CleanupExternalTool.estimateHomebrewCacheBytes()
        }.value
        if let brewBytes, brewBytes > 0 {
            homebrewReclaimable = FileSystemHelper.humanReadableSize(brewBytes)
        } else {
            homebrewReclaimable = nil
        }

        let listing = await Task.detached(priority: .utility) {
            CleanupSimulatorListing.load()
        }.value
        simulatorListing = listing
        let bytes = await Task.detached(priority: .utility) {
            RepairService.queryDockerReclaimable()
        }.value
        if let bytes, bytes > 0 {
            dockerReclaimable = FileSystemHelper.humanReadableSize(bytes)
        } else {
            dockerReclaimable = nil
        }
    }

    private var homebrewCard: some View {
        standaloneCardShell(
            icon: "mug.fill",
            tint: .orange,
            title: L("cleanupview.homebrew.title"),
            risk: .caution
        ) {
            Button { confirmHomebrew = true } label: {
                Label(L("cleanupview.homebrew.action"), systemImage: "play.fill")
                    .font(.caption.weight(.semibold))
            }
            .disabled(!model.canRunStandalone)
            .confirmationDialog(
                L("cleanupview.homebrew.confirm.title"),
                isPresented: $confirmHomebrew,
                titleVisibility: .visible
            ) {
                Button(L("cleanupview.homebrew.action"), role: .destructive) {
                    model.runStandalone({ try CleanupExternalTool.homebrew.run() }) {
                        Task { await refreshInventory() }
                    }
                }
                Button(L("common.cancel"), role: .cancel) {}
            } message: {
                Text(L("cleanupview.homebrew.detail"))
            }
        } bodyContent: {
            Text(L("cleanupview.homebrew.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let homebrewReclaimable {
                Label(L("cleanupview.homebrew.reclaimable", homebrewReclaimable), systemImage: "arrow.down.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .insetSurfaceBackground(
                        Capsule(),
                        legacyFill: Color.orange.opacity(0.10),
                        glassFill: AnyShapeStyle(Color.orange.opacity(0.15))
                    )
            }
            Spacer(minLength: 4)
            commandPreview(CleanupExternalTool.homebrew.commandPreview)
        }
    }

    private var simulatorCard: some View {
        standaloneCardShell(
            icon: "iphone.gen3",
            tint: .blue,
            title: L("cleanupview.simulator.title"),
            risk: .caution
        ) {
            HStack(spacing: 6) {
                Button { confirmSimulator = true } label: {
                    Label(L("cleanupview.simulator.action"), systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                }
                .disabled(!model.canRunStandalone)
                .confirmationDialog(
                    L("cleanupview.simulator.confirm.title"),
                    isPresented: $confirmSimulator,
                    titleVisibility: .visible
                ) {
                    Button(L("cleanupview.simulator.action"), role: .destructive) {
                        model.runStandalone({ try CleanupExternalTool.simulatorRuntimes.run() }) {
                            Task { await refreshInventory() }
                        }
                    }
                    Button(L("common.cancel"), role: .cancel) {}
                } message: {
                    Text(L("cleanupview.simulator.detail"))
                }

                Button { confirmSimulatorDevices = true } label: {
                    Label(L("cleanupview.simulator.devices.action"), systemImage: "iphone.slash")
                        .font(.caption.weight(.semibold))
                }
                .disabled(!model.canRunStandalone)
                .confirmationDialog(
                    L("cleanupview.simulator.devices.confirm.title"),
                    isPresented: $confirmSimulatorDevices,
                    titleVisibility: .visible
                ) {
                    Button(L("cleanupview.simulator.devices.action"), role: .destructive) {
                        model.runStandalone({ try CleanupExternalTool.simulatorUnavailableDevices.run() }) {
                            Task { await refreshInventory() }
                        }
                    }
                    Button(L("common.cancel"), role: .cancel) {}
                } message: {
                    Text(L("cleanupview.simulator.devices.detail"))
                }
            }
        } bodyContent: {
            Text(L("cleanupview.simulator.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if simulatorListing.unavailableRuntimeCount > 0 || !simulatorListing.unavailableDeviceNames.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(
                        L(
                            "cleanupview.simulator.inventory",
                            simulatorListing.unavailableRuntimeCount,
                            simulatorListing.unavailableDeviceNames.count
                        )
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.blue)
                    if !simulatorListing.unavailableDeviceNames.isEmpty {
                        Text(simulatorListing.unavailableDeviceNames.prefix(4).joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .insetSurfaceBackground(
                    RoundedRectangle(cornerRadius: 7, style: .continuous),
                    legacyFill: Color.blue.opacity(0.08),
                    glassFill: AnyShapeStyle(Color.blue.opacity(0.12))
                )
            }
            Spacer(minLength: 4)
            commandPreview(
                CleanupExternalTool.simulatorRuntimes.commandPreview
                + "\n"
                + CleanupExternalTool.simulatorUnavailableDevices.commandPreview
            )
        }
    }

    private var dockerCard: some View {
        standaloneCardShell(
            icon: "shippingbox.fill",
            tint: .red,
            title: L("cleanupview.docker.title"),
            risk: .danger
        ) {
            Button(role: .destructive) { confirmDocker = true } label: {
                Label(L("cleanupview.docker.action"), systemImage: "trash")
                    .font(.caption.weight(.semibold))
            }
            .disabled(!model.canRunStandalone)
            .confirmationDialog(
                L("cleanupview.docker.confirm.title"),
                isPresented: $confirmDocker,
                titleVisibility: .visible
            ) {
                Button(L("cleanupview.docker.confirm.run"), role: .destructive) { runDockerPrune() }
                Button(L("common.cancel"), role: .cancel) {}
            } message: {
                Text(L("cleanupview.docker.detail"))
            }
        } bodyContent: {
            Text(L("cleanupview.docker.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let dockerReclaimable {
                Label(L("cleanupview.docker.reclaimable", dockerReclaimable), systemImage: "flame.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .insetSurfaceBackground(
                        Capsule(),
                        legacyFill: Color.orange.opacity(0.10),
                        glassFill: AnyShapeStyle(Color.orange.opacity(0.15))
                    )
            }
            Spacer(minLength: 4)
            commandPreview(RepairService.dockerPruneCommand)
        }
    }

    private var snapshotsCard: some View {
        standaloneCardShell(
            icon: "clock.arrow.circlepath",
            tint: .teal,
            title: L("cleanupview.snapshots.title"),
            risk: .caution
        ) {
            Button { querySnapshots() } label: {
                Label(
                    snapshotQuerying ? L("cleanupview.snapshots.querying") : L("cleanupview.snapshots.list"),
                    systemImage: "magnifyingglass"
                )
                .font(.caption.weight(.semibold))
            }
            .disabled(snapshotQuerying)
        } bodyContent: {
            Text(L("cleanupview.snapshots.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if snapshots.isEmpty {
                Text(L("cleanupview.snapshots.empty"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else {
                VStack(spacing: 4) {
                    ForEach(snapshots) { snap in
                        HStack(spacing: 6) {
                            Image(systemName: "camera.aperture")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(snap.date)
                                .font(.system(.caption2, design: .monospaced))
                            if snapshotRetention.keptDates.contains(snap.date) {
                                Text(L("cleanupview.snapshots.kept"))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .insetSurfaceBackground(
                                        Capsule(),
                                        legacyFill: Color.green.opacity(0.12),
                                        glassFill: AnyShapeStyle(Color.green.opacity(0.16))
                                    )
                            }
                            Spacer()
                            Button(role: .destructive) { deleteSnapshot(snap.date) } label: {
                                Text(L("cleanupview.snapshots.delete"))
                                    .font(.caption2)
                            }
                            .buttonStyle(.borderless)
                            .disabled(!model.canRunStandalone)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .insetSurfaceBackground(
                            RoundedRectangle(cornerRadius: 7, style: .continuous),
                            legacyFill: Color.primary.opacity(0.035),
                            glassFill: AnyShapeStyle(Color.primary.opacity(0.045))
                        )
                    }
                }
            }

            Spacer(minLength: 4)
            commandPreview(RepairService.thinSnapshotsPreview(for: snapshots))

            Button(role: .destructive) { confirmThin = true } label: {
                Label(L("cleanupview.snapshots.thin"), systemImage: "arrow.down.circle")
                    .font(.caption.weight(.semibold))
            }
            .disabled(!model.canRunStandalone || (!snapshots.isEmpty && snapshotRetention.removableDates.isEmpty))
            .confirmationDialog(
                L("cleanupview.snapshots.thin.confirm.title"),
                isPresented: $confirmThin,
                titleVisibility: .visible
            ) {
                Button(L("cleanupview.snapshots.thin"), role: .destructive) { runThinSnapshots() }
                Button(L("common.cancel"), role: .cancel) {}
            } message: {
                Text(L("cleanupview.snapshots.detail"))
            }
        }
    }

    private func standaloneCardShell<Trailing: View, BodyContent: View>(
        icon: String,
        tint: Color,
        title: String,
        risk: RiskLevel,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder bodyContent: () -> BodyContent
    ) -> some View {
        let trailingView = trailing()
        let contentView = bodyContent()
        return Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: 32, height: 32)
                        .insetSurfaceBackground(
                            RoundedRectangle(cornerRadius: 8, style: .continuous),
                            legacyFill: tint.opacity(0.14),
                            glassFill: AnyShapeStyle(tint.opacity(0.18))
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                        RiskBadge(risk: risk)
                    }

                    Spacer(minLength: 6)

                    trailingView
                }

                contentView
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func commandPreview(_ command: String) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(command)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton(text: command)
                .labelStyle(.iconOnly)
                .font(.caption)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 8, style: .continuous),
            legacyFill: Color.primary.opacity(0.04),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.05)),
            stroke: Color.primary.opacity(0.06)
        )
    }

    private func runDockerPrune() {
        model.runStandalone({ try RepairService.dockerPrune() }) {
            Task { await refreshInventory() }
        }
    }

    private func runThinSnapshots() {
        model.runStandalone { try RepairService.thinSnapshots() }
    }

    private func querySnapshots() {
        snapshotQuerying = true
        DispatchQueue.global(qos: .userInitiated).async {
            let list = RepairService.localSnapshots()
            DispatchQueue.main.async {
                snapshots = list
                snapshotQuerying = false
            }
        }
    }

    private func deleteSnapshot(_ date: String) {
        model.runStandalone { try RepairService.deleteSnapshot(date: date) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { querySnapshots() }
    }
}
