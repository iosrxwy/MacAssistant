import Darwin
import Foundation

public enum DiskSpacePreset: String, CaseIterable, Identifiable, Sendable {
    case home
    case downloads
    case documents
    case desktop
    case library
    case applications

    public var id: String { rawValue }

    public var title: String {
        L("diskspace.preset.\(rawValue)")
    }

    public var systemImage: String {
        switch self {
        case .home: return "house"
        case .downloads: return "arrow.down.circle"
        case .documents: return "doc.text"
        case .desktop: return "menubar.dock.rectangle"
        case .library: return "books.vertical"
        case .applications: return "square.grid.2x2"
        }
    }

    public func url(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        switch self {
        case .home: return homeDirectory
        case .downloads: return homeDirectory.appendingPathComponent("Downloads", isDirectory: true)
        case .documents: return homeDirectory.appendingPathComponent("Documents", isDirectory: true)
        case .desktop: return homeDirectory.appendingPathComponent("Desktop", isDirectory: true)
        case .library: return homeDirectory.appendingPathComponent("Library", isDirectory: true)
        case .applications: return URL(fileURLWithPath: "/Applications", isDirectory: true)
        }
    }
}

public enum DiskSpaceCategory: String, CaseIterable, Identifiable, Sendable {
    case media
    case archives
    case appsAndDev
    case documentsAndImages
    case other

    public var id: String { rawValue }

    public var title: String {
        L("diskspace.category.\(rawValue)")
    }

    public static func classify(url: URL) -> DiskSpaceCategory {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "mp4", "mov", "mkv", "avi", "m4v", "webm", "flv", "wmv", "ts",
             "mp3", "wav", "flac", "aac", "m4a", "ogg", "aiff", "opus":
            return .media
        case "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst",
             "dmg", "iso", "img", "pkg", "mpkg", "xip", "ipa", "deb", "apk":
            return .archives
        case "app", "framework", "dylib", "a", "o", "swiftmodule", "dsym", "xcarchive",
             "simruntime", "vmdk", "qcow2", "vdi", "car", "jar", "wasm", "node":
            return .appsAndDev
        case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key",
             "png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "tiff", "bmp", "svg",
             "psd", "ai", "sketch", "fig", "dng", "cr2", "nef", "arw",
             "txt", "md", "rtf", "csv", "json", "xml", "epub":
            return .documentsAndImages
        case "raw":
            return url.path.lowercased().contains("docker") ? .appsAndDev : .documentsAndImages
        default:
            let pathLower = url.path.lowercased()
            if pathLower.contains("/deriveddata/")
                || pathLower.contains("/node_modules/")
                || pathLower.contains("/.build/")
                || pathLower.contains("/coresimulator/")
                || pathLower.contains("/containers/com.docker")
                || pathLower.contains("/applications/")
            {
                return .appsAndDev
            }
            return .other
        }
    }
}

public struct DiskSpaceFileEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let name: String
    public let parentPath: String
    public let bytes: Int64
    public let modifiedAt: Date?
    public let category: DiskSpaceCategory

    public init(
        url: URL,
        bytes: Int64,
        modifiedAt: Date?,
        category: DiskSpaceCategory
    ) {
        self.id = DiskSpaceService.normalizedPath(url.path)
        self.url = url
        self.name = url.lastPathComponent
        self.parentPath = url.deletingLastPathComponent().path
        self.bytes = bytes
        self.modifiedAt = modifiedAt
        self.category = category
    }
}

