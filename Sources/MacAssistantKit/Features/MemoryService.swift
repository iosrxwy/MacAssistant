import Foundation
import Darwin

public enum MemoryPressureLevel: String, Sendable {
    case healthy
    case warning
    case critical
    case unknown

    public var label: String {
        switch self {
        case .healthy: return L("memory.pressure.healthy")
        case .warning: return L("memory.pressure.warning")
        case .critical: return L("memory.pressure.critical")
        case .unknown: return L("memory.pressure.unknown")
        }
    }
}

public struct MemorySnapshot: Sendable, Equatable {
    public let physical: UInt64
    public let used: UInt64
    public let cached: UInt64
    public let compressed: UInt64
    public let swapUsed: UInt64
    public let pressureFreePercent: Int?
    public let pressureLevel: MemoryPressureLevel
    public let capturedAt: Date

    public init(
        physical: UInt64,
        used: UInt64,
        cached: UInt64,
        compressed: UInt64,
        swapUsed: UInt64,
        pressureFreePercent: Int?,
        pressureLevel: MemoryPressureLevel,
        capturedAt: Date = Date()
    ) {
        self.physical = physical
        self.used = used
        self.cached = cached
        self.compressed = compressed
        self.swapUsed = swapUsed
        self.pressureFreePercent = pressureFreePercent
        self.pressureLevel = pressureLevel
        self.capturedAt = capturedAt
    }

    /// 实时刷新只比较测量值，忽略采样时刻，避免每 2 秒无意义重绘。
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.physical == rhs.physical
            && lhs.used == rhs.used
            && lhs.cached == rhs.cached
            && lhs.compressed == rhs.compressed
            && lhs.swapUsed == rhs.swapUsed
            && lhs.pressureFreePercent == rhs.pressureFreePercent
            && lhs.pressureLevel == rhs.pressureLevel
    }

    /// 进度条用系统已用 / 物理内存，和活动监视器「内存已用」同一口径，不用 free%。
    public var usedFraction: Double {
        guard physical > 0 else { return 0 }
        return Double(used) / Double(physical)
    }

    public var usedPercent: Int {
        Int((usedFraction * 100).rounded())
    }
}

public struct ProcessMemoryInfo: Identifiable, Hashable, Sendable {
    public let pid: Int32
    public let userID: UInt32
    public let rssBytes: UInt64
    /// 活动监视器「内存」列（phys_footprint）。采集失败时为 0，界面回退到 RSS。
    public let footprintBytes: UInt64
    public let executablePath: String
    public let displayName: String
    /// 进程自己改过的名称。Electron 会写成带窗口或工作区的标题，用来区分同一个 App 的多个进程。
    public let processTitle: String
    /// 进程处于 SSTOP（SIGSTOP / 调试挂起）。冻结后列表仍保留，方便再点一次恢复。
    public let isStopped: Bool
    public let parentPID: Int32
    public let startTime: Date?
    /// 用户态加内核态，单位纳秒。百分比要和上一次采样做差，单次读数没有意义。
    public let cpuTimeNanoseconds: UInt64
    /// 占满一个核心为 100%。还没有第二次采样，或低于可见阈值时为空。
    public let cpuPercent: Double?
    /// 命令行工具（node / python / 带版本号的 CLI）的归属软件，便于判断内存是谁占的。
    public let attribution: ProcessAttribution?

    public var id: Int32 { pid }
    public var name: String {
        ProcessDisplayNameResolver.executableName(executablePath)
    }
    /// 超出 App / 可执行文件名的部分，用来区分同一个 App 的多个窗口。
    public var remark: String? {
        Self.remark(processTitle: processTitle, displayName: displayName, executableName: name)
    }
    /// 列表排序和占比使用的占用：优先 footprint，否则 RSS。
    public var memoryBytes: UInt64 {
        footprintBytes > 0 ? footprintBytes : rssBytes
    }
    public var applicationBundlePath: String? {
        ProcessApplicationResolver.applicationBundlePath(forExecutablePath: executablePath)
    }

    public init(
        pid: Int32,
        userID: UInt32,
        rssBytes: UInt64,
        executablePath: String,
        footprintBytes: UInt64 = 0,
        displayName: String? = nil,
        processTitle: String = "",
        isStopped: Bool = false,
        parentPID: Int32 = 0,
        startTime: Date? = nil,
        cpuTimeNanoseconds: UInt64 = 0,
        cpuPercent: Double? = nil,
        attribution: ProcessAttribution? = nil
    ) {
        self.pid = pid
        self.userID = userID
        self.rssBytes = rssBytes
        self.footprintBytes = footprintBytes
        self.executablePath = executablePath
        self.processTitle = processTitle
        self.isStopped = isStopped
        self.parentPID = parentPID
        self.startTime = startTime
        self.cpuTimeNanoseconds = cpuTimeNanoseconds
        self.cpuPercent = cpuPercent
        self.attribution = attribution
        let fallback = ProcessDisplayNameResolver.executableName(executablePath)
        if let displayName, !displayName.isEmpty {
            self.displayName = displayName
        } else {
            self.displayName = fallback
        }
    }

    public func settingCPUPercent(_ percent: Double?) -> ProcessMemoryInfo {
        ProcessMemoryInfo(
            pid: pid,
            userID: userID,
            rssBytes: rssBytes,
            executablePath: executablePath,
            footprintBytes: footprintBytes,
            displayName: displayName,
            processTitle: processTitle,
            isStopped: isStopped,
            parentPID: parentPID,
            startTime: startTime,
            cpuTimeNanoseconds: cpuTimeNanoseconds,
            cpuPercent: percent,
            attribution: attribution
        )
    }

