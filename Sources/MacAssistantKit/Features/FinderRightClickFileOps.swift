import AppKit
import CryptoKit
import Darwin
import Foundation
import UniformTypeIdentifiers

// MARK: - 快照

/// 单个文件或文件夹的访达详情快照。目录大小是有上限的遍历结果，不是 `du` 的完整结果。
public struct FinderFileDetailSnapshot: Sendable, Equatable {
    public let path: String
    public let name: String
    public let kindDescription: String
    public let isDirectory: Bool
    public let fileSizeBytes: Int64
    public let allocatedSizeBytes: Int64?
    public let directoryItemCount: Int?
    public let createdAt: Date?
    public let modifiedAt: Date?
    public let posixPermissionsOctal: String
    public let posixPermissionsSymbolic: String
    public let isHidden: Bool
    public let isLocked: Bool
    public let hasQuarantine: Bool
    public let extendedAttributes: [String]

    public init(
        path: String,
        name: String,
        kindDescription: String,
        isDirectory: Bool,
        fileSizeBytes: Int64,
        allocatedSizeBytes: Int64?,
        directoryItemCount: Int?,
        createdAt: Date?,
        modifiedAt: Date?,
        posixPermissionsOctal: String,
        posixPermissionsSymbolic: String,
        isHidden: Bool,
        isLocked: Bool,
        hasQuarantine: Bool,
        extendedAttributes: [String]
    ) {
        self.path = path
        self.name = name
        self.kindDescription = kindDescription
        self.isDirectory = isDirectory
        self.fileSizeBytes = fileSizeBytes
        self.allocatedSizeBytes = allocatedSizeBytes
        self.directoryItemCount = directoryItemCount
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.posixPermissionsOctal = posixPermissionsOctal
        self.posixPermissionsSymbolic = posixPermissionsSymbolic
        self.isHidden = isHidden
        self.isLocked = isLocked
        self.hasQuarantine = hasQuarantine
        self.extendedAttributes = extendedAttributes
    }
}

/// 一次读完的四种摘要。十六进制小写，与 `shasum` / `md5` 的常见输出一致。
public struct FinderFileDigests: Sendable, Equatable {
    public let md5: String
    public let sha1: String
    public let sha256: String
    public let sha512: String

    public init(md5: String, sha1: String, sha256: String, sha512: String) {
        self.md5 = md5
        self.sha1 = sha1
        self.sha256 = sha256
        self.sha512 = sha512
    }
}

enum FinderFileDigestError: LocalizedError, Sendable {
    case unsupportedAlgorithm(String)
    case notARegularFile

    var errorDescription: String? {
        switch self {
        case let .unsupportedAlgorithm(name):
            return L("rightclick.exec.unsupportedDigest", name)
        case .notARegularFile:
            return L("rightclick.exec.digestNeedsFile")
        }
    }
}

// MARK: - 文件操作

/// 访达右键的移动、复制、别名、解散文件夹、剪贴板建文件、摘要和元数据。
///
/// 这些方法可以在后台调用。读取剪贴板和调用 `NSWorkspace` 时会切回主线程。
public enum FinderRightClickFileOps {
    /// 把已有项目移入目标文件夹。已在目标里的会跳过；目录不能移进自己或子孙。
    public static func moveItems(
        _ sourcePaths: [String],
        to destinationDir: URL,
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        transfer(sourcePaths, to: destinationDir, mode: .move, revealInFinder: revealInFinder)
    }

    /// 把已有项目复制到目标文件夹。允许复制到同一目录（自动避开重名），仍禁止把文件夹复制进自身。
    public static func copyItems(
        _ sourcePaths: [String],
        to destinationDir: URL,
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        transfer(sourcePaths, to: destinationDir, mode: .copy, revealInFinder: revealInFinder)
    }

    /// 为每个现有路径在桌面创建一个替身，并按需要在访达中选中它们。
    public static func createDesktopAliases(
        for sourcePaths: [String],
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        let sources = existingNodes(sourcePaths)
        guard !sources.isEmpty else {
            return hud(false, L("rightclick.exec.selectFileFirst"))
        }

        var created: [URL] = []
        var failed = 0
        for source in sources {
            do {
                created.append(try DesktopIconService.createDesktopAlias(to: source))
            } catch {
                failed += 1
            }
        }
        if revealInFinder {
            reveal(created)
        }
        if created.isEmpty {
            return hud(false, L("rightclick.exec.aliasFailed"))
        }
        if failed > 0 {
            return hud(true, L("rightclick.exec.aliasesPartial", created.count, failed), revealedURLs: created)
        }
        return hud(true, L("rightclick.exec.aliasesCreated", created.count), revealedURLs: created)
    }