public struct DiskSpaceNode: Identifiable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let bytes: Int64
    public let fileCount: Int
    public let modifiedAt: Date?
    public let children: [DiskSpaceNode]
    public let omittedChildCount: Int
    public let omittedChildBytes: Int64

    public init(
        url: URL,
        name: String? = nil,
        isDirectory: Bool,
        bytes: Int64,
        fileCount: Int,
        modifiedAt: Date?,
        children: [DiskSpaceNode] = [],
        omittedChildCount: Int = 0,
        omittedChildBytes: Int64 = 0
    ) {
        self.id = DiskSpaceService.normalizedPath(url.path)
        self.url = url
        self.name = name ?? (url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent)
        self.isDirectory = isDirectory
        self.bytes = bytes
        self.fileCount = fileCount
        self.modifiedAt = modifiedAt
        self.children = children
        self.omittedChildCount = omittedChildCount
        self.omittedChildBytes = omittedChildBytes
    }

    public func node(at rawPath: String) -> DiskSpaceNode? {
        let path = DiskSpaceService.normalizedPath(rawPath)
        if id == path { return self }
        guard isDirectory else { return nil }
        for child in children {
            if path == child.id || path.hasPrefix(child.id + "/") {
                if let found = child.node(at: path) {
                    return found
                }
            }
        }
        return nil
    }

    /// 某个子项被移入废纸篓后，就地裁剪节点并更新沿途目录体积，无需整盘重扫。
    public func removing(path targetPath: String) -> (node: DiskSpaceNode, removedBytes: Int64, removedFiles: Int)? {
        if id == targetPath {
            return nil
        }
        guard isDirectory else { return (self, 0, 0) }
        var newChildren: [DiskSpaceNode] = []
        newChildren.reserveCapacity(children.count)
        var removedBytes: Int64 = 0
        var removedFiles = 0

        for child in children {
            if child.id == targetPath {
                removedBytes += child.bytes
                removedFiles += max(1, child.fileCount)
            } else if targetPath.hasPrefix(child.id + "/") {
                if let updated = child.removing(path: targetPath) {
                    newChildren.append(updated.node)
                    removedBytes += updated.removedBytes
                    removedFiles += updated.removedFiles
                } else {
                    removedBytes += child.bytes
                    removedFiles += max(1, child.fileCount)
                }
            } else {
                newChildren.append(child)
            }
        }

        if removedBytes == 0 && removedFiles == 0 {
            return (self, 0, 0)
        }

        newChildren.sort { lhs, rhs in
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        let updated = DiskSpaceNode(
            url: url,
            name: name,
            isDirectory: isDirectory,
            bytes: max(0, bytes - removedBytes),
            fileCount: max(0, fileCount - removedFiles),
            modifiedAt: modifiedAt,
            children: newChildren,
            omittedChildCount: omittedChildCount,
            omittedChildBytes: omittedChildBytes
        )
        return (updated, removedBytes, removedFiles)
    }
}

public struct DiskSpaceScanProgress: Sendable, Equatable {
    public let scannedFiles: Int
    public let scannedBytes: Int64
    public let currentPath: String

    public init(scannedFiles: Int, scannedBytes: Int64, currentPath: String) {
        self.scannedFiles = scannedFiles
        self.scannedBytes = scannedBytes
        self.currentPath = currentPath
    }
}

public struct DiskSpaceReport: Sendable, Equatable {
    public let root: DiskSpaceNode
    public let largestFiles: [DiskSpaceFileEntry]
    public let categoryTotals: [DiskSpaceCategory: Int64]
    public let deniedPaths: [String]
    public let totalScannedFiles: Int
    public let durationSeconds: Double
    public let volumeTotalBytes: Int64?
    public let volumeAvailableBytes: Int64?

    public init(
        root: DiskSpaceNode,
        largestFiles: [DiskSpaceFileEntry],
        categoryTotals: [DiskSpaceCategory: Int64],
        deniedPaths: [String],
        totalScannedFiles: Int,
        durationSeconds: Double,
        volumeTotalBytes: Int64?,
        volumeAvailableBytes: Int64?
    ) {
        self.root = root
        self.largestFiles = largestFiles
        self.categoryTotals = categoryTotals
        self.deniedPaths = deniedPaths
        self.totalScannedFiles = totalScannedFiles
        self.durationSeconds = durationSeconds
        self.volumeTotalBytes = volumeTotalBytes
        self.volumeAvailableBytes = volumeAvailableBytes
    }