    public func matches(_ query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        if String(pid).contains(needle) { return true }
        if displayName.localizedCaseInsensitiveContains(needle) { return true }
        if name.localizedCaseInsensitiveContains(needle) { return true }
        if executablePath.localizedCaseInsensitiveContains(needle) { return true }
        if !processTitle.isEmpty, processTitle.localizedCaseInsensitiveContains(needle) { return true }
        if let remark, remark.localizedCaseInsensitiveContains(needle) { return true }
        if let attribution = attribution,
           attribution.owner.localizedCaseInsensitiveContains(needle) { return true }
        if let detail = attribution?.detail, detail.localizedCaseInsensitiveContains(needle) { return true }
        if let bundle = applicationBundlePath, bundle.localizedCaseInsensitiveContains(needle) {
            return true
        }
        return false
    }

    public static func remark(processTitle: String, displayName: String, executableName: String) -> String? {
        let title = processTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !title.hasPrefix("/") else { return nil }

        let names = [executableName, displayName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for name in names {
            if title.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
                return nil
            }
            guard let range = title.range(of: name, options: [.caseInsensitive, .diacriticInsensitive]),
                  range.lowerBound == title.startIndex
            else { continue }
            let rest = title[range.upperBound...]
                .drop(while: { $0 == ":" || $0.isWhitespace })
            let trimmed = String(rest).trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return title
    }
}

public enum ProcessDisplayNameResolver {
    private static let cacheLock = NSLock()
    private static var cache: [String: String] = [:]
    private static var cacheOrder: [String] = []
    private static let maximumCachedNames = 1024

    public static func executableName(_ path: String) -> String {
        let component = URL(fileURLWithPath: path).lastPathComponent
        return component.isEmpty ? path : component
    }

    /// 给短二进制名补上 App 名称，避免 IDA 只显示 `ida`、搜索「IDA Professional」找不到。
    public static func displayName(executablePath: String) -> String {
        cacheLock.lock()
        if let cached = cache[executablePath] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let resolved = resolveDisplayName(executablePath: executablePath)
        cacheLock.lock()
        if cache[executablePath] == nil {
            if cache.count >= maximumCachedNames, !cacheOrder.isEmpty {
                let evictCount = max(1, maximumCachedNames / 8)
                for key in cacheOrder.prefix(evictCount) {
                    cache.removeValue(forKey: key)
                }
                cacheOrder.removeFirst(min(evictCount, cacheOrder.count))
            }
            cacheOrder.append(executablePath)
        }
        cache[executablePath] = resolved
        cacheLock.unlock()
        return resolved
    }

