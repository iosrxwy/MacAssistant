import AppKit
import SwiftUI
import MacAssistantKit

struct LaunchItemsView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all
        case autoStart
        case onDemand
        case running
        case disabled
        case orphan

        var id: String { rawValue }

        static var primaryTabs: [Filter] {
            [.all, .autoStart, .onDemand, .orphan]
        }

        var title: String {
            L("launchitems.filter.\(rawValue)")
        }
    }

    private struct SectionGroup: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let symbol: String
        let tint: Color
        let items: [LaunchItemEntry]
    }

    @State private var items: [LaunchItemEntry] = []
    @State private var loading = false
    @State private var busyID: String?
    @State private var filter: Filter = .all
    @State private var searchQuery = ""
    @State private var expandedIDs: Set<String> = []
    @State private var errorMessage: String?
    @State private var statusBanner: String?
    @State private var inspectingItem: LaunchItemEntry?
    @State private var inspectingContent = ""
    @State private var pendingTrashItem: LaunchItemEntry?

    private var orphanCount: Int {
        items.filter(\.isOrphan).count
    }

    private var runningCount: Int {
        items.filter(\.isRunning).count
    }

    private var disabledCount: Int {
        items.filter { !$0.isEnabled }.count
    }

    private var filteredItems: [LaunchItemEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            switch filter {
            case .all: break
            case .autoStart: if !item.runsAutomatically || item.isOrphan { return false }
            case .onDemand: if !item.isOnDemandOnly { return false }
            case .running: if !item.isRunning { return false }
            case .disabled: if item.isEnabled { return false }
            case .orphan: if !item.isOrphan { return false }
            }
            if !q.isEmpty {
                let presentation = item.presentation
                return presentation.title.localizedCaseInsensitiveContains(q)
                    || presentation.summary.localizedCaseInsensitiveContains(q)
                    || (presentation.sourceName?.localizedCaseInsensitiveContains(q) == true)
                    || item.label.localizedCaseInsensitiveContains(q)
                    || item.displayCommand.localizedCaseInsensitiveContains(q)
                    || item.plistURL.lastPathComponent.localizedCaseInsensitiveContains(q)
            }
            return true
        }
    }

    private var groupedSections: [SectionGroup] {
        let list = filteredItems
        guard filter == .all else {
            return [
                SectionGroup(
                    id: filter.rawValue,
                    title: filter.title,
                    subtitle: sectionSubtitle(for: filter),
                    symbol: sectionSymbol(for: filter),
                    tint: sectionTint(for: filter),
                    items: list
                )
            ]
        }

        let orphans = list.filter(\.isOrphan)
        let autoItems = list.filter { !$0.isOrphan && $0.runsAutomatically }
        let onDemandItems = list.filter { !$0.isOrphan && !$0.runsAutomatically }

        var groups: [SectionGroup] = []
        if !orphans.isEmpty {
            groups.append(SectionGroup(
                id: "orphans",
                title: L("launchitems.section.orphan.title"),
                subtitle: L("launchitems.section.orphan.subtitle"),
                symbol: "exclamationmark.triangle.fill",
                tint: .orange,
                items: orphans
            ))
        }
        if !autoItems.isEmpty {
            groups.append(SectionGroup(
                id: "auto",
                title: L("launchitems.section.auto.title"),
                subtitle: L("launchitems.section.auto.subtitle"),
                symbol: "bolt.circle.fill",
                tint: .indigo,
                items: autoItems
            ))
        }
        if !onDemandItems.isEmpty {
            groups.append(SectionGroup(
                id: "onDemand",
                title: L("launchitems.section.onDemand.title"),
                subtitle: L("launchitems.section.onDemand.subtitle"),
                symbol: "sparkles",
                tint: .teal,
                items: onDemandItems
            ))
        }
        return groups
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            pinnedHeader
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error = errorMessage {
                        NoticeBanner(text: error, icon: "exclamationmark.triangle.fill", tint: .red) {
                            errorMessage = nil
                        }
                    }
                    if let banner = statusBanner {
                        NoticeBanner(text: banner, icon: "checkmark.circle.fill", tint: .green) {
                            statusBanner = nil
                        }
                    }

                    summaryStrip

                    if loading && items.isEmpty {
                        Card(padding: 36) {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text(L("launchitems.loading"))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else if filteredItems.isEmpty {
                        emptyStateCard
                    } else {
                        ForEach(groupedSections) { group in
                            sectionCard(group)
                        }
                    }

                    footnote
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .softScrollEdgeEffect()
            .defaultScrollAnchorTopIfAvailable()
        }
        .featureSurfaceBackground()
        .onAppear {
            if items.isEmpty { reload() }
        }
        .sheet(item: $inspectingItem) { item in
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.presentation.title).font(.headline)
                        Text(item.plistURL.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    CopyButton(text: inspectingContent)
                    Button(L("launchitems.sheet.close")) {
                        inspectingItem = nil
                    }
                }
                ConsoleView(text: inspectingContent, minHeight: 340)
            }
            .padding(20)
            .frame(minWidth: 580, minHeight: 440)
        }
        .confirmationDialog(
            L("launchitems.trash.confirmTitle", pendingTrashItem?.presentation.title ?? ""),
            isPresented: Binding(
                get: { pendingTrashItem != nil },
                set: { if !$0 { pendingTrashItem = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let item = pendingTrashItem {
                Button(L("launchitems.trash.confirmAction"), role: .destructive) {
                    trashItem(item)
                    pendingTrashItem = nil
                }
            }
            Button(L("common.cancel"), role: .cancel) {
                pendingTrashItem = nil
            }
        } message: {
            if let item = pendingTrashItem {
                Text(L("launchitems.trash.confirmMessage", item.plistURL.path))
            }
        }
    }

    // MARK: - 顶部固定工具栏

    private var pinnedHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(SidebarItem.launchItems.title).font(.largeTitle.bold())
                        Text(L("launchitems.subtitle"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Button {
                        reload()
                    } label: {
                        Label(L("launchitems.refresh"), systemImage: "arrow.clockwise")
                    }
                    .disabled(loading)
                    .keyboardShortcut("r", modifiers: [.command])
                    .softActionButtonStyle(.secondary)
                }

                HStack(spacing: 8) {
                    ForEach(Filter.primaryTabs) { tab in
                        filterPill(tab)
                    }

                    Spacer(minLength: 8)

                    SoftSearchField(
                        placeholder: L("launchitems.search.placeholder"),
                        text: $searchQuery
                    )
                    .frame(width: 240)
                }
            }
            .padding(.horizontal, PageHeaderLayout.horizontalPadding)
            .padding(.top, PageHeaderLayout.topPadding)
            .padding(.bottom, 12)
            Divider().opacity(0.45)
        }
    }

    private func filterPill(_ tab: Filter) -> some View {
        let active = filter == tab
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                filter = tab
            }
        } label: {
            HStack(spacing: 5) {
                Text(tab.title)
                if tab == .orphan && orphanCount > 0 {
                    Text("\(orphanCount)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.orange.opacity(0.22), in: Capsule())
                        .foregroundStyle(.orange)
                }
            }
            .font(.caption.weight(active ? .semibold : .medium))
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
        }
        .buttonStyle(.plain)
        .insetSurfaceBackground(
            Capsule(),
            legacyFill: active ? Color.appAccent.opacity(0.16) : Color.primary.opacity(0.05),
            glassFill: AnyShapeStyle(active ? Color.appAccent.opacity(0.18) : Color.primary.opacity(0.06)),
            stroke: active ? Color.appAccent.opacity(0.45) : Color.primary.opacity(0.08)
        )
        .foregroundStyle(active ? Color.appAccent : Color.primary)
    }

    // MARK: - 顶部概览指标卡

    private var summaryStrip: some View {
        HStack(spacing: 10) {
            metricTile(
                title: L("launchitems.metric.total"),
                value: "\(items.count)",
                symbol: "power.circle.fill",
                tint: .indigo,
                active: filter == .all
            ) {
                withAnimation(.easeInOut(duration: 0.16)) { filter = .all }
            }
            metricTile(
                title: L("launchitems.metric.running"),
                value: "\(runningCount)",
                symbol: "play.circle.fill",
                tint: .green,
                active: filter == .running
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    filter = filter == .running ? .all : .running
                }
            }
            metricTile(
                title: L("launchitems.metric.disabled"),
                value: "\(disabledCount)",
                symbol: "pause.circle.fill",
                tint: .secondary,
                active: filter == .disabled
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    filter = filter == .disabled ? .all : .disabled
                }
            }
            metricTile(
                title: L("launchitems.metric.orphan"),
                value: "\(orphanCount)",
                symbol: orphanCount > 0 ? "exclamationmark.triangle.fill" : "checkmark.seal.fill",
                tint: orphanCount > 0 ? .orange : .green,
                active: filter == .orphan
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    filter = filter == .orphan ? .all : .orphan
                }
            }
        }
    }

    private func metricTile(
        title: String,
        value: String,
        symbol: String,
        tint: Color,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tint.opacity(0.14))
                        .frame(width: 32, height: 32)
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(value)
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(active ? tint : .primary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentSurfaceBackground(
                RoundedRectangle(cornerRadius: 12, style: .continuous),
                fill: Color(nsColor: .controlBackgroundColor),
                stroke: active ? tint.opacity(0.65) : Color.primary.opacity(0.08)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 分组列表卡片

    private func sectionCard(_ group: SectionGroup) -> some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: group.symbol)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(group.tint)
                    Text(group.title)
                        .font(.subheadline.weight(.semibold))
                    Text("\(group.items.count)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(group.tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .insetSurfaceBackground(
                            Capsule(),
                            legacyFill: group.tint.opacity(0.12),
                            glassFill: AnyShapeStyle(group.tint.opacity(0.16))
                        )
                    Spacer(minLength: 8)
                    Text(group.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)

                Divider().opacity(0.4)

                LazyVStack(spacing: 0) {
                    ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Divider()
                                .opacity(0.32)
                                .padding(.leading, 64)
                                .padding(.trailing, 16)
                        }
                        LaunchItemRowView(
                            item: item,
                            isBusy: busyID == item.id,
                            isExpanded: expandedIDs.contains(item.id),
                            onToggleExpand: {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    if expandedIDs.contains(item.id) {
                                        expandedIDs.remove(item.id)
                                    } else {
                                        expandedIDs.insert(item.id)
                                    }
                                }
                            },
                            onToggleEnabled: { enabled in
                                toggleItem(item, enabled: enabled)
                            },
                            onInspect: {
                                inspectingContent = LaunchItemsService.readPlistPreview(at: item.plistURL)
                                inspectingItem = item
                            },
                            onReveal: {
                                revealInFinder(item.plistURL)
                            },
                            onOpenLog: { path in
                                let url = URL(fileURLWithPath: path)
                                if FileManager.default.fileExists(atPath: url.path) {
                                    revealInFinder(url)
                                }
                            },
                            onRequestTrash: {
                                pendingTrashItem = item
                            }
                        )
                    }
                }
            }
        }
    }

    private var emptyStateCard: some View {
        Card(padding: 36) {
            VStack(spacing: 8) {
                Image(systemName: filter == .orphan ? "checkmark.seal.fill" : "bolt.horizontal.circle")
                    .font(.largeTitle)
                    .foregroundStyle(filter == .orphan ? .green : .secondary)
                Text(filter == .orphan ? L("launchitems.empty.orphan") : L("launchitems.empty"))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                if filter != .all || !searchQuery.isEmpty {
                    Button(L("launchitems.resetFilter")) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            filter = .all
                            searchQuery = ""
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var footnote: some View {
        HStack(spacing: 16) {
            Label(L("launchitems.footnote.scope"), systemImage: "lock.shield")
            Spacer(minLength: 8)
            Label(L("launchitems.footnote.tip"), systemImage: "hand.tap")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    private func sectionSubtitle(for filter: Filter) -> String {
        switch filter {
        case .all: return ""
        case .autoStart: return L("launchitems.section.auto.subtitle")
        case .onDemand: return L("launchitems.section.onDemand.subtitle")
        case .running: return L("launchitems.section.running.subtitle")
        case .disabled: return L("launchitems.section.disabled.subtitle")
        case .orphan: return L("launchitems.section.orphan.subtitle")
        }
    }

    private func sectionSymbol(for filter: Filter) -> String {
        switch filter {
        case .all: return "list.bullet"
        case .autoStart: return "bolt.circle.fill"
        case .onDemand: return "sparkles"
        case .running: return "play.circle.fill"
        case .disabled: return "pause.circle.fill"
        case .orphan: return "exclamationmark.triangle.fill"
        }
    }

    private func sectionTint(for filter: Filter) -> Color {
        switch filter {
        case .all: return .indigo
        case .autoStart: return .indigo
        case .onDemand: return .teal
        case .running: return .green
        case .disabled: return .secondary
        case .orphan: return .orange
        }
    }

    // MARK: Actions

    private func reload() {
        loading = true
        Task {
            let scanned = await Task.detached(priority: .userInitiated) {
                LaunchItemsService.scan()
            }.value
            items = scanned
            loading = false
        }
    }

    private func toggleItem(_ item: LaunchItemEntry, enabled: Bool) {
        guard busyID == nil else { return }
        busyID = item.id
        errorMessage = nil
        statusBanner = nil
        let title = item.presentation.title
        Task { @MainActor in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try LaunchItemsService.setEnabled(item, enabled: enabled)
                }.value
                statusBanner = enabled
                    ? L("launchitems.status.enabled", title)
                    : L("launchitems.status.disabled", title)
                let refreshed = await Task.detached(priority: .userInitiated) {
                    LaunchItemsService.scan()
                }.value
                items = refreshed
            } catch LaunchItemError.cancelled {
                statusBanner = nil
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
            busyID = nil
        }
    }

    private func trashItem(_ item: LaunchItemEntry) {
        guard busyID == nil else { return }
        busyID = item.id
        errorMessage = nil
        statusBanner = nil
        let title = item.presentation.title
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try LaunchItemsService.moveToTrash(item)
                }.value
                items.removeAll { $0.id == item.id }
                expandedIDs.remove(item.id)
                statusBanner = L("launchitems.status.trashed", title)
            } catch {
                errorMessage = error.localizedDescription
            }
            busyID = nil
        }
    }
}

// MARK: - 单行视图 + 可展开详情抽屉

private struct LaunchItemRowView: View {
    let item: LaunchItemEntry
    let isBusy: Bool
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onToggleEnabled: (Bool) -> Void
    let onInspect: () -> Void
    let onReveal: () -> Void
    let onOpenLog: (String) -> Void
    let onRequestTrash: () -> Void

    @State private var isHovered = false

    private var presentation: LaunchItemPresentation {
        item.presentation
    }

    private var kindTint: Color {
        if item.isOrphan { return .orange }
        switch presentation.kind {
        case .appHelper: return .blue
        case .updater: return .teal
        case .backgroundService: return .indigo
        case .scheduledScript: return .purple
        case .networkService: return .cyan
        case .systemTool: return .gray
        }
    }

    private var scheduleTint: Color {
        if item.isOrphan { return .orange }
        switch item.trigger {
        case .alwaysOn: return .indigo
        case .atLogin: return .blue
        case .scheduled: return .purple
        case .onDemand: return .teal
        case .manual: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            mainRow
                .contentShape(Rectangle())
                .onTapGesture { onToggleExpand() }
                .background(isHovered ? Color.primary.opacity(0.032) : Color.clear)
                .onHover { isHovered = $0 }

            if isExpanded {
                detailDrawer
                    .padding(.leading, 64)
                    .padding(.trailing, 16)
                    .padding(.bottom, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var mainRow: some View {
        HStack(spacing: 12) {
            itemIcon
                .opacity(item.isEnabled ? 1 : 0.55)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(presentation.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(item.isEnabled ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    pill(
                        item.isOrphan ? L("launchitems.badge.orphan") : presentation.scheduleBadge,
                        color: scheduleTint
                    )

                    if item.scope.requiresAdminToToggle {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary.opacity(0.7))
                            .help(L("launchitems.toggle.adminHelp"))
                    }
                }

                Text(presentation.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 12)

            // 固定右侧对齐列：状态文字 + 统一对齐开关 + 展开箭头
            HStack(spacing: 12) {
                statusIndicator
                    .frame(width: 68, alignment: .trailing)

                ZStack {
                    if isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { item.isEnabled },
                                set: { onToggleEnabled($0) }
                            )
                        )
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                        .help(item.scope.requiresAdminToToggle
                              ? L("launchitems.toggle.adminHelp")
                              : L("launchitems.toggle.help"))
                    }
                }
                .frame(width: 38, alignment: .center)

                Button(action: onToggleExpand) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(L("launchitems.detail.toggle"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    @ViewBuilder
    private var itemIcon: some View {
        if let appURL = item.owningAppURL {
            Image(nsImage: MacAppIconCache.image(for: appURL, pointSize: 72))
                .resizable()
                .renderingMode(.original)
                .interpolation(.high)
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [kindTint.opacity(0.20), kindTint.opacity(0.09)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(kindTint.opacity(0.28), lineWidth: 0.8)
                    )
                Image(systemName: item.isOrphan ? "exclamationmark.triangle.fill" : presentation.kind.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(kindTint)
            }
            .frame(width: 36, height: 36)
        }
    }

    @ViewBuilder
    private var statusIndicator: some View {
        if item.isRunning {
            HStack(spacing: 5) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 6, height: 6)
                Text(L("launchitems.state.running"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            }
        } else if !item.isEnabled {
            Text(L("launchitems.state.disabled"))
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if item.isOrphan {
            Text(L("launchitems.state.orphan"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.orange)
        } else {
            Text(L("launchitems.state.standby"))
                .font(.caption)
                .foregroundStyle(.secondary.opacity(0.85))
        }
    }

    private var detailDrawer: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 通俗影响建议
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: item.isOrphan ? "exclamationmark.triangle.fill" : "lightbulb.fill")
                    .font(.caption)
                    .foregroundStyle(item.isOrphan ? .orange : .yellow)
                    .padding(.top, 1)
                Text(presentation.disableAdvice)
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider().opacity(0.35)

            // 结构化通俗信息
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 5) {
                detailRow(L("launchitems.detail.trigger"), value: presentation.triggerDetail)
                detailRow(L("launchitems.detail.scope"), value: item.scope.plainDescription)
                detailRow(L("launchitems.detail.status"), value: detailedStatusText)
                detailRow(L("launchitems.detail.identifier"), value: item.label, monospaced: true)
                detailRow(L("launchitems.detail.command"), value: item.displayCommand, monospaced: true)
            }

            Divider().opacity(0.35)

            // 明确带文字的操作栏
            HStack(spacing: 8) {
                Button(action: onReveal) {
                    Label(L("launchitems.action.reveal"), systemImage: "folder")
                }
                .softActionButtonStyle(.secondary)
                .controlSize(.small)

                Button(action: onInspect) {
                    Label(L("launchitems.action.inspect"), systemImage: "doc.text.magnifyingglass")
                }
                .softActionButtonStyle(.secondary)
                .controlSize(.small)

                if let logPath = item.logPath, FileManager.default.fileExists(atPath: logPath) {
                    Button {
                        onOpenLog(logPath)
                    } label: {
                        Label(L("launchitems.action.log"), systemImage: "doc.plaintext")
                    }
                    .softActionButtonStyle(.secondary)
                    .controlSize(.small)
                }

                Spacer(minLength: 8)

                if item.scope.canMoveToTrash {
                    Button(role: .destructive, action: onRequestTrash) {
                        Label(L("launchitems.action.trash"), systemImage: "trash")
                    }
                    .softActionButtonStyle(.destructive)
                    .controlSize(.small)
                    .disabled(isBusy)
                } else {
                    Text(L("launchitems.detail.systemNote"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 10, style: .continuous),
            legacyFill: Color.primary.opacity(0.035),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.045)),
            stroke: Color.primary.opacity(0.08)
        )
    }

    private func detailRow(_ label: String, value: String, monospaced: Bool = false) -> some View {
        GridRow {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.leading)
            Text(value)
                .font(monospaced ? .caption.monospaced() : .caption)
                .foregroundStyle(.primary.opacity(0.9))
                .textSelection(.enabled)
                .lineLimit(monospaced ? 2 : 3)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var detailedStatusText: String {
        if let pid = item.runningPID {
            return L("launchitems.badge.running", Int(pid))
        }
        if !item.isEnabled {
            return L("launchitems.badge.disabled")
        }
        if item.isOrphan {
            return L("launchitems.badge.orphan")
        }
        return L("launchitems.state.standbyDetail")
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .insetSurfaceBackground(
                Capsule(),
                legacyFill: color.opacity(0.12),
                glassFill: AnyShapeStyle(color.opacity(0.16)),
                stroke: color.opacity(0.24)
            )
    }
}
