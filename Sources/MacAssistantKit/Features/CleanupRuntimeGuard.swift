import Darwin
import Foundation

/// 执行前的失败关闭探测：相关进程在跑或状态未知则跳过，不当失败。
/// 测试可注入，避免依赖本机是否真的在跑 Xcode。
public struct CleanupRuntimeGuard: Sendable {
    /// 当前进程名 / bundle 名；`nil` 表示进程表读不清。
    public var runningProcessNames: @Sendable () -> Set<String>?
    /// 目标下 SQLite/WAL 是否被占用。`true` 占用，`false` 空闲，`nil` 未知。
    public var isSQLiteFamilyBusy: @Sendable (URL) -> Bool?
    /// 进程工作目录。`nil` 表示读不清，调用方应按正在使用处理。
    public var workingDirectories: @Sendable () -> Set<String>?

    public init(
        runningProcessNames: @escaping @Sendable () -> Set<String>?,
        isSQLiteFamilyBusy: @escaping @Sendable (URL) -> Bool?,
        workingDirectories: @escaping @Sendable () -> Set<String>? = { [] }
    ) {
        self.runningProcessNames = runningProcessNames
        self.isSQLiteFamilyBusy = isSQLiteFamilyBusy
        self.workingDirectories = workingDirectories
    }

    /// 默认：进程表可读、没有 SQLite 占用。用于只测路径逻辑的夹具。
    public static let idle = CleanupRuntimeGuard(
        runningProcessNames: { [] },
        isSQLiteFamilyBusy: { _ in false }
    )

    public static var live: CleanupRuntimeGuard {
        CleanupRuntimeGuard(
            runningProcessNames: { CleanupProcessTable.runningNames() },
            isSQLiteFamilyBusy: { CleanupProcessTable.isSQLiteFamilyBusy(at: $0) },
            workingDirectories: { CleanupProcessTable.workingDirectories() }
        )
    }

    /// 为单次批量执行冻结进程表与工作目录快照，避免每个清理项重复遍历全系统 PID。
    func cachedForBatch() -> CleanupRuntimeGuard {
        let cachedNames = runningProcessNames()
        let cachedDirectories = workingDirectories()
        return CleanupRuntimeGuard(
            runningProcessNames: { cachedNames },
            isSQLiteFamilyBusy: isSQLiteFamilyBusy,
            workingDirectories: { cachedDirectories }
        )
    }

    /// 若该项此刻不该删，返回已本地化的跳过原因。
    public func skipReason(for definition: CleanupTargetDefinition) -> String? {
        if let root = definition.activityRoot {
            guard let directories = workingDirectories() else {
                return L("cleanup.message.process-unknown")
            }
            if CleanupProjectArtifacts.isInUse(projectRoot: root, workingDirectories: directories) {
                return L("cleanup.message.project-in-use")
            }
        }
        let watched = Self.watchedProcessNames(for: definition)
        guard !watched.isEmpty else { return nil }
        guard let running = runningProcessNames() else {
            return L("cleanup.message.process-unknown")
        }
        let runningLower = Set(running.map { $0.lowercased() })
        if let hit = watched.first(where: { runningLower.contains($0.lowercased()) }) {
            return L("cleanup.message.process-running", hit)
        }
        return nil
    }

    public static func isCoalescedDynamicCache(_ targetID: String) -> Bool {
        targetID == "user-caches"
            || targetID == "container-cache-rest"
            || targetID == "group-cache-rest"
    }

    /// 针对合并后的动态缓存项，按单个路径检查对应宿主进程是否在运行。
    public func skipReason(forPath url: URL, targetID: String) -> String? {
        let watched = Self.watchedProcessNames(forPath: url, targetID: targetID)
        guard !watched.isEmpty else { return nil }
        guard let running = runningProcessNames() else {
            return L("cleanup.message.process-unknown")
        }
        let runningLower = Set(running.map { $0.lowercased() })
        if let hit = watched.first(where: { runningLower.contains($0.lowercased()) }) {
            return L("cleanup.message.process-running", hit)
        }
        return nil
    }

    public static func watchedProcessNames(forPath url: URL, targetID: String) -> [String] {
        guard let identifier = cacheIdentifier(for: url, targetID: targetID) else {
            return []
        }
        return processHints(fromCacheName: identifier)
    }