    /// 用所选项目的名字新建一个文件夹，再把这些项目移进去。
    public static func createFolderFromSelection(
        _ sourcePaths: [String],
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        let existing = existingNodes(sourcePaths)
        guard let first = existing.first else {
            return hud(false, L("rightclick.exec.selectFileFirst"))
        }
        let parent = first.deletingLastPathComponent()
        guard let destinationParent = validatedDirectory(parent) else {
            return hud(false, L("rightclick.exec.folderCreateFailed"))
        }
        if isUnsafeVolumeRoot(destinationParent) {
            return hud(false, L("rightclick.exec.protectedPath", destinationParent.path))
        }

        let probe = destinationParent.appendingPathComponent("folder", isDirectory: true)
        var protectedPath: String?
        var blocked = 0
        var movable: [URL] = []
        for item in withoutNestedDuplicates(existing) {
            if isProtectedRoot(item) {
                protectedPath = protectedPath ?? item.path
                continue
            }
            if wouldNest(destination: probe, source: item) {
                blocked += 1
                continue
            }
            movable.append(item)
        }
        guard !movable.isEmpty else {
            if let protectedPath, blocked == 0 {
                return hud(false, L("rightclick.exec.protectedPath", protectedPath))
            }
            if blocked > 0 {
                return hud(false, L("rightclick.exec.cannotMoveIntoSelf"))
            }
            return hud(false, L("rightclick.exec.selectFileFirst"))
        }

        let fileManager = FileManager.default
        let folder: URL
        do {
            folder = try createUniqueDirectory(
                in: destinationParent,
                baseName: folderStem(for: first, itemCount: existing.count),
                fileManager: fileManager
            )
        } catch {
            return hud(false, L("rightclick.exec.folderCreateFailed"))
        }

        var moved = 0
        var failed = 0
        for item in movable where item.standardizedFileURL.path != folder.standardizedFileURL.path {
            do {
                _ = try relocate(item, to: folder, mode: .move, fileManager: fileManager)
                moved += 1
            } catch {
                failed += 1
            }
        }
        if revealInFinder {
            reveal([folder])
        }
        let name = folder.lastPathComponent
        if moved > 0 && failed == 0 {
            return hud(true, L("rightclick.exec.folderCreated", name, moved), revealedURLs: [folder])
        }
        if moved > 0 {
            return hud(true, L("rightclick.exec.folderCreatedPartial", name, moved, failed), revealedURLs: [folder])
        }
        return hud(false, L("rightclick.exec.folderMoveFailed", name), revealedURLs: [folder])
    }

    /// 把普通文件夹的直接子项移到上一级，然后把空文件夹放进废纸篓。程序包会被跳过。
    public static func dissolveFolders(
        _ folderPaths: [String],
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        let folders = existingNodes(folderPaths).sorted { pathDepth($0) > pathDepth($1) }
        guard !folders.isEmpty else {
            return hud(false, L("rightclick.exec.selectFileFirst"))
        }

        let fileManager = FileManager.default
        var dissolved = 0
        var failed = 0
        var skippedPackages = 0
        var protectedPath: String?
        var revealed: [URL] = []

        for folder in folders {
            guard let status = readStatus(folder), status.isDirectory, !status.isSymbolicLink else {
                continue
            }
            if isProtectedRoot(folder) {
                protectedPath = protectedPath ?? folder.path
                continue
            }
            if isPackage(folder, status: status) {
                skippedPackages += 1
                continue
            }
            guard let parent = validatedDirectory(folder.deletingLastPathComponent()) else {
                failed += 1
                continue
            }
            if sameDirectory(parent, folder) {
                failed += 1
                continue
            }

            let children: [URL]
            do {
                children = try fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])
            } catch {
                failed += 1
                continue
            }