    private static func resolveDisplayName(executablePath: String) -> String {
        let fallback = executableName(executablePath)
        let bundles = ProcessApplicationResolver.applicationBundlePaths(forExecutablePath: executablePath)
        // 嵌套 Helper 用最外层宿主名（Cursor），窗口差异放在 processTitle 备注里。
        guard let bundlePath = bundles.first else { return fallback }

        let folderName = appFolderName(bundlePath)
        if let plistName = infoPlistName(bundlePath), !plistName.isEmpty {
            if plistName.compare(fallback, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame,
               let folderName {
                return folderName
            }
            return plistName
        }
        return folderName ?? fallback
    }

    public static func appFolderName(_ bundlePath: String) -> String? {
        let last = URL(fileURLWithPath: bundlePath).lastPathComponent
        guard last.lowercased().hasSuffix(".app"), last.count > 4 else { return nil }
        return String(last.dropLast(4))
    }

    public static func infoPlistName(_ bundlePath: String) -> String? {
        let url = URL(fileURLWithPath: bundlePath)
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist")
        guard let plist = NSDictionary(contentsOf: url) else { return nil }
        if let display = plist["CFBundleDisplayName"] as? String {
            let trimmed = display.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let name = plist["CFBundleName"] as? String {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }
}

public enum ProcessApplicationResolver {
    private static let cacheLock = NSLock()
    private static var cache: [String: [String]] = [:]
    private static var cacheOrder: [String] = []
    private static let maximumCachedPaths = 2048

    /// 返回可执行路径所属的最外层 .app。嵌套 Helper.app 会自然映射到宿主 App。
    public static func applicationBundlePath(forExecutablePath path: String) -> String? {
        applicationBundlePaths(forExecutablePath: path).first
    }

    /// 从外到内返回路径中的所有 .app bundle，供 UI 判断嵌套 Helper 是否应使用宿主图标。
    /// 进程列表每 2 秒重算分组与图标，路径解析结果按可执行路径缓存，避免反复 lstat。
    public static func applicationBundlePaths(forExecutablePath path: String) -> [String] {
        cacheLock.lock()
        if let cached = cache[path] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let resolved = resolveApplicationBundlePaths(forExecutablePath: path)
        cacheLock.lock()
        if cache[path] == nil {
            if cache.count >= maximumCachedPaths, !cacheOrder.isEmpty {
                let evictCount = max(1, maximumCachedPaths / 8)
                for key in cacheOrder.prefix(evictCount) {
                    cache.removeValue(forKey: key)
                }
                cacheOrder.removeFirst(min(evictCount, cacheOrder.count))
            }
            cacheOrder.append(path)
        }
        cache[path] = resolved
        cacheLock.unlock()
        return resolved
    }

    private static func resolveApplicationBundlePaths(forExecutablePath path: String) -> [String] {
        guard path.hasPrefix("/") else { return [] }
        let components = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        var candidate = URL(fileURLWithPath: "/", isDirectory: true)
        var bundles: [String] = []

        for component in components.dropFirst() {
            candidate.appendPathComponent(component)
            if component.lowercased().hasSuffix(".app"), component.count > 4 {
                bundles.append(candidate.standardizedFileURL.path)
            }
        }
        return bundles
    }
}

public struct ProcessIconCacheKey: Hashable, Sendable {
    public let pid: Int32
    public let bundlePath: String?

    public init(pid: Int32, bundlePath: String?) {
        self.pid = pid
        self.bundlePath = bundlePath.map {
            URL(fileURLWithPath: $0).standardizedFileURL.path
        }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs.bundlePath, rhs.bundlePath) {
        case let (.some(left), .some(right)):
            // 同一 App 的主进程与多个 Helper 共用一份图标。
            return left == right
        case (nil, nil):
            // 无法归属 App 时才按 PID 区分运行中的独立进程。
            return lhs.pid == rhs.pid
        default:
            return false
        }
    }

    public func hash(into hasher: inout Hasher) {
        if let bundlePath {
            hasher.combine(0)
            hasher.combine(bundlePath)
        } else {
            hasher.combine(1)
            hasher.combine(pid)
        }
    }
}

public struct ProcessSampleResult: Sendable, Equatable {
    public let text: String
    public let truncated: Bool

    public init(text: String, truncated: Bool) {
        self.text = text
        self.truncated = truncated
    }
}

public enum ProcessSignal: Equatable, Sendable {
    case terminate
    case kill
    /// 暂停执行，保留地址空间。macOS 随后可以压缩或换出不再活动的页。
    case suspend
    /// 从暂停处继续，对应 SIGCONT。
    case resume

    var rawValue: Int32 {
        switch self {
        case .terminate: return SIGTERM
        case .kill: return SIGKILL
        case .suspend: return SIGSTOP
        case .resume: return SIGCONT
        }
    }
}

public struct ProcessSignalBatch: Sendable, Equatable {
    public let sent: Int
    public let failure: String?

    public init(sent: Int, failure: String?) {
        self.sent = sent
        self.failure = failure
    }
}

public enum MemoryMaintenanceKind: Sendable, Equatable {
    case developerFileCacheBenchmark
}

public struct MemoryMaintenanceOperation: Sendable, Equatable {
    public let kind: MemoryMaintenanceKind
    public let title: String
    public let explanation: String
}

public enum MemoryServiceError: LocalizedError {
    case commandFailed(String)
    case invalidPID
    case protectedProcess(String)
    case permissionDenied
    case processNotFound
    case signalFailed(Int32)
    case purgeUnavailable
    case protectedFreeze(String)

    public var errorDescription: String? {
        switch self {
        case let .commandFailed(output): return L("memory.error.command-failed", output)
        case .invalidPID: return L("memory.error.invalid-pid")
        case let .protectedProcess(name): return L("memory.error.protected-process", name)
        case .permissionDenied: return L("memory.error.permission-denied")
        case .processNotFound: return L("memory.error.process-not-found")
        case let .signalFailed(code): return L("memory.error.signal-failed", code)
        case .purgeUnavailable: return L("memory.error.purge-unavailable")
        case let .protectedFreeze(name): return L("memory.error.protected-freeze", name)
        }
    }
}

public enum MemoryService {
    public static let purgeOperation = MemoryMaintenanceOperation(
        kind: .developerFileCacheBenchmark,
        title: L("memory.purge.title"),
        explanation: L("memory.purge.explanation")
    )

    public static let protectedProcessNames: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow",
        "opendirectoryd", "securityd", "taskgated", "runningboardd",
        "cfprefsd", "lsd", "distnoted", "secd",
        "Dock", "Finder", "WindowManager", "SystemUIServer",
        "ControlCenter", "pboard", "UserEventAgent"
    ]

    private struct FrozenProcessRecord: Hashable {
        let pid: Int32
        let startTime: Date?
        let executablePath: String
    }

    private static let frozenLedgerLock = NSLock()
    private static var frozenLedger: [Int32: FrozenProcessRecord] = [:]

    /// 供测试检查当前已记录的冻结进程 PID。
    static var frozenProcessIDs: Set<Int32> {
        frozenLedgerLock.lock()
        defer { frozenLedgerLock.unlock() }
        return Set(frozenLedger.keys)
    }

    /// 恢复本服务冻结过的所有仍在运行且身份一致的进程，供退出钩子或调用方清理。
    public static func resumeAllFrozen() {
        frozenLedgerLock.lock()
        let records = Array(frozenLedger.values)
        frozenLedger.removeAll()
        frozenLedgerLock.unlock()

        for record in records {
            guard let liveInfo = processBSDInfo(pid: record.pid) else { continue }
            guard isStoppedBSDStatus(liveInfo.pbi_status) else { continue }
            let liveStart = startDate(liveInfo)
            if let expectedStart = record.startTime {
                guard let liveStart, abs(liveStart.timeIntervalSince(expectedStart)) <= 0.001 else {
                    continue
                }
            }
            if !record.executablePath.isEmpty {
                let livePath = processExecutablePath(pid: record.pid)
                let liveShort = shortName(liveInfo)
                guard matchesExecutable(
                    expectedPath: record.executablePath,
                    expectedName: ProcessDisplayNameResolver.executableName(record.executablePath),
                    livePath: livePath,
                    liveShortName: liveShort
                ) else {
                    continue
                }
            }
            _ = Darwin.kill(record.pid, SIGCONT)
        }
    }

    public static func snapshot() throws -> MemorySnapshot {
        guard let parsed = hostVMStatistics() else {
            throw MemoryServiceError.commandFailed("host_statistics64")
        }

        let physical = ProcessInfo.processInfo.physicalMemory
        let pageSize = parsed.pageSize
        let compressedPages = parsed.pages["Pages occupied by compressor"] ?? 0
        let statusLevel = memoryStatusPressureLevel()

        return MemorySnapshot(
            physical: physical,
            used: min(physical, usedBytes(pages: parsed.pages, pageSize: pageSize)),
            cached: cachedFilesBytes(pages: parsed.pages, pageSize: pageSize),
            compressed: compressedPages * pageSize,
            swapUsed: swapUsedBytes(),
            pressureFreePercent: nil,
            pressureLevel: pressureLevel(statusLevel: statusLevel)
        )
    }

    /// `host_statistics64` 直读，键名与 `vm_stat` 一致，给 `usedBytes` 复用。
    /// 仪表盘启动绝不能再走 `Shell.run`：`waitUntilExit` 会在主线程重入 runloop。
    public static func hostVMStatistics() -> (pageSize: UInt64, pages: [String: UInt64])? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let kr = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(host, HOST_VM_INFO64, rebound, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let pageSize = UInt64(vm_page_size)
        let pages: [String: UInt64] = [
            "Pages free": UInt64(info.free_count),
            "Pages active": UInt64(info.active_count),
            "Pages inactive": UInt64(info.inactive_count),
            "Pages speculative": UInt64(info.speculative_count),
            "Pages wired down": UInt64(info.wire_count),
            "Pages purgeable": UInt64(info.purgeable_count),
            "File-backed pages": UInt64(info.external_page_count),
            "Anonymous pages": UInt64(info.internal_page_count),
            "Pages occupied by compressor": UInt64(info.compressor_page_count)
        ]
        return (pageSize, pages)
    }

    /// `vm.swapusage` 的二进制结构，避免再 spawn `sysctl`。
    public static func swapUsedBytes() -> UInt64 {
        var usage = XSWUsage()
        var size = MemoryLayout<XSWUsage>.size
        let status = sysctlbyname("vm.swapusage", &usage, &size, nil, 0)
        return status == 0 ? usage.used : 0
    }

    /// 活动监视器口径的“已用内存”：App 匿名内存（扣除可随时回收的 purgeable）+ 联动 + 压缩。
    ///
    /// 不能用“物理内存 − 空闲页”估算：macOS 会把几乎所有未用内存拿去做文件缓存，
    /// 空闲页常年接近 0，那样算出的“已用”永远接近 100%，看起来像内存占用异常。
    public static func usedBytes(pages: [String: UInt64], pageSize: UInt64) -> UInt64 {
        let anonymous = pages["Anonymous pages"] ?? 0
        let purgeable = pages["Pages purgeable"] ?? 0
        let wired = pages["Pages wired down"] ?? 0
        let compressed = pages["Pages occupied by compressor"] ?? 0
        // purgeable 统计可能包含文件页，理论上可大于匿名页，做饱和减法。
        let appPages = anonymous > purgeable ? anonymous - purgeable : 0
        return (appPages + wired + compressed) * pageSize
    }

    /// 活动监视器「已缓存文件」：只计文件页。可清除页已从匿名内存里扣过，再加进来会重复计算。
    public static func cachedFilesBytes(pages: [String: UInt64], pageSize: UInt64) -> UInt64 {
        (pages["File-backed pages"] ?? 0) * pageSize
    }

    public static func processes(currentUserOnly: Bool = true) throws -> [ProcessMemoryInfo] {
        let currentUID = currentUserOnly ? getuid() : nil
        var listed: [ProcessMemoryInfo] = []
        for pid in try listProcessIDs() {
            guard let info = processBSDInfo(pid: pid) else { continue }
            if let currentUID, info.pbi_uid != currentUID { continue }
            let short = shortName(info)
            let path = processExecutablePath(pid: pid) ?? ""
            let executable = path.isEmpty ? short : path
            guard !executable.isEmpty else { continue }
            let resource = processResourceSample(pid: pid)
            let footprint = resource?.footprint ?? 0
            // 仅在 footprint 为 0 时回退读取 RSS，避免每个进程多余一次 PROC_PIDTASKINFO 系统调用。
            let rss = footprint > 0 ? 0 : residentBytes(pid: pid)
            let memory = footprint > 0 ? footprint : rss
            let stopped = isStoppedBSDStatus(info.pbi_status)
            // 冻结成功后 footprint 可能降到 0，仍要留在列表里，否则无法恢复。
            guard shouldListProcess(memoryBytes: memory, isStopped: stopped) else { continue }
            let executableName = ProcessDisplayNameResolver.executableName(executable)
            let wantsTitle = ProcessArguments.shouldReadCommandTitle(executablePath: executable, shortName: short)
            let wantsAttribution = ProcessAttributionResolver.requiresArguments(
                executablePath: executable,
                executableName: executableName
            )
            let arguments = (wantsTitle || wantsAttribution) ? ProcessArguments.read(pid: pid) : nil
            let attribution = ProcessAttributionResolver.resolve(
                executablePath: executable,
                executableName: executableName,
                arguments: arguments
            )
            listed.append(ProcessMemoryInfo(
                pid: pid,
                userID: info.pbi_uid,
                rssBytes: rss,
                executablePath: executable,
                footprintBytes: footprint,
                displayName: ProcessDisplayNameResolver.displayName(executablePath: executable),
                processTitle: ProcessArguments.listTitle(
                    executablePath: executable,
                    shortName: short,
                    arguments: arguments
                ),
                isStopped: stopped,
                parentPID: Int32(bitPattern: info.pbi_ppid),
                startTime: startDate(info),
                cpuTimeNanoseconds: resource?.cpuNanoseconds ?? 0,
                attribution: attribution
            ))
        }
        return listed.sorted(by: Self.isHigherMemoryUsage)
    }

    /// 采样约 3 秒调用栈。需要管理员的 spindump 不在这里。
    public static func sample(pid: Int32, processName: String, seconds: Int = 3) throws -> ProcessSampleResult {
        try runSample(pid: pid, processName: processName, seconds: seconds, holder: nil)
    }

    /// 异步采样并在 Swift Task 取消时主动终止 `/usr/bin/sample` 子进程。
    public static func sampleAsync(
        pid: Int32,
        processName: String,
        seconds: Int = 3
    ) async throws -> ProcessSampleResult {
        try Task.checkCancellation()
        let holder = SampleProcessHolder()
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                try runSample(pid: pid, processName: processName, seconds: seconds, holder: holder)
            }.value
        } onCancel: {
            holder.cancel()
        }
    }

