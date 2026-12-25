import Darwin
import Foundation
#if canImport(AppKit)
import AppKit
#endif

public enum LaunchItemScope: String, CaseIterable, Identifiable, Sendable {
    case userAgent
    case globalAgent
    case systemDaemon

    public var id: String { rawValue }

    public var title: String {
        L("launchitems.scope.\(rawValue)")
    }

    public var plainDescription: String {
        L("launchitems.scopePlain.\(rawValue)")
    }

    public var requiresAdminToToggle: Bool {
        self == .systemDaemon
    }

    public var canMoveToTrash: Bool {
        self == .userAgent
    }
}

public enum LaunchItemKind: String, CaseIterable, Identifiable, Sendable {
    case appHelper
    case updater
    case backgroundService
    case scheduledScript
    case networkService
    case systemTool

    public var id: String { rawValue }

    public var title: String {
        L("launchitems.kind.\(rawValue)")
    }

    public var symbolName: String {
        switch self {
        case .appHelper: return "app.badge.checkmark.fill"
        case .updater: return "arrow.triangle.2.circlepath.circle.fill"
        case .backgroundService: return "server.rack"
        case .scheduledScript: return "terminal.fill"
        case .networkService: return "network"
        case .systemTool: return "wrench.and.screwdriver.fill"
        }
    }
}

public enum LaunchItemTrigger: String, CaseIterable, Identifiable, Sendable {
    case alwaysOn
    case atLogin
    case scheduled
    case onDemand
    case manual

    public var id: String { rawValue }

    public var shortTitle: String {
        L("launchitems.trigger.\(rawValue)")
    }
}

public struct LaunchItemEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let scope: LaunchItemScope
    public let plistURL: URL
    public let programPath: String?
    public let programArguments: [String]
    public let runAtLoad: Bool
    public let keepAlive: Bool
    public let isEnabled: Bool
    public let runningPID: Int32?
    public let isOrphan: Bool
    public let owningAppURL: URL?

    // 扩展元信息（全部带默认值，保持对外构造兼容）
    public let plistComment: String?
    public let associatedBundleIDs: [String]
    public let startIntervalSeconds: Int?
    public let calendarScheduleCount: Int
    public let calendarScheduleLabel: String?
    public let hasMachOrSocket: Bool
    public let logPath: String?
    public let owningAppName: String?

    public init(
        label: String,
        scope: LaunchItemScope,
        plistURL: URL,
        programPath: String?,
        programArguments: [String],
        runAtLoad: Bool,
        keepAlive: Bool,
        isEnabled: Bool,
        runningPID: Int32?,
        isOrphan: Bool,
        owningAppURL: URL?,
        plistComment: String? = nil,
        associatedBundleIDs: [String] = [],
        startIntervalSeconds: Int? = nil,
        calendarScheduleCount: Int = 0,
        calendarScheduleLabel: String? = nil,
        hasMachOrSocket: Bool = false,
        logPath: String? = nil,
        owningAppName: String? = nil
    ) {
        self.id = plistURL.standardizedFileURL.path
        self.label = label
        self.scope = scope
        self.plistURL = plistURL
        self.programPath = programPath
        self.programArguments = programArguments
        self.runAtLoad = runAtLoad
        self.keepAlive = keepAlive
        self.isEnabled = isEnabled
        self.runningPID = runningPID
        self.isOrphan = isOrphan
        self.owningAppURL = owningAppURL
        self.plistComment = plistComment
        self.associatedBundleIDs = associatedBundleIDs
        self.startIntervalSeconds = startIntervalSeconds
        self.calendarScheduleCount = calendarScheduleCount
        self.calendarScheduleLabel = calendarScheduleLabel
        self.hasMachOrSocket = hasMachOrSocket
        self.logPath = logPath
        self.owningAppName = owningAppName
    }

    public var isRunning: Bool {
        runningPID != nil
    }

    public var hasSchedule: Bool {
        startIntervalSeconds != nil || calendarScheduleCount > 0
    }

    public var trigger: LaunchItemTrigger {
        if hasSchedule {
            return .scheduled
        }
        if runAtLoad && keepAlive {
            return .alwaysOn
        }
        if runAtLoad || keepAlive {
            return .atLogin
        }
        if hasMachOrSocket {
            return .onDemand
        }
        return .manual
    }

    /// 会自动在开机/定时启动或当前正在运行，属于用户最关心的自启项。
    public var runsAutomatically: Bool {
        switch trigger {
        case .alwaysOn, .atLogin, .scheduled:
            return true
        case .onDemand, .manual:
            return isRunning
        }
    }

    /// 仅按需唤醒且当前未运行，平时不会拖慢开机。
    public var isOnDemandOnly: Bool {
        trigger == .onDemand && !isRunning && !isOrphan
    }

    public var displayCommand: String {
        if !programArguments.isEmpty {
            return programArguments.joined(separator: " ")
        }
        return programPath ?? plistURL.lastPathComponent
    }

    public var presentation: LaunchItemPresentation {
        LaunchItemsService.describe(self)
    }
}

/// 面向普通用户的可读摘要：把反域名和晦涩参数翻译成人话。
public struct LaunchItemPresentation: Hashable, Sendable {
    public let title: String
    public let summary: String
    public let kind: LaunchItemKind
    public let scheduleBadge: String
    public let triggerDetail: String
    public let disableAdvice: String
    public let sourceName: String?