    public static func watchedProcessNames(for definition: CleanupTargetDefinition) -> [String] {
        if definition.id.hasPrefix("xcode-derived")
            || definition.id.hasPrefix("xcode-devicesupport")
            || ["xcode-caches", "xcode-xctestdevices",
                "xcode-previews", "xcode-swiftpm", "simulator-caches"].contains(definition.id) {
            return ["Xcode", "Simulator", "xcodebuild", "swift-build"]
        }
        if definition.id == "vm-utm" || definition.id.hasPrefix("vm:vm-utm:") {
            return ["UTM", "QEMU"]
        }
        if definition.id == "vm-parallels" || definition.id.hasPrefix("vm:vm-parallels:") {
            return ["prl_vm_app", "Parallels Desktop"]
        }
        if definition.id == "vm-vmware" || definition.id.hasPrefix("vm:vm-vmware:") {
            return ["vmware-vmx", "VMware Fusion"]
        }
        if definition.id == "vm-virtualbox" || definition.id.hasPrefix("vm:vm-virtualbox:") {
            return ["VBoxHeadless", "VirtualBoxVM", "VirtualBox"]
        }
        if definition.id == "vm-tart" || definition.id.hasPrefix("vm:vm-tart:") {
            return ["tart"]
        }
        if definition.id == "android-avd" || definition.id.hasPrefix("android-avd:") {
            return ["qemu-system-aarch64", "qemu-system-x86_64", "emulator"]
        }
        if definition.id == "android-studio-caches" || definition.id.hasPrefix("android-studio-cache:") {
            return ["studio", "Android Studio"]
        }
        if isCoalescedDynamicCache(definition.id) {
            var seen = Set<String>()
            var combined: [String] = []
            for path in definition.paths {
                for hint in watchedProcessNames(forPath: path, targetID: definition.id) {
                    let key = hint.lowercased()
                    if seen.insert(key).inserted {
                        combined.append(hint)
                    }
                }
            }
            return combined
        }
        switch definition.id {
        case "chrome", "chrome-on-device-model":
            return ["Google Chrome", "Google Chrome Canary"]
        case "firefox":
            return ["Firefox", "firefox"]
        case "safari":
            return ["Safari"]
        case "edge":
            return ["Microsoft Edge"]
        case "brave":
            return ["Brave Browser"]
        case "arc":
            return ["Arc"]
        case "vivaldi":
            return ["Vivaldi"]
        case "zen":
            return ["zen", "Zen Browser"]
        case "vscode":
            return ["Code", "Visual Studio Code"]
        case "cursor":
            return ["Cursor"]
        case "windsurf":
            return ["Windsurf"]
        case "zed":
            return ["zed", "Zed"]
        case "jetbrains":
            return ["idea", "pycharm", "webstorm", "goland", "clion", "phpstorm", "rubymine"]
        case "slack-cache":
            return ["Slack"]
        case "discord-cache":
            return ["Discord"]
        case "spotify-cache":
            return ["Spotify"]
        case "adobe-media-cache":
            return ["Adobe Premiere Pro", "After Effects", "Adobe Media Encoder"]
        case "notion-cache":
            return ["Notion"]
        case "figma-cache":
            return ["Figma"]
        case "obsidian-cache":
            return ["Obsidian"]
        case "lark-cache":
            return ["Lark", "Feishu"]
        case "telegram-cache":
            return ["Telegram"]
        case "claude-vm":
            return ["Claude"]
        case "ollama-models":
            return ["ollama", "Ollama"]
        case "lmstudio-models":
            return ["LM Studio", "lms"]
        case "npm":
            return ["npm"]
        case "yarn":
            return ["yarn"]
        case "pnpm":
            return ["pnpm"]
        case "bun":
            return ["bun"]
        case "deno":
            return ["deno"]
        case "pip":
            return ["pip", "pip3"]
        case "uv":
            return ["uv"]
        case "conda":
            return ["conda", "mamba"]
        case "cocoapods", "cocoapods-repos":
            return ["pod"]
        case "carthage":
            return ["carthage"]
        case "gradle", "gradle-wrapper":
            return ["gradle", "GradleDaemon"]
        case "maven":
            return ["mvn"]
        case "go-build", "go-modules":
            return ["go"]
        case "cargo":
            return ["cargo"]
        case "playwright":
            return ["playwright"]
        case "flutter":
            return ["flutter", "dart"]
        case "composer":
            return ["composer"]
        case "ccache":
            return ["ccache", "sccache"]
        case "nuget":
            return ["dotnet", "nuget"]
        case "mise":
            return ["mise"]
        case "bazel":
            return ["bazel"]
        default:
            for prefix in ["user-cache:", "container-cache:", "group-cache:"] {
                if definition.id.hasPrefix(prefix) {
                    let identifier = String(definition.id.dropFirst(prefix.count))
                    return processHints(fromCacheName: identifier)
                }
            }
            return []
        }
    }

