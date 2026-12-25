import AppKit
import SwiftUI
import MacAssistantKit

@MainActor
final class DiskSpaceViewModel: ObservableObject {
    static let shared = DiskSpaceViewModel()

    enum ViewMode: String, CaseIterable, Identifiable {
        case folders
        case largeFiles

        var id: String { rawValue }
    }

    enum VisualStyle: String, CaseIterable, Identifiable {
        case treemap
        case bubbles
        case sunburst

        var id: String { rawValue }

        var title: String {
            switch self {
            case .treemap: return L("diskspace.visual.treemap")
            case .bubbles: return L("diskspace.visual.bubbles")
            case .sunburst: return L("diskspace.visual.sunburst")
            }
        }

        var systemImage: String {
            switch self {
            case .treemap: return "square.grid.3x2.fill"
            case .bubbles: return "bubbles.and.sparkles"
            case .sunburst: return "circle.hexagongrid.circle"
            }
        }
    }

    enum SizeFilter: Int64, CaseIterable, Identifiable {
        case all = 0
        case mb50 = 52_428_800
        case mb200 = 209_715_200
        case gb1 = 1_073_741_824

        var id: Int64 { rawValue }

        var title: String {
            switch self {
            case .all: return L("diskspace.filter.all")
            case .mb50: return "> 50 MB"
            case .mb200: return "> 200 MB"
            case .gb1: return "> 1 GB"
            }
        }
    }

    @Published var selectedPreset: DiskSpacePreset? = .home
    @Published var targetURL: URL = DiskSpacePreset.home.url()
    @Published var report: DiskSpaceReport?
    @Published var currentPath: String?
    @Published var scanning = false
    @Published var progress: DiskSpaceScanProgress?
    @Published var errorMessage: String?
    @Published var statusBanner: String?
    @Published var viewMode: ViewMode = .folders
    @Published var visualStyle: VisualStyle = .treemap
    @Published var expandVisualCanvas = false
    @Published var sizeFilter: SizeFilter = .all
    @Published var categoryFilter: DiskSpaceCategory? = nil
    @Published var searchQuery = ""
    @Published var showAllMinorItems = false

    private var scanTask: Task<Void, Never>?
    private var activeScanID = UUID()

    var currentNode: DiskSpaceNode? {
        guard let report else { return nil }
        if let currentPath, let found = report.root.node(at: currentPath) {
            return found
        }
        return report.root
    }

    var canGoUp: Bool {
        guard let report, let node = currentNode else { return false }
        return node.id != report.root.id
    }

    var breadcrumbs: [(title: String, path: String)] {
        guard let report, let node = currentNode else { return [] }
        let rootPath = report.root.id
        var crumbs: [(String, String)] = [(report.root.name, rootPath)]
        guard node.id != rootPath else {
            return crumbs
        }
        let prefix = rootPath == "/" ? "/" : rootPath + "/"
        guard node.id.hasPrefix(prefix) else {
            return crumbs
        }
        let relative = String(node.id.dropFirst(prefix.count))
        var running = rootPath == "/" ? "" : rootPath
        for component in relative.split(separator: "/") {
            running += "/" + component
            crumbs.append((String(component), running))
        }
        return crumbs
    }