    public init(
        title: String,
        summary: String,
        kind: LaunchItemKind,
        scheduleBadge: String,
        triggerDetail: String,
        disableAdvice: String,
        sourceName: String?
    ) {
        self.title = title
        self.summary = summary
        self.kind = kind
        self.scheduleBadge = scheduleBadge
        self.triggerDetail = triggerDetail
        self.disableAdvice = disableAdvice
        self.sourceName = sourceName
    }
}

public enum LaunchItemError: LocalizedError, Equatable {
    case protectedLocation
    case symbolicLink
    case missingFile
    case cancelled
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .protectedLocation: return L("launchitems.error.protected")
        case .symbolicLink: return L("launchitems.error.symlink")
        case .missingFile: return L("launchitems.error.missing")
        case .cancelled: return L("cleanup.message.cancelled-before-start")
        case let .commandFailed(msg): return msg
        }
    }
}

/// 扫描并管理用户与第三方 LaunchAgents / LaunchDaemons，绝不触碰 `/System/Library/`。
public enum LaunchItemsService {

    public struct InstalledAppRecord: Hashable, Sendable {
        public let url: URL
        public let bundleID: String?
        public let displayName: String
        public let folderName: String

        public init(url: URL, bundleID: String?, displayName: String, folderName: String) {
            self.url = url
            self.bundleID = bundleID
            self.displayName = displayName
            self.folderName = folderName
        }
    }

