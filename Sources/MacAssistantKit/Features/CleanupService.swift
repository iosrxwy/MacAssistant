import Darwin
import Foundation

/// 一个可清理目标(将删除其中每个目录的“内容”,保留目录本身)。
public final class CleanupTarget: Identifiable, ObservableObject, @unchecked Sendable {
    public let id: String
    public let name: String
    public let detail: String
    public let paths: [URL]
    @Published public var size: Int64 = 0
    @Published public var selected: Bool = false

    public init(id: String, name: String, detail: String, paths: [URL]) {
        self.id = id
        self.name = name
        self.detail = detail
        self.paths = paths
    }

    public var existingPaths: [URL] {
        paths.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

public struct CleanupFileActions: @unchecked Sendable {
    public var moveToTrash: (URL) throws -> URL
    public var removePermanently: (URL) throws -> Void

    public init(
        moveToTrash: @escaping (URL) throws -> URL,
        removePermanently: @escaping (URL) throws -> Void
    ) {
        self.moveToTrash = moveToTrash
        self.removePermanently = removePermanently
    }

    public static let live = CleanupFileActions(
        moveToTrash: { url in
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
            return (resultingURL as URL?) ?? url
        },
        removePermanently: { url in
            try FileManager.default.removeItem(at: url)
        }
    )
}

/// 用户级清理服务。普通项目只移入废纸篓；永久与外部工具动作必须走独立确认。
public enum CleanupService {
    private static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    public static var historyURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MacAssistant/Cleanup/operations.jsonl")
    }

    /// 每行一个 JSON 记录；保留最近 200 次，便于审计又避免日志无限增长。
    @discardableResult
    public static func appendHistory(
        _ summary: CleanupExecutionSummary,
        to url: URL = historyURL,
        completedAt: Date = Date()
    ) throws -> URL {
        let manager = FileManager.default
        let directory = url.deletingLastPathComponent()
        try manager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let encoded = try encoder.encode(CleanupHistoryEntry(summary: summary, completedAt: completedAt))
        let oldLines = (try? String(contentsOf: url, encoding: .utf8))?
            .split(separator: "\n", omittingEmptySubsequences: true)
            .suffix(199) ?? []
        var data = Data(oldLines.joined(separator: "\n").utf8)
        if !data.isEmpty { data.append(0x0A) }
        data.append(encoded)
        data.append(0x0A)
        try data.write(to: url, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return url
    }

    public static func loadHistory(from url: URL = historyURL) throws -> [CleanupHistoryEntry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { try decoder.decode(CleanupHistoryEntry.self, from: Data($0.utf8)) }
    }

    public static func definitions(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [CleanupTargetDefinition] {
        CleanupCatalog.definitions(homeDirectory: homeDirectory)
    }

    /// 旧版可变目标列表。系统清理页使用不可变 definition + scan report。
    public static func makeTargets() -> [CleanupTarget] {
        definitions().map {
            CleanupTarget(id: $0.id, name: $0.name, detail: $0.detail, paths: $0.paths)
        }
    }

    public static func makePolicy(
        definitions: [CleanupTargetDefinition],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> CleanupPathPolicy {
        CleanupPathPolicy(
            homeDirectory: homeDirectory,
            allowedRoots: definitions.flatMap(\.paths)
        )
    }

    public static func makeScanPlan(
        seedDefinitions: [CleanupTargetDefinition]? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        packageResolver: CleanupPackageCacheResolver = .live,
        fullDiskAccessProbe: CleanupFullDiskAccessProbe = .live,
        preferences: CleanupPreferences = .defaultPreferences
    ) -> CleanupScanPlan {
        CleanupDiscovery.makeScanPlan(
            seed: seedDefinitions ?? definitions(homeDirectory: homeDirectory),
            homeDirectory: homeDirectory,
            packageResolver: packageResolver,
            fullDiskAccessProbe: fullDiskAccessProbe,
            customProjectRoots: preferences.validatedCustomProjectRootURLs(homeDirectory: homeDirectory),
            minimumArtifactAgeDays: preferences.minimumAgeDays,
            ignoredTargetIDs: preferences.ignoredTargetIDs
        )
    }

    /// 读取指定路径所在卷当前对用户可用的估算空间（重要用途口径，接近访达显示）。
    public static func availableVolumeBytes(
        at url: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Int64? {
        guard let values = try? url.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        ) else {
            return nil
        }
        if let important = values.volumeAvailableCapacityForImportantUsage {
            return important
        }
        if let standard = values.volumeAvailableCapacity {
            return Int64(standard)
        }
        return nil
    }

    /// 判断一条历史废纸篓记录是否仍可安全放回原处。
    public static func canRestoreFromTrash(
        _ item: CleanupTrashedItem,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        (try? validateRestoreCandidate(item, homeDirectory: homeDirectory)) != nil
    }

    /// 把曾经由本工具移入废纸篓的条目安全放回原位；拒绝覆盖已存在的新文件，也拒绝任何符号链接或越界路径。
    @discardableResult
    public static func restoreFromTrash(
        _ item: CleanupTrashedItem,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> URL {
        let pair = try validateRestoreCandidate(item, homeDirectory: homeDirectory)
        let manager = FileManager.default
        let parent = pair.destination.deletingLastPathComponent()
        if !manager.fileExists(atPath: parent.path) {
            try manager.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        try manager.moveItem(at: pair.source, to: pair.destination)
        return pair.destination
    }

    private static func validateRestoreCandidate(
        _ item: CleanupTrashedItem,
        homeDirectory: URL
    ) throws -> (source: URL, destination: URL) {
        let home = homeDirectory.standardizedFileURL
        let canonicalHome = home.resolvingSymlinksInPath().standardizedFileURL
        let trashRoot = canonicalHome.appendingPathComponent(".Trash", isDirectory: true)
        let trashComponents = trashRoot.pathComponents
        let homeComponents = canonicalHome.pathComponents

        let sourceURL = URL(fileURLWithPath: item.trashPath).standardizedFileURL
        var sourceStat = stat()
        guard lstat(sourceURL.path, &sourceStat) == 0 else {
            throw CleanupRestoreError.trashItemMissing
        }
        guard (sourceStat.st_mode & mode_t(S_IFMT)) != mode_t(S_IFLNK) else {
            throw CleanupRestoreError.symbolicLink
        }
        let canonicalSource = sourceURL.resolvingSymlinksInPath().standardizedFileURL
        let sourceComponents = canonicalSource.pathComponents
        guard sourceComponents.count > trashComponents.count,
              sourceComponents.starts(with: trashComponents)
        else {
            throw CleanupRestoreError.invalidTrashLocation
        }

        let destinationURL = URL(fileURLWithPath: item.originalPath).standardizedFileURL
        let destinationComponents = destinationURL.pathComponents
        let inRawHome = destinationComponents.count > home.pathComponents.count
            && destinationComponents.starts(with: home.pathComponents)
        let inCanonicalHome = destinationComponents.count > homeComponents.count
            && destinationComponents.starts(with: homeComponents)
        guard inRawHome || inCanonicalHome else {
            throw CleanupRestoreError.invalidDestination
        }
        guard !destinationComponents.starts(with: trashComponents) else {
            throw CleanupRestoreError.invalidDestination
        }
        guard !CleanupDeniedPaths.contains(destinationURL, homeDirectory: home) else {
            throw CleanupRestoreError.invalidDestination
        }
        // 校验目标路径已存在的最近祖先目录：防止父目录被替换成指向主目录外的符号链接。
        var ancestor = destinationURL.deletingLastPathComponent()
        while ancestor.path != "/" && !FileManager.default.fileExists(atPath: ancestor.path) {
            ancestor = ancestor.deletingLastPathComponent()
        }
        var ancestorStat = stat()
        if lstat(ancestor.path, &ancestorStat) == 0,
           (ancestorStat.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
            throw CleanupRestoreError.symbolicLink
        }
        let resolvedAncestor = ancestor.resolvingSymlinksInPath().standardizedFileURL
        guard resolvedAncestor.pathComponents.starts(with: homeComponents) else {
            throw CleanupRestoreError.invalidDestination
        }
        var destStat = stat()
        if lstat(destinationURL.path, &destStat) == 0 {
            throw CleanupRestoreError.destinationAlreadyExists
        }
        return (canonicalSource, destinationURL)
    }

    public static func scan(
        plan: CleanupScanPlan,
        cancellation: @Sendable () -> Bool = { false },
        progress: @Sendable (CleanupProgress) -> Void = { _ in }
    ) -> CleanupScanReport {
        let report = scan(
            definitions: plan.definitions,
            policy: plan.policy,
            ignoredTargetIDs: plan.ignoredTargetIDs,
            cancellation: cancellation,
            progress: progress
        )
        guard !plan.blockedItems.isEmpty else { return report }
        return CleanupScanReport(
            items: report.items + plan.blockedItems,
            cancelled: report.cancelled,
            scannedAt: report.scannedAt
        )
    }

    public static func scan(
        definitions: [CleanupTargetDefinition],
        policy: CleanupPathPolicy,
        ignoredTargetIDs: Set<String> = [],
        cancellation: @Sendable () -> Bool = { false },
        progress: @Sendable (CleanupProgress) -> Void = { _ in }
    ) -> CleanupScanReport {
        let total = definitions.count
        guard total > 0 else {
            return CleanupScanReport(items: [], cancelled: false)
        }

        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var slots: [CleanupScanItem?]
            var completed = 0
            var wasCancelled = false

            init(count: Int) {
                slots = Array(repeating: nil, count: count)
            }

            func shouldStop(_ external: @Sendable () -> Bool) -> Bool {
                lock.lock()
                defer { lock.unlock() }
                if external() { wasCancelled = true }
                return wasCancelled
            }

            func finish(_ item: CleanupScanItem, at index: Int) -> Int {
                lock.lock()
                slots[index] = item
                if item.status == .cancelled { wasCancelled = true }
                completed += 1
                let done = completed
                lock.unlock()
                return done
            }
        }

        let box = Box(count: total)
        DispatchQueue.concurrentPerform(iterations: total) { index in
            let definition = definitions[index]
            if box.shouldStop(cancellation) {
                _ = box.finish(
                    CleanupScanItem(definition: definition, status: .cancelled, validatedPaths: []),
                    at: index
                )
                return
            }

            let item: CleanupScanItem
            if definition.action == .externalTool {
                item = CleanupScanItem(
                    definition: definition,
                    status: .excluded(L("cleanup.status.external-excluded")),
                    validatedPaths: []
                )
            } else {
                item = scan(
                    definition: definition,
                    policy: policy,
                    cancellation: { box.shouldStop(cancellation) }
                )
            }
            let done = box.finish(item, at: index)
            box.lock.lock()
            progress(
                CleanupProgress(
                    targetID: definition.id,
                    targetName: definition.name,
                    index: done,
                    total: total
                )
            )
            box.lock.unlock()
        }

        let items = CleanupDiscovery.coalesceSmallDynamicCaches(
            box.slots.compactMap { $0 }.filter { !CleanupDiscovery.shouldOmitDynamicItem($0) },
            ignoredTargetIDs: ignoredTargetIDs
        )
        return CleanupScanReport(items: items, cancelled: box.wasCancelled)
    }

    /// 一行展开时看最大的几个子项。优先复用扫描时已算好的 `childSizes`（0ms 响应），
    /// 若为空再现场只读测量；不跟随符号链接，拒绝名单内的跳过。
    public static func largestChildren(
        of item: CleanupScanItem,
        limit: Int = 5,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [CleanupBreakdownEntry] {
        let directoryRoots = item.validatedPaths.filter(\.isDirectory)
        if !item.childSizes.isEmpty {
            let cached: [CleanupBreakdownEntry] = item.childSizes.compactMap { path, bytes in
                guard bytes > 0 else { return nil }
                let url = URL(fileURLWithPath: path)
                if CleanupDeniedPaths.contains(url, homeDirectory: homeDirectory) { return nil }
                return CleanupBreakdownEntry(name: url.lastPathComponent, bytes: bytes, url: url)
            }
            if !cached.isEmpty {
                return Array(cached.sorted {
                    if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
                    return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }.prefix(limit))
            }
        }

        var entries: [CleanupBreakdownEntry] = []
        if directoryRoots.count > 1 {
            for root in directoryRoots {
                if CleanupDeniedPaths.contains(root.canonicalURL, homeDirectory: homeDirectory) { continue }
                let measured = measure(
                    root: root,
                    homeDirectory: homeDirectory,
                    cancellation: { false }
                )
                if measured.bytes > 0 {
                    entries.append(
                        CleanupBreakdownEntry(
                            name: root.canonicalURL.lastPathComponent,
                            bytes: measured.bytes,
                            url: root.canonicalURL
                        )
                    )
                }
            }
            return Array(entries.sorted { $0.bytes > $1.bytes }.prefix(limit))
        }
        for root in directoryRoots {
            let children = CleanupDiscovery.listChildren(of: root.canonicalURL)
            for child in children {
                if CleanupDeniedPaths.contains(child, homeDirectory: homeDirectory) { continue }
                guard CleanupDiscovery.realDirectory(child) != nil || FileManager.default.fileExists(atPath: child.path) else {
                    continue
                }
                var info = stat()
                guard lstat(child.path, &info) == 0 else { continue }
                if (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) { continue }
                let measured = measure(
                    root: CleanupValidatedPath(
                        requestedURL: child,
                        canonicalURL: child.standardizedFileURL,
                        identity: CleanupFileIdentity(
                            device: UInt64(info.st_dev),
                            inode: UInt64(info.st_ino)
                        ),
                        isDirectory: (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
                    ),
                    homeDirectory: homeDirectory,
                    cancellation: { false }
                )
                if measured.bytes > 0 {
                    entries.append(
                        CleanupBreakdownEntry(
                            name: child.lastPathComponent,
                            bytes: measured.bytes,
                            url: child
                        )
                    )
                }
            }
        }
        return Array(entries.sorted { $0.bytes > $1.bytes }.prefix(limit))
    }

    public static func execute(
        report: CleanupScanReport,
        selectedIDs: Set<String>,
        policy: CleanupPathPolicy,
        allowPermanentTrash: Bool,
        actions: CleanupFileActions = .live,
        runtimeGuard: CleanupRuntimeGuard = .live,
        minimumLogAgeDays: Int = 0,
        referenceDate: Date = Date(),
        ignoredTargetIDs: Set<String> = [],
        cancellation: @Sendable () -> Bool = { false },
        progress: @Sendable (CleanupProgress) -> Void = { _ in }
    ) -> CleanupExecutionSummary {
        let rawSelectedItems = report.items.filter { selectedIDs.contains($0.id) }
        // 永久清空废纸篓必须先于普通移入废纸篓执行，防止同批次刚移入废纸篓的文件被立刻永久删除或重复计入。
        let selectedItems = rawSelectedItems.filter { $0.definition.action == .emptyTrashPermanently }
            + rawSelectedItems.filter { $0.definition.action != .emptyTrashPermanently }
        var results: [CleanupItemResult] = []
        var wasCancelled = false
        var processedRoots: [CleanupValidatedPath] = []
        let batchedGuard = selectedItems.isEmpty ? runtimeGuard : runtimeGuard.cachedForBatch()

        for (index, item) in selectedItems.enumerated() {
            if cancellation() {
                wasCancelled = true
                results.append(
                    contentsOf: selectedItems[index...].map {
                        CleanupItemResult(
                            targetID: $0.id,
                            targetName: $0.definition.name,
                            outcome: .cancelled,
                            processedBytes: 0,
                            messages: [L("cleanup.message.cancelled-before-start")]
                        )
                    }
                )
                break
            }

            progress(
                CleanupProgress(
                    targetID: item.id,
                    targetName: item.definition.name,
                    index: index + 1,
                    total: selectedItems.count
                )
            )

            results.append(
                execute(
                    item: item,
                    policy: policy,
                    allowPermanentTrash: allowPermanentTrash,
                    actions: actions,
                    runtimeGuard: batchedGuard,
                    minimumLogAgeDays: minimumLogAgeDays,
                    referenceDate: referenceDate,
                    ignoredTargetIDs: ignoredTargetIDs,
                    cancellation: cancellation,
                    processedRoots: &processedRoots
                )
            )
            if results.last?.outcome == .cancelled {
                wasCancelled = true
            }
        }

        return CleanupExecutionSummary(results: results, cancelled: wasCancelled)
    }

    /// 计算目标占用的总字节数。
    public static func computeSize(_ target: CleanupTarget) -> Int64 {
        size(ofPaths: target.paths)
    }

    /// 计算一组路径的总占用（错误按 0 处理）。
    public static func size(ofPaths paths: [URL]) -> Int64 {
        paths.filter { FileManager.default.fileExists(atPath: $0.path) }
            .reduce(0) { $0 + FileSystemHelper.size(at: $1) }
    }

    /// 普通路径统一移入废纸篓，不再静默永久删除。
    @discardableResult
    public static func cleanPaths(_ paths: [URL]) -> Int64 {
        let definition = CleanupTargetDefinition(
            id: "legacy",
            name: L("cleanup.legacy.name"),
            detail: L("cleanup.legacy.detail"),
            paths: paths,
            risk: .caution,
            action: .moveContentsToTrash,
            defaultSelected: false
        )
        let policy = CleanupPathPolicy(homeDirectory: home, allowedRoots: paths)
        let report = scan(definitions: [definition], policy: policy)
        return execute(
            report: report,
            selectedIDs: [definition.id],
            policy: policy,
            allowPermanentTrash: false
        ).processedBytes
    }

    @discardableResult
    public static func clean(_ target: CleanupTarget) -> Int64 {
        cleanPaths(target.paths)
    }

    private static func scan(
        definition: CleanupTargetDefinition,
        policy: CleanupPathPolicy,
        cancellation: @Sendable () -> Bool
    ) -> CleanupScanItem {
        var total: Int64 = 0
        var validated: [CleanupValidatedPath] = []
        var childSizes: [String: Int64] = [:]
        var rootSizes: [String: Int64] = [:]
        var trashSnapshots: [CleanupChildSnapshot] = []
        var errors: [String] = []
        var missingCount = 0
        var rootPermissionCount = 0
        var deniedCount = 0
        var childPermissionHits = 0

        for path in definition.paths {
            if cancellation() {
                return CleanupScanItem(
                    definition: definition,
                    status: .cancelled,
                    validatedPaths: validated
                )
            }

            do {
                let root = try policy.validate(path)
                guard policy.isReadable(root) else {
                    rootPermissionCount += 1
                    errors.append(L("cleanup.message.no-read-permission", path.lastPathComponent))
                    continue
                }
                validated.append(root)
                if definition.action == .emptyTrashPermanently {
                    if root.isDirectory {
                        let directChildren = (try? FileManager.default.contentsOfDirectory(
                            at: root.canonicalURL,
                            includingPropertiesForKeys: nil,
                            options: []
                        )) ?? []
                        for childURL in directChildren {
                            if let child = try? policy.validate(childURL),
                               policy.contains(child, within: root) {
                                trashSnapshots.append(
                                    CleanupChildSnapshot(
                                        canonicalURL: child.canonicalURL,
                                        identity: child.identity
                                    )
                                )
                            }
                        }
                    } else {
                        trashSnapshots.append(
                            CleanupChildSnapshot(
                                canonicalURL: root.canonicalURL,
                                identity: root.identity
                            )
                        )
                    }
                }
                let measured = measure(root: root, homeDirectory: policy.homeDirectory, cancellation: cancellation)
                total += measured.bytes
                if root.isDirectory {
                    rootSizes[root.canonicalURL.path] = measured.bytes
                    for (childPath, childBytes) in measured.childSizes {
                        childSizes[childPath, default: 0] += childBytes
                    }
                } else {
                    childSizes[root.canonicalURL.path] = measured.bytes
                }
                errors.append(contentsOf: measured.errors)
                childPermissionHits += measured.permissionHits
                if measured.cancelled {
                    return CleanupScanItem(
                        definition: definition,
                        status: .cancelled,
                        validatedPaths: validated
                    )
                }
            } catch CleanupPathError.missing {
                missingCount += 1
            } catch CleanupPathError.denied {
                deniedCount += 1
                errors.append(L("cleanup.message.denied-skipped", path.lastPathComponent))
            } catch CleanupPathError.permissionDenied {
                rootPermissionCount += 1
                errors.append(L("cleanup.message.no-read-permission", path.lastPathComponent))
            } catch {
                errors.append(L("cleanup.message.detail", path.lastPathComponent, error.localizedDescription))
            }
        }

        // 多路径目标（如合并后的用户缓存）展开时按每个根展示；单目录目标按顶层子项展示。
        let directoryRoots = validated.filter(\.isDirectory)
        let summaryBreakdown: [String: Int64] = directoryRoots.count > 1 ? rootSizes : childSizes

        // 多路径目标中部分路径不存在属于正常情况（例如没有 watchOS 设备支持），
        // 只有真实错误才降级为 partial。
        let status: CleanupScanStatus
        if definition.paths.isEmpty {
            status = .missing
        } else if deniedCount == definition.paths.count {
            status = .excluded(L("cleanup.status.denied-excluded"))
        } else if missingCount + deniedCount == definition.paths.count {
            status = .missing
        } else if missingCount == definition.paths.count {
            status = .missing
        } else if rootPermissionCount + missingCount + deniedCount == definition.paths.count && rootPermissionCount > 0 {
            status = .permissionDenied(errors.first ?? L("cleanup.message.no-read-permission.generic"))
        } else if childPermissionHits > 0 && total == 0 && rootPermissionCount == 0 {
            // 目录本身能 stat,但子项被 TCC 挡住:绝不能显示成「空 / 0 B」。
            status = .permissionDenied(errors.first ?? L("cleanup.message.no-read-permission.generic"))
        } else if !errors.isEmpty {
            status = .partial(total, aggregate(errors))
        } else {
            status = .measured(total)
        }
        return CleanupScanItem(
            definition: definition,
            status: status,
            validatedPaths: validated,
            childSizes: summaryBreakdown,
            scannedChildSnapshots: definition.action == .emptyTrashPermanently ? trashSnapshots : nil
        )
    }

    /// 轻量测量：只统计大小，不做逐文件策略校验。
    /// 安全性由删除边界保证——真正被移动的只有经过完整校验的顶层条目，
    /// 枚举器不跟随符号链接，因此这里无需再对每个后代做 realpath 检查。
    private static func measure(
        root: CleanupValidatedPath,
        homeDirectory: URL,
        cancellation: @Sendable () -> Bool
    ) -> (bytes: Int64, childSizes: [String: Int64], errors: [String], cancelled: Bool, permissionHits: Int) {
        if !root.isDirectory {
            guard let bytes = allocatedSize(at: root.canonicalURL) else {
                return (0, [:], [L("cleanup.message.size-unreadable", root.canonicalURL.lastPathComponent)], false, 1)
            }
            return (bytes, [root.canonicalURL.path: bytes], [], false, 0)
        }

        var total: Int64 = 0
        var childSizes: [String: Int64] = [:]
        var errors: [String] = []
        var permissionHits = 0
        var seenInodes = Set<CleanupFileIdentity>()
        let standardizedHome = homeDirectory.standardizedFileURL
        let homeComponents = standardizedHome.pathComponents
        let canonicalHomeComponents = standardizedHome.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let rootPath = root.canonicalURL.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let keys: [URLResourceKey] = [
            .isRegularFileKey,
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .linkCountKey,
            .fileAllocatedSizeKey,
            .totalFileAllocatedSizeKey,
            .fileSizeKey
        ]
        guard let enumerator = FileManager.default.enumerator(
            at: root.canonicalURL,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { url, error in
                if FileSystemHelper.isAccessPermissionError(error) { permissionHits += 1 }
                errors.append(L("cleanup.message.detail", url.lastPathComponent, error.localizedDescription))
                return true
            }
        ) else {
            return (0, [:], [L("cleanup.message.enumeration-failed")], false, 0)
        }

        let keySet = Set(keys)
        for case let url as URL in enumerator {
            if cancellation() { return (total, childSizes, errors, true, permissionHits) }
            guard let values = try? url.resourceValues(forKeys: keySet) else {
                if CleanupDeniedPaths.containsFast(
                    url,
                    homeComponents: homeComponents,
                    canonicalHomeComponents: canonicalHomeComponents,
                    resolveSymlinks: true
                ) {
                    enumerator.skipDescendants()
                    continue
                }
                errors.append(L("cleanup.message.attributes-unreadable", url.lastPathComponent))
                continue
            }
            if values.isSymbolicLink == true {
                // 符号链接随其父目录一并处理；枚举器本身不会跟随链接，大小不计入，也不算错误。
                continue
            }
            // root 已经过 canonical + 非 symlink 校验，枚举器不跟随子符号链接，非 symlink 条目无需逐文件 realpath。
            let resolve = (values.isSymbolicLink == nil)
            if CleanupDeniedPaths.containsFast(
                url,
                homeComponents: homeComponents,
                canonicalHomeComponents: canonicalHomeComponents,
                resolveSymlinks: resolve
            ) {
                enumerator.skipDescendants()
                continue
            }
            if values.isRegularFile == true {
                // 只有硬链接数 > 1 的文件才需要查 inode 去重；99% 单链接文件跳过额外 lstat 与哈希写入。
                let linkCount = values.linkCount ?? 2
                if linkCount > 1, let identity = fileIdentity(at: url), !seenInodes.insert(identity).inserted {
                    continue
                }
                let fileBytes = Int64(
                    values.totalFileAllocatedSize
                        ?? values.fileAllocatedSize
                        ?? values.fileSize
                        ?? 0
                )
                total += fileBytes
                if fileBytes > 0 {
                    let fullPath = url.standardizedFileURL.path
                    if fullPath.hasPrefix(rootPrefix) {
                        let rest = fullPath.dropFirst(rootPrefix.count)
                        let topName = rest.split(separator: "/", maxSplits: 1).first.map(String.init)
                        if let topName, !topName.isEmpty {
                            childSizes[rootPrefix + topName, default: 0] += fileBytes
                        }
                    }
                }
            }
        }
        return (total, childSizes, errors, false, permissionHits)
    }

    /// 把可能上千条的逐文件错误压缩成前几条 + 总数，避免撑爆 UI 与内存。
    private static func aggregate(_ errors: [String], limit: Int = 3) -> [String] {
        guard errors.count > limit else { return errors }
        return Array(errors.prefix(limit)) + [L("cleanup.message.more-read-errors", errors.count - limit)]
    }

    private enum ExecutionRoot {
        case scanned(CleanupValidatedPath)
        case fallback(URL)

        var requestedURL: URL {
            switch self {
            case let .scanned(validated): return validated.requestedURL
            case let .fallback(url): return url
            }
        }
    }

    private enum DeniedDescendantCheck {
        case clean
        case containsDenied
        case cancelled
    }

    private static func checkDeniedDescendants(
        in directory: URL,
        homeDirectory: URL,
        cancellation: @Sendable () -> Bool
    ) -> DeniedDescendantCheck {
        let home = homeDirectory.standardizedFileURL
        let homeComponents = home.pathComponents
        let canonicalHomeComponents = home.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let keys: [URLResourceKey] = [.isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return .containsDenied
        }
        let keySet = Set(keys)
        for case let url as URL in enumerator {
            if cancellation() { return .cancelled }
            let values = try? url.resourceValues(forKeys: keySet)
            if values?.isSymbolicLink == true {
                continue
            }
            let resolve = (values?.isSymbolicLink == nil)
            if CleanupDeniedPaths.containsFast(
                url,
                homeComponents: homeComponents,
                canonicalHomeComponents: canonicalHomeComponents,
                resolveSymlinks: resolve
            ) {
                return .containsDenied
            }
        }
        return .clean
    }

    private static func execute(
        item: CleanupScanItem,
        policy: CleanupPathPolicy,
        allowPermanentTrash: Bool,
        actions: CleanupFileActions,
        runtimeGuard: CleanupRuntimeGuard,
        minimumLogAgeDays: Int,
        referenceDate: Date,
        ignoredTargetIDs: Set<String>,
        cancellation: @Sendable () -> Bool,
        processedRoots: inout [CleanupValidatedPath]
    ) -> CleanupItemResult {
        let definition = item.definition
        guard !ignoredTargetIDs.contains(item.id) else {
            return CleanupItemResult(
                targetID: item.id,
                targetName: definition.name,
                outcome: .skipped,
                processedBytes: 0,
                messages: []
            )
        }
        guard definition.isSelectable else {
            return CleanupItemResult(
                targetID: item.id,
                targetName: definition.name,
                outcome: .skipped,
                processedBytes: 0,
                messages: [L("cleanup.message.not-file-cleanup")]
            )
        }
        if definition.action == .emptyTrashPermanently && !allowPermanentTrash {
            return CleanupItemResult(
                targetID: item.id,
                targetName: definition.name,
                outcome: .skipped,
                processedBytes: 0,
                messages: [L("cleanup.message.trash-needs-confirmation")]
            )
        }
        let isCoalescedDynamic = CleanupRuntimeGuard.isCoalescedDynamicCache(definition.id)
        if definition.action == .moveContentsToTrash,
           !isCoalescedDynamic,
           let reason = runtimeGuard.skipReason(for: definition) {
            return CleanupItemResult(
                targetID: item.id,
                targetName: definition.name,
                outcome: .skipped,
                processedBytes: 0,
                messages: [reason]
            )
        }

        var processed: Int64 = 0
        var successes = 0
        var failures = 0
        var messages: [String] = []
        var trashedItems: [CleanupTrashedItem] = []
        let logCutoffDate: Date? = (definition.id == "logs" && minimumLogAgeDays > 0)
            ? referenceDate.addingTimeInterval(-TimeInterval(minimumLogAgeDays) * 86_400)
            : nil
        let trashSnapshots: Set<CleanupChildSnapshot>? = (definition.action == .emptyTrashPermanently)
            ? item.scannedChildSnapshots.map(Set.init)
            : nil

        // 优先复核扫描期锁定的 CleanupValidatedPath（dev/inode + 规范路径），真正发挥 TOCTOU 防护；
        // 仅当合成测试项未携带 validatedPaths 时回退到 definition.paths。
        let executionRoots: [ExecutionRoot] = item.validatedPaths.isEmpty
            ? definition.paths.map { .fallback($0) }
            : item.validatedPaths.map { .scanned($0) }

        for executionRoot in executionRoots {
            let requestedRoot = executionRoot.requestedURL
            if cancellation() {
                return CleanupItemResult(
                    targetID: item.id,
                    targetName: definition.name,
                    outcome: .cancelled,
                    processedBytes: processed,
                    messages: messages + [L("cleanup.message.cancelled-no-rollback")],
                    trashedItems: trashedItems
                )
            }

            if definition.action == .moveContentsToTrash,
               isCoalescedDynamic,
               let reason = runtimeGuard.skipReason(forPath: requestedRoot, targetID: definition.id) {
                messages.append(L("cleanup.message.detail", requestedRoot.lastPathComponent, reason))
                continue
            }

            if processedRoots.contains(where: {
                let claimed = $0.requestedURL.standardizedFileURL.path
                let requested = requestedRoot.standardizedFileURL.path
                return requested == claimed || requested.hasPrefix(claimed + "/")
            }) {
                messages.append(L("cleanup.message.overlap-skipped", requestedRoot.lastPathComponent))
                continue
            }

            do {
                let root: CleanupValidatedPath
                switch executionRoot {
                case let .scanned(scannedRoot):
                    try policy.revalidate(scannedRoot)
                    root = scannedRoot
                case let .fallback(url):
                    let validated = try policy.validate(url)
                    try policy.revalidate(validated)
                    root = validated
                }
                guard policy.isReadable(root), policy.isWritable(root) else {
                    failures += 1
                    messages.append(L("cleanup.message.no-write-permission", requestedRoot.lastPathComponent))
                    continue
                }

                if processedRoots.contains(where: {
                    $0.canonicalURL == root.canonicalURL || policy.contains(root, within: $0)
                }) {
                    continue
                }
                processedRoots.append(root)

                let candidates: [URL]
                if root.isDirectory {
                    candidates = try FileManager.default.contentsOfDirectory(
                        at: root.canonicalURL,
                        includingPropertiesForKeys: nil,
                        options: []
                    )
                } else {
                    candidates = [root.canonicalURL]
                }

                if candidates.isEmpty {
                    messages.append(L("cleanup.message.empty-directory", requestedRoot.lastPathComponent))
                }

                for candidateURL in candidates {
                    if cancellation() {
                        return CleanupItemResult(
                            targetID: item.id,
                            targetName: definition.name,
                            outcome: .cancelled,
                            processedBytes: processed,
                            messages: messages + [L("cleanup.message.cancelled-no-rollback")],
                            trashedItems: trashedItems
                        )
                    }

                    do {
                        try policy.revalidate(root)
                        let candidate = try policy.validate(candidateURL)
                        if root.isDirectory && !policy.contains(candidate, within: root) {
                            throw CleanupPathError.outsideAllowedRoots
                        }
                        try policy.revalidate(candidate)
                        if definition.action == .emptyTrashPermanently,
                           let trashSnapshots {
                            let currentSnapshot = CleanupChildSnapshot(
                                canonicalURL: candidate.canonicalURL,
                                identity: candidate.identity
                            )
                            guard trashSnapshots.contains(currentSnapshot) else {
                                messages.append(
                                    L(
                                        "cleanup.message.detail",
                                        candidateURL.lastPathComponent,
                                        CleanupPathError.changedSinceScan.localizedDescription
                                    )
                                )
                                continue
                            }
                        }
                        if let cutoff = logCutoffDate,
                           isRecentlyModified(candidate.canonicalURL, cutoff: cutoff) {
                            messages.append(
                                L("cleanup.message.recent-skipped", candidateURL.lastPathComponent, minimumLogAgeDays)
                            )
                            continue
                        }
                        if definition.action == .moveContentsToTrash {
                            if candidate.isDirectory {
                                switch checkDeniedDescendants(
                                    in: candidate.canonicalURL,
                                    homeDirectory: policy.homeDirectory,
                                    cancellation: cancellation
                                ) {
                                case .clean:
                                    break
                                case .containsDenied:
                                    messages.append(
                                        L("cleanup.message.denied-skipped", candidateURL.lastPathComponent)
                                    )
                                    continue
                                case .cancelled:
                                    return CleanupItemResult(
                                        targetID: item.id,
                                        targetName: definition.name,
                                        outcome: .cancelled,
                                        processedBytes: processed,
                                        messages: messages + [L("cleanup.message.cancelled-no-rollback")],
                                        trashedItems: trashedItems
                                    )
                                }
                            }
                            // Bool? 在 Swift 5.10 上不能用 true/false/nil 穷尽 switch。
                            if let busy = runtimeGuard.isSQLiteFamilyBusy(candidate.canonicalURL) {
                                if busy {
                                    messages.append(
                                        L("cleanup.message.sqlite-busy", candidateURL.lastPathComponent)
                                    )
                                    continue
                                }
                            } else {
                                messages.append(
                                    L("cleanup.message.sqlite-unknown", candidateURL.lastPathComponent)
                                )
                                continue
                            }
                        }
                        // 优先复用扫描期已算好的子项字节数，免去移入废纸篓前再把几十万文件的子树重新遍历一遍。
                        let bytes: Int64
                        if let cachedBytes = item.childSizes[candidate.canonicalURL.path] {
                            bytes = cachedBytes
                        } else {
                            let measurement = measure(
                                root: candidate,
                                homeDirectory: policy.homeDirectory,
                                cancellation: cancellation
                            )
                            if measurement.cancelled {
                                return CleanupItemResult(
                                    targetID: item.id,
                                    targetName: definition.name,
                                    outcome: .cancelled,
                                    processedBytes: processed,
                                    messages: messages + [L("cleanup.message.cancelled-no-rollback")],
                                    trashedItems: trashedItems
                                )
                            }
                            bytes = measurement.bytes
                            if !measurement.errors.isEmpty {
                                messages.append(
                                    L("cleanup.message.size-incomplete", candidateURL.lastPathComponent)
                                )
                            }
                        }
                        try policy.revalidate(root)
                        try policy.revalidate(candidate)

                        if definition.action == .emptyTrashPermanently {
                            try actions.removePermanently(candidate.canonicalURL)
                        } else {
                            let resultingURL = try actions.moveToTrash(candidate.canonicalURL)
                            trashedItems.append(
                                CleanupTrashedItem(
                                    originalPath: candidate.canonicalURL.path,
                                    trashPath: resultingURL.standardizedFileURL.path,
                                    bytes: bytes
                                )
                            )
                        }
                        processed += bytes
                        successes += 1
                    } catch CleanupPathError.missing {
                        messages.append(L("cleanup.message.gone-before-processing", candidateURL.lastPathComponent))
                    } catch CleanupPathError.symbolicLink {
                        messages.append(L("cleanup.message.symlink-skipped", candidateURL.lastPathComponent))
                    } catch CleanupPathError.denied {
                        messages.append(L("cleanup.message.denied-skipped", candidateURL.lastPathComponent))
                    } catch {
                        failures += 1
                        messages.append(L("cleanup.message.detail", candidateURL.lastPathComponent, error.localizedDescription))
                    }
                }
            } catch CleanupPathError.missing {
                messages.append(L("cleanup.message.path-missing", requestedRoot.lastPathComponent))
            } catch CleanupPathError.denied {
                messages.append(L("cleanup.message.denied-skipped", requestedRoot.lastPathComponent))
            } catch {
                failures += 1
                messages.append(L("cleanup.message.detail", requestedRoot.lastPathComponent, error.localizedDescription))
            }
        }

        // 空目录、路径不存在、符号链接跳过都是正常情况，不应把结果降级；
        // 只有真实失败才影响结论。
        let outcome: CleanupItemOutcome
        if failures > 0 && successes > 0 {
            outcome = .partial
        } else if failures > 0 {
            outcome = .failed
        } else if successes > 0 {
            outcome = .success
        } else {
            outcome = .skipped
        }
        return CleanupItemResult(
            targetID: item.id,
            targetName: definition.name,
            outcome: outcome,
            processedBytes: processed,
            messages: messages,
            trashedItems: trashedItems
        )
    }

    private static func isRecentlyModified(_ url: URL, cutoff: Date) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        let mtime = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
        return mtime > cutoff
    }

    private static func fileIdentity(at url: URL) -> CleanupFileIdentity? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return CleanupFileIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino))
    }

    private static func allocatedSize(at url: URL) -> Int64? {
        do {
            let values = try url.resourceValues(
                forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
            )
            return Int64(
                values.totalFileAllocatedSize
                    ?? values.fileAllocatedSize
                    ?? values.fileSize
                    ?? 0
            )
        } catch {
            return nil
        }
    }
}