    private static func cacheIdentifier(for url: URL, targetID: String) -> String? {
        let components = url.standardizedFileURL.pathComponents
        switch targetID {
        case "container-cache-rest":
            if let idx = components.firstIndex(where: { $0.caseInsensitiveCompare("Containers") == .orderedSame }),
               idx + 1 < components.count {
                return components[idx + 1]
            }
            return nil
        case "group-cache-rest":
            if let idx = components.firstIndex(where: { $0.caseInsensitiveCompare("Group Containers") == .orderedSame }),
               idx + 1 < components.count {
                return components[idx + 1]
            }
            return nil
        case "user-caches":
            if let idx = components.lastIndex(where: { $0.caseInsensitiveCompare("Caches") == .orderedSame }),
               idx + 1 < components.count {
                return components[idx + 1]
            }
            let last = url.standardizedFileURL.lastPathComponent
            return last.caseInsensitiveCompare("Caches") == .orderedSame || last.isEmpty ? nil : last
        default:
            return nil
        }
    }

    private static func processHints(fromCacheName name: String) -> [String] {
        guard !name.isEmpty else { return [] }
        var names = [name]
        let parts = name.split(separator: ".").map(String.init)
        if let last = parts.last, !last.isEmpty {
            names.append(last)
            // 如 com.google.antigravity.ShipIt / com.microsoft.VSCode.ShipIt：同时守卫宿主 App 进程。
            if last.lowercased() == "shipit", parts.count >= 2 {
                let hostSegment = parts[parts.count - 2]
                if !hostSegment.isEmpty {
                    names.append(hostSegment)
                }
            }
        }
        let lowered = name.lowercased()
        if lowered.contains("xcode") {
            names.append("Xcode")
            names.append("xcodebuild")
            names.append("swift-build")
        }
        if lowered.contains("safari") { names.append("Safari") }
        if lowered.contains("chrome") {
            names.append("Google Chrome")
            names.append("Google Chrome Canary")
        }
        if lowered.contains("firefox") { names.append("Firefox") }
        return names
    }
}

enum CleanupProcessTable {
    static func runningNames() -> Set<String>? {
        let bytesNeeded = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard bytesNeeded > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(bytesNeeded) / MemoryLayout<pid_t>.stride + 8)
        let filled = pids.withUnsafeMutableBufferPointer { buffer in
            proc_listpids(
                UInt32(PROC_ALL_PIDS),
                0,
                buffer.baseAddress,
                Int32(buffer.count * MemoryLayout<pid_t>.stride)
            )
        }
        guard filled > 0 else { return nil }