    /// 过滤后的全部子项
    var filteredChildren: [DiskSpaceNode] {
        guard let node = currentNode else { return [] }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return node.children }
        return node.children.filter {
            $0.name.localizedCaseInsensitiveContains(q)
        }
    }

    /// 智能主列表 + 被折叠的小尾巴（避免 160 个几 KB 隐藏文件拖出超长滚动条）
    var partitionedChildren: (primary: [DiskSpaceNode], foldedCount: Int, foldedBytes: Int64) {
        let all = filteredChildren
        guard searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !showAllMinorItems,
              all.count > 12,
              let current = currentNode
        else {
            return (all, 0, 0)
        }
        let total = max(Int64(1), current.bytes)
        // 保留前 12 项或占比 >= 0.8% 的大项（最多 16 项），把其余零碎小文件折进一行
        var primary: [DiskSpaceNode] = []
        var foldedCount = 0
        var foldedBytes: Int64 = 0
        for (idx, child) in all.enumerated() {
            let ratio = Double(child.bytes) / Double(total)
            if (idx < 10) || (idx < 16 && ratio >= 0.008) {
                primary.append(child)
            } else {
                foldedCount += 1
                foldedBytes += child.bytes
            }
        }
        return (primary, foldedCount, foldedBytes)
    }

    var visibleLargeFiles: [DiskSpaceFileEntry] {
        guard let report else { return [] }
        let minBytes = sizeFilter.rawValue
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return report.largestFiles.filter { entry in
            if entry.bytes < minBytes { return false }
            if let cat = categoryFilter, entry.category != cat { return false }
            if !q.isEmpty {
                return entry.name.localizedCaseInsensitiveContains(q)
                    || entry.parentPath.localizedCaseInsensitiveContains(q)
            }
            return true
        }
    }

    func selectPreset(_ preset: DiskSpacePreset) {
        selectedPreset = preset
        let url = preset.url()
        targetURL = url
        startScan(url: url)
    }

    func selectCustomFolder(_ url: URL) {
        selectedPreset = nil
        targetURL = url.standardizedFileURL
        startScan(url: targetURL)
    }

    func startScan(url: URL? = nil) {
        let scanRoot = (url ?? targetURL).standardizedFileURL
        targetURL = scanRoot
        scanTask?.cancel()
        let scanID = UUID()
        activeScanID = scanID
        scanning = true
        errorMessage = nil
        statusBanner = nil
        progress = DiskSpaceScanProgress(scannedFiles: 0, scannedBytes: 0, currentPath: scanRoot.path)

        let publishProgress: @Sendable (DiskSpaceScanProgress) -> Void = { [weak self] update in
            guard let model = self else { return }
            Task { @MainActor in
                guard model.activeScanID == scanID, model.scanning else { return }
                model.progress = update
            }
        }

        scanTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                try DiskSpaceService.scan(root: scanRoot, onProgress: publishProgress)
            }

            do {
                let result = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }

                guard !Task.isCancelled, let self, self.activeScanID == scanID else { return }
                self.report = result
                self.currentPath = result.root.id
                self.showAllMinorItems = false
                self.scanning = false
                self.progress = nil
                self.scanTask = nil
            } catch is CancellationError {
                guard let self, self.activeScanID == scanID else { return }
                self.scanning = false
                self.progress = nil
                self.scanTask = nil
            } catch {
                guard let self, self.activeScanID == scanID else { return }
                self.scanning = false
                self.progress = nil
                self.errorMessage = error.localizedDescription
                self.scanTask = nil
            }
        }
    }

    func cancelScan() {
        activeScanID = UUID()
        scanTask?.cancel()
        scanTask = nil
        scanning = false
        progress = nil
    }

    func drillInto(_ node: DiskSpaceNode) {
        guard node.isDirectory else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            currentPath = node.id
            searchQuery = ""
            showAllMinorItems = false
        }
    }

    func navigateTo(path: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            currentPath = path
            searchQuery = ""
            showAllMinorItems = false
        }
    }

    func goUp() {
        guard let report, let node = currentNode, node.id != report.root.id else { return }
        let parentPath = DiskSpaceService.normalizedPath(
            node.url.deletingLastPathComponent().standardizedFileURL.path
        )
        let rootPath = report.root.id
        let withinRoot = parentPath == rootPath
            || (rootPath == "/" ? parentPath.hasPrefix("/") : parentPath.hasPrefix(rootPath + "/"))
        withAnimation(.easeInOut(duration: 0.2)) {
            currentPath = withinRoot ? parentPath : rootPath
            searchQuery = ""
            showAllMinorItems = false
        }
    }

    func jumpToLargeFiles(category: DiskSpaceCategory? = nil, query: String = "") {
        withAnimation(.easeInOut(duration: 0.18)) {
            categoryFilter = category
            sizeFilter = .all
            searchQuery = query
            viewMode = .largeFiles
        }
    }

    func moveToTrash(url: URL, displayName: String) {
        let targetURL = url.standardizedFileURL
        Task { [weak self] in
            let outcome: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                Result { try DiskSpaceService.moveToTrash(url: targetURL) }
            }.value
            guard let self else { return }
            switch outcome {
            case .success:
                if let existing = self.report {
                    let updated = existing.removing(path: targetURL.path)
                    self.report = updated
                    if let current = self.currentPath, updated.root.node(at: current) == nil {
                        self.currentPath = updated.root.id
                    }
                }
                self.errorMessage = nil
                self.statusBanner = L("diskspace.trashed", displayName)
            case let .failure(error):
                self.errorMessage = error.localizedDescription
            }
        }
    }
}

struct DiskSpaceView: View {
    @ObservedObject private var model = DiskSpaceViewModel.shared
    @State private var pendingTrashTarget: (url: URL, name: String, bytes: Int64)?
    @State private var showDeniedPopover = false
    @State private var hoveredNodeID: String?
    @State private var hoveredCategory: DiskSpaceCategory?

