import AppKit
import Foundation

/// 访达右键的压缩与解压。
///
/// 压缩走 `/usr/bin/zip` 与 `/usr/bin/tar`，参数直接交给 `Process`，不经过 shell。
/// 解压前先过 `ArchiveSafety`：拒绝路径穿越、符号链接、特殊文件和超出上限的展开体积。
public enum FinderRightClickArchiveOps {

    // MARK: - 识别

    /// 是否为右键菜单应接管的压缩包。目录一律不算，Office / deb / ipa 也不算。
    public static func isArchiveURL(_ url: URL) -> Bool {
        if FileSystemHelper.isDirectory(url) { return false }
        let name = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        if excludedExtensions.contains(ext) { return false }
        if compoundSuffixes.contains(where: { name.hasSuffix("." + $0) }) { return true }
        return simpleExtensions.contains(ext)
    }

    /// 去掉压缩包扩展名。`foo.tar.gz` → `foo`，`bar.zip` → `bar`。
    public static func archiveStem(for url: URL) -> String {
        let name = url.lastPathComponent
        guard !name.isEmpty, name != "/", name != "." else { return "Archive" }
        let lower = name.lowercased()
        for suffix in compoundSuffixes {
            let token = "." + suffix
            if lower.hasSuffix(token), name.count > token.count {
                let stem = String(name.dropLast(token.count))
                if !stem.isEmpty, stem != "." { return stem }
            }
        }
        if name.hasPrefix("."), !name.dropFirst().contains(".") {
            return name
        }
        let ext = url.pathExtension
        guard !ext.isEmpty, name.count > ext.count + 1 else { return name }
        let stem = String(name.dropLast(ext.count + 1))
        if stem.isEmpty || stem == "." { return name }
        return stem
    }

    // MARK: - 压缩

    public static func compressToZip(
        paths: [String],
        destinationDirectory: URL? = nil,
        password: String? = nil,
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        compress(
            paths: paths,
            destinationDirectory: destinationDirectory,
            password: password,
            revealInFinder: revealInFinder,
            format: .zip
        )
    }

    public static func compressToTarGz(
        paths: [String],
        destinationDirectory: URL? = nil,
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        compress(
            paths: paths,
            destinationDirectory: destinationDirectory,
            password: nil,
            revealInFinder: revealInFinder,
            format: .tarGz
        )
    }

    // MARK: - 解压