        var names = Set<String>()
        let count = Int(filled) / MemoryLayout<pid_t>.stride
        for pid in pids.prefix(count) where pid > 0 {
            var buffer = [CChar](repeating: 0, count: 128)
            let length = proc_name(pid, &buffer, UInt32(buffer.count))
            guard length > 0 else { continue }
            names.insert(String(cString: buffer))
        }
        return names
    }

    static func workingDirectories() -> Set<String>? {
        let bytesNeeded = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard bytesNeeded > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(bytesNeeded) / MemoryLayout<pid_t>.stride + 8)
        let filled = pids.withUnsafeMutableBufferPointer { buffer in
            proc_listpids(
                UInt32(PROC_ALL_PIDS),
                0,
                buffer.baseAddress,
                Int32(buffer.count * MemoryLayout<pid_t>.stride)
            )
        }
        guard filled > 0 else { return nil }

        var directories = Set<String>()
        let count = Int(filled) / MemoryLayout<pid_t>.stride
        for pid in pids.prefix(count) where pid > 0 {
            guard let cwd = currentDirectory(pid: pid), !cwd.isEmpty else { continue }
            directories.insert(cwd)
        }
        return directories.isEmpty ? nil : directories
    }

    private static func currentDirectory(pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        let written = withUnsafeMutablePointer(to: &info) { pointer in
            proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, pointer, size)
        }
        guard written == size else { return nil }
        return cString(from: info.pvi_cdir.vip_path)
    }

    private static func cString<T>(from path: T) -> String {
        withUnsafePointer(to: path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { bytes in
                guard bytes.pointee != 0 else { return "" }
                return String(cString: bytes)
            }
        }
    }

    static func isSQLiteFamilyBusy(at url: URL) -> Bool? {
        guard let files = sqliteFamilyFiles(under: url, limit: 48) else { return nil }
        if files.isEmpty { return false }
        return lsofBusy(files)
    }

    private static let sqliteMaxDepth = 3
    private static let sqliteVisitLimit = 800
    private static let sqliteSkippedDirectories: Set<String> = [
        "node_modules", ".git", ".build", "target", ".venv", "venv",
        "DerivedData", ".gradle", ".next", ".nuxt", ".turbo", "Pods"
    ]

    private static func sqliteFamilyFiles(under url: URL, limit: Int) -> [URL]? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return []
        }
        if !isDirectory.boolValue {
            return isSQLiteFamily(url) ? [url] : []
        }

        var found: [URL] = []
        var sawError = false
        var visited = 0
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey],
            options: [],
            errorHandler: { _, _ in
                sawError = true
                return true
            }
        ) else {
            return nil
        }
        for case let child as URL in enumerator {
            // 超出遍历上限即失败关闭（返回 nil），绝不把未完整检查的目录误判为空闲。
            if visited >= sqliteVisitLimit {
                return nil
            }
            visited += 1
            let values = try? child.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true { continue }
            if values?.isDirectory == true {
                if enumerator.level >= sqliteMaxDepth || sqliteSkippedDirectories.contains(child.lastPathComponent) {
                    enumerator.skipDescendants()
                }
                continue
            }
            if values?.isRegularFile == true, isSQLiteFamily(child) {
                if found.count >= limit {
                    return nil
                }
                found.append(child)
            }
        }
        if sawError { return nil }
        return found
    }

    private static func isSQLiteFamily(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return name.hasSuffix(".sqlite")
            || name.hasSuffix(".sqlite-wal")
            || name.hasSuffix(".sqlite-shm")
            || name.hasSuffix(".sqlite3")
            || name.hasSuffix(".sqlite3-wal")
            || name.hasSuffix(".sqlite3-shm")
            || name.hasSuffix(".db")
            || name.hasSuffix(".db-wal")
            || name.hasSuffix(".db-shm")
            || name.hasSuffix(".wal")
    }

    /// lsof 失败或看不清视为未知（`nil`），不用 sudo。
    private static func lsofBusy(_ urls: [URL]) -> Bool? {
        let executable = "/usr/sbin/lsof"
        guard FileManager.default.isExecutableFile(atPath: executable) else { return nil }
        guard !urls.isEmpty else { return false }

        let arguments = ["-nP", "-F", "p", "--"] + urls.map(\.path)
        do {
            let result = try Shell.run(executable, arguments)
            let hasPid = result.stdout
                .split(whereSeparator: \.isNewline)
                .contains { line in
                    line.first == "p" && line.count > 1 && line.dropFirst().allSatisfy(\.isNumber)
                }
            if hasPid {
                return true
            }
            // stderr 非空说明 lsof 遇到警告/权限异常，必须失败关闭返回 nil。
            if !result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return nil
            }
            // lsof 在没有占用者时通常以 1 退出且无 pid 行、无 stderr。
            if result.exitCode == 0 || result.exitCode == 1 {
                return false
            }
            return nil
        } catch {
            return nil
        }
    }
}