    var body: some View {
        // 整页固定窗口高度工作台：左图常驻满屏居中，右侧独立微滚动，不再拉出几千像素超长页面！
        VStack(alignment: .leading, spacing: 0) {
            pinnedHeader

            VStack(alignment: .leading, spacing: 12) {
                if let error = model.errorMessage {
                    NoticeBanner(text: error, icon: "exclamationmark.triangle.fill", tint: .red) {
                        model.errorMessage = nil
                    }
                }

                if let status = model.statusBanner {
                    NoticeBanner(text: status, icon: "checkmark.circle.fill", tint: .green) {
                        model.statusBanner = nil
                    }
                }

                if model.scanning, let progress = model.progress {
                    DiskScanningRadarCard(progress: progress) {
                        model.cancelScan()
                    }
                }

                if let report = model.report {
                    compactSummaryStrip(report)

                    if model.viewMode == .folders {
                        splitWorkspace(report)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        largeFilesWorkspace(report)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else if !model.scanning {
                    ScrollView {
                        emptyStateCard
                    }
                    .softScrollEdgeEffect()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .featureSurfaceBackground()
        .onChange(of: model.currentPath) { _ in
            hoveredNodeID = nil
        }
        .confirmationDialog(
            L("diskspace.trash.confirmTitle", pendingTrashTarget?.name ?? ""),
            isPresented: Binding(
                get: { pendingTrashTarget != nil },
                set: { if !$0 { pendingTrashTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = pendingTrashTarget {
                Button(L("diskspace.trash.confirmAction"), role: .destructive) {
                    model.moveToTrash(url: target.url, displayName: target.name)
                    pendingTrashTarget = nil
                }
            }
            Button(L("common.cancel"), role: .cancel) {
                pendingTrashTarget = nil
            }
        } message: {
            if let target = pendingTrashTarget {
                Text(L("diskspace.trash.confirmMessage", target.url.path, DiskSpaceService.formatBytes(target.bytes)))
            }
        }
    }

    // MARK: - 紧凑顶栏

    private var pinnedHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .center, spacing: 10) {
                            Text(SidebarItem.diskSpace.title)
                                .font(.largeTitle.bold())

                            if let report = model.report {
                                let mood = DiskSpaceMood.evaluate(
                                    availableBytes: report.volumeAvailableBytes,
                                    totalBytes: report.volumeTotalBytes
                                )
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(mood.tint)
                                        .frame(width: 6, height: 6)
                                    Text(mood.headline)
                                        .font(.caption.weight(.semibold))
                                    if let avail = report.volumeAvailableBytes, let total = report.volumeTotalBytes, total > 0 {
                                        Text("·")
                                            .opacity(0.45)
                                        Text(L("diskspace.volume.available", DiskSpaceService.formatBytes(avail)))
                                            .font(.caption.monospacedDigit())
                                    }
                                }
                                .foregroundStyle(mood.tint)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .insetSurfaceBackground(
                                    Capsule(),
                                    legacyFill: mood.tint.opacity(0.11),
                                    glassFill: AnyShapeStyle(mood.tint.opacity(0.15)),
                                    stroke: mood.tint.opacity(0.26)
                                )
                            }
                        }

                        if model.report == nil {
                            Text(L("diskspace.subtitle"))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 8) {
                        Button {
                            pickCustomFolder()
                        } label: {
                            Label(L("diskspace.chooseFolder"), systemImage: "folder.badge.plus")
                        }
                        .disabled(model.scanning)
                        .softActionButtonStyle(.secondary)

                        if model.scanning {
                            Button(role: .cancel) {
                                model.cancelScan()
                            } label: {
                                Label(L("common.cancel"), systemImage: "xmark")
                            }
                            .softActionButtonStyle(.secondary)
                        } else {
                            Button {
                                model.startScan()
                            } label: {
                                Label(
                                    model.report == nil ? L("diskspace.scan") : L("diskspace.rescan"),
                                    systemImage: model.report == nil ? "magnifyingglass" : "arrow.clockwise"
                                )
                            }
                            .keyboardShortcut("r", modifiers: [.command])
                            .softActionButtonStyle(.prominent)
                        }
                    }
                }

                // 快捷起点 + 视图模式 + 可视化风格切换，一行搞定
                HStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(DiskSpacePreset.allCases) { preset in
                                let active = model.selectedPreset == preset
                                Button {
                                    model.selectPreset(preset)
                                } label: {
                                    Label(preset.title, systemImage: preset.systemImage)
                                        .font(.caption.weight(active ? .semibold : .medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                }
                                .buttonStyle(.plain)
                                .disabled(model.scanning)
                                .insetSurfaceBackground(
                                    Capsule(),
                                    legacyFill: active ? Color.appAccent.opacity(0.16) : Color.primary.opacity(0.045),
                                    glassFill: AnyShapeStyle(active ? Color.appAccent.opacity(0.22) : Color.primary.opacity(0.05)),
                                    stroke: active ? Color.appAccent.opacity(0.45) : Color.primary.opacity(0.06)
                                )
                                .foregroundStyle(active ? Color.appAccent : Color.primary)
                            }
                        }
                    }

                    if let report = model.report {
                        Picker("", selection: $model.viewMode) {
                            Text(L("diskspace.mode.folders")).tag(DiskSpaceViewModel.ViewMode.folders)
                            Text(L("diskspace.mode.largeFiles", report.largestFiles.count))
                                .tag(DiskSpaceViewModel.ViewMode.largeFiles)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 225)
                    }
                }
            }
            .padding(.horizontal, PageHeaderLayout.horizontalPadding)
            .padding(.top, PageHeaderLayout.topPadding)
            .padding(.bottom, 12)
            Divider().opacity(0.4)
        }
    }

    // MARK: - 紧凑概览与洞察条（只占极少纵向高度，把舞台还给可视化图表！）

    private func compactSummaryStrip(_ report: DiskSpaceReport) -> some View {
        let totalCat = max(Int64(1), report.categoryTotals.values.reduce(0, +))
        let catItems: [(category: DiskSpaceCategory, bytes: Int64)] = DiskSpaceCategory.allCases.compactMap { cat in
            let bytes = report.categoryTotals[cat] ?? 0
            return bytes > 0 ? (cat, bytes) : nil
        }
        let funText = DiskSpaceMood.funEquivalent(for: report.root.bytes)
        let topFolder = report.root.children.first(where: { $0.isDirectory && $0.bytes > 0 })
        let topFile = report.largestFiles.first
        let trashNode = report.root.children.first(where: { $0.name == ".Trash" && $0.bytes >= 500_000_000 })

        return Card(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(DiskSpaceService.formatBytes(report.root.bytes))
                        .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())

                    if let funText {
                        Text(funText)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.appAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .insetSurfaceBackground(
                                Capsule(),
                                legacyFill: Color.appAccent.opacity(0.11),
                                glassFill: AnyShapeStyle(Color.appAccent.opacity(0.15))
                            )
                    }

                    Text(
                        L(
                            "diskspace.summary.meta",
                            report.totalScannedFiles,
                            String(format: "%.1f", report.durationSeconds)
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Spacer(minLength: 8)

                    // 快捷空间洞察胶囊
                    HStack(spacing: 6) {
                        if let topFolder {
                            spotlightPill(
                                icon: "crown.fill",
                                tint: Color(red: 0.94, green: 0.57, blue: 0.22),
                                text: "\(topFolder.name) \(DiskSpaceService.formatBytes(topFolder.bytes))"
                            ) {
                                model.viewMode = .folders
                                model.drillInto(topFolder)
                            }
                        }
                        if let topFile {
                            spotlightPill(
                                icon: "sparkles",
                                tint: Color(red: 0.45, green: 0.45, blue: 0.96),
                                text: "\(topFile.name) \(DiskSpaceService.formatBytes(topFile.bytes))"
                            ) {
                                model.jumpToLargeFiles(query: topFile.name)
                            }
                        }
                        if let trashNode {
                            spotlightPill(
                                icon: "trash.fill",
                                tint: .red,
                                text: "\(L("diskspace.spotlight.trash")) \(DiskSpaceService.formatBytes(trashNode.bytes))"
                            ) {
                                model.viewMode = .folders
                                model.drillInto(trashNode)
                            }
                        }
                        if !report.deniedPaths.isEmpty {
                            Button {
                                showDeniedPopover.toggle()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "lock.shield.fill")
                                        .font(.caption2)
                                    Text("\(report.deniedPaths.count)")
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                }
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .insetSurfaceBackground(
                                    Capsule(),
                                    legacyFill: Color.orange.opacity(0.12),
                                    glassFill: AnyShapeStyle(Color.orange.opacity(0.16))
                                )
                            }
                            .buttonStyle(.plain)
                            .help(L("diskspace.denied.summary", report.deniedPaths.count))
                            .popover(isPresented: $showDeniedPopover) {
                                deniedPathsPopover(report)
                            }
                        }
                    }
                }

                // 细长彩色分类占比条 + 可点击筛选图例
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        ForEach(catItems, id: \.category) { item in
                            let ratio = Double(item.bytes) / Double(totalCat)
                            let availW = max(1, geo.size.width - CGFloat(max(0, catItems.count - 1) * 2))
                            let dimmed = hoveredCategory != nil && hoveredCategory != item.category
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(DiskSpacePalette.categoryColor(item.category).opacity(dimmed ? 0.30 : 0.92))
                                .frame(width: max(5, availW * ratio))
                        }
                    }
                }
                .frame(height: 8)
                .clipShape(Capsule())

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(catItems, id: \.category) { item in
                            let color = DiskSpacePalette.categoryColor(item.category)
                            let active = model.viewMode == .largeFiles && model.categoryFilter == item.category
                            Button {
                                if active {
                                    model.categoryFilter = nil
                                } else {
                                    model.jumpToLargeFiles(category: item.category)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Circle().fill(color).frame(width: 6, height: 6)
                                    Text(item.category.title)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text(DiskSpaceService.formatBytes(item.bytes))
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.primary)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .insetSurfaceBackground(
                                    Capsule(),
                                    legacyFill: active ? color.opacity(0.16) : Color.clear,
                                    glassFill: AnyShapeStyle(active ? color.opacity(0.20) : Color.clear),
                                    stroke: active ? color.opacity(0.45) : nil
                                )
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                hoveredCategory = hovering ? item.category : nil
                            }
                            .help(L("diskspace.category.filterHint", item.category.title))
                        }
                    }
                }
            }
        }
    }

    private func spotlightPill(icon: String, tint: Color, text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundStyle(tint)
                Text(text)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .frame(maxWidth: 155)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .insetSurfaceBackground(
                Capsule(),
                legacyFill: tint.opacity(0.10),
                glassFill: AnyShapeStyle(tint.opacity(0.14)),
                stroke: tint.opacity(0.24)
            )
        }
        .buttonStyle(.plain)
    }

    private func deniedPathsPopover(_ report: DiskSpaceReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L("diskspace.denied.summary", report.deniedPaths.count), systemImage: "lock.shield.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                Spacer()
                Button(L("permission.openSettings")) {
                    showDeniedPopover = false
                    PrivacySettingsOpener.open(anchor: PermissionGuide.fullDiskAccessAnchor)
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(report.deniedPaths.prefix(20), id: \.self) { path in
                        Text(path)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 180)
        }
        .padding(12)
        .frame(width: 400)
    }

    // MARK: - 主交互分屏工作台（左：全高可视化舞台，右：智能折叠排行榜）

    private func splitWorkspace(_ report: DiskSpaceReport) -> some View {
        GeometryReader { geo in
            if let current = model.currentNode {
                let colorMap = buildChildColorMap(for: current)

                if model.expandVisualCanvas {
                    visualStageCard(current: current)
                        .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    let leftRatio: CGFloat = model.visualStyle == .treemap ? 0.58 : 0.52
                    let leftWidth = max(360, min(geo.size.width - 300, geo.size.width * leftRatio))

                    HStack(alignment: .top, spacing: 14) {
                        // 左侧：固定视口高度的交互可视化画布（永不被列表撑开！）
                        visualStageCard(current: current)
                            .frame(width: leftWidth, height: geo.size.height)

                        // 右侧：独立滚动、智能折叠小项的排行榜
                        inspectorListCard(current: current, colorMap: colorMap)
                            .frame(maxWidth: .infinity, maxHeight: geo.size.height)
                    }
                }
            }
        }
    }

    private func visualStageCard(current: DiskSpaceNode) -> some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                // 顶栏：面包屑 + 星盘/气泡/积木 切换
                HStack(spacing: 8) {
                    Button {
                        model.goUp()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.bold))
                            .frame(width: 24, height: 24)
                            .insetSurfaceBackground(
                                Circle(),
                                legacyFill: Color.primary.opacity(model.canGoUp ? 0.08 : 0.03),
                                glassFill: AnyShapeStyle(Color.primary.opacity(model.canGoUp ? 0.10 : 0.03))
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.canGoUp)
                    .foregroundStyle(model.canGoUp ? Color.primary : Color.secondary.opacity(0.4))
                    .help(L("diskspace.up"))

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 3) {
                            ForEach(Array(model.breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                                let isLast = idx == model.breadcrumbs.count - 1
                                if idx > 0 {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(.tertiary)
                                }
                                Button {
                                    model.navigateTo(path: crumb.path)
                                } label: {
                                    Text(crumb.title)
                                        .font(.caption.weight(isLast ? .semibold : .regular))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .insetSurfaceBackground(
                                            Capsule(),
                                            legacyFill: isLast ? Color.appAccent.opacity(0.14) : .clear,
                                            glassFill: AnyShapeStyle(isLast ? Color.appAccent.opacity(0.18) : Color.clear)
                                        )
                                        .foregroundStyle(isLast ? Color.appAccent : Color.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    visualStyleSwitcher

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            model.expandVisualCanvas.toggle()
                        }
                    } label: {
                        Image(systemName: model.expandVisualCanvas ? "rectangle.split.2x1" : "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.semibold))
                            .frame(width: 24, height: 24)
                            .insetSurfaceBackground(
                                Circle(),
                                legacyFill: Color.primary.opacity(0.05),
                                glassFill: AnyShapeStyle(Color.primary.opacity(0.06))
                            )
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(model.expandVisualCanvas ? L("diskspace.canvas.split") : L("diskspace.canvas.expand"))
                }

                // 主可视化区：完整占满卡片剩余高度
                Group {
                    if current.children.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "folder")
                                .font(.largeTitle)
                                .foregroundStyle(.tertiary)
                            Text(L("diskspace.emptyFolder"))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        switch model.visualStyle {
                        case .treemap:
                            DiskTreemapView(
                                currentNode: current,
                                hoveredNodeID: $hoveredNodeID,
                                onDrillInto: { model.drillInto($0) },
                                onReveal: { revealInFinder($0.url) },
                                onRequestTrash: { node in
                                    pendingTrashTarget = (node.url, node.name, node.bytes)
                                }
                            )
                        case .bubbles:
                            DiskBubbleMapView(
                                currentNode: current,
                                hoveredNodeID: $hoveredNodeID,
                                onDrillInto: { model.drillInto($0) },
                                onReveal: { revealInFinder($0.url) },
                                onRequestTrash: { node in
                                    pendingTrashTarget = (node.url, node.name, node.bytes)
                                }
                            )
                        case .sunburst:
                            VStack(spacing: 6) {
                                DiskSunburstView(
                                    currentNode: current,
                                    canGoUp: model.canGoUp,
                                    hoveredNodeID: $hoveredNodeID,
                                    onDrillInto: { model.drillInto($0) },
                                    onGoUp: { model.goUp() },
                                    onReveal: { revealInFinder($0.url) }
                                )
                                HStack(spacing: 6) {
                                    Image(systemName: "hand.point.up.left.fill")
                                        .font(.caption2)
                                        .foregroundStyle(Color.appAccent)
                                    Text(L("diskspace.sunburst.hint"))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .padding(.horizontal, 4)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var visualStyleSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(DiskSpaceViewModel.VisualStyle.allCases) { style in
                let active = model.visualStyle == style
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        model.visualStyle = style
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: style.systemImage)
                            .font(.system(size: 11))
                        Text(style.title)
                            .font(.caption2.weight(active ? .semibold : .regular))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(active ? Color.appAccent : Color.secondary)
                    .insetSurfaceBackground(
                        Capsule(),
                        legacyFill: active ? Color.appAccent.opacity(0.15) : .clear,
                        glassFill: AnyShapeStyle(active ? Color.appAccent.opacity(0.22) : Color.clear),
                        stroke: active ? Color.appAccent.opacity(0.35) : nil
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .insetSurfaceBackground(
            Capsule(),
            legacyFill: Color.primary.opacity(0.045),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.05))
        )
    }

    private func inspectorListCard(current: DiskSpaceNode, colorMap: [String: Color]) -> some View {
        let part = model.partitionedChildren
        let parentBytes = max(Int64(1), current.bytes)

        return Card(padding: 0) {
            VStack(spacing: 0) {
                // 右栏顶头
                HStack(spacing: 8) {
                    Image(nsImage: DiskSpaceIconCache.icon(for: current.url.path))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 20, height: 20)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(current.name)
                                .font(.callout.weight(.semibold))
                                .lineLimit(1)
                            Text(DiskSpaceService.formatBytes(current.bytes))
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(Color.appAccent)
                        }
                        Text(L("diskspace.inspector.subtitle", current.children.count + current.omittedChildCount))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 6)

                    SoftSearchField(
                        placeholder: L("diskspace.search.placeholder"),
                        text: $model.searchQuery,
                        font: .caption
                    )
                    .frame(width: 175)

                    Button {
                        revealInFinder(current.url)
                    } label: {
                        Image(systemName: "folder")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help(L("diskspace.revealInFinder"))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider().opacity(0.4)

                // 独立滚动列表
                ScrollView {
                    if part.primary.isEmpty {
                        Text(L("diskspace.emptyFolder"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 36)
                    } else {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(part.primary.enumerated()), id: \.element.id) { index, child in
                                let sliceColor = colorMap[child.id] ?? DiskSpacePalette.others
                                if index > 0 && hoveredNodeID != child.id && hoveredNodeID != part.primary[index - 1].id {
                                    Divider()
                                        .opacity(0.32)
                                        .padding(.leading, 44)
                                        .padding(.trailing, 12)
                                }
                                folderRow(child, parentBytes: parentBytes, sliceColor: sliceColor)
                            }

                            // 智能折叠尾巴（一眼看重点，点一下才展开 140+ 碎文件）
                            if part.foldedCount > 0 {
                                Divider().opacity(0.35).padding(.vertical, 4)
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        model.showAllMinorItems = true
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "ellipsis.circle.fill")
                                            .foregroundStyle(.secondary)
                                        Text(
                                            L(
                                                "diskspace.folded.summary",
                                                part.foldedCount,
                                                DiskSpaceService.formatBytes(part.foldedBytes)
                                            )
                                        )
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        Spacer()
                                        Text(L("diskspace.folded.expand"))
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Color.appAccent)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .insetSurfaceBackground(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous),
                                        legacyFill: Color.primary.opacity(0.035),
                                        glassFill: AnyShapeStyle(Color.primary.opacity(0.045))
                                    )
                                }
                                .buttonStyle(.plain)
                                .padding(.horizontal, 8)
                                .padding(.bottom, 6)
                            } else if model.showAllMinorItems && model.searchQuery.isEmpty && current.children.count > 12 {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        model.showAllMinorItems = false
                                    }
                                } label: {
                                    Text(L("diskspace.folded.collapse"))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(Color.appAccent)
                                        .padding(.vertical, 8)
                                }
                                .buttonStyle(.plain)
                            }

                            if current.omittedChildCount > 0 && model.searchQuery.isEmpty {
                                HStack(spacing: 6) {
                                    Image(systemName: "info.circle")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                    Text(
                                        L(
                                            "diskspace.omittedSummary",
                                            current.omittedChildCount,
                                            DiskSpaceService.formatBytes(current.omittedChildBytes)
                                        )
                                    )
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                .softScrollEdgeEffect()
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func folderRow(_ node: DiskSpaceNode, parentBytes: Int64, sliceColor: Color) -> some View {
        let fraction = min(1.0, max(0.0, Double(node.bytes) / Double(parentBytes)))
        let percentText = fraction >= 0.001 ? String(format: "%.1f%%", fraction * 100) : "<0.1%"
        let protected = DiskSpaceService.isProtectedFromTrash(url: node.url)
        let isHovered = hoveredNodeID == node.id

        return HStack(spacing: 9) {
            Capsule()
                .fill(sliceColor)
                .frame(width: 4, height: 26)

            Image(nsImage: DiskSpaceIconCache.icon(for: node.url.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(node.name)
                        .font(.callout.weight(node.isDirectory ? .medium : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if node.isDirectory {
                        Text(L("diskspace.itemCount", node.fileCount))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.06))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [sliceColor.opacity(0.85), sliceColor],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(3, geo.size.width * fraction))
                    }
                }
                .frame(height: 4.5)
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 1) {
                Text(DiskSpaceService.formatBytes(node.bytes))
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(fraction >= 0.30 ? sliceColor : .primary)
                Text(percentText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 70, alignment: .trailing)

            HStack(spacing: 4) {
                if node.isDirectory {
                    Button {
                        model.drillInto(node)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(isHovered ? Color.appAccent : Color.secondary)
                    .help(L("diskspace.openFolder"))
                } else {
                    Color.clear.frame(width: 18, height: 18)
                }

                Button {
                    revealInFinder(node.url)
                } label: {
                    Image(systemName: "magnifyingglass.circle")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(L("diskspace.revealInFinder"))

                Button {
                    pendingTrashTarget = (node.url, node.name, node.bytes)
                } label: {
                    Image(systemName: "trash")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(protected ? Color.secondary.opacity(0.28) : Color.red.opacity(0.82))
                .disabled(protected)
                .help(protected ? L("diskspace.protectedHint") : L("diskspace.moveToTrash"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            if isHovered {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(sliceColor.opacity(0.11))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(sliceColor.opacity(0.32), lineWidth: 1)
                    )
            }
        }
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredNodeID = node.id
            } else if hoveredNodeID == node.id {
                hoveredNodeID = nil
            }
        }
        .onTapGesture {
            if node.isDirectory {
                model.drillInto(node)
            }
        }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }

    // MARK: - 大文件排行（Top 3 领奖台 + 独立滚动清单）

    private func largeFilesWorkspace(_ report: DiskSpaceReport) -> some View {
        let files = model.visibleLargeFiles
        let maxBytes = max(Int64(1), files.first?.bytes ?? 1)
        let podium = Array(files.prefix(3))
        let rest = files.count > 3 ? Array(files.dropFirst(3)) : []

        return Card(padding: 0) {
            VStack(spacing: 0) {
                // 筛选条
                HStack(spacing: 8) {
                    ForEach(DiskSpaceViewModel.SizeFilter.allCases) { filter in
                        let active = model.sizeFilter == filter
                        Button(filter.title) {
                            model.sizeFilter = filter
                        }
                        .buttonStyle(.plain)
                        .font(.caption.weight(active ? .semibold : .regular))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .insetSurfaceBackground(
                            Capsule(),
                            legacyFill: active ? Color.appAccent.opacity(0.16) : Color.primary.opacity(0.04),
                            glassFill: AnyShapeStyle(active ? Color.appAccent.opacity(0.22) : Color.primary.opacity(0.05)),
                            stroke: active ? Color.appAccent.opacity(0.4) : nil
                        )
                        .foregroundStyle(active ? Color.appAccent : Color.primary)
                    }

                    Divider().frame(height: 15).opacity(0.4)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            categoryFilterPill(nil, title: L("diskspace.filter.allTypes"), color: Color.appAccent)
                            ForEach(DiskSpaceCategory.allCases) { cat in
                                categoryFilterPill(cat, title: cat.title, color: DiskSpacePalette.categoryColor(cat))
                            }
                        }
                    }

                    SoftSearchField(
                        placeholder: L("diskspace.search.placeholder"),
                        text: $model.searchQuery,
                        font: .caption
                    )
                    .frame(width: 185)

                    Text(L("diskspace.largeFiles.count", files.count))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider().opacity(0.4)

                if files.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.title)
                            .foregroundStyle(.secondary)
                        Text(L("diskspace.largeFiles.empty"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            // Top 3 巨无霸领奖台卡片
                            HStack(spacing: 10) {
                                ForEach(Array(podium.enumerated()), id: \.element.id) { idx, file in
                                    podiumCard(file, rank: idx + 1)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 12)

                            if !rest.isEmpty {
                                Divider().opacity(0.35).padding(.horizontal, 14)
                                LazyVStack(spacing: 2) {
                                    ForEach(Array(rest.enumerated()), id: \.element.id) { idx, file in
                                        if idx > 0 {
                                            Divider()
                                                .opacity(0.32)
                                                .padding(.leading, 72)
                                                .padding(.trailing, 14)
                                        }
                                        largeFileRow(file, rank: idx + 4, maxBytes: maxBytes)
                                    }
                                }
                                .padding(.horizontal, 6)
                                .padding(.bottom, 10)
                            }
                        }
                    }
                    .softScrollEdgeEffect()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func podiumCard(_ file: DiskSpaceFileEntry, rank: Int) -> some View {
        let protected = DiskSpaceService.isProtectedFromTrash(url: file.url)
        let medal: (emoji: String, color: Color) = {
            switch rank {
            case 1: return ("🥇", Color(red: 0.95, green: 0.68, blue: 0.16))
            case 2: return ("🥈", Color(red: 0.62, green: 0.68, blue: 0.76))
            default: return ("🥉", Color(red: 0.84, green: 0.52, blue: 0.30))
            }
        }()
        let catColor = DiskSpacePalette.categoryColor(file.category)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(medal.emoji)
                Text("#\(rank)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(medal.color)
                Text(file.category.title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(catColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .insetSurfaceBackground(
                        Capsule(),
                        legacyFill: catColor.opacity(0.13),
                        glassFill: AnyShapeStyle(catColor.opacity(0.18))
                    )
                Spacer()
                Button { revealInFinder(file.url) } label: {
                    Image(systemName: "magnifyingglass.circle")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(L("diskspace.revealInFinder"))

                Button { pendingTrashTarget = (file.url, file.name, file.bytes) } label: {
                    Image(systemName: "trash")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(protected ? Color.secondary.opacity(0.28) : Color.red.opacity(0.85))
                .disabled(protected)
                .help(protected ? L("diskspace.protectedHint") : L("diskspace.moveToTrash"))
            }

            HStack(spacing: 8) {
                Image(nsImage: DiskSpaceIconCache.icon(for: file.url.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(file.parentPath)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Text(DiskSpaceService.formatBytes(file.bytes))
                .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(medal.color)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 12, style: .continuous),
            legacyFill: medal.color.opacity(0.08),
            glassFill: AnyShapeStyle(medal.color.opacity(0.11)),
            stroke: medal.color.opacity(0.28)
        )
    }

    private func categoryFilterPill(_ category: DiskSpaceCategory?, title: String, color: Color) -> some View {
        let active = model.categoryFilter == category
        return Button {
            model.categoryFilter = category
        } label: {
            HStack(spacing: 4) {
                if category != nil {
                    Circle().fill(color).frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.caption2.weight(active ? .semibold : .regular))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .insetSurfaceBackground(
                Capsule(),
                legacyFill: active ? color.opacity(0.16) : Color.primary.opacity(0.035),
                glassFill: AnyShapeStyle(active ? color.opacity(0.20) : Color.primary.opacity(0.045)),
                stroke: active ? color.opacity(0.4) : nil
            )
            .foregroundStyle(active ? color : Color.secondary)
        }
        .buttonStyle(.plain)
    }

    private func largeFileRow(_ file: DiskSpaceFileEntry, rank: Int, maxBytes: Int64) -> some View {
        let protected = DiskSpaceService.isProtectedFromTrash(url: file.url)
        let catColor = DiskSpacePalette.categoryColor(file.category)
        let ratio = min(1.0, max(0.02, Double(file.bytes) / Double(maxBytes)))

        return HStack(spacing: 10) {
            Text("#\(rank)")
                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 30)

            Image(nsImage: DiskSpaceIconCache.icon(for: file.url.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(file.name)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(file.category.title)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .insetSurfaceBackground(
                            Capsule(),
                            legacyFill: catColor.opacity(0.13),
                            glassFill: AnyShapeStyle(catColor.opacity(0.18))
                        )
                        .foregroundStyle(catColor)
                }
                Text(file.parentPath)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.055))
                        Capsule()
                            .fill(catColor.opacity(0.75))
                            .frame(width: max(4, geo.size.width * ratio))
                    }
                }
                .frame(height: 3.5)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 1) {
                Text(DiskSpaceService.formatBytes(file.bytes))
                    .font(.callout.weight(.semibold).monospacedDigit())
                if let date = file.modifiedAt {
                    Text(date, style: .date)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(minWidth: 78, alignment: .trailing)

            HStack(spacing: 5) {
                Button { revealInFinder(file.url) } label: {
                    Image(systemName: "magnifyingglass.circle")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(L("diskspace.revealInFinder"))

                Button { pendingTrashTarget = (file.url, file.name, file.bytes) } label: {
                    Image(systemName: "trash")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(protected ? Color.secondary.opacity(0.28) : Color.red.opacity(0.82))
                .disabled(protected)
                .help(protected ? L("diskspace.protectedHint") : L("diskspace.moveToTrash"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    // MARK: - 首次进入空态

    private var emptyStateCard: some View {
        Card(padding: 28) {
            VStack(spacing: 20) {
                ZStack {
                    Circle()
                        .stroke(
                            AngularGradient(
                                colors: DiskSpacePalette.slices.prefix(6) + [DiskSpacePalette.slices[0]],
                                center: .center
                            ),
                            lineWidth: 10
                        )
                        .frame(width: 68, height: 68)
                        .opacity(0.85)
                    Image(systemName: "internaldrive.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(Color.appAccent)
                }

                VStack(spacing: 6) {
                    Text(L("diskspace.empty.title"))
                        .font(.title3.bold())
                    Text(L("diskspace.empty.detail"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 500)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(Array(DiskSpacePreset.allCases.enumerated()), id: \.element.id) { idx, preset in
                        let tint = DiskSpacePalette.color(at: idx)
                        Button {
                            model.selectPreset(preset)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: preset.systemImage)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(tint)
                                    .frame(width: 32, height: 32)
                                    .insetSurfaceBackground(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous),
                                        legacyFill: tint.opacity(0.14),
                                        glassFill: AnyShapeStyle(tint.opacity(0.18))
                                    )
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(preset.title)
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(preset.url().lastPathComponent)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .insetSurfaceBackground(
                                RoundedRectangle(cornerRadius: 11, style: .continuous),
                                legacyFill: Color.primary.opacity(0.035),
                                glassFill: AnyShapeStyle(Color.primary.opacity(0.045)),
                                stroke: Color.primary.opacity(0.08)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 620)

                HStack(spacing: 10) {
                    Button {
                        model.selectPreset(.home)
                    } label: {
                        Label(L("diskspace.empty.scanHome"), systemImage: "house")
                    }
                    .softActionButtonStyle(.prominent)

                    Button {
                        pickCustomFolder()
                    } label: {
                        Label(L("diskspace.chooseFolder"), systemImage: "folder")
                    }
                    .softActionButtonStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
    }

    // MARK: - 辅助方法

    private func buildChildColorMap(for node: DiskSpaceNode) -> [String: Color] {
        var map: [String: Color] = [:]
        for (idx, child) in node.children.enumerated() {
            if idx < DiskSpacePalette.slices.count {
                map[child.id] = DiskSpacePalette.color(at: idx)
            } else {
                map[child.id] = DiskSpacePalette.others
            }
        }
        return map
    }

    private func pickCustomFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = model.targetURL
        if panel.runModal() == .OK, let url = panel.url {
            model.selectCustomFolder(url)
        }
    }
}