    public static func extractArchives(
        _ archivePaths: [String],
        intoSubfolder: Bool,
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        let archives = existingURLs(archivePaths)
        guard !archives.isEmpty else {
            return failed(L("rightclick.exec.archive.nothingToExtract"))
        }

        var revealed: [URL] = []
        var failures: [String] = []
        var successCount = 0

        for url in archives {
            do {
                let produced = try extractOne(url, intoSubfolder: intoSubfolder)
                revealed.append(contentsOf: produced)
                successCount += 1
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        guard successCount > 0 else {
            return failed(failures.joined(separator: "\n"))
        }

        let message: String
        if !failures.isEmpty {
            message = L(
                "rightclick.exec.archive.extractedPartial",
                successCount,
                failures.joined(separator: "\n")
            )
        } else if successCount == 1, revealed.count == 1 {
            message = L("rightclick.exec.archive.extracted", revealed[0].lastPathComponent)
        } else if successCount == 1 {
            message = L("rightclick.exec.archive.extractedItems", revealed.count)
        } else {
            message = L("rightclick.exec.archive.extractedCount", successCount)
        }
        return succeeded(message, urls: revealed, reveal: revealInFinder)
    }

    // MARK: - 压缩实现

    private enum CompressFormat {
        case zip
        case tarGz
    }

    private static func compress(
        paths: [String],
        destinationDirectory: URL?,
        password: String?,
        revealInFinder: Bool,
        format: CompressFormat
    ) -> FinderActionExecutionResult {
        do {
            let urls = existingURLs(paths)
            guard !urls.isEmpty else {
                return failed(L("rightclick.exec.archive.nothingToCompress"))
            }
            guard let outputDirectory = outputDirectory(explicit: destinationDirectory, urls: urls) else {
                return failed(L("rightclick.exec.archive.destinationMissing"))
            }
            let baseName = compressionBaseName(for: urls)
            let fileExtension = format == .zip ? "zip" : "tar.gz"
            let destination = FinderRightClickTemplates.nextAvailableURL(
                in: outputDirectory,
                baseName: baseName,
                fileExtension: fileExtension
            )
            let names = try relativeNames(for: urls)
            let tempPrefix = format == .zip ? "rc-zip" : "rc-targz"
            let tempRoot = try FileSystemHelper.makeTemporaryDirectory(prefix: tempPrefix)
            defer { try? FileManager.default.removeItem(at: tempRoot) }

            let tempOutput = tempRoot.appendingPathComponent(format == .zip ? "archive.zip" : "archive.tar.gz")
            let common = commonParent(of: urls)
            if let common {
                try runCompress(
                    format: format,
                    output: tempOutput,
                    names: names,
                    directory: common,
                    password: password
                )
            } else {
                try runCompressFromMixedParents(
                    format: format,
                    urls: urls,
                    names: names,
                    tempRoot: tempRoot,
                    output: tempOutput,
                    password: password
                )
            }

            guard FileManager.default.fileExists(atPath: tempOutput.path) else {
                return failed(L("rightclick.exec.archive.compressFailed", L("rightclick.exec.archive.commandFailed", 0)))
            }
            try FileManager.default.moveItem(at: tempOutput, to: destination)
            return succeeded(
                L("rightclick.exec.archive.compressed", destination.lastPathComponent),
                urls: [destination],
                reveal: revealInFinder
            )
        } catch {
            return failed(compressMessage(error, password: password))
        }
    }

    private static func runCompress(
        format: CompressFormat,
        output: URL,
        names: [String],
        directory: URL,
        password: String?
    ) throws {
        switch format {
        case .zip:
            // `-x` 必须放在压缩包名和文件名之后。放在前面时，zip 会把输出路径当成排除规则。
            let result = try Shell.run(
                "/usr/bin/zip",
                zipArguments(output: output, names: names, password: password, storeSymlinks: true),
                currentDirectory: directory
            )
            guard result.succeeded else {
                throw ArchiveOpError.message(L("rightclick.exec.archive.compressFailed", commandDetail(result, redacting: password)))
            }
        case .tarGz:
            let result = try Shell.run(
                "/usr/bin/tar",
                ["--exclude=.DS_Store", "-czf", output.path, "-C", directory.path] + names,
                environment: tarEnvironment()
            )
            guard result.succeeded else {
                throw ArchiveOpError.message(L("rightclick.exec.archive.compressFailed", commandDetail(result)))
            }
        }
    }

    /// 来源目录不同时，不能共用一次 `-C`。
    /// zip 在暂存目录里放符号链接，并且不加 `-y`，这样写进压缩包的是目标内容而不是链接本身。
    /// tar 用多次 `-C` 直接收录原文件；重名时再拷贝到暂存目录。
    private static func runCompressFromMixedParents(
        format: CompressFormat,
        urls: [URL],
        names: [String],
        tempRoot: URL,
        output: URL,
        password: String?
    ) throws {
        switch format {
        case .zip:
            let stage = tempRoot.appendingPathComponent("stage", isDirectory: true)
            try FileManager.default.createDirectory(
                at: stage,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let staged = try stageSymlinks(urls, names: names, in: stage)
            let result = try Shell.run(
                "/usr/bin/zip",
                zipArguments(output: output, names: staged, password: password, storeSymlinks: false),
                currentDirectory: stage
            )
            guard result.succeeded else {
                throw ArchiveOpError.message(L("rightclick.exec.archive.compressFailed", commandDetail(result, redacting: password)))
            }
        case .tarGz:
            if Set(names).count == names.count {
                var arguments = ["--exclude=.DS_Store", "-czf", output.path]
                for (url, name) in zip(urls, names) {
                    arguments.append("-C")
                    arguments.append(parentDirectory(of: url).path)
                    arguments.append(name)
                }
                let result = try Shell.run("/usr/bin/tar", arguments, environment: tarEnvironment())
                guard result.succeeded else {
                    throw ArchiveOpError.message(L("rightclick.exec.archive.compressFailed", commandDetail(result)))
                }
            } else {
                let stage = tempRoot.appendingPathComponent("stage", isDirectory: true)
                try FileManager.default.createDirectory(
                    at: stage,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                var stagedNames: [String] = []
                for url in urls {
                    let stagedName = uniqueStagedName(preferred: url.lastPathComponent, used: Set(stagedNames))
                    stagedNames.append(stagedName)
                    try FileSystemHelper.cloneOrCopyItem(
                        at: url,
                        to: stage.appendingPathComponent(stagedName)
                    )
                }
                let safe = try relativeNames(fromComponents: stagedNames)
                let result = try Shell.run(
                    "/usr/bin/tar",
                    ["--exclude=.DS_Store", "-czf", output.path, "-C", stage.path] + safe,
                    environment: tarEnvironment()
                )
                guard result.succeeded else {
                    throw ArchiveOpError.message(L("rightclick.exec.archive.compressFailed", commandDetail(result)))
                }
            }
        }
    }

    private static func zipArguments(
        output: URL,
        names: [String],
        password: String?,
        storeSymlinks: Bool
    ) -> [String] {
        var args = ["-r", "-q"]
        if storeSymlinks { args.append("-y") }
        if let password, !password.isEmpty {
            args.append("-P")
            args.append(password)
        }
        args.append(output.path)
        args.append(contentsOf: names)
        args.append(contentsOf: [
            "-x", "*.DS_Store",
            "-x", "*/.DS_Store",
            "-x", "__MACOSX/*",
            "-x", "*/__MACOSX/*"
        ])
        return args
    }

    /// `COPYFILE_DISABLE` 阻止 tar 把 AppleDouble `._*` 写进包里。
    private static func tarEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["COPYFILE_DISABLE"] = "1"
        return environment
    }

    // MARK: - 解压实现

    private enum ArchiveKind {
        case zip
        case tar
        case gzip
        case sevenZ
        case rar
    }

    private static func extractOne(_ url: URL, intoSubfolder: Bool) throws -> [URL] {
        guard !FileSystemHelper.isDirectory(url), let kind = archiveKind(of: url) else {
            throw ArchiveOpError.message(L("rightclick.exec.archive.unsupported"))
        }
        let tempRoot = try FileSystemHelper.makeTemporaryDirectory(prefix: "rc-unzip")
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let staging = tempRoot.appendingPathComponent("stage", isDirectory: true)
        try FileManager.default.createDirectory(
            at: staging,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        switch kind {
        case .zip:
            try extractZip(url, to: staging)
        case .tar:
            try extractTar(url, to: staging)
        case .gzip:
            try extractGzip(url, to: staging)
        case .sevenZ, .rar:
            try extractSevenZ(url, to: staging)
        }
        return try promoteExtracted(staging: staging, archive: url, intoSubfolder: intoSubfolder)
    }

    private static func extractZip(_ url: URL, to staging: URL) throws {
        do {
            _ = try ArchiveSafety.validateZIP(at: url)
        } catch let error as ArchiveSafetyError {
            if case let .malformed(reason) = error, reason == L("archive.malformed.encryptedZIP") {
                throw ArchiveOpError.message(L("rightclick.exec.archive.encryptedZIP", url.lastPathComponent))
            }
            throw error
        }

        let unzipped = try Shell.run("/usr/bin/unzip", ["-q", "-o", url.path, "-d", staging.path])
        if unzipped.succeeded { return }
        // 中央目录已经确认是 UTF-8。只有 unzip 明确报编码问题时才改用 ditto。
        guard looksLikeEncodingFailure(unzipped) else {
            throw ArchiveOpError.message(L("rightclick.exec.archive.extractFailed", commandDetail(unzipped)))
        }
        try resetDirectory(staging)
        let ditto = try Shell.run("/usr/bin/ditto", ["-xk", url.path, staging.path])
        guard ditto.succeeded else {
            throw ArchiveOpError.message(L("rightclick.exec.archive.extractFailed", commandDetail(ditto)))
        }
    }

    private static func extractTar(_ url: URL, to staging: URL) throws {
        let environment = tarEnvironment()
        let listing = try Shell.run("/usr/bin/tar", ["-tvf", url.path], environment: environment)
        guard listing.succeeded else {
            throw ArchiveOpError.message(L("rightclick.exec.archive.extractFailed", commandDetail(listing)))
        }
        let entries = try parseTarVerbose(listing.stdout)
        _ = try ArchiveSafety.validateEntries(entries.map { ($0.path, $0.size, $0.link) })
        let extracted = try Shell.run(
            "/usr/bin/tar",
            ["-xf", url.path, "-C", staging.path],
            environment: environment
        )
        guard extracted.succeeded else {
            throw ArchiveOpError.message(L("rightclick.exec.archive.extractFailed", commandDetail(extracted)))
        }
    }

    internal static func extractGzip(_ url: URL, to staging: URL, limits: ArchiveLimits = .default) throws {
        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize),
           UInt64(max(0, size)) > limits.maxArchiveBytes {
            throw ArchiveSafetyError.totalSizeLimit(UInt64(max(0, size)))
        }

        let rawName = archiveStem(for: url)
        let outputName = (rawName.isEmpty || rawName == "." || rawName == ".." || rawName.contains("/"))
            ? "Archive"
            : rawName
        let outputURL = staging.appendingPathComponent(outputName)
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        let outputHandle = try FileHandle(forWritingTo: outputURL)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = ["-dc", "--", url.path]
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            try? outputHandle.close()
            try? FileManager.default.removeItem(at: outputURL)
            try? stdoutPipe.fileHandleForReading.close()
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForWriting.close()
            throw ArchiveOpError.message(L("rightclick.exec.archive.extractFailed", error.localizedDescription))
        }

        try? stdoutPipe.fileHandleForWriting.close()
        try? stderrPipe.fileHandleForWriting.close()

        var stderrData = Data()
        let stderrGroup = DispatchGroup()
        stderrGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            defer {
                try? stderrPipe.fileHandleForReading.close()
                stderrGroup.leave()
            }
            stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        }

        let singleLimit = limits.maxSingleFileBytes
        let totalLimit = limits.maxTotalBytes
        let hardLimit = min(singleLimit, totalLimit)
        let reader = stdoutPipe.fileHandleForReading
        var written: UInt64 = 0
        var limitError: Error?
        var ioError: Error?

        do {
            while true {
                guard let chunk = try reader.read(upToCount: 65_536), !chunk.isEmpty else {
                    break
                }
                let chunkLen = UInt64(chunk.count)
                if written > UInt64.max - chunkLen || written + chunkLen > hardLimit {
                    let exceeded = written > UInt64.max - chunkLen ? UInt64.max : written + chunkLen
                    if exceeded > singleLimit {
                        limitError = ArchiveSafetyError.singleFileLimit(path: outputName, size: exceeded)
                    } else {
                        limitError = ArchiveSafetyError.totalSizeLimit(exceeded)
                    }
                    break
                }
                try outputHandle.write(contentsOf: chunk)
                written += chunkLen
            }
        } catch {
            ioError = error
        }

        try? reader.close()
        try? outputHandle.close()

        if let failure = limitError ?? ioError {
            if process.isRunning {
                process.terminate()
            }
            process.waitUntilExit()
            stderrGroup.wait()
            try? FileManager.default.removeItem(at: outputURL)
            throw failure
        }

        process.waitUntilExit()
        stderrGroup.wait()

        guard process.terminationStatus == 0 else {
            try? FileManager.default.removeItem(at: outputURL)
            let stderrText = String(decoding: stderrData, as: UTF8.self)
            let result = CommandResult(exitCode: process.terminationStatus, stdout: "", stderr: stderrText)
            throw ArchiveOpError.message(L("rightclick.exec.archive.extractFailed", commandDetail(result)))
        }
    }

    private static func extractSevenZ(_ url: URL, to staging: URL) throws {
        guard let tool = Shell.which("7z") ?? Shell.which("7zz") ?? Shell.which("unar") else {
            throw ArchiveOpError.message(L("rightclick.exec.archive.needExtractor", url.lastPathComponent))
        }
        if URL(fileURLWithPath: tool).lastPathComponent == "unar" {
            try extractWithUnar(tool, archive: url, to: staging)
        } else {
            try extractWith7z(tool, archive: url, to: staging)
        }
    }

    private static func extractWith7z(_ tool: String, archive: URL, to staging: URL) throws {
        let listing = try Shell.run(tool, ["l", "-slt", "-p", "--", archive.path])
        guard listing.succeeded else {
            if outputIndicatesEncrypted(listing) {
                throw ArchiveOpError.message(L("rightclick.exec.archive.encrypted", archive.lastPathComponent))
            }
            throw ArchiveOpError.message(L("rightclick.exec.archive.extractFailed", commandDetail(listing)))
        }
        let entries = try parse7zTechnicalListing(listing.stdout)
        _ = try ArchiveSafety.validateEntries(entries.map { ($0.path, $0.size, $0.link) })
        // `-o` 和目录是同一个参数，中间不能有空格；`-p` 避免加密归档阻塞在 stdin 等待密码。
        let extracted = try Shell.run(tool, ["x", "-y", "-p", "-o\(staging.path)", "--", archive.path])
        guard extracted.succeeded else {
            if outputIndicatesEncrypted(extracted) {
                throw ArchiveOpError.message(L("rightclick.exec.archive.encrypted", archive.lastPathComponent))
            }
            throw ArchiveOpError.message(L("rightclick.exec.archive.extractFailed", commandDetail(extracted)))
        }
    }

    private static func extractWithUnar(_ unar: String, archive: URL, to staging: URL) throws {
        guard let lsar = Shell.which("lsar") else {
            throw ArchiveOpError.message(L("rightclick.exec.archive.needExtractor", archive.lastPathComponent))
        }
        let listing = try Shell.run(lsar, ["-json", archive.path])
        guard listing.succeeded else {
            if outputIndicatesEncrypted(listing) {
                throw ArchiveOpError.message(L("rightclick.exec.archive.encrypted", archive.lastPathComponent))
            }
            throw ArchiveOpError.message(L("rightclick.exec.archive.extractFailed", commandDetail(listing)))
        }
        let entries = try parseLsarJSON(listing.stdout)
        _ = try ArchiveSafety.validateEntries(entries.map { ($0.path, $0.size, $0.link) })
        let extracted = try Shell.run(unar, ["-q", "-f", "-o", staging.path, archive.path])
        guard extracted.succeeded else {
            if outputIndicatesEncrypted(extracted) {
                throw ArchiveOpError.message(L("rightclick.exec.archive.encrypted", archive.lastPathComponent))
            }
            throw ArchiveOpError.message(L("rightclick.exec.archive.extractFailed", commandDetail(extracted)))
        }
    }

    private static func promoteExtracted(staging: URL, archive: URL, intoSubfolder: Bool) throws -> [URL] {
        removeTopLevelMacOSX(in: staging)
        try validateStagedTree(at: staging)
        let fm = FileManager.default
        let items = try fm.contentsOfDirectory(
            at: staging,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !items.isEmpty else {
            throw ArchiveOpError.message(L("rightclick.exec.archive.emptyArchive", archive.lastPathComponent))
        }

        let parent = parentDirectory(of: archive)
        guard FileSystemHelper.isDirectory(parent) else {
            throw ArchiveOpError.message(L("rightclick.exec.archive.destinationMissing"))
        }
        if intoSubfolder {
            let destination = FinderRightClickTemplates.nextAvailableURL(
                in: parent,
                baseName: archiveStem(for: archive),
                fileExtension: ""
            )
            try fm.moveItem(at: staging, to: destination)
            return [destination]
        }

        var moved: [URL] = []
        for item in items {
            let isDirectory = FileSystemHelper.isDirectory(item)
            let parts = splitName(item, isDirectory: isDirectory)
            let destination = FinderRightClickTemplates.nextAvailableURL(
                in: parent,
                baseName: parts.base,
                fileExtension: parts.ext
            )
            try fm.moveItem(at: item, to: destination)
            moved.append(destination)
        }
        return moved
    }

    // MARK: - 目录校验

    /// 解压结果必须留在暂存目录内。符号链接一律拒绝，避免把链接目标挪到用户目录。
    private static func validateStagedTree(at staging: URL) throws {
        let fm = FileManager.default
        let root = staging.resolvingSymlinksInPath().standardizedFileURL.path
        guard let enumerator = fm.enumerator(
            at: staging,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .fileSizeKey, .isDirectoryKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return
        }

        let limits = ArchiveLimits.default
        var count = 0
        var total: UInt64 = 0
        while let item = enumerator.nextObject() as? URL {
            count += 1
            if count > limits.maxEntries {
                throw ArchiveSafetyError.entryLimit(count)
            }
            let values = try item.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey, .isDirectoryKey])
            let relative = relativePath(item, root: staging)
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                throw ArchiveSafetyError.symbolicLink(relative)
            }
            let resolved = item.resolvingSymlinksInPath().standardizedFileURL.path
            if !isPath(resolved, inside: root) {
                throw ArchiveSafetyError.unsafePath(relative)
            }
            if values.isDirectory == true { continue }
            let size = UInt64(max(0, values.fileSize ?? 0))
            if size > limits.maxSingleFileBytes {
                throw ArchiveSafetyError.singleFileLimit(path: relative, size: size)
            }
            if total > UInt64.max - size {
                throw ArchiveSafetyError.totalSizeLimit(UInt64.max)
            }
            total += size
            if total > limits.maxTotalBytes {
                throw ArchiveSafetyError.totalSizeLimit(total)
            }
        }
    }

    private static func removeTopLevelMacOSX(in staging: URL) {
        let junk = staging.appendingPathComponent("__MACOSX")
        if FileManager.default.fileExists(atPath: junk.path) {
            try? FileManager.default.removeItem(at: junk)
        }
    }

    private static func resetDirectory(_ url: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    // MARK: - tar -tvf

    internal struct ListedEntry: Equatable {
        var path: String
        var size: Int64
        var link: String?
    }

    /// 解析 `/usr/bin/tar -tvf`。macOS bsdtar 带链接数，GNU tar 则把用户和组写在一起。
    /// 解析失败时拒绝解压，避免漏掉一条 `../` 或符号链接。
    private static func parseTarVerbose(_ text: String) throws -> [ListedEntry] {
        var entries: [ListedEntry] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            guard let parsed = parseTarVerboseLine(line) else {
                throw ArchiveSafetyError.malformed(L("rightclick.exec.archive.listingUnparsed"))
            }
            if parsed.unsupported {
                throw ArchiveSafetyError.malformed(L("rightclick.exec.archive.unsupportedEntry", parsed.entry.path))
            }
            entries.append(parsed.entry)
        }
        return entries
    }

    private static func parseTarVerboseLine(_ line: String) -> (entry: ListedEntry, unsupported: Bool)? {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 6 else { return nil }
        let mode = parts[0]
        guard let type = mode.first else { return nil }
        let isBSD = Int(parts[1]) != nil
        let sizeIndex = isBSD ? 4 : 2
        let pathIndex = isBSD ? 8 : 5
        guard parts.indices.contains(sizeIndex),
              parts.indices.contains(pathIndex),
              let size = Int64(parts[sizeIndex])
        else {
            return nil
        }
        let pathParts = parts[pathIndex...].joined(separator: " ")
        var path = pathParts
        var link: String?
        if let range = pathParts.range(of: " -> ") {
            path = String(pathParts[..<range.lowerBound])
            link = String(pathParts[range.upperBound...])
        } else if let range = pathParts.range(of: " link to ") {
            path = String(pathParts[..<range.lowerBound])
            link = String(pathParts[range.upperBound...])
        }
        let unsupported: Bool
        switch type {
        case "-", "d":
            unsupported = false
        case "l", "h":
            if link == nil { link = path }
            unsupported = false
        default:
            unsupported = true
        }
        return (ListedEntry(path: path, size: size, link: link), unsupported)
    }

    // MARK: - 7z / lsar 目录

    internal static func parse7zTechnicalListing(_ text: String) throws -> [ListedEntry] {
        var blocks: [[String]] = []
        var current: [String] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line == "--" || line == "----------" {
                if !current.isEmpty {
                    blocks.append(current)
                    current.removeAll(keepingCapacity: true)
                }
                continue
            }
            current.append(line)
        }
        if !current.isEmpty { blocks.append(current) }

        var sawHeader = false
        var entries: [ListedEntry] = []
        for block in blocks {
            var path: String?
            var size: Int64?
            var link: String?
            var mode: String?
            var isHeader = false
            var encrypted = false
            for line in block {
                if line.hasPrefix("Path = ") {
                    path = String(line.dropFirst("Path = ".count))
                } else if line.hasPrefix("Size = ") {
                    let rawSize = line.dropFirst("Size = ".count).trimmingCharacters(in: .whitespaces)
                    size = Int64(rawSize)
                } else if line.hasPrefix("Attributes = ") {
                    let tokens = line.dropFirst("Attributes = ".count)
                        .split(separator: " ")
                        .map(String.init)
                    if tokens.count >= 2 {
                        mode = tokens[1]
                    } else if let first = tokens.first {
                        if first.count >= 10, let c = first.first, "-dlhcbps".contains(c) {
                            mode = first
                        } else if first.contains("L"),
                                  first.allSatisfy({ "RHSDAELNTCOI._".contains($0) }) {
                            link = link ?? "reparse"
                        }
                    }
                } else if line.hasPrefix("Mode = ") {
                    let value = line.dropFirst("Mode = ".count).trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty {
                        mode = value
                    }
                } else if line.hasPrefix("Symbolic Link = ")
                    || line.hasPrefix("Hard Link = ")
                    || line.hasPrefix("Link = ") {
                    let value = line.split(separator: "=", maxSplits: 1).last
                        .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                    if !value.isEmpty { link = value }
                } else if line.hasPrefix("Type = ") {
                    isHeader = true
                } else if line == "Encrypted = +" {
                    encrypted = true
                }
            }
            if isHeader {
                sawHeader = true
                if encrypted {
                    throw ArchiveOpError.message(L("rightclick.exec.archive.encrypted", path ?? ""))
                }
                continue
            }
            guard let path, !path.isEmpty else { continue }
            if encrypted {
                throw ArchiveOpError.message(L("rightclick.exec.archive.encrypted", path))
            }
            if let mode, let kind = mode.first {
                switch kind {
                case "l", "h":
                    link = link ?? mode
                case "-", "d":
                    break
                default:
                    throw ArchiveSafetyError.malformed(L("rightclick.exec.archive.unsupportedEntry", path))
                }
            }
            guard let size else {
                throw ArchiveSafetyError.malformed(L("rightclick.exec.archive.listingUnparsed"))
            }
            entries.append(ListedEntry(path: path, size: size, link: link))
        }
        if entries.isEmpty, !sawHeader {
            throw ArchiveSafetyError.malformed(L("rightclick.exec.archive.listingUnparsed"))
        }
        return entries
    }

    internal static func parseLsarJSON(_ text: String) throws -> [ListedEntry] {
        guard let start = text.firstIndex(of: "{") else {
            throw ArchiveSafetyError.malformed(L("rightclick.exec.archive.listingUnparsed"))
        }
        let data = Data(text[start...].utf8)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let contents = root["lsarContents"] as? [[String: Any]]
        else {
            throw ArchiveSafetyError.malformed(L("rightclick.exec.archive.listingUnparsed"))
        }
        return try contents.map { item in
            guard let path = item["XADFileName"] as? String, !path.isEmpty else {
                throw ArchiveSafetyError.malformed(L("rightclick.exec.archive.listingUnparsed"))
            }
            if jsonBool(item["XADIsEncrypted"]) {
                throw ArchiveOpError.message(L("rightclick.exec.archive.encrypted", path))
            }
            if jsonBool(item["XADIsFIFO"])
                || jsonBool(item["XADIsCharacterDevice"])
                || jsonBool(item["XADIsBlockDevice"])
                || jsonBool(item["XADIsSocket"]) {
                throw ArchiveSafetyError.malformed(L("rightclick.exec.archive.unsupportedEntry", path))
            }
            let size = (item["XADFileSize"] as? NSNumber)?.int64Value ?? 0
            let linkValue = (item["XADLink"] as? String)
                ?? (item["XADHardLink"] as? String)
                ?? (item["XADLinkDestination"] as? String)
            var isLink = jsonBool(item["XADIsLink"])
                || jsonBool(item["XADIsHardLink"])
                || (linkValue?.isEmpty == false)
            if let rawMode = (item["XADPosixPermissions"] as? NSNumber)?.intValue {
                let fileType = rawMode & 0o170000
                if fileType == 0o120000 {
                    isLink = true
                } else if fileType != 0 && fileType != 0o100000 && fileType != 0o040000 {
                    throw ArchiveSafetyError.malformed(L("rightclick.exec.archive.unsupportedEntry", path))
                }
            }
            return ListedEntry(path: path, size: size, link: isLink ? (linkValue ?? "link") : nil)
        }
    }

    // MARK: - 路径与命名

    private static let simpleExtensions: Set<String> = [
        "zip", "tar", "tgz", "tbz2", "txz", "7z", "rar", "gz"
    ]
    private static let compoundSuffixes: [String] = [
        "tar.gz", "tar.bz2", "tar.xz", "tar.zst"
    ]
    private static let excludedExtensions: Set<String> = [
        "deb", "ipa", "docx", "xlsx", "pptx"
    ]

    private static func archiveKind(of url: URL) -> ArchiveKind? {
        guard isArchiveURL(url) else { return nil }
        let name = url.lastPathComponent.lowercased()
        if name.hasSuffix(".tar.gz") || name.hasSuffix(".tgz")
            || name.hasSuffix(".tar.bz2") || name.hasSuffix(".tbz2")
            || name.hasSuffix(".tar.xz") || name.hasSuffix(".txz")
            || name.hasSuffix(".tar.zst")
            || name.hasSuffix(".tar") {
            return .tar
        }
        switch url.pathExtension.lowercased() {
        case "zip": return .zip
        case "7z": return .sevenZ
        case "rar": return .rar
        case "gz": return .gzip
        default: return nil
        }
    }

    private static func existingURLs(_ paths: [String]) -> [URL] {
        var seen = Set<String>()
        var urls: [URL] = []
        for path in paths {
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let url = URL(fileURLWithPath: trimmed).standardizedFileURL
            guard seen.insert(url.path).inserted else { continue }
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            urls.append(url)
        }
        return urls
    }

    private static func outputDirectory(explicit: URL?, urls: [URL]) -> URL? {
        let directory = parentResolved(explicit) ?? parentDirectory(of: urls[0])
        guard FileSystemHelper.isDirectory(directory) else { return nil }
        return directory
    }

    private static func parentResolved(_ url: URL?) -> URL? {
        guard let url else { return nil }
        return url.resolvingSymlinksInPath().standardizedFileURL
    }

    private static func parentDirectory(of url: URL) -> URL {
        url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
    }

    private static func commonParent(of urls: [URL]) -> URL? {
        let parents = urls.map { parentDirectory(of: $0) }
        guard let first = parents.first else { return nil }
        guard parents.allSatisfy({ $0.path == first.path }) else { return nil }
        return first
    }

    private static func compressionBaseName(for urls: [URL]) -> String {
        if urls.count == 1 {
            let url = urls[0]
            if FileSystemHelper.isDirectory(url) {
                let name = url.lastPathComponent
                return name.isEmpty || name == "/" ? "Archive" : name
            }
            let stem = splitName(url, isDirectory: false).base
            return stem.isEmpty ? "Archive" : stem
        }
        let parent = commonParent(of: urls) ?? parentDirectory(of: urls[0])
        let name = parent.lastPathComponent
        if name.isEmpty || name == "/" || parent.path == "/" { return "Archive" }
        return name
    }

    private static func relativeNames(for urls: [URL]) throws -> [String] {
        try relativeNames(fromComponents: urls.map(\.lastPathComponent))
    }

    private static func relativeNames(fromComponents components: [String]) throws -> [String] {
        try components.map { name in
            if name.isEmpty || name == "." || name == ".."
                || name.contains("/") || name.contains("\0") || name.contains("\n") || name.contains("\r") {
                throw ArchiveOpError.message(L("rightclick.exec.archive.badName", name))
            }
            return name.hasPrefix("-") ? "./\(name)" : name
        }
    }

    private static func stageSymlinks(_ urls: [URL], names: [String], in directory: URL) throws -> [String] {
        let fm = FileManager.default
        var used = Set<String>()
        var staged: [String] = []
        for (url, name) in zip(urls, names) {
            let leaf = name.hasPrefix("./") ? String(name.dropFirst(2)) : name
            let unique = uniqueStagedName(preferred: leaf, used: used)
            used.insert(unique)
            let link = directory.appendingPathComponent(unique)
            do {
                try fm.createSymbolicLink(at: link, withDestinationURL: url)
            } catch {
                try FileSystemHelper.cloneOrCopyItem(at: url, to: link)
            }
            staged.append(unique.hasPrefix("-") ? "./\(unique)" : unique)
        }
        return staged
    }

    private static func uniqueStagedName(preferred: String, used: Set<String>) -> String {
        if !used.contains(preferred) { return preferred }
        let ext = (preferred as NSString).pathExtension
        let base = ext.isEmpty ? preferred : (preferred as NSString).deletingPathExtension
        var index = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            if !used.contains(candidate) { return candidate }
            index += 1
        }
    }

    private static func splitName(_ url: URL, isDirectory: Bool) -> (base: String, ext: String) {
        let name = url.lastPathComponent
        if isDirectory || name.isEmpty { return (name.isEmpty ? "Archive" : name, "") }
        if name.hasPrefix("."), !name.dropFirst().contains(".") { return (name, "") }
        let ext = url.pathExtension
        if ext.isEmpty { return (name, "") }
        let base = url.deletingPathExtension().lastPathComponent
        if base.isEmpty || base == "." { return (name, "") }
        return (base, ext)
    }

    private static func relativePath(_ url: URL, root: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        if path.hasPrefix(prefix) { return String(path.dropFirst(prefix.count)) }
        return url.lastPathComponent
    }

    private static func isPath(_ path: String, inside root: String) -> Bool {
        if path == root { return true }
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(prefix)
    }

    private static func looksLikeEncodingFailure(_ result: CommandResult) -> Bool {
        let text = result.combinedOutput.lowercased()
        let hints = ["encoding", "illegal byte", "utf-8", "utf8", "non-utf", "unicode"]
        return hints.contains { text.contains($0) }
    }

    private static func outputIndicatesEncrypted(_ result: CommandResult) -> Bool {
        let text = result.combinedOutput.lowercased()
        return text.contains("enter password")
            || text.contains("wrong password")
            || text.contains("encrypted archive")
    }

    private static func jsonBool(_ value: Any?) -> Bool {
        (value as? NSNumber)?.boolValue ?? false
    }

    private static func commandDetail(_ result: CommandResult, redacting password: String? = nil) -> String {
        var text = result.combinedOutput.replacingOccurrences(of: "\0", with: "")
        if let password, !password.isEmpty {
            text = text.replacingOccurrences(of: password, with: "••••")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return L("rightclick.exec.archive.commandFailed", Int(result.exitCode))
        }
        if trimmed.count <= 500 { return trimmed }
        return String(trimmed.prefix(500))
    }

    private static func compressMessage(_ error: Error, password: String?) -> String {
        var text = error.localizedDescription
        if let password, !password.isEmpty {
            text = text.replacingOccurrences(of: password, with: "••••")
        }
        if error is ArchiveOpError {
            return text
        }
        return L("rightclick.exec.archive.compressFailed", text)
    }

    private static func succeeded(
        _ message: String,
        urls: [URL],
        reveal: Bool
    ) -> FinderActionExecutionResult {
        if reveal, !urls.isEmpty {
            if Thread.isMainThread {
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            } else {
                DispatchQueue.main.async {
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
            }
        }
        return FinderActionExecutionResult(
            succeeded: true,
            message: message,
            revealedURLs: urls,
            shouldShowHUD: true
        )
    }

    private static func failed(_ message: String) -> FinderActionExecutionResult {
        FinderActionExecutionResult(succeeded: false, message: message, shouldShowHUD: true)
    }

    private enum ArchiveOpError: LocalizedError {
        case message(String)

        var errorDescription: String? {
            switch self {
            case let .message(text): return text
            }
        }
    }
}