    public func removing(path: String) -> DiskSpaceReport {
        let target = DiskSpaceService.normalizedPath(path)
        let removal = root.removing(path: target)
        let updatedRoot = removal?.node ?? root
        let filteredLargest = largestFiles.filter {
            $0.id != target && !$0.id.hasPrefix(target + "/")
        }
        let updatedCategories: [DiskSpaceCategory: Int64]
        if let removal, removal.removedBytes > 0 || removal.removedFiles > 0 {
            updatedCategories = Self.recomputeCategoryTotals(from: updatedRoot)
        } else {
            updatedCategories = categoryTotals
        }
        return DiskSpaceReport(
            root: updatedRoot,
            largestFiles: filteredLargest,
            categoryTotals: updatedCategories,
            deniedPaths: deniedPaths,
            totalScannedFiles: updatedRoot.fileCount,
            durationSeconds: durationSeconds,
            volumeTotalBytes: volumeTotalBytes,
            volumeAvailableBytes: volumeAvailableBytes
        )
    }

    private static func recomputeCategoryTotals(from root: DiskSpaceNode) -> [DiskSpaceCategory: Int64] {
        var totals: [DiskSpaceCategory: Int64] = [:]
        func walk(_ node: DiskSpaceNode) {
            if !node.isDirectory {
                if node.bytes > 0 {
                    let category = DiskSpaceCategory.classify(url: node.url)
                    totals[category, default: 0] += node.bytes
                }
                return
            }
            for child in node.children {
                walk(child)
            }
            if node.omittedChildBytes > 0 {
                let pathLower = node.url.path.lowercased() + "/"
                let fallbackCategory: DiskSpaceCategory = (
                    pathLower.contains("/deriveddata/")
                        || pathLower.contains("/node_modules/")
                        || pathLower.contains("/.build/")
                        || pathLower.contains("/coresimulator/")
                        || pathLower.contains("/containers/com.docker")
                        || pathLower.contains("/applications/")
                ) ? .appsAndDev : .other
                totals[fallbackCategory, default: 0] += node.omittedChildBytes
            }
        }
        walk(root)
        return totals
    }
}

public enum DiskSpaceTrashError: LocalizedError, Equatable {
    case protectedPath
    case symbolicLink
    case missing

    public var errorDescription: String? {
        switch self {
        case .protectedPath: return L("diskspace.error.protected")
        case .symbolicLink: return L("diskspace.error.symlink")
        case .missing: return L("diskspace.error.missing")
        }
    }
}

/// 磁盘空间透视扫描引擎：只读遍历、不跟随符号链接、不跨卷统计、支持取消，移入废纸篓前严格校验安全边界。
public enum DiskSpaceService {

    public static let defaultMaxChildrenPerFolder = 160
    public static let defaultMaxLargestFiles = 150