    public static func defaultDirectories(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [(scope: LaunchItemScope, directory: URL)] {
        [
            (.userAgent, homeDirectory.appendingPathComponent("Library/LaunchAgents", isDirectory: true)),
            (.globalAgent, URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true)),
            (.systemDaemon, URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true))
        ]
    }

    public enum PathProbeResult: Equatable, Sendable {
        case exists
        case missing
        case inaccessible
    }

    /// 使用 `stat()` + `errno` 区分「文件确实不存在（ENOENT/ENOTDIR）」与「权限不足（EACCES/EPERM）」，
    /// 避免因无权访问目录而把正常软件误判为无效残留。
    public static func probePath(_ path: String) -> PathProbeResult {
        var st = stat()
        if stat(path, &st) == 0 {
            return .exists
        }
        switch errno {
        case ENOENT, ENOTDIR:
            return .missing
        case EACCES, EPERM:
            return .inaccessible
        default:
            return .inaccessible
        }
    }

    public static func defaultPathAccessibleOrPresent(_ path: String) -> Bool {
        probePath(path) != .missing
    }

    /// 扫描全部第三方启动项，结合 `launchctl` 的禁用表与运行态 PID，并标记缺失可执行文件的无效项。
    public static func scan(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        directories: [(scope: LaunchItemScope, directory: URL)]? = nil,
        fileExists: (String) -> Bool = LaunchItemsService.defaultPathAccessibleOrPresent
    ) -> [LaunchItemEntry] {
        let uid = getuid()
        let userDisabled = parseDisabledMap(domain: "gui/\(uid)")
        let systemDisabled = parseDisabledMap(domain: "system")
        let userRunningPIDs = parseRunningPIDs()
        let systemRunningPIDs = parseSystemRunningPIDs()
        let installedApps = buildInstalledAppIndex(homeDirectory: homeDirectory)

        let targets = directories ?? defaultDirectories(homeDirectory: homeDirectory)
        var results: [LaunchItemEntry] = []

        for (scope, directory) in targets {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )) ?? []

            for url in children where url.pathExtension.lowercased() == "plist" {
                guard let entry = parsePlist(
                    at: url,
                    scope: scope,
                    disabledOverrides: scope == .systemDaemon ? systemDisabled : userDisabled,
                    runningPIDs: scope == .systemDaemon ? systemRunningPIDs : userRunningPIDs,
                    fileExists: fileExists,
                    installedApps: installedApps
                ) else {
                    continue
                }
                results.append(entry)
            }
        }

        return results.sorted { lhs, rhs in
            if lhs.isOrphan != rhs.isOrphan { return lhs.isOrphan && !rhs.isOrphan }
            if lhs.isRunning != rhs.isRunning { return lhs.isRunning && !rhs.isRunning }
            if lhs.runsAutomatically != rhs.runsAutomatically { return lhs.runsAutomatically && !rhs.runsAutomatically }
            return lhs.presentation.title.localizedStandardCompare(rhs.presentation.title) == .orderedAscending
        }
    }

    /// 纯解析单个 `.plist` 文件，方便单元测试。
    public static func parsePlist(
        at url: URL,
        scope: LaunchItemScope,
        disabledOverrides: [String: Bool] = [:],
        runningPIDs: [String: Int32] = [:],
        fileExists: (String) -> Bool = LaunchItemsService.defaultPathAccessibleOrPresent,
        installedApps: [InstalledAppRecord]? = nil
    ) -> LaunchItemEntry? {
        guard let data = try? Data(contentsOf: url),
              let raw = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = raw as? [String: Any]
        else {
            return nil
        }

        let label = (dict["Label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty ?? url.deletingPathExtension().lastPathComponent
        let program = (dict["Program"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let args = (dict["ProgramArguments"] as? [String]) ?? []
        let programPath = program ?? args.first?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty

        let runAtLoad = (dict["RunAtLoad"] as? Bool) ?? false
        let keepAlive: Bool = {
            if let boolVal = dict["KeepAlive"] as? Bool { return boolVal }
            if let dictVal = dict["KeepAlive"] as? [String: Any] { return !dictVal.isEmpty }
            return false
        }()
        let plistDisabled = (dict["Disabled"] as? Bool) ?? false
        let effectiveDisabled = disabledOverrides[label] ?? plistDisabled

        let comment = (dict["Comment"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let associatedBundleIDs = parseAssociatedBundleIDs(dict["AssociatedBundleIdentifiers"])
        let startInterval = parsePositiveInt(dict["StartInterval"])
        let calendarInfo = parseCalendarInterval(dict["StartCalendarInterval"])
        let hasMach = (dict["MachServices"] as? [String: Any])?.isEmpty == false
        let hasSockets = (dict["Sockets"] as? [String: Any])?.isEmpty == false
        let logPath = firstNonEmptyLogPath(dict)
        let runningPID = runningPIDs[label]

        let orphan = isOrphanProgram(
            programPath: programPath,
            arguments: args,
            runningPID: runningPID,
            fileExists: fileExists
        )

        let resolvedApp = resolveOwningApp(
            label: label,
            programPath: programPath,
            arguments: args,
            associatedBundleIDs: associatedBundleIDs,
            installedApps: installedApps
        )

        return LaunchItemEntry(
            label: label,
            scope: scope,
            plistURL: url.standardizedFileURL,
            programPath: programPath,
            programArguments: args,
            runAtLoad: runAtLoad,
            keepAlive: keepAlive,
            isEnabled: !effectiveDisabled,
            runningPID: runningPID,
            isOrphan: orphan,
            owningAppURL: resolvedApp?.url,
            plistComment: comment,
            associatedBundleIDs: associatedBundleIDs,
            startIntervalSeconds: startInterval,
            calendarScheduleCount: calendarInfo.count,
            calendarScheduleLabel: calendarInfo.summary,
            hasMachOrSocket: hasMach || hasSockets,
            logPath: logPath,
            owningAppName: resolvedApp?.displayName
        )
    }

    /// 判断启动项指向的主程序或宿主 `.app` 是否已从磁盘消失。
    /// 正在运行的进程（`runningPID != nil`）或权限受限目录绝不判为残留；
    /// 对 `/usr/bin/open` 仅检查 `--args` 之前的 `-a` 绝对路径目标。
    public static func isOrphanProgram(
        programPath: String?,
        arguments: [String],
        runningPID: Int32? = nil,
        fileExists: (String) -> Bool = LaunchItemsService.defaultPathAccessibleOrPresent
    ) -> Bool {
        if runningPID != nil {
            return false
        }
        guard let programPath, programPath.hasPrefix("/") else { return false }
        if !fileExists(programPath) {
            return true
        }
        if programPath == "/usr/bin/open" {
            let openArgs = arguments.first == "/usr/bin/open"
                ? Array(arguments.dropFirst())
                : arguments
            var idx = 0
            while idx < openArgs.count {
                let arg = openArgs[idx]
                if arg == "--args" || arg == "--" {
                    break
                }
                if arg == "-a", idx + 1 < openArgs.count {
                    let target = openArgs[idx + 1]
                    if target.hasPrefix("/"), !fileExists(target) {
                        return true
                    }
                    idx += 2
                    continue
                }
                idx += 1
            }
        }
        return false
    }

    /// 从启动路径里反推所属的 `.app` 包（用于显示图标）。
    public static func owningAppURL(from programPath: String?, arguments: [String]) -> URL? {
        let candidates = ([programPath].compactMap { $0 }) + arguments
        for raw in candidates where raw.hasPrefix("/") {
            if let range = raw.range(of: ".app", options: .caseInsensitive) {
                let appPath = String(raw[..<range.upperBound])
                let url = URL(fileURLWithPath: appPath)
                if FileManager.default.fileExists(atPath: url.path) {
                    return url
                }
            }
        }
        return nil
    }

    // MARK: - 通俗解读引擎

    /// 将原始 launchd 项翻译为普通用户一眼就能看懂的标题、用途、运行方式与关闭建议。
    public static func describe(_ item: LaunchItemEntry) -> LaunchItemPresentation {
        let lowerLabel = item.label.lowercased()
        let lowerCommand = item.displayCommand.lowercased()
        let scriptInfo = detectScriptInfo(programPath: item.programPath, arguments: item.programArguments)
        let scheduleBadge = buildScheduleBadge(for: item)
        let triggerDetail = buildTriggerDetail(for: item)

        // 1. 优先匹配常见 macOS 第三方软件规则库（最准确、最通俗）
        if let known = matchKnownProfile(lowerLabel: lowerLabel, lowerCommand: lowerCommand, appName: item.owningAppName) {
            let summary = item.isOrphan ? L("launchitems.desc.orphan") : known.summary
            let advice = item.isOrphan ? L("launchitems.advice.orphan") : adviceFor(kind: known.kind, item: item)
            return LaunchItemPresentation(
                title: known.title,
                summary: summary,
                kind: known.kind,
                scheduleBadge: scheduleBadge,
                triggerDetail: triggerDetail,
                disableAdvice: advice,
                sourceName: known.sourceName ?? item.owningAppName
            )
        }

        // 2. 自动识别类型
        let kind = classifyKind(item: item, lowerLabel: lowerLabel, lowerCommand: lowerCommand, scriptInfo: scriptInfo)

        // 3. 生成可读标题
        let baseName = resolveFriendlyName(item: item)
        let title: String = {
            if let appName = item.owningAppName, !appName.isEmpty {
                switch kind {
                case .updater:
                    return "\(appName) · \(L("launchitems.role.updater"))"
                case .networkService:
                    return "\(appName) · \(L("launchitems.role.network"))"
                case .appHelper:
                    return "\(appName) · \(L("launchitems.role.helper"))"
                case .backgroundService:
                    return "\(appName) · \(L("launchitems.role.service"))"
                case .scheduledScript, .systemTool:
                    return appName
                }
            }
            if let comment = item.plistComment, comment.count >= 3, comment.count <= 48 {
                return comment
            }
            return baseName
        }()

        // 4. 生成通俗说明
        let summary: String = {
            if item.isOrphan {
                return L("launchitems.desc.orphan")
            }
            if let scriptInfo {
                return L("launchitems.desc.script", scriptInfo.runtime, scriptInfo.scriptFileName)
            }
            switch kind {
            case .updater:
                return L("launchitems.desc.updater", item.owningAppName ?? baseName)
            case .networkService:
                return L("launchitems.desc.network", item.owningAppName ?? baseName)
            case .appHelper:
                if item.programPath?.hasPrefix("/Library/PrivilegedHelperTools/") == true {
                    return L("launchitems.desc.privilegedHelper", item.owningAppName ?? baseName)
                }
                return L("launchitems.desc.appHelper", item.owningAppName ?? baseName)
            case .scheduledScript:
                return L("launchitems.desc.scheduledGeneric")
            case .backgroundService:
                return L("launchitems.desc.backgroundService", item.owningAppName ?? baseName)
            case .systemTool:
                return L("launchitems.desc.systemTool", item.owningAppName ?? baseName)
            }
        }()

        let advice = item.isOrphan ? L("launchitems.advice.orphan") : adviceFor(kind: kind, item: item)

        return LaunchItemPresentation(
            title: title,
            summary: summary,
            kind: kind,
            scheduleBadge: scheduleBadge,
            triggerDetail: triggerDetail,
            disableAdvice: advice,
            sourceName: item.owningAppName
        )
    }

    /// 启用或禁用启动项。用户代理与全局代理均运行在当前用户 `gui/<uid>` 域无需提权；
    /// 系统守护进程通过单次管理员授权框组合执行，避免重复弹出密码框。
    public static func setEnabled(_ item: LaunchItemEntry, enabled: Bool) throws {
        let uid = getuid()
        let path = item.plistURL.standardizedFileURL.path
        let domain = item.scope == .systemDaemon ? "system" : "gui/\(uid)"
        let serviceTarget = "\(domain)/\(item.label)"

        if item.scope != .systemDaemon {
            if enabled {
                let enableRes = try Shell.run("/bin/launchctl", ["enable", serviceTarget])
                if !enableRes.succeeded {
                    throw LaunchItemError.commandFailed(enableRes.combinedOutput)
                }
                _ = try? Shell.run("/bin/launchctl", ["bootstrap", domain, path])
            } else {
                let disableRes = try Shell.run("/bin/launchctl", ["disable", serviceTarget])
                if !disableRes.succeeded {
                    throw LaunchItemError.commandFailed(disableRes.combinedOutput)
                }
                let bootoutByPath = try? Shell.run("/bin/launchctl", ["bootout", domain, path])
                if bootoutByPath?.succeeded != true {
                    _ = try? Shell.run("/bin/launchctl", ["bootout", serviceTarget])
                }
            }
            return
        }

        // 系统守护进程：通过 AdminRunner 白名单校验所有子命令，并合并为单次授权脚本执行。
        let shellCommand: String
        if enabled {
            let enableCmd = try AdminRunner.PrivilegedCommand(executable: "/bin/launchctl", arguments: ["enable", serviceTarget])
            if let bootstrapCmd = try? AdminRunner.PrivilegedCommand(executable: "/bin/launchctl", arguments: ["bootstrap", domain, path]) {
                shellCommand = "\(enableCmd.shellCommand) && (\(bootstrapCmd.shellCommand) || true)"
            } else {
                shellCommand = enableCmd.shellCommand
            }
        } else {
            let disableCmd = try AdminRunner.PrivilegedCommand(executable: "/bin/launchctl", arguments: ["disable", serviceTarget])
            let bootoutTargetCmd = try AdminRunner.PrivilegedCommand(executable: "/bin/launchctl", arguments: ["bootout", serviceTarget])
            if let bootoutPlistCmd = try? AdminRunner.PrivilegedCommand(executable: "/bin/launchctl", arguments: ["bootout", domain, path]) {
                shellCommand = "\(disableCmd.shellCommand) && (\(bootoutPlistCmd.shellCommand) || \(bootoutTargetCmd.shellCommand) || true)"
            } else {
                shellCommand = "\(disableCmd.shellCommand) && (\(bootoutTargetCmd.shellCommand) || true)"
            }
        }

        let script = AdminRunner.makeScript(for: shellCommand)
        let result = try Shell.run("/usr/bin/osascript", ["-e", script])
        if AdminRunner.isCancelled(result) {
            throw LaunchItemError.cancelled
        }
        if !result.succeeded {
            throw LaunchItemError.commandFailed(result.combinedOutput)
        }
    }

    /// 安全将用户 `~/Library/LaunchAgents/*.plist` 停用并移入废纸篓（可恢复）。
    public static func moveToTrash(
        _ item: LaunchItemEntry,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws {
        guard item.scope == .userAgent else {
            throw LaunchItemError.protectedLocation
        }
        let agentsRoot = homeDirectory
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .standardizedFileURL.path
        let path = item.plistURL.standardizedFileURL.path
        guard path.hasPrefix(agentsRoot + "/"), path.hasSuffix(".plist") else {
            throw LaunchItemError.protectedLocation
        }

        var st = stat()
        guard lstat(path, &st) == 0 else {
            throw LaunchItemError.missingFile
        }
        guard (st.st_mode & S_IFMT) != S_IFLNK else {
            throw LaunchItemError.symbolicLink
        }

        let uid = getuid()
        _ = try? Shell.run("/bin/launchctl", ["bootout", "gui/\(uid)", path])
        try FileManager.default.trashItem(at: item.plistURL, resultingItemURL: nil)
    }

    /// 读取 `.plist` 文本内容用于只读预览。
    public static func readPlistPreview(at url: URL) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        if let raw = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let xmlData = try? PropertyListSerialization.data(fromPropertyList: raw, format: .xml, options: 0),
           let text = String(data: xmlData, encoding: .utf8)
        {
            return text
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    // MARK: - launchctl 输出解析

    /// 解析 `launchctl print-disabled <domain>` 输出中的 `"label" => disabled/enabled`。
    public static func parseDisabledOutput(_ output: String) -> [String: Bool] {
        var map: [String: Bool] = [:]
        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("\""),
                  let range = trimmed.range(of: "\" => ")
            else { continue }
            let label = String(trimmed[trimmed.index(after: trimmed.startIndex)..<range.lowerBound])
            let rhs = trimmed[range.upperBound...].trimmingCharacters(in: .whitespaces).lowercased()
            if rhs.hasPrefix("disabled") || rhs.hasPrefix("true") {
                map[label] = true
            } else if rhs.hasPrefix("enabled") || rhs.hasPrefix("false") {
                map[label] = false
            }
        }
        return map
    }

    /// 解析 `launchctl list` 的 PID 与 Label 映射。
    public static func parseLaunchctlListOutput(_ output: String) -> [String: Int32] {
        var map: [String: Int32] = [:]
        for line in output.split(separator: "\n") {
            let cols = line.split(maxSplits: 2, omittingEmptySubsequences: true) { $0 == "\t" || $0 == " " }
            guard cols.count == 3, let pid = Int32(cols[0]), pid > 0 else { continue }
            map[String(cols[2])] = pid
        }
        return map
    }

    /// 解析 `launchctl print system` 中 `services = { ... }` 区块的活跃 PID 与 Label 映射。
    public static func parseLaunchctlPrintServicesOutput(_ output: String) -> [String: Int32] {
        var map: [String: Int32] = [:]
        var inServices = false
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if !inServices {
                if trimmed == "services = {" {
                    inServices = true
                }
                continue
            }
            if trimmed == "}" {
                break
            }
            let cols = trimmed.split(maxSplits: 2, omittingEmptySubsequences: true) { $0 == "\t" || $0 == " " }
            guard cols.count == 3, let pid = Int32(cols[0]), pid > 0 else { continue }
            let label = cols[2].trimmingCharacters(in: .whitespaces)
            if !label.isEmpty {
                map[label] = pid
            }
        }
        return map
    }

    // MARK: - 内部解析与软件匹配

    private struct KnownProfile {
        let title: String
        let summary: String
        let kind: LaunchItemKind
        let sourceName: String?
    }

    private struct ScriptInfo {
        let runtime: String
        let scriptFileName: String
    }

    private static func matchKnownProfile(
        lowerLabel: String,
        lowerCommand: String,
        appName: String?
    ) -> KnownProfile? {
        if lowerLabel.contains("aldente") {
            return KnownProfile(
                title: L("launchitems.known.aldente.title"),
                summary: L("launchitems.known.aldente.summary"),
                kind: .appHelper,
                sourceName: appName ?? "AlDente"
            )
        }
        if lowerLabel.contains("docker") && (lowerLabel.contains("vmnet") || lowerLabel.contains("socket") || lowerLabel.contains("helper")) {
            return KnownProfile(
                title: L("launchitems.known.docker.title"),
                summary: L("launchitems.known.docker.summary"),
                kind: .networkService,
                sourceName: appName ?? "Docker"
            )
        }
        if lowerLabel.contains("googleupdater") || lowerLabel.contains("google.keystone") {
            return KnownProfile(
                title: L("launchitems.known.googleUpdater.title"),
                summary: L("launchitems.known.googleUpdater.summary"),
                kind: .updater,
                sourceName: "Google"
            )
        }
        if lowerLabel.contains("cleanmymac") {
            return KnownProfile(
                title: L("launchitems.known.cleanMyMac.title"),
                summary: L("launchitems.known.cleanMyMac.summary"),
                kind: .appHelper,
                sourceName: appName ?? "CleanMyMac"
            )
        }
        if lowerLabel.contains("nssurge") || lowerLabel.contains("surge-mac") {
            return KnownProfile(
                title: L("launchitems.known.surge.title"),
                summary: L("launchitems.known.surge.summary"),
                kind: .networkService,
                sourceName: appName ?? "Surge"
            )
        }
        if lowerLabel.contains("openclaw") || lowerCommand.contains("openclaw") {
            return KnownProfile(
                title: L("launchitems.known.openclaw.title"),
                summary: L("launchitems.known.openclaw.summary"),
                kind: .backgroundService,
                sourceName: "OpenClaw"
            )
        }
        if lowerLabel.contains("microsoft.autoupdate") || lowerLabel.contains("microsoft.update") {
            return KnownProfile(
                title: L("launchitems.known.microsoftUpdater.title"),
                summary: L("launchitems.known.microsoftUpdater.summary"),
                kind: .updater,
                sourceName: "Microsoft"
            )
        }
        if lowerLabel.contains("adobe") && (lowerLabel.contains("update") || lowerLabel.contains("ags") || lowerLabel.contains("gc") || lowerLabel.contains("cc")) {
            return KnownProfile(
                title: L("launchitems.known.adobe.title"),
                summary: L("launchitems.known.adobe.summary"),
                kind: .updater,
                sourceName: "Adobe"
            )
        }
        if lowerLabel.contains("clash") || lowerLabel.contains("mihomo") || lowerLabel.contains("v2ray") || lowerLabel.contains("sing-box") || lowerLabel.contains("tailscale") || lowerLabel.contains("cloudflare.1dot1dot1dot1") {
            let name = appName ?? humanizeLabel(lowerLabel)
            return KnownProfile(
                title: "\(name) · \(L("launchitems.role.network"))",
                summary: L("launchitems.desc.network", name),
                kind: .networkService,
                sourceName: name
            )
        }
        if lowerLabel.hasPrefix("homebrew.mxcl.") {
            let formula = String(lowerLabel.dropFirst("homebrew.mxcl.".count))
            let pretty = humanizeToken(formula)
            return KnownProfile(
                title: L("launchitems.known.homebrew.title", pretty),
                summary: L("launchitems.known.homebrew.summary", pretty),
                kind: .backgroundService,
                sourceName: "Homebrew"
            )
        }
        return nil
    }

    private static func classifyKind(
        item: LaunchItemEntry,
        lowerLabel: String,
        lowerCommand: String,
        scriptInfo: ScriptInfo?
    ) -> LaunchItemKind {
        if lowerLabel.contains("updater") || lowerLabel.contains("autoupdate") || lowerLabel.contains("keystone") || lowerCommand.contains("updater") {
            return .updater
        }
        if lowerLabel.contains("vmnet") || lowerLabel.contains("vpn") || lowerLabel.contains("tunnel") || lowerLabel.contains("proxy") || lowerLabel.contains("dns") || lowerLabel.contains("wireguard") {
            return .networkService
        }
        if scriptInfo != nil && (item.hasSchedule || item.scope == .userAgent) {
            return .scheduledScript
        }
        if item.owningAppURL != nil || item.programPath?.hasPrefix("/Library/PrivilegedHelperTools/") == true || lowerLabel.hasSuffix(".helper") || lowerLabel.hasSuffix(".agent") {
            return .appHelper
        }
        if item.hasSchedule {
            return .scheduledScript
        }
        if item.scope == .systemDaemon {
            return .systemTool
        }
        return .backgroundService
    }

    private static func detectScriptInfo(programPath: String?, arguments: [String]) -> ScriptInfo? {
        let all = ([programPath].compactMap { $0 }) + arguments
        let joined = all.joined(separator: " ").lowercased()

        let runtime: String? = {
            if joined.contains("python3") || joined.contains("python") { return "Python" }
            if joined.contains("/node") || joined.contains("node ") { return "Node.js" }
            if joined.contains("ruby") { return "Ruby" }
            if programPath == "/bin/sh" || programPath == "/bin/bash" || programPath == "/bin/zsh" || programPath == "/usr/bin/env" {
                return "Shell"
            }
            return nil
        }()
        guard let runtime else { return nil }

        // 找到真正的脚本文件名（跳过解释器与 -flag 参数）
        let scriptFile = arguments.dropFirst().first { arg in
            !arg.hasPrefix("-") && (
                arg.hasSuffix(".py") || arg.hasSuffix(".sh") || arg.hasSuffix(".zsh")
                || arg.hasSuffix(".js") || arg.hasSuffix(".mjs") || arg.hasSuffix(".ts")
                || arg.hasSuffix(".rb") || arg.hasPrefix("/")
            )
        }.map { URL(fileURLWithPath: $0).lastPathComponent }

        return ScriptInfo(
            runtime: runtime,
            scriptFileName: scriptFile ?? URL(fileURLWithPath: programPath ?? "").lastPathComponent
        )
    }

    private static func buildScheduleBadge(for item: LaunchItemEntry) -> String {
        if let seconds = item.startIntervalSeconds {
            return formatIntervalShort(seconds)
        }
        if let cal = item.calendarScheduleLabel {
            return cal
        }
        return item.trigger.shortTitle
    }

    private static func buildTriggerDetail(for item: LaunchItemEntry) -> String {
        var parts: [String] = []
        if item.runAtLoad && item.keepAlive {
            parts.append(L("launchitems.triggerDetail.alwaysOn"))
        } else if item.runAtLoad {
            parts.append(L("launchitems.triggerDetail.runAtLoad"))
        } else if item.keepAlive {
            parts.append(L("launchitems.triggerDetail.keepAlive"))
        }

        if let seconds = item.startIntervalSeconds {
            parts.append(L("launchitems.triggerDetail.interval", formatIntervalShort(seconds)))
        }
        if let cal = item.calendarScheduleLabel {
            parts.append(L("launchitems.triggerDetail.calendar", cal))
        }

        if parts.isEmpty {
            if item.hasMachOrSocket {
                return L("launchitems.triggerDetail.onDemand")
            }
            return L("launchitems.triggerDetail.manual")
        }
        return parts.joined(separator: " · ")
    }

    private static func formatIntervalShort(_ seconds: Int) -> String {
        if seconds >= 86_400 && seconds % 86_400 == 0 {
            return L("launchitems.interval.days", seconds / 86_400)
        }
        if seconds >= 3_600 && seconds % 3_600 == 0 {
            return L("launchitems.interval.hours", seconds / 3_600)
        }
        if seconds >= 60 {
            return L("launchitems.interval.minutes", max(1, seconds / 60))
        }
        return L("launchitems.interval.seconds", max(1, seconds))
    }

    private static func adviceFor(kind: LaunchItemKind, item: LaunchItemEntry) -> String {
        switch kind {
        case .updater:
            return L("launchitems.advice.updater")
        case .scheduledScript:
            return L("launchitems.advice.script")
        case .networkService:
            return L("launchitems.advice.network")
        case .appHelper:
            return item.isOnDemandOnly
                ? L("launchitems.advice.onDemandHelper")
                : L("launchitems.advice.appHelper")
        case .backgroundService, .systemTool:
            return item.isOnDemandOnly
                ? L("launchitems.advice.onDemandHelper")
                : L("launchitems.advice.background")
        }
    }

    /// 把 `com.vendor.foo-bar.helper` 清洗成易读的名称 `Foo Bar`。
    public static func humanizeLabel(_ raw: String) -> String {
        let noisePrefixes: Set<String> = ["com", "org", "net", "io", "ai", "app", "me", "co", "dev", "cn", "jp", "de", "uk"]
        let noiseSuffixes: Set<String> = ["helper", "agent", "daemon", "service", "launcher", "wake", "updater", "privilegedhelper", "xpc", "plist"]

        var segments = raw.split(separator: ".").map(String.init)
        if segments.count >= 3, noisePrefixes.contains(segments[0].lowercased()) {
            // 保留产品名，去掉域名段（如 com.apphousekitchen.aldente-pro.helper -> aldente-pro）
            segments.removeFirst(2)
        } else if segments.count >= 2, noisePrefixes.contains(segments[0].lowercased()) {
            segments.removeFirst(1)
        }
        while segments.count > 1, let last = segments.last, noiseSuffixes.contains(last.lowercased()) {
            segments.removeLast()
        }
        let chosen = segments.joined(separator: " ")
        let result = humanizeToken(chosen)
        return result.isEmpty ? raw : result
    }

    private static func humanizeToken(_ text: String) -> String {
        // 先拆分连字符和下划线，再拆分驼峰
        let replaced = text
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
        var words: [String] = []
        for piece in replaced.split(separator: " ") {
            let str = String(piece)
            // 如果全是小写或全是大写，首字母大写即可；否则保留原大小写（如 CleanMyMac / OpenClaw）
            if str == str.lowercased() {
                words.append(str.prefix(1).uppercased() + str.dropFirst())
            } else {
                words.append(str)
            }
        }
        return words.joined(separator: " ")
    }

    private static func resolveFriendlyName(item: LaunchItemEntry) -> String {
        if let appName = item.owningAppName, !appName.isEmpty {
            return appName
        }
        if let comment = item.plistComment, !comment.isEmpty {
            return comment
        }
        return humanizeLabel(item.label)
    }

    private static func parseAssociatedBundleIDs(_ value: Any?) -> [String] {
        if let str = value as? String, let clean = str.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty {
            return [clean]
        }
        if let arr = value as? [String] {
            return arr.compactMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty }
        }
        return []
    }

    private static func parsePositiveInt(_ value: Any?) -> Int? {
        if let intVal = value as? Int, intVal > 0 { return intVal }
        if let numVal = value as? NSNumber, numVal.intValue > 0 { return numVal.intValue }
        return nil
    }

    private static func parseCalendarInterval(_ value: Any?) -> (count: Int, summary: String?) {
        let dicts: [[String: Any]]
        if let single = value as? [String: Any] {
            dicts = [single]
        } else if let array = value as? [[String: Any]] {
            dicts = array
        } else {
            return (0, nil)
        }
        guard !dicts.isEmpty else { return (0, nil) }

        if dicts.count == 1, let first = dicts.first {
            let hour = first["Hour"] as? Int
            let minute = first["Minute"] as? Int
            let weekday = first["Weekday"] as? Int
            if let hour, let minute {
                let timeStr = String(format: "%02d:%02d", hour, minute)
                if weekday != nil {
                    return (1, L("launchitems.calendar.weeklyAt", timeStr))
                }
                return (1, L("launchitems.calendar.dailyAt", timeStr))
            }
            if let minute {
                return (1, L("launchitems.calendar.hourlyAt", minute))
            }
            return (1, L("launchitems.trigger.scheduled"))
        }
        return (dicts.count, L("launchitems.calendar.dailyTimes", dicts.count))
    }

    private static func firstNonEmptyLogPath(_ dict: [String: Any]) -> String? {
        for key in ["StandardOutPath", "StandardErrorPath"] {
            if let path = (dict[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty,
               path != "/dev/null" {
                return path
            }
        }
        return nil
    }

    private static func buildInstalledAppIndex(homeDirectory: URL) -> [InstalledAppRecord] {
        let dirs: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Setapp", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Utilities", isDirectory: true),
            homeDirectory.appendingPathComponent("Applications", isDirectory: true)
        ]
        var seen = Set<String>()
        var records: [InstalledAppRecord] = []

        for dir in dirs {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for child in children where child.pathExtension.lowercased() == "app" {
                let path = child.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }
                let displayName = MacAppLibrary.displayName(of: child)
                let bundleID = MacAppLibrary.bundleID(of: child)
                let folderName = child.deletingPathExtension().lastPathComponent
                records.append(InstalledAppRecord(
                    url: child.standardizedFileURL,
                    bundleID: bundleID,
                    displayName: displayName,
                    folderName: folderName
                ))
            }
        }
        return records
    }

    private static func resolveOwningApp(
        label: String,
        programPath: String?,
        arguments: [String],
        associatedBundleIDs: [String],
        installedApps: [InstalledAppRecord]?
    ) -> (url: URL, displayName: String)? {
        // 1. 直接从路径里的 .app 提取
        if let directURL = owningAppURL(from: programPath, arguments: arguments) {
            return (directURL, MacAppLibrary.displayName(of: directURL))
        }

        let lowerLabel = label.lowercased()
        let lowerAssociated = associatedBundleIDs.map { $0.lowercased() }

        // 2. 在已安装应用索引中按 Bundle ID 精确/前缀匹配
        if let installedApps, !installedApps.isEmpty {
            for assoc in lowerAssociated {
                if let hit = installedApps.first(where: { $0.bundleID?.lowercased() == assoc }) {
                    return (hit.url, hit.displayName)
                }
            }
            for app in installedApps {
                guard let bid = app.bundleID?.lowercased(), !bid.isEmpty else { continue }
                if lowerLabel == bid || lowerLabel.hasPrefix(bid + ".") {
                    return (app.url, app.displayName)
                }
            }
            // 同厂商两段前缀匹配（如 com.docker.vmnetd -> com.docker.docker, com.macpaw.CleanMyMac5.Agent -> CleanMyMac）
            let labelParts = lowerLabel.split(separator: ".").map(String.init)
            if labelParts.count >= 2 {
                let twoSegPrefix = labelParts[0] + "." + labelParts[1]
                // 避免过于宽泛的厂商前缀误匹配（如 com.google / com.microsoft / com.adobe）
                let genericVendors: Set<String> = ["com.google", "com.microsoft", "com.adobe", "com.apple", "org.mozilla"]
                if !genericVendors.contains(twoSegPrefix) {
                    if let hit = installedApps.first(where: { app in
                        guard let bid = app.bundleID?.lowercased() else { return false }
                        return bid.hasPrefix(twoSegPrefix + ".") || bid == twoSegPrefix
                    }) {
                        return (hit.url, hit.displayName)
                    }
                }
            }
            // 产品名 token 匹配（例如 com.macpaw.CleanMyMac5.Agent -> CleanMyMac.app）
            let cleanedLabel = lowerLabel.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "")
            for app in installedApps {
                let candidateName = app.folderName.lowercased().replacingOccurrences(of: " ", with: "")
                if candidateName.count >= 5, cleanedLabel.contains(candidateName) {
                    return (app.url, app.displayName)
                }
            }
        }

        // 3. 当没有传入显式测试索引时，允许通过 LaunchServices 反查 AssociatedBundleIdentifiers
        #if canImport(AppKit)
        if installedApps == nil {
            for bundleID in associatedBundleIDs {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                    return (url, MacAppLibrary.displayName(of: url))
                }
            }
        }
        #endif

        return nil
    }

    private static func parseDisabledMap(domain: String) -> [String: Bool] {
        guard let result = try? Shell.run("/bin/launchctl", ["print-disabled", domain]),
              result.succeeded
        else {
            return [:]
        }
        return parseDisabledOutput(result.stdout)
    }

    private static func parseRunningPIDs() -> [String: Int32] {
        guard let result = try? Shell.run("/bin/launchctl", ["list"]),
              result.succeeded
        else {
            return [:]
        }
        return parseLaunchctlListOutput(result.stdout)
    }

    private static func parseSystemRunningPIDs() -> [String: Int32] {
        guard let result = try? Shell.run("/bin/launchctl", ["print", "system"]),
              result.succeeded || !result.stdout.isEmpty
        else {
            return [:]
        }
        return parseLaunchctlPrintServicesOutput(result.stdout)
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