    private final class SampleProcessHolder: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func register(_ process: Process) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if cancelled { return false }
            self.process = process
            return true
        }

        func clear() {
            lock.lock()
            process = nil
            lock.unlock()
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let running = process
            lock.unlock()
            guard let running, running.isRunning else { return }
            running.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let pid = (self.process === running && running.isRunning) ? running.processIdentifier : 0
                self.lock.unlock()
                if pid > 1 {
                    _ = Darwin.kill(pid, SIGKILL)
                }
            }
        }
    }

    private final class DataBox: @unchecked Sendable {
        var data = Data()
    }

    private static func runSample(
        pid: Int32,
        processName: String,
        seconds: Int,
        holder: SampleProcessHolder?
    ) throws -> ProcessSampleResult {
        try validatePID(pid, processName: processName)
        guard (1...10).contains(seconds) else { throw MemoryServiceError.invalidPID }
        guard let info = processBSDInfo(pid: pid) else {
            if errno == EPERM { throw MemoryServiceError.permissionDenied }
            throw MemoryServiceError.processNotFound
        }
        guard !isStoppedBSDStatus(info.pbi_status) else {
            throw MemoryServiceError.commandFailed("\(processName) (SSTOP)")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        process.arguments = [String(pid), String(seconds)]
        process.environment = Shell.sanitizedEnvironment()

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            exited.signal()
        }

        if let holder, !holder.register(process) {
            try? stdoutPipe.fileHandleForReading.close()
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForWriting.close()
            throw CancellationError()
        }

        do {
            try process.run()
        } catch {
            holder?.clear()
            try? stdoutPipe.fileHandleForReading.close()
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForWriting.close()
            throw MemoryServiceError.commandFailed(error.localizedDescription)
        }
        if holder?.isCancelled == true {
            holder?.cancel()
        }

        let stdoutBox = DataBox()
        let stderrBox = DataBox()
        let group = DispatchGroup()
        let ioQueue = DispatchQueue(label: "memory.sample.io", attributes: .concurrent)

        group.enter()
        ioQueue.async {
            defer {
                try? stdoutPipe.fileHandleForReading.close()
                group.leave()
            }
            stdoutBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        }
        group.enter()
        ioQueue.async {
            defer {
                try? stderrPipe.fileHandleForReading.close()
                group.leave()
            }
            stderrBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        }

        let timeout = TimeInterval(seconds) + 12.0
        let waitResult = exited.wait(timeout: .now() + timeout)
        if waitResult == .timedOut {
            if process.isRunning {
                process.terminate()
                if exited.wait(timeout: .now() + 0.5) == .timedOut, process.isRunning {
                    let childPID = process.processIdentifier
                    if childPID > 1 {
                        _ = Darwin.kill(childPID, SIGKILL)
                    }
                }
            }
            process.waitUntilExit()
            holder?.clear()
            group.wait()
            if holder?.isCancelled == true { throw CancellationError() }
            throw MemoryServiceError.commandFailed("sample timed out")
        }

        process.waitUntilExit()
        holder?.clear()
        group.wait()
        if holder?.isCancelled == true { throw CancellationError() }

        let stdout = String(decoding: stdoutBox.data, as: UTF8.self)
        let stderr = String(decoding: stderrBox.data, as: UTF8.self)
        let result = CommandResult(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
        guard result.succeeded else { throw MemoryServiceError.commandFailed(result.combinedOutput) }
        let text = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw MemoryServiceError.commandFailed(result.stderr) }
        let limit = 400_000
        if text.count > limit {
            let end = text.index(text.startIndex, offsetBy: limit)
            return ProcessSampleResult(text: String(text[..<end]), truncated: true)
        }
        return ProcessSampleResult(text: text, truncated: false)
    }

    /// 活动监视器「内存」列：phys_footprint，包含压缩和仍记在该进程头上的换出页。
    /// 不能用 RSS：大工具（IDA / Xcode）被压缩后 RSS 会掉到几十 MB，列表里就像“没开”。
    public static func processMemoryFootprint(pid: Int32) -> UInt64? {
        processResourceSample(pid: pid)?.footprint
    }

    public static func isHigherMemoryUsage(_ lhs: ProcessMemoryInfo, _ rhs: ProcessMemoryInfo) -> Bool {
        if lhs.memoryBytes == rhs.memoryBytes { return lhs.pid < rhs.pid }
        return lhs.memoryBytes > rhs.memoryBytes
    }

    public static func parseVMStat(_ text: String) -> (pageSize: UInt64, pages: [String: UInt64]) {
        // 兜底用本机运行时页大小(Apple Silicon 16K、Intel 4K),不写死某一种架构的常量。
        var pageSize = UInt64(vm_page_size)
        if let range = text.range(of: #"page size of \d+ bytes"#, options: .regularExpression) {
            let digits = text[range].filter(\.isNumber)
            pageSize = UInt64(digits) ?? pageSize
        }

        var pages: [String: UInt64] = [:]
        for rawLine in text.split(separator: "\n") {
            guard let colon = rawLine.firstIndex(of: ":") else { continue }
            let key = rawLine[..<colon].trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let value = rawLine[rawLine.index(after: colon)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if let count = UInt64(value) { pages[key] = count }
        }
        return (pageSize, pages)
    }

    public static func parseSwapUsage(_ text: String) -> UInt64 {
        guard let range = text.range(of: #"used = [0-9.]+[KMGTP]"#, options: .regularExpression) else {
            return 0
        }
        let token = text[range].replacingOccurrences(of: "used = ", with: "")
        return bytes(fromUnitString: token)
    }

    public static func parsePressureFreePercent(_ text: String) -> Int? {
        guard let range = text.range(of: #"free percentage:\s*\d+%"#, options: .regularExpression) else {
            return nil
        }
        return Int(text[range].filter(\.isNumber))
    }

    /// 活动监视器压力图同源：`kern.memorystatus_vm_pressure_level`。
    /// 0 正常，1 偏高，2 紧急，4 严重。不能用 memory_pressure -Q 的 free%。
    public static func memoryStatusPressureLevel() -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let status = sysctlbyname("kern.memorystatus_vm_pressure_level", &value, &size, nil, 0)
        return status == 0 ? Int(value) : nil
    }

    public static func pressureLevel(statusLevel: Int?) -> MemoryPressureLevel {
        guard let statusLevel else { return .unknown }
        switch statusLevel {
        case 0: return .healthy
        case 1: return .warning
        case 2, 3, 4: return .critical
        default: return statusLevel > 0 ? .critical : .unknown
        }
    }

    public static func parsePS(_ text: String, currentUserID: uid_t?) -> [ProcessMemoryInfo] {
        text.split(separator: "\n").compactMap { rawLine in
            let columns = rawLine.split(maxSplits: 3, omittingEmptySubsequences: true) {
                $0.isWhitespace
            }
            guard columns.count == 4,
                  let pid = Int32(columns[0]),
                  let uid = UInt32(columns[1]),
                  let rssKB = UInt64(columns[2]),
                  pid > 1,
                  currentUserID == nil || uid == currentUserID
            else { return nil }
            let path = String(columns[3]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { return nil }
            return ProcessMemoryInfo(
                pid: pid,
                userID: uid,
                rssBytes: rssKB * 1024,
                executablePath: path,
                processTitle: path
            )
        }
        .sorted(by: isHigherMemoryUsage)
    }

    public static func validatePID(
        _ pid: Int32,
        processName: String,
        ownPID: Int32 = ProcessInfo.processInfo.processIdentifier
    ) throws {
        guard pid > 1 else { throw MemoryServiceError.invalidPID }
        if pid == ownPID { throw MemoryServiceError.protectedProcess(L("memory.process.self")) }
        if protectedProcessNames.contains(processName) {
            throw MemoryServiceError.protectedProcess(processName)
        }
    }

    /// 内存为 0 的普通进程不进列表；已冻结的要留下，方便再次点击恢复。
    public static func shouldListProcess(memoryBytes: UInt64, isStopped: Bool) -> Bool {
        memoryBytes > 0 || isStopped
    }

    /// `proc_bsdinfo.pbi_status == SSTOP`。活动监视器里显示为已暂停的进程也算。
    public static func isStoppedBSDStatus(_ status: UInt32) -> Bool {
        status == UInt32(SSTOP)
    }

    static func processBSDInfo(pid: Int32) -> proc_bsdinfo? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        errno = 0
        let written = withUnsafeMutablePointer(to: &info) { pointer in
            proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, pointer, size)
        }
        guard written > 0 else { return nil }
        return info
    }

    static func processBSDStatus(pid: Int32) -> UInt32? {
        processBSDInfo(pid: pid)?.pbi_status
    }

    static func listProcessIDs() throws -> [Int32] {
        // proc_listallpids 返回的是 PID 数量（不是字节数），第二参数才传入字节容量。
        let needed = proc_listallpids(nil, 0)
        if needed < 0 { throw MemoryServiceError.commandFailed("proc_listallpids") }
        guard needed > 0 else { return [] }
        let stride = MemoryLayout<pid_t>.stride
        var count = Int(needed) + 64
        for attempt in 0..<2 {
            var buffer = [pid_t](repeating: 0, count: count)
            let written = proc_listallpids(&buffer, Int32(clamping: buffer.count * stride))
            if written < 0 { throw MemoryServiceError.commandFailed("proc_listallpids") }
            guard written > 0 else { return [] }
            let filled = min(buffer.count, Int(written))
            if filled < buffer.count || attempt == 1 {
                return buffer.prefix(filled).filter { $0 > 1 }
            }
            count = max(buffer.count * 2, buffer.count + 256)
        }
        return []
    }

    private static func shortName(_ info: proc_bsdinfo) -> String {
        let registered = cStringField(info.pbi_name)
        if !registered.isEmpty { return registered }
        return cStringField(info.pbi_comm)
    }

    private static func startDate(_ info: proc_bsdinfo) -> Date? {
        guard info.pbi_start_tvsec > 0 else { return nil }
        let seconds = TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000
        return Date(timeIntervalSince1970: seconds)
    }

    private static func cStringField<T>(_ value: T) -> String {
        withUnsafeBytes(of: value) { raw in
            let bytes = raw.prefix { $0 != 0 }
            guard !bytes.isEmpty else { return "" }
            return String(bytes: bytes, encoding: .utf8) ?? ""
        }
    }

    private struct ProcessResourceSample {
        var footprint: UInt64
        var cpuNanoseconds: UInt64
    }

    private static let machTimebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        if info.denom == 0 {
            info.numer = 1
            info.denom = 1
        }
        return info
    }()

    /// 将 Mach absolute time ticks 换算为纳秒（Apple Silicon 上为 125/3 ns/tick，而非 1:1）。
    static func machTicksToNanoseconds(_ ticks: UInt64, numer: UInt32 = machTimebase.numer, denom: UInt32 = machTimebase.denom) -> UInt64 {
        guard ticks > 0 else { return 0 }
        let n = UInt64(numer)
        let d = UInt64(max(1, denom))
        if n == d { return ticks }
        let (product, overflow) = ticks.multipliedReportingOverflow(by: n)
        if !overflow {
            return product / d
        }
        let quotient = ticks / d
        let remainder = ticks % d
        let (qScaled, qOverflow) = quotient.multipliedReportingOverflow(by: n)
        if qOverflow { return UInt64.max }
        let rScaled = (remainder &* n) / d
        let (total, sumOverflow) = qScaled.addingReportingOverflow(rScaled)
        return sumOverflow ? UInt64.max : total
    }

    private static func processResourceSample(pid: Int32) -> ProcessResourceSample? {
        guard pid > 0 else { return nil }
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer -> Int32 in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, Int32(RUSAGE_INFO_V4), rebound)
            }
        }
        guard status == 0 else { return nil }
        let (sum, overflow) = info.ri_user_time.addingReportingOverflow(info.ri_system_time)
        let ticks = overflow ? UInt64.max : sum
        return ProcessResourceSample(
            footprint: info.ri_phys_footprint,
            cpuNanoseconds: machTicksToNanoseconds(ticks)
        )
    }

    private static func residentBytes(pid: Int32) -> UInt64 {
        guard pid > 0 else { return 0 }
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        let written = withUnsafeMutablePointer(to: &info) { pointer in
            proc_pidinfo(pid, PROC_PIDTASKINFO, 0, pointer, size)
        }
        guard written > 0 else { return 0 }
        return info.pti_resident_size
    }

    public static func processIsStopped(pid: Int32) -> Bool {
        guard let status = processBSDStatus(pid: pid) else { return false }
        return isStoppedBSDStatus(status)
    }

    /// 最外层 .app 相同的进程，以及该 App 启动的命令行子进程（如 Orca 拉起的 node / grok）算同一个应用。
    /// 没有 .app 归属的进程只动选中的那一个。
    public static func applicationGroup(
        for process: ProcessMemoryInfo,
        among processes: [ProcessMemoryInfo]
    ) -> [ProcessMemoryInfo] {
        guard let bundle = process.applicationBundlePath else { return [process] }
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let mainByBundle = ProcessLineage.mainProcessesByBundle(processes)
        let group = processes.filter { item in
            if item.applicationBundlePath == bundle { return true }
            guard item.applicationBundlePath == nil else { return false }
            let owningApp = ProcessLineage.owningApplication(
                for: item,
                byPID: byPID,
                mainByBundle: mainByBundle
            )
            return owningApp?.applicationBundlePath == bundle
        }
        return group.isEmpty ? [process] : group
    }

    /// 可执行文件直接属于最外层 .app 时视为主进程；嵌套 Helper.app 不是。
    public static func isApplicationMainProcess(_ process: ProcessMemoryInfo) -> Bool {
        let bundles = ProcessApplicationResolver.applicationBundlePaths(forExecutablePath: process.executablePath)
        guard let outer = bundles.first, let inner = bundles.last else { return true }
        return outer == inner
    }

    public static func isOwnApplication(
        _ process: ProcessMemoryInfo,
        ownPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        ownExecutablePath: String? = nil
    ) -> Bool {
        if process.pid == ownPID { return true }
        guard let ownExecutablePath,
              let ownBundle = ProcessApplicationResolver.applicationBundlePath(forExecutablePath: ownExecutablePath),
              let bundle = process.applicationBundlePath
        else { return false }
        return ownBundle == bundle
    }

    /// 冻结 / 恢复的目标：同一应用的主进程和辅助进程。
    /// 暂停时主进程在前，避免它再拉起逃过冻结的子进程；恢复时辅助进程在前。
    public static func suspensionTargets(
        for process: ProcessMemoryInfo,
        among processes: [ProcessMemoryInfo],
        action: ProcessSignal,
        ownPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        ownExecutablePath: String? = nil
    ) throws -> [ProcessMemoryInfo] {
        guard action == .suspend || action == .resume else { return [process] }
        let ownPath = ownExecutablePath ?? processExecutablePath(pid: ownPID)
        if isOwnApplication(process, ownPID: ownPID, ownExecutablePath: ownPath) {
            throw MemoryServiceError.protectedFreeze(L("memory.process.self"))
        }
        var allowed: [ProcessMemoryInfo] = []
        for item in applicationGroup(for: process, among: processes) {
            if isOwnApplication(item, ownPID: ownPID, ownExecutablePath: ownPath) { continue }
            do {
                try validatePID(item.pid, processName: item.name, ownPID: ownPID)
                allowed.append(item)
            } catch {
                if item.pid == process.pid {
                    throw MemoryServiceError.protectedFreeze(item.displayName)
                }
            }
        }
        guard !allowed.isEmpty else {
            throw MemoryServiceError.protectedFreeze(process.displayName)
        }
        return orderedForSignal(allowed, action: action)
    }

    static func orderedForSignal(
        _ processes: [ProcessMemoryInfo],
        action: ProcessSignal
    ) -> [ProcessMemoryInfo] {
        let ordered = processes.sorted { lhs, rhs in
            let lhsMain = isApplicationMainProcess(lhs)
            let rhsMain = isApplicationMainProcess(rhs)
            if lhsMain != rhsMain { return lhsMain }
            return lhs.pid < rhs.pid
        }
        return action == .resume ? Array(ordered.reversed()) : ordered
    }

    /// 已暂停的进程收不到 SIGTERM，要先 SIGCONT。SIGKILL 对暂停进程仍然有效。
    static func signalCodes(_ signal: ProcessSignal, isStopped: Bool) -> [Int32] {
        if signal == .terminate, isStopped {
            return [SIGCONT, signal.rawValue]
        }
        return [signal.rawValue]
    }

    static func matchesProcessIdentity(
        target: ProcessMemoryInfo,
        liveStartTime: Date?,
        liveExecutablePath: String?,
        liveShortName: String
    ) -> Bool {
        if let expectedStart = target.startTime {
            guard let liveStartTime,
                  abs(liveStartTime.timeIntervalSince(expectedStart)) <= 0.001
            else {
                return false
            }
        }
        return matchesExecutable(
            expectedPath: target.executablePath,
            expectedName: target.name,
            livePath: liveExecutablePath,
            liveShortName: liveShortName
        )
    }

    private static func matchesExecutable(
        expectedPath: String,
        expectedName: String,
        livePath: String?,
        liveShortName: String
    ) -> Bool {
        guard !expectedPath.isEmpty else { return true }
        if let livePath, !livePath.isEmpty {
            if expectedPath.hasPrefix("/") {
                if livePath == expectedPath { return true }
                let resolvedLive = URL(fileURLWithPath: livePath).resolvingSymlinksInPath().path
                let resolvedExpected = URL(fileURLWithPath: expectedPath).resolvingSymlinksInPath().path
                return resolvedLive == resolvedExpected
            }
            let liveName = ProcessDisplayNameResolver.executableName(livePath)
            return liveName == expectedName || liveShortName == expectedPath
        }
        if !liveShortName.isEmpty {
            return expectedName == liveShortName || expectedName.hasPrefix(liveShortName)
        }
        return true
    }

    public static func send(_ signal: ProcessSignal, to process: ProcessMemoryInfo) throws {
        try validatePID(process.pid, processName: process.name)
        guard let liveInfo = processBSDInfo(pid: process.pid) else {
            let lookupErrno = errno
            if signal != .suspend {
                frozenLedgerLock.lock()
                frozenLedger.removeValue(forKey: process.pid)
                frozenLedgerLock.unlock()
            }
            if lookupErrno == EPERM { throw MemoryServiceError.permissionDenied }
            throw MemoryServiceError.processNotFound
        }
        let liveShort = shortName(liveInfo)
        if protectedProcessNames.contains(liveShort) {
            throw MemoryServiceError.protectedProcess(liveShort)
        }
        let livePath = processExecutablePath(pid: process.pid)
        let liveStart = startDate(liveInfo)
        guard matchesProcessIdentity(
            target: process,
            liveStartTime: liveStart,
            liveExecutablePath: livePath,
            liveShortName: liveShort
        ) else {
            if signal != .suspend {
                frozenLedgerLock.lock()
                frozenLedger.removeValue(forKey: process.pid)
                frozenLedgerLock.unlock()
            }
            throw MemoryServiceError.processNotFound
        }

        let stopped = signal == .terminate && isStoppedBSDStatus(liveInfo.pbi_status)
        for code in signalCodes(signal, isStopped: stopped) {
            guard Darwin.kill(process.pid, code) == 0 else {
                switch errno {
                case EPERM: throw MemoryServiceError.permissionDenied
                case ESRCH: throw MemoryServiceError.processNotFound
                default: throw MemoryServiceError.signalFailed(errno)
                }
            }
        }

        frozenLedgerLock.lock()
        if signal == .suspend {
            let recordedPath = (livePath?.isEmpty == false) ? livePath! : process.executablePath
            frozenLedger[process.pid] = FrozenProcessRecord(
                pid: process.pid,
                startTime: liveStart ?? process.startTime,
                executablePath: recordedPath
            )
        } else {
            frozenLedger.removeValue(forKey: process.pid)
        }
        frozenLedgerLock.unlock()
    }

    public static func send(_ signal: ProcessSignal, to processes: [ProcessMemoryInfo]) -> ProcessSignalBatch {
        var sent = 0
        var failure: String?
        for process in processes {
            do {
                try send(signal, to: process)
                sent += 1
            } catch {
                if failure == nil { failure = error.localizedDescription }
            }
        }
        return ProcessSignalBatch(sent: sent, failure: failure)
    }

    public static var purgeAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: "/usr/bin/purge")
    }

    public static func purgeFileCache() throws -> CommandResult {
        guard purgeAvailable else { throw MemoryServiceError.purgeUnavailable }
        let result = try AdminRunner.run(executable: "/usr/bin/purge")
        guard result.succeeded else { throw MemoryServiceError.commandFailed(result.combinedOutput) }
        return result
    }

    public static func formatBytes(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
    }

    /// proc_pidpath 可能因进程退出或权限不足失败；这种情况静默使用 ps 提供的安全回退路径。
    public static func processExecutablePath(pid: Int32) -> String? {
        guard pid > 0 else { return nil }
        // PROC_PIDPATHINFO_MAXSIZE 是 4 * MAXPATHLEN，但该 C 宏不能直接导入 Swift。
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func bytes(fromUnitString text: String) -> UInt64 {
        guard let suffix = text.last else { return 0 }
        let number = Double(text.dropLast()) ?? 0
        let multiplier: Double
        switch suffix {
        case "K": multiplier = 1_024
        case "M": multiplier = 1_024 * 1_024
        case "G": multiplier = 1_024 * 1_024 * 1_024
        case "T": multiplier = 1_024 * 1_024 * 1_024 * 1_024
        case "P": multiplier = 1_024 * 1_024 * 1_024 * 1_024 * 1_024
        default: return UInt64(number)
        }
        return UInt64(max(0, number * multiplier))
    }
}

/// `sys/sysctl.h` 的 `xsw_usage`，Darwin 模块不一定导出这个结构体。
private struct XSWUsage {
    var total: UInt64 = 0
    var avail: UInt64 = 0
    var used: UInt64 = 0
    var pagesize: UInt32 = 0
    var encrypted: Int32 = 0
}