            var allMoved = true
            for child in children where child.lastPathComponent != ".DS_Store" {
                if wouldNest(destination: parent, source: child) {
                    allMoved = false
                    continue
                }
                do {
                    let target = try relocate(child, to: parent, mode: .move, fileManager: fileManager)
                    revealed.append(target)
                } catch {
                    allMoved = false
                }
            }
            guard allMoved, folderIsEmptyOfRealChildren(folder, fileManager: fileManager) else {
                failed += 1
                continue
            }
            discardDSStore(in: folder, fileManager: fileManager)
            do {
                try fileManager.trashItem(at: folder, resultingItemURL: nil)
                dissolved += 1
            } catch {
                failed += 1
            }
        }

        if revealInFinder {
            reveal(revealed)
        }
        if dissolved > 0 && failed > 0 {
            return hud(true, L("rightclick.exec.foldersDissolvedPartial", dissolved, failed), revealedURLs: revealed)
        }
        if dissolved > 0 && skippedPackages > 0 {
            return hud(true, L("rightclick.exec.foldersDissolvedSkipping", dissolved, skippedPackages), revealedURLs: revealed)
        }
        if dissolved > 0 {
            return hud(true, L("rightclick.exec.foldersDissolved", dissolved), revealedURLs: revealed)
        }
        if let protectedPath, failed == 0 && skippedPackages == 0 {
            return hud(false, L("rightclick.exec.protectedPath", protectedPath))
        }
        if skippedPackages > 0 && failed == 0 {
            return hud(false, L("rightclick.exec.dissolveSkippedPackages", skippedPackages))
        }
        return hud(false, L("rightclick.exec.dissolveFailed"))
    }

    /// 去掉用户不可变标记，并给用户加上读、写和（目录上的）进入权限。
    public static func grantWritePermission(to paths: [String]) -> FinderActionExecutionResult {
        let sources = existingNodes(paths)
        guard !sources.isEmpty else {
            return hud(false, L("rightclick.exec.selectFileFirst"))
        }

        var updated = 0
        var protectedPath: String?
        for source in sources {
            if isProtectedRoot(source) {
                protectedPath = protectedPath ?? source.path
                continue
            }
            guard let status = readStatus(source) else { continue }
            let path = source.path
            let changed: Bool
            if status.isSymbolicLink {
                _ = runCommand("/usr/bin/chflags", ["-h", "--", "nouchg", path])
                changed = runCommand("/bin/chmod", ["-h", "--", "u+rw", path])
            } else if status.isDirectory {
                _ = runCommand("/usr/bin/chflags", ["-R", "--", "nouchg", path])
                changed = runCommand("/bin/chmod", ["-R", "--", "u+rwX", path])
            } else {
                _ = runCommand("/usr/bin/chflags", ["--", "nouchg", path])
                changed = runCommand("/bin/chmod", ["--", "u+rw", path])
            }
            if changed {
                updated += 1
            }
        }
        if updated > 0 {
            return hud(true, L("rightclick.exec.writeGranted", updated))
        }
        if let protectedPath {
            return hud(false, L("rightclick.exec.protectedPath", protectedPath))
        }
        return hud(false, L("rightclick.exec.writeGrantFailed"))
    }

    /// 把剪贴板里的图像或文本写成一个新文件。图像优先于文本仅当没有文本，或图像类型排在文本前面。
    /// 单行网址保存成可编辑的 `.txt`，不写成 `.webloc`。
    public static func createFileFromClipboard(
        in directory: URL,
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        guard let directory = validatedDirectory(directory) else {
            return hud(false, L("rightclick.exec.destinationNotFolder"))
        }
        let payload = onMain { readClipboard() }
        let trimmed = payload.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasText = !trimmed.isEmpty
        let hasImage = payload.png?.isEmpty == false

        if hasImage && (!hasText || payload.imageIsPrimary), let png = payload.png {
            return writeClipboardFile(
                data: png,
                baseName: L("rightclick.clipboard.imageName"),
                fileExtension: "png",
                directory: directory,
                revealInFinder: revealInFinder
            )
        }
        if hasText {
            let normalized = normalizeClipboardText(payload.text ?? trimmed)
            guard let data = normalized.data(using: .utf8) else {
                return hud(false, L("rightclick.exec.clipboardFailed"))
            }
            return writeClipboardFile(
                data: data,
                baseName: L("rightclick.clipboard.textName"),
                fileExtension: clipboardExtension(for: normalized),
                directory: directory,
                revealInFinder: revealInFinder
            )
        }
        if hasImage, let png = payload.png {
            return writeClipboardFile(
                data: png,
                baseName: L("rightclick.clipboard.imageName"),
                fileExtension: "png",
                directory: directory,
                revealInFinder: revealInFinder
            )
        }
        return hud(false, L("rightclick.exec.clipboardEmpty"))
    }

    /// 流式计算一种摘要。算法名不区分大小写；空字符串按 SHA-256。支持 md5、sha1、sha256、sha512。
    public static func fileDigest(at url: URL, algorithm: String) throws -> String {
        try prepareDigestSource(url)
        let resolved = normalizeAlgorithm(algorithm)
        switch resolved {
        case "md5":
            var hasher = Insecure.MD5()
            try readChunks(at: url) { hasher.update(data: $0) }
            return hex(hasher.finalize())
        case "sha1":
            var hasher = Insecure.SHA1()
            try readChunks(at: url) { hasher.update(data: $0) }
            return hex(hasher.finalize())
        case "sha256":
            var hasher = SHA256()
            try readChunks(at: url) { hasher.update(data: $0) }
            return hex(hasher.finalize())
        case "sha512":
            var hasher = SHA512()
            try readChunks(at: url) { hasher.update(data: $0) }
            return hex(hasher.finalize())
        default:
            throw FinderFileDigestError.unsupportedAlgorithm(algorithm)
        }
    }

    /// 一次顺序读取同时喂给四种摘要，避免大文件来回读四遍。
    public static func computeAllDigests(at url: URL) throws -> FinderFileDigests {
        try prepareDigestSource(url)
        var md5 = Insecure.MD5()
        var sha1 = Insecure.SHA1()
        var sha256 = SHA256()
        var sha512 = SHA512()
        try readChunks(at: url) { chunk in
            md5.update(data: chunk)
            sha1.update(data: chunk)
            sha256.update(data: chunk)
            sha512.update(data: chunk)
        }
        return FinderFileDigests(
            md5: hex(md5.finalize()),
            sha1: hex(sha1.finalize()),
            sha256: hex(sha256.finalize()),
            sha512: hex(sha512.finalize())
        )
    }

    /// 用资源值、`lstat` 和 `listxattr` / `getxattr` 读取详情，不启动 shell。
    /// `includeDirectorySize` 默认为 `false`（界面仅展示目录项数时跳过最多 50_000 项的递归统计）。
    public static func inspectFileMetadata(
        at url: URL,
        includeDirectorySize: Bool = false
    ) throws -> FinderFileDetailSnapshot {
        let url = url.standardizedFileURL
        guard let status = readStatus(url) else {
            throw statError(path: url.path)
        }

        let keys: Set<URLResourceKey> = [
            .localizedTypeDescriptionKey,
            .contentTypeKey,
            .isHiddenKey,
            .isUserImmutableKey,
            .creationDateKey,
            .contentModificationDateKey
        ]
        let values = try? url.resourceValues(forKeys: keys)
        let isRealDirectory = status.isDirectory && !status.isSymbolicLink
        let name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent

        let fileSize: Int64
        let allocated: Int64?
        let itemCount: Int?
        if isRealDirectory {
            if includeDirectorySize {
                let contents = boundedContentSize(at: url)
                fileSize = contents.bytes
                allocated = contents.allocated
            } else {
                fileSize = 0
                allocated = status.allocated
            }
            itemCount = directoryItemCount(at: url)
        } else {
            fileSize = status.size
            allocated = status.allocated
            itemCount = nil
        }

        var created = status.created ?? values?.creationDate
        var modified = status.modified ?? values?.contentModificationDate
        if created == nil || modified == nil {
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            if created == nil {
                created = attributes?[.creationDate] as? Date
            }
            if modified == nil {
                modified = attributes?[.modificationDate] as? Date
            }
        }

        let mode = status.mode
        let attributes = extendedAttributeNames(path: url.path)
        return FinderFileDetailSnapshot(
            path: url.path,
            name: name,
            kindDescription: kindDescription(values: values, status: status),
            isDirectory: isRealDirectory,
            fileSizeBytes: fileSize,
            allocatedSizeBytes: allocated,
            directoryItemCount: itemCount,
            createdAt: created,
            modifiedAt: modified,
            posixPermissionsOctal: String(format: "%04o", Int(mode & mode_t(0o7777))),
            posixPermissionsSymbolic: symbolicPermissions(mode),
            isHidden: name.hasPrefix(".") || values?.isHidden == true || hasFlag(status.flags, UF_HIDDEN),
            isLocked: values?.isUserImmutable == true
                || hasFlag(status.flags, UF_IMMUTABLE)
                || hasFlag(status.flags, SF_IMMUTABLE),
            hasQuarantine: attributes.contains(quarantineAttribute) || hasXattr(quarantineAttribute, path: url.path),
            extendedAttributes: attributes
        )
    }

    // MARK: - 移动与复制

    private enum TransferMode {
        case move
        case copy
    }

    private struct TransferTally {
        var urls: [URL] = []
        var failed = 0
        var blocked = 0
        var skipped = 0
        var protected = 0
        var protectedPath: String?
    }

    private static func transfer(
        _ sourcePaths: [String],
        to destinationDir: URL,
        mode: TransferMode,
        revealInFinder: Bool
    ) -> FinderActionExecutionResult {
        guard let destination = validatedDirectory(destinationDir) else {
            return hud(false, L("rightclick.exec.destinationNotFolder"))
        }
        let sources = existingNodes(sourcePaths)
        guard !sources.isEmpty else {
            return hud(false, L("rightclick.exec.selectFileFirst"))
        }

        let fileManager = FileManager.default
        var tally = TransferTally()
        for source in sources {
            if isProtectedRoot(source) {
                tally.protected += 1
                tally.protectedPath = tally.protectedPath ?? source.path
                continue
            }
            if wouldNest(destination: destination, source: source) {
                tally.blocked += 1
                continue
            }
            if mode == .move && sameDirectory(source.deletingLastPathComponent(), destination) {
                tally.skipped += 1
                continue
            }
            do {
                tally.urls.append(try relocate(source, to: destination, mode: mode, fileManager: fileManager))
            } catch {
                tally.failed += 1
            }
        }
        if revealInFinder {
            reveal(tally.urls)
        }
        return transferResult(tally, mode: mode)
    }

    private static func transferResult(_ tally: TransferTally, mode: TransferMode) -> FinderActionExecutionResult {
        let done = tally.urls.count
        let failed = tally.failed + tally.protected
        if done > 0 && failed > 0 {
            let key = mode == .move ? "rightclick.exec.movedItemsPartial" : "rightclick.exec.copiedItemsPartial"
            return hud(true, L(key, done, failed), revealedURLs: tally.urls)
        }
        if done > 0 {
            let key = mode == .move ? "rightclick.exec.movedItems" : "rightclick.exec.copiedItems"
            return hud(true, L(key, done), revealedURLs: tally.urls)
        }
        if tally.protected > 0, tally.failed == 0, tally.blocked == 0, let path = tally.protectedPath {
            return hud(false, L("rightclick.exec.protectedPath", path))
        }
        if tally.blocked > 0 && tally.failed == 0 {
            let key = mode == .move ? "rightclick.exec.cannotMoveIntoSelf" : "rightclick.exec.cannotCopyIntoSelf"
            return hud(false, L(key))
        }
        if mode == .move && tally.skipped > 0 && tally.failed == 0 && tally.blocked == 0 {
            return hud(false, L("rightclick.exec.alreadyInPlace"))
        }
        let key = mode == .move ? "rightclick.exec.moveFailed" : "rightclick.exec.copyFailed"
        return hud(false, L(key))
    }

    private static func relocate(
        _ source: URL,
        to directory: URL,
        mode: TransferMode,
        fileManager: FileManager
    ) throws -> URL {
        let target = collisionDestination(for: source, in: directory, fileManager: fileManager)
        switch mode {
        case .move:
            try fileManager.moveItem(at: source, to: target)
        case .copy:
            try fileManager.copyItem(at: source, to: target)
        }
        return target
    }

    internal static func collisionDestination(for source: URL, in directory: URL, fileManager: FileManager) -> URL {
        let parts = splitDisplayName(source.lastPathComponent, preserveExtension: shouldPreserveExtension(source))
        return FinderRightClickTemplates.nextAvailableURL(
            in: directory,
            baseName: parts.base,
            fileExtension: parts.ext,
            fileManager: fileManager
        )
    }

    /// 普通目录保留完整名字（`v1.0` 不能变成 `v1` + `.0`）。文件和程序包拆开扩展名，避免丢掉 `.app`。
    private static func shouldPreserveExtension(_ url: URL) -> Bool {
        guard let status = readStatus(url), status.isDirectory, !status.isSymbolicLink else {
            return true
        }
        return isPackage(url, status: status)
    }

    internal static func splitDisplayName(_ name: String, preserveExtension: Bool) -> (base: String, ext: String) {
        if name.hasPrefix("."), !name.dropFirst().contains(".") {
            return (name, "")
        }
        guard preserveExtension else {
            return (name, "")
        }
        let probe = URL(fileURLWithPath: name)
        let ext = probe.pathExtension
        let base = probe.deletingPathExtension().lastPathComponent
        if ext.isEmpty || base.isEmpty || base == "." || base == ".." {
            return (name, "")
        }
        return (base, ext)
    }

    // MARK: - 剪贴板

    private struct ClipboardPayload: Sendable {
        var text: String?
        var png: Data?
        var imageIsPrimary: Bool
    }

    @MainActor
    private static func readClipboard() -> ClipboardPayload {
        let pasteboard = NSPasteboard.general
        let types = pasteboard.types ?? []
        return ClipboardPayload(
            text: pasteboard.string(forType: .string),
            png: clipboardPNG(from: pasteboard, types: types),
            imageIsPrimary: imageIsPrimary(types)
        )
    }

    @MainActor
    private static func clipboardPNG(from pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Data? {
        let hasImageType = types.contains { isImagePasteboardType($0.rawValue) }
        if let png = pasteboard.data(forType: .png), !png.isEmpty {
            return reencodePNG(png) ?? png
        }
        if let tiff = pasteboard.data(forType: .tiff), !tiff.isEmpty, let png = reencodePNG(tiff) {
            return png
        }
        guard hasImageType, let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation else {
            return nil
        }
        return reencodePNG(tiff)
    }

    @MainActor
    private static func reencodePNG(_ data: Data) -> Data? {
        guard let representation = NSBitmapImageRep(data: data) else { return nil }
        return representation.representation(using: .png, properties: [:])
    }

    private static func imageIsPrimary(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        for type in types {
            let raw = type.rawValue
            if isImagePasteboardType(raw) { return true }
            if isStringPasteboardType(raw) { return false }
        }
        return false
    }

    private static func isImagePasteboardType(_ raw: String) -> Bool {
        let id = raw.lowercased()
        if imagePasteboardTypes.contains(id) { return true }
        return id.contains("image") && !id.contains("text")
    }

    private static func isStringPasteboardType(_ raw: String) -> Bool {
        let id = raw.lowercased()
        if stringPasteboardTypes.contains(id) { return true }
        return id.contains("plain-text")
    }

    private static func normalizeClipboardText(_ text: String) -> String {
        var normalized = text
        if normalized.hasPrefix("\u{feff}") {
            normalized.removeFirst()
        }
        normalized = normalized
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return normalized.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func clipboardExtension(for text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            if let data = trimmed.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                return "json"
            }
        }
        if isMarkdown(trimmed) {
            return "md"
        }
        return "txt"
    }

    private static func isMarkdown(_ text: String) -> Bool {
        if text.hasPrefix("# ") { return true }
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") { return true }
            if isATXHeading(line) { return true }
        }
        return false
    }

    private static func isATXHeading(_ line: String) -> Bool {
        var level = 0
        for character in line {
            if character == "#" {
                level += 1
                if level > 6 { return false }
            } else {
                break
            }
        }
        guard (1...6).contains(level) else { return false }
        guard let first = line.dropFirst(level).first else { return false }
        return first == " " || first == "\t"
    }

    private static func writeClipboardFile(
        data: Data,
        baseName: String,
        fileExtension: String,
        directory: URL,
        revealInFinder: Bool
    ) -> FinderActionExecutionResult {
        let destination = FinderRightClickTemplates.nextAvailableURL(
            in: directory,
            baseName: safeStem(baseName),
            fileExtension: fileExtension
        )
        do {
            try data.write(to: destination, options: .atomic)
        } catch {
            return hud(false, L("rightclick.exec.clipboardFailed"))
        }
        if revealInFinder {
            reveal([destination])
        }
        return hud(true, L("rightclick.exec.clipboardCreated", destination.lastPathComponent), revealedURLs: [destination])
    }

    // MARK: - 摘要

    private static func prepareDigestSource(_ url: URL) throws {
        let standardized = url.standardizedFileURL
        var info = stat()
        guard stat(standardized.path, &info) == 0 else {
            throw statError(path: standardized.path)
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            throw FinderFileDigestError.notARegularFile
        }
    }

    private static func normalizeAlgorithm(_ algorithm: String) -> String {
        let key = algorithm
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "")
        return key.isEmpty ? "sha256" : key
    }

    private static func readChunks(at url: URL, _ body: (Data) throws -> Void) throws {
        if Task.isCancelled {
            throw CancellationError()
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let chunkSize = 1024 * 1024
        while true {
            if Task.isCancelled {
                throw CancellationError()
            }
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            try body(chunk)
        }
    }

    private static func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        var text = ""
        text.reserveCapacity(bytes.underestimatedCount * 2)
        for byte in bytes {
            text += String(format: "%02x", byte)
        }
        return text
    }

    // MARK: - 元数据

    private struct NodeStatus {
        var mode: mode_t
        var flags: UInt32
        var size: Int64
        var allocated: Int64
        var created: Date?
        var modified: Date?

        var isDirectory: Bool { (mode & S_IFMT) == S_IFDIR }
        var isSymbolicLink: Bool { (mode & S_IFMT) == S_IFLNK }
    }

    private static func readStatus(_ url: URL) -> NodeStatus? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let blocks = Int64(info.st_blocks)
        let (allocated, overflow) = blocks.multipliedReportingOverflow(by: 512)
        return NodeStatus(
            mode: info.st_mode,
            flags: info.st_flags,
            size: Int64(info.st_size),
            allocated: overflow ? Int64.max : max(allocated, 0),
            created: date(from: info.st_birthtimespec),
            modified: date(from: info.st_mtimespec)
        )
    }

    private static func date(from value: timespec) -> Date? {
        if value.tv_sec == 0 && value.tv_nsec == 0 { return nil }
        let seconds = TimeInterval(value.tv_sec) + TimeInterval(value.tv_nsec) / 1_000_000_000
        return Date(timeIntervalSince1970: seconds)
    }

    private static func statError(path: String) -> Error {
        switch errno {
        case ENOENT, ENOTDIR:
            return CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: path])
        case EACCES, EPERM:
            return CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: path])
        default:
            return CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: path])
        }
    }

    /// 目录逻辑大小只加文件和符号链接；分配大小把访问到的目录结点也算进去。
    private static func boundedContentSize(at root: URL) -> (bytes: Int64, allocated: Int64?) {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return (0, readStatus(root)?.allocated)
        }

        var bytes: Int64 = 0
        var allocated = readStatus(root)?.allocated ?? 0
        var sawAllocated = readStatus(root) != nil
        var seen = 0
        let rootDepth = pathDepth(root)

        for case let item as URL in enumerator {
            seen += 1
            if seen > directoryEntryLimit {
                break
            }
            guard let status = readStatus(item) else { continue }
            let depth = pathDepth(item) - rootDepth
            allocated = saturatingAdd(allocated, status.allocated)
            sawAllocated = true
            if status.isSymbolicLink {
                enumerator.skipDescendants()
                bytes = saturatingAdd(bytes, status.size)
                continue
            }
            if status.isDirectory {
                if depth >= directoryDepthLimit {
                    enumerator.skipDescendants()
                }
                continue
            }
            bytes = saturatingAdd(bytes, status.size)
        }
        return (bytes, sawAllocated ? allocated : nil)
    }

    private static func directoryItemCount(at url: URL) -> Int? {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: []))?.count
    }

    private static func kindDescription(values: URLResourceValues?, status: NodeStatus) -> String {
        if let localized = values?.localizedTypeDescription, !localized.isEmpty {
            return localized
        }
        if let localized = values?.contentType?.localizedDescription, !localized.isEmpty {
            return localized
        }
        if status.isSymbolicLink, let localized = UTType.symbolicLink.localizedDescription, !localized.isEmpty {
            return localized
        }
        if status.isDirectory, let localized = UTType.folder.localizedDescription, !localized.isEmpty {
            return localized
        }
        return status.isDirectory ? L("rightclick.meta.kindFolder") : L("rightclick.meta.kindFile")
    }

    private static func symbolicPermissions(_ mode: mode_t) -> String {
        var characters: [Character] = [fileTypeCharacter(mode)]
        let bits: [(mode_t, Character)] = [
            (0o400, "r"), (0o200, "w"), (0o100, "x"),
            (0o040, "r"), (0o020, "w"), (0o010, "x"),
            (0o004, "r"), (0o002, "w"), (0o001, "x")
        ]
        for (mask, character) in bits {
            characters.append((mode & mask) == 0 ? "-" : character)
        }
        if (mode & mode_t(0o4000)) != 0 {
            characters[3] = characters[3] == "x" ? "s" : "S"
        }
        if (mode & mode_t(0o2000)) != 0 {
            characters[6] = characters[6] == "x" ? "s" : "S"
        }
        if (mode & mode_t(0o1000)) != 0 {
            characters[9] = characters[9] == "x" ? "t" : "T"
        }
        return String(characters)
    }

    private static func fileTypeCharacter(_ mode: mode_t) -> Character {
        switch mode & S_IFMT {
        case S_IFDIR: return "d"
        case S_IFLNK: return "l"
        case S_IFCHR: return "c"
        case S_IFBLK: return "b"
        case S_IFIFO: return "p"
        case S_IFSOCK: return "s"
        default: return "-"
        }
    }

    private static func extendedAttributeNames(path: String) -> [String] {
        let size = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard size > 0, size < 1_048_576 else { return [] }
        var buffer = [CChar](repeating: 0, count: size)
        let read = listxattr(path, &buffer, size, XATTR_NOFOLLOW)
        guard read > 0 else { return [] }

        var names: [String] = []
        var start = 0
        let limit = min(read, buffer.count)
        for index in 0..<limit {
            if buffer[index] == 0 {
                if index > start {
                    let slice = Array(buffer[start..<index]) + [0]
                    if let name = String(validatingUTF8: slice) {
                        names.append(name)
                    }
                }
                start = index + 1
            }
        }
        return Array(Set(names)).sorted()
    }

    private static func hasXattr(_ name: String, path: String) -> Bool {
        name.withCString { cName in
            getxattr(path, cName, nil, 0, 0, XATTR_NOFOLLOW) >= 0
        }
    }

    private static func hasFlag(_ flags: UInt32, _ mask: Int32) -> Bool {
        flags & UInt32(mask) != 0
    }

    // MARK: - 路径

    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "kext", "xcassets",
        "xcodeproj", "pkg", "pages", "numbers", "keynote"
    ]

    private static let imagePasteboardTypes: Set<String> = [
        "public.png", "public.tiff", "public.jpeg", "public.jpg", "public.gif",
        "public.heic", "public.heif", "public.webp", "public.image",
        "com.compuserve.gif", "org.webmproject.webp", "com.apple.pict",
        "apple png pasteboard type", "next tiff v4.0 pasteboard type"
    ]

    private static let stringPasteboardTypes: Set<String> = [
        "public.utf8-plain-text", "public.plain-text", "public.utf16-plain-text",
        "public.utf16-external-plain-text", "nsstringpboardtype"
    ]

    private static let quarantineAttribute = "com.apple.quarantine"
    private static let directoryDepthLimit = 8
    private static let directoryEntryLimit = 50_000
    private static let revealLimit = 64

    private static func existingNodes(_ paths: [String]) -> [URL] {
        var seen = Set<String>()
        var urls: [URL] = []
        for raw in paths {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let url = URL(fileURLWithPath: trimmed).standardizedFileURL
            guard seen.insert(url.path).inserted, readStatus(url) != nil else { continue }
            urls.append(url)
        }
        return urls
    }

    internal static func validatedDirectory(_ url: URL) -> URL? {
        let standard = url.standardizedFileURL
        var info = stat()
        guard stat(standard.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else {
            return nil
        }
        return standard
    }

    internal static func sameDirectory(_ lhs: URL, _ rhs: URL) -> Bool {
        var left = stat()
        var right = stat()
        let leftPath = lhs.standardizedFileURL.path
        let rightPath = rhs.standardizedFileURL.path
        guard stat(leftPath, &left) == 0, stat(rightPath, &right) == 0 else {
            return leftPath == rightPath
        }
        return left.st_dev == right.st_dev && left.st_ino == right.st_ino
    }

    /// `dest == src` 或 `dest` 以 `src/` 开头。再对解析符号链接后的路径做一次同样的判断。
    private static func containsPath(_ destination: URL, inside source: URL) -> Bool {
        func matches(_ dest: String, _ src: String) -> Bool {
            dest == src || dest.hasPrefix(src + "/")
        }
        let destStd = destination.standardizedFileURL.path
        let srcStd = source.standardizedFileURL.path
        if matches(destStd, srcStd) { return true }
        return matches(destination.resolvingSymlinksInPath().path, source.resolvingSymlinksInPath().path)
    }

    internal static func wouldNest(destination: URL, source: URL) -> Bool {
        guard let status = readStatus(source) else { return false }
        let sourceIsDirectory = status.isDirectory || (status.isSymbolicLink && resolvedIsDirectory(source))
        guard sourceIsDirectory else { return false }
        return containsPath(destination, inside: source)
    }

    private static func resolvedIsDirectory(_ url: URL) -> Bool {
        var info = stat()
        return stat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    private static func isPackage(_ url: URL, status: NodeStatus) -> Bool {
        guard status.isDirectory, !status.isSymbolicLink else { return false }
        if packageExtensions.contains(url.pathExtension.lowercased()) { return true }
        if (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == true { return true }
        return onMain { NSWorkspace.shared.isFilePackage(atPath: url.path) }
    }

    internal static func isProtectedRoot(_ url: URL) -> Bool {
        let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path
        let homeResolved = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
        let blocked: Set<String> = ["/", "/System", "/Applications", "/Users", home, homeResolved]
        let candidates = [url.standardizedFileURL.path, url.resolvingSymlinksInPath().path]
        return candidates.contains { blocked.contains($0) }
    }

    /// 允许在用户主目录里新建文件夹，但不允许直接写到 `/`、`/Users`、`/Applications` 或 `/System`。
    private static func isUnsafeVolumeRoot(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        return path == "/" || path == "/System" || path == "/Applications" || path == "/Users"
    }

    private static func withoutNestedDuplicates(_ urls: [URL]) -> [URL] {
        let paths = urls.map(\.standardizedFileURL.path)
        return urls.enumerated().compactMap { index, url in
            let path = paths[index]
            let nested = paths.contains { other in
                other != path && path.hasPrefix(other + "/")
            }
            return nested ? nil : url
        }
    }

    private static func folderStem(for first: URL, itemCount: Int) -> String {
        var stem = first.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        if stem == "/" || stem == "." || stem == ".." {
            stem = ""
        }
        if itemCount == 1 && stem.isEmpty {
            let full = first.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !full.isEmpty && full != "/" && full != "." && full != ".." {
                stem = full
            }
        }
        if stem.isEmpty {
            return L("rightclick.newfile.untitledFolder")
        }
        return safeStem(stem)
    }

    private static func safeStem(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for separator in ["/", ":", "\\", "\n", "\r", "\0"] {
            text = text.replacingOccurrences(of: separator, with: "-")
        }
        if text.count > 240 {
            text = String(text.prefix(240)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if text.isEmpty || text == "." || text == ".." {
            return L("rightclick.newfile.untitled")
        }
        return text
    }

    private static func createUniqueDirectory(in parent: URL, baseName: String, fileManager: FileManager) throws -> URL {
        var lastError: Error?
        for _ in 0..<8 {
            let folder = FinderRightClickTemplates.nextAvailableURL(
                in: parent,
                baseName: baseName,
                fileExtension: "",
                fileManager: fileManager
            )
            do {
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
                return folder
            } catch {
                lastError = error
                if !fileManager.fileExists(atPath: folder.path) {
                    throw error
                }
            }
        }
        throw lastError ?? CocoaError(.fileWriteUnknown)
    }

    private static func folderIsEmptyOfRealChildren(_ folder: URL, fileManager: FileManager) -> Bool {
        guard let leftover = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: []) else {
            return false
        }
        return leftover.allSatisfy { $0.lastPathComponent == ".DS_Store" }
    }

    private static func discardDSStore(in folder: URL, fileManager: FileManager) {
        guard let leftover = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: []) else {
            return
        }
        for item in leftover where item.lastPathComponent == ".DS_Store" {
            try? fileManager.removeItem(at: item)
        }
    }

    private static func pathDepth(_ url: URL) -> Int {
        url.standardizedFileURL.path.split(separator: "/", omittingEmptySubsequences: true).count
    }

    private static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }

    private static func runCommand(_ launchPath: String, _ arguments: [String]) -> Bool {
        (try? Shell.run(launchPath, arguments))?.succeeded == true
    }

    private static func reveal(_ urls: [URL]) {
        var seen = Set<String>()
        var unique: [URL] = []
        for url in urls {
            let standard = url.standardizedFileURL
            if seen.insert(standard.path).inserted {
                unique.append(standard)
            }
        }
        guard !unique.isEmpty else { return }
        let selection: [URL]
        if unique.count <= revealLimit {
            selection = unique
        } else {
            var parents: [URL] = []
            var parentSeen = Set<String>()
            for url in unique {
                let parent = url.deletingLastPathComponent().standardizedFileURL
                if parentSeen.insert(parent.path).inserted {
                    parents.append(parent)
                }
            }
            selection = parents.isEmpty ? Array(unique.prefix(revealLimit)) : parents
        }
        onMain {
            NSWorkspace.shared.activateFileViewerSelecting(selection)
        }
    }

    private static func hud(
        _ succeeded: Bool,
        _ message: String,
        revealedURLs: [URL] = []
    ) -> FinderActionExecutionResult {
        FinderActionExecutionResult(
            succeeded: succeeded,
            message: message,
            revealedURLs: revealedURLs,
            shouldShowHUD: true
        )
    }

    private static func onMain<T: Sendable>(_ work: @MainActor () -> T) -> T {
        if Thread.isMainThread {
            return MainActor.assumeIsolated(work)
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated(work)
        }
    }
}