    private static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isRegularFileKey,
        .isSymbolicLinkKey,
        .isVolumeKey,
        .isMountTriggerKey,
        .linkCountKey,
        .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey,
        .fileSizeKey,
        .contentModificationDateKey,
        .volumeIdentifierKey
    ]

    private struct FileIdentity: Hashable {
        let device: UInt64
        let inode: UInt64
    }

    /// 统一去掉 macOS 对 /var、/tmp、/etc 时有时无的 /private 前缀，保证树节点 ID 与外部路径一致。
    public static func normalizedPath(_ rawPath: String) -> String {
        let path = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        for prefix in ["/private/var", "/private/tmp", "/private/etc"] {
            if path == prefix || path.hasPrefix(prefix + "/") {
                return String(path.dropFirst("/private".count))
            }
        }
        return path
    }

    /// 扫描指定目录并返回目录树、大文件排行、分类占比与无权限目录列表。
    public static func scan(
        root: URL,
        maxChildrenPerFolder: Int = defaultMaxChildrenPerFolder,
        maxLargestFiles: Int = defaultMaxLargestFiles,
        onProgress: (@Sendable (DiskSpaceScanProgress) -> Void)? = nil
    ) throws -> DiskSpaceReport {
        let startTime = CFAbsoluteTimeGetCurrent()
        let standardizedRoot = root.standardizedFileURL
        let rootVolumeID = try? standardizedRoot.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject

        let volumeValues = try? standardizedRoot.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ])
        let volumeTotal = volumeValues?.volumeTotalCapacity.map(Int64.init)
        let volumeAvailable: Int64? = {
            if let important = volumeValues?.volumeAvailableCapacityForImportantUsage, important > 0 {
                return important
            }
            return volumeValues?.volumeAvailableCapacity.map(Int64.init)
        }()

        var state = ScanState(
            rootVolumeID: rootVolumeID,
            isScanningRoot: standardizedRoot.path == "/",
            maxChildrenPerFolder: max(10, maxChildrenPerFolder),
            maxLargestFiles: max(10, maxLargestFiles),
            onProgress: onProgress
        )

        let rootNode = try scanDirectory(url: standardizedRoot, depth: 0, state: &state)
        let duration = max(0, CFAbsoluteTimeGetCurrent() - startTime)

        let sortedLargest = state.largestFiles.sorted { lhs, rhs in
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.url.path < rhs.url.path
        }

        return DiskSpaceReport(
            root: rootNode,
            largestFiles: sortedLargest,
            categoryTotals: state.categoryTotals,
            deniedPaths: state.deniedPaths,
            totalScannedFiles: state.scannedFiles,
            durationSeconds: duration,
            volumeTotalBytes: volumeTotal,
            volumeAvailableBytes: volumeAvailable
        )
    }

    /// 检查路径是否允许通过磁盘透视直接移入废纸篓。
    /// 会解析祖先符号链接并按 macOS 大小写不敏感口径比对受保护系统路径与敏感用户数据目录。
    public static func isProtectedFromTrash(
        url: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        let standardized = url.standardizedFileURL
        let homeStandard = homeDirectory.standardizedFileURL
        let homeCanonical = homeStandard.resolvingSymlinksInPath().standardizedFileURL

        let candidatePaths: Set<String> = Set([
            standardized.path,
            resolveAncestors(standardized).path,
            standardized.resolvingSymlinksInPath().standardizedFileURL.path
        ].map { normalizeForProtection($0) })

        let homeVariants: Set<String> = Set([
            homeStandard.path,
            homeCanonical.path
        ].map { normalizeForProtection($0) })

        var exactProtected: Set<String> = [
            "/", "/system", "/usr", "/bin", "/sbin", "/etc", "/private/etc",
            "/var", "/private/var", "/private", "/dev",
            "/library", "/applications", "/users", "/volumes"
        ]
        for h in homeVariants {
            exactProtected.insert(h)
            exactProtected.insert(h + "/library")
            exactProtected.insert(h + "/desktop")
            exactProtected.insert(h + "/documents")
            exactProtected.insert(h + "/downloads")
            exactProtected.insert(h + "/pictures")
            exactProtected.insert(h + "/movies")
            exactProtected.insert(h + "/music")
            exactProtected.insert(h + "/applications")
        }

        var protectedSubtrees: [String] = [
            "/system", "/usr", "/bin", "/sbin",
            "/etc", "/private/etc",
            "/var/db", "/private/var/db",
            "/dev"
        ]
        for h in homeVariants {
            protectedSubtrees.append(contentsOf: [
                h + "/.trash",
                h + "/.ssh",
                h + "/.gnupg",
                h + "/library/keychains",
                h + "/library/mobile documents",
                h + "/library/cloudstorage",
                h + "/library/mail",
                h + "/library/messages"
            ])
        }

        for candidate in candidatePaths {
            if exactProtected.contains(candidate) {
                return true
            }
            for subtree in protectedSubtrees {
                if candidate == subtree || candidate.hasPrefix(subtree + "/") {
                    return true
                }
            }
        }
        return false
    }

    private static func normalizeForProtection(_ rawPath: String) -> String {
        var path = rawPath.lowercased()
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    /// 解析路径的已存在祖先符号链接（即使叶节点本身不存在或为符号链接，也能还原父目录真实位置）。
    private static func resolveAncestors(_ url: URL) -> URL {
        let standardized = url.standardizedFileURL
        var tail: [String] = []
        var cursor = standardized
        let fm = FileManager.default
        if cursor.path != "/" {
            tail.append(cursor.lastPathComponent)
            cursor = cursor.deletingLastPathComponent()
        }
        while cursor.path != "/" && !fm.fileExists(atPath: cursor.path) {
            tail.append(cursor.lastPathComponent)
            cursor = cursor.deletingLastPathComponent()
        }
        var resolved = cursor.resolvingSymlinksInPath().standardizedFileURL
        for component in tail.reversed() {
            resolved.appendPathComponent(component)
        }
        return resolved.standardizedFileURL
    }

    /// 安全移入废纸篓（永远可从废纸篓恢复，不执行永久删除）。
    public static func moveToTrash(
        url: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws {
        let standardized = url.standardizedFileURL
        guard !isProtectedFromTrash(url: standardized, homeDirectory: homeDirectory) else {
            throw DiskSpaceTrashError.protectedPath
        }

        var st = stat()
        guard lstat(standardized.path, &st) == 0 else {
            throw DiskSpaceTrashError.missing
        }
        guard (st.st_mode & S_IFMT) != S_IFLNK else {
            throw DiskSpaceTrashError.symbolicLink
        }

        try FileManager.default.trashItem(at: standardized, resultingItemURL: nil)
    }

    /// 格式化字节数为易读文本（如 4.28 GB）。
    public static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    // MARK: - 内部递归实现

    private struct ScanState {
        let rootVolumeID: NSObject?
        let isScanningRoot: Bool
        let maxChildrenPerFolder: Int
        let maxLargestFiles: Int
        let onProgress: (@Sendable (DiskSpaceScanProgress) -> Void)?

        var scannedFiles: Int = 0
        var scannedBytes: Int64 = 0
        var largestFiles: [DiskSpaceFileEntry] = []
        var smallestLargestBytes: Int64 = 0
        var categoryTotals: [DiskSpaceCategory: Int64] = [:]
        var deniedPaths: [String] = []
        var seenHardlinks: Set<FileIdentity> = []
        var lastProgressReport: CFAbsoluteTime = 0

        mutating func recordFile(url: URL, bytes: Int64, modifiedAt: Date?) {
            scannedFiles += 1
            scannedBytes += bytes

            let category = DiskSpaceCategory.classify(url: url)
            categoryTotals[category, default: 0] += bytes

            if bytes > 0 {
                if largestFiles.count < maxLargestFiles {
                    largestFiles.append(DiskSpaceFileEntry(
                        url: url,
                        bytes: bytes,
                        modifiedAt: modifiedAt,
                        category: category
                    ))
                    if largestFiles.count == maxLargestFiles {
                        recomputeFloor()
                    }
                } else if bytes > smallestLargestBytes {
                    if let minIndex = largestFiles.indices.min(by: { largestFiles[$0].bytes < largestFiles[$1].bytes }) {
                        largestFiles[minIndex] = DiskSpaceFileEntry(
                            url: url,
                            bytes: bytes,
                            modifiedAt: modifiedAt,
                            category: category
                        )
                        recomputeFloor()
                    }
                }
            }
        }

        private mutating func recomputeFloor() {
            smallestLargestBytes = largestFiles.map(\.bytes).min() ?? 0
        }

        mutating func reportProgressIfNeeded(path: String) {
            guard let onProgress else { return }
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastProgressReport >= 0.12 {
                lastProgressReport = now
                onProgress(DiskSpaceScanProgress(
                    scannedFiles: scannedFiles,
                    scannedBytes: scannedBytes,
                    currentPath: path
                ))
            }
        }
    }

    private static func scanDirectory(
        url: URL,
        depth: Int,
        state: inout ScanState
    ) throws -> DiskSpaceNode {
        if Task.isCancelled {
            throw CancellationError()
        }
        state.reportProgressIfNeeded(path: url.path)

        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: Array(resourceKeys),
                options: []
            )
        } catch let error as NSError {
            if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError
                || error.domain == NSPOSIXErrorDomain && (error.code == Int(EACCES) || error.code == Int(EPERM))
            {
                if state.deniedPaths.count < 200 {
                    state.deniedPaths.append(url.path)
                }
            }
            return DiskSpaceNode(
                url: url,
                isDirectory: true,
                bytes: 0,
                fileCount: 0,
                modifiedAt: nil,
                children: []
            )
        }

        var childNodes: [DiskSpaceNode] = []
        childNodes.reserveCapacity(min(entries.count, state.maxChildrenPerFolder))
        var totalBytes: Int64 = 0
        var totalFiles = 0
        let folderModified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate

        for entry in entries {
            if Task.isCancelled {
                throw CancellationError()
            }

            guard let values = try? entry.resourceValues(forKeys: resourceKeys) else {
                continue
            }
            if values.isSymbolicLink == true {
                continue
            }
            // 跳过独立卷挂载点与 automount 触发器，避免跨卷或 APFS firmlink 2× 重复统计。
            if values.isVolume == true || values.isMountTrigger == true {
                continue
            }
            if state.isScanningRoot {
                let entryPath = entry.standardizedFileURL.path
                if entryPath == "/System/Volumes/Data" || entryPath == "/dev" {
                    continue
                }
            }

            if let rootVol = state.rootVolumeID,
               let entryVol = values.volumeIdentifier as? NSObject,
               !rootVol.isEqual(entryVol)
            {
                continue
            }

            if values.isDirectory == true {
                let child = try scanDirectory(url: entry, depth: depth + 1, state: &state)
                totalBytes += child.bytes
                totalFiles += child.fileCount
                childNodes.append(child)
            } else if values.isRegularFile == true {
                // 硬链接（linkCount > 1）按 (st_dev, st_ino) 去重，避免同一份物理块被重复计算。
                let linkCount = values.linkCount ?? 2
                if linkCount > 1, let identity = fileIdentity(at: entry), !state.seenHardlinks.insert(identity).inserted {
                    continue
                }
                let size = Int64(
                    values.totalFileAllocatedSize
                        ?? values.fileAllocatedSize
                        ?? values.fileSize
                        ?? 0
                )
                let clampedSize = max(0, size)
                state.recordFile(url: entry, bytes: clampedSize, modifiedAt: values.contentModificationDate)
                totalBytes += clampedSize
                totalFiles += 1
                childNodes.append(DiskSpaceNode(
                    url: entry,
                    isDirectory: false,
                    bytes: clampedSize,
                    fileCount: 1,
                    modifiedAt: values.contentModificationDate
                ))
            }
        }

        childNodes.sort { lhs, rhs in
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        // 深层大目录（如 node_modules）只保留体积靠前的子项用于 UI 展示，汇总其余项以节省内存且不丢体积。
        let keptChildren: [DiskSpaceNode]
        let omittedCount: Int
        let omittedBytes: Int64
        if childNodes.count > state.maxChildrenPerFolder {
            keptChildren = Array(childNodes.prefix(state.maxChildrenPerFolder))
            let tail = childNodes.dropFirst(state.maxChildrenPerFolder)
            omittedCount = tail.count
            omittedBytes = tail.reduce(0) { $0 + $1.bytes }
        } else {
            keptChildren = childNodes
            omittedCount = 0
            omittedBytes = 0
        }

        return DiskSpaceNode(
            url: url,
            isDirectory: true,
            bytes: totalBytes,
            fileCount: totalFiles,
            modifiedAt: folderModified,
            children: keptChildren,
            omittedChildCount: omittedCount,
            omittedChildBytes: omittedBytes
        )
    }

    private static func fileIdentity(at url: URL) -> FileIdentity? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return FileIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino))
    }
}
