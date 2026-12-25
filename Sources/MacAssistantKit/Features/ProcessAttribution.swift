import Foundation

/// 进程归属：说明一个进程实际属于哪个软件或脚本。
///
/// `node`、`python`、`grok-1.0.112-macos-aarch64` 这类可执行文件名本身看不出用途，
/// 需要结合命令行参数里的脚本路径 / npm 包名，或可执行文件名里的版本后缀来推断。
public struct ProcessAttribution: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        /// 命令行工具 / 脚本（node、python、带版本号的 CLI 等）。
        case cli
        /// 系统自带的 XPC 或后台服务（Metal、Spotlight 等）。
        case systemService
    }

    /// 展示给用户的软件或项目名，例如「Claude Code」「~/proj/server.js」。
    public let owner: String
    /// 支撑判断的细节（包名、脚本名或可执行文件原名），用于详情和搜索。
    public let detail: String?
    public let kind: Kind
    /// 归属软件在本机对应的 App 包路径（如 agy → /Applications/Antigravity.app），
    /// 用来给命令行进程显示 App 图标并归到对应 App 分组。
    public let appBundlePath: String?

    public init(owner: String, detail: String? = nil, kind: Kind = .cli, appBundlePath: String? = nil) {
        self.owner = owner
        self.detail = detail
        self.kind = kind
        self.appBundlePath = appBundlePath
    }

    public var searchText: String {
        [owner, detail].compactMap { $0 }.joined(separator: " ")
    }
}

/// 沿父进程链追溯来源。
public struct ProcessAncestor: Hashable, Sendable {
    public let pid: Int32
    public let name: String

    public init(pid: Int32, name: String) {
        self.pid = pid
        self.name = name
    }
}

public enum ProcessLineage {
    /// 终端里的 shell / 启动包装器不算「来源软件」，追溯时跳过它们找到真正拉起进程的 App。
    public static let passthroughNames: Set<String> = [
        "sh", "bash", "zsh", "fish", "dash", "csh", "tcsh", "ksh",
        "login", "sudo", "su", "env", "tmux", "screen", "script", "nohup"
    ]

    public static func launcher(
        for process: ProcessMemoryInfo,
        among processes: [ProcessMemoryInfo],
        maxDepth: Int = 8
    ) -> ProcessMemoryInfo? {
        launcher(for: process, byPID: index(processes), maxDepth: maxDepth)
    }

    public static func launcher(
        for process: ProcessMemoryInfo,
        byPID: [Int32: ProcessMemoryInfo],
        maxDepth: Int = 8
    ) -> ProcessMemoryInfo? {
        var currentPID = process.parentPID
        var visited: Set<Int32> = [process.pid]
        var depth = 0
        while depth < maxDepth {
            guard currentPID > 1,
                  visited.insert(currentPID).inserted,
                  let parent = byPID[currentPID] else { return nil }
            // 跳过 shell、包装器，以及同一软件内部的同名父子链（例如 node 再拉起 node）。
            if isPassthrough(parent) || isSameRuntime(parent, process) {
                currentPID = parent.parentPID
                depth += 1
                continue
            }
            return parent
        }
        return nil
    }

    /// 同名且归属相同的父子进程视为同一个软件的内部 worker，继续向上找真正的启动者。
    private static func isSameRuntime(_ parent: ProcessMemoryInfo, _ child: ProcessMemoryInfo) -> Bool {
        guard parent.name.compare(child.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        else { return false }
        return (parent.attribution?.owner ?? "") == (child.attribution?.owner ?? "")
    }

    public static func isPassthrough(_ process: ProcessMemoryInfo) -> Bool {
        passthroughNames.contains(process.name.lowercased())
    }

    /// 预索引每个 `.app` bundle 的主进程，避免 `owningApplication` 反复线性扫描全部进程。
    public static func mainProcessesByBundle(
        _ processes: [ProcessMemoryInfo]
    ) -> [String: ProcessMemoryInfo] {
        var result: [String: ProcessMemoryInfo] = [:]
        for process in processes {
            guard let bundle = process.applicationBundlePath,
                  result[bundle] == nil,
                  MemoryService.isApplicationMainProcess(process)
            else { continue }
            result[bundle] = process
        }
        return result
    }

    /// 进程归属的 App：沿父进程链向上找到第一个属于 .app 的祖先（如 Orca 启动的 node / grok）。
    /// 进程本身就是 App 或 App 的 Helper 时，返回该 App 的主进程。
    public static func owningApplication(
        for process: ProcessMemoryInfo,
        among processes: [ProcessMemoryInfo],
        maxDepth: Int = 12
    ) -> ProcessMemoryInfo? {
        owningApplication(
            for: process,
            byPID: index(processes),
            mainByBundle: mainProcessesByBundle(processes),
            maxDepth: maxDepth
        )
    }

    public static func owningApplication(
        for process: ProcessMemoryInfo,
        byPID: [Int32: ProcessMemoryInfo],
        allProcesses: [ProcessMemoryInfo] = [],
        maxDepth: Int = 12
    ) -> ProcessMemoryInfo? {
        owningApplication(
            for: process,
            byPID: byPID,
            mainByBundle: mainProcessesByBundle(allProcesses),
            maxDepth: maxDepth
        )
    }

    public static func owningApplication(
        for process: ProcessMemoryInfo,
        byPID: [Int32: ProcessMemoryInfo],
        mainByBundle: [String: ProcessMemoryInfo],
        maxDepth: Int = 12
    ) -> ProcessMemoryInfo? {
        if let bundle = process.applicationBundlePath {
            if MemoryService.isApplicationMainProcess(process) { return process }
            return mainByBundle[bundle] ?? process
        }
        var currentPID = process.parentPID
        var visited: Set<Int32> = [process.pid]
        var fallback: ProcessMemoryInfo?
        var depth = 0
        while depth < maxDepth {
            guard currentPID > 1,
                  visited.insert(currentPID).inserted,
                  let parent = byPID[currentPID] else { break }
            if parent.applicationBundlePath != nil {
                if fallback == nil { fallback = parent }
                if MemoryService.isApplicationMainProcess(parent) { return parent }
            }
            currentPID = parent.parentPID
            depth += 1
        }
        if let fallback,
           let bundle = fallback.applicationBundlePath,
           let main = mainByBundle[bundle] {
            return main
        }
        return fallback
    }

    /// 从直接父进程一路向上，给详情页展示完整来源链。
    public static func ancestors(
        of process: ProcessMemoryInfo,
        among processes: [ProcessMemoryInfo],
        maxDepth: Int = 8
    ) -> [ProcessAncestor] {
        let byPID = index(processes)
        var chain: [ProcessAncestor] = []
        var currentPID = process.parentPID
        var visited: Set<Int32> = [process.pid]
        while chain.count < maxDepth {
            guard currentPID > 1,
                  visited.insert(currentPID).inserted,
                  let parent = byPID[currentPID] else { break }
            chain.append(ProcessAncestor(pid: parent.pid, name: parent.displayName))
            currentPID = parent.parentPID
        }
        return chain
    }

    private static func index(_ processes: [ProcessMemoryInfo]) -> [Int32: ProcessMemoryInfo] {
        Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

public enum ProcessAttributionResolver {
    private enum Interpreter {
        case node, bun, deno, python, ruby, perl, php, java, tsx

        var friendlyName: String {
            switch self {
            case .node: return "Node.js"
            case .bun: return "Bun"
            case .deno: return "Deno"
            case .python: return "Python"
            case .ruby: return "Ruby"
            case .perl: return "Perl"
            case .php: return "PHP"
            case .java: return "Java"
            case .tsx: return "tsx"
            }
        }
    }

    /// 已知 npm 包 → 软件名。未收录的包直接用包名本身。
    private static let knownPackages: [String: String] = [
        "@anthropic-ai/claude-code": "Claude Code",
        "@google/gemini-cli": "Gemini CLI",
        "@openai/codex": "Codex CLI",
        "@xai/grok-cli": "Grok CLI",
        "@vibe-kit/grok-cli": "Grok CLI",
        "grok-cli": "Grok CLI",
        "openclaw": "OpenClaw"
    ]

    /// 独立 CLI 可执行文件；文件名带版本号后缀（如 grok-1.0.112-macos-aarch64）也能归一到这里。
    private static let knownCLIs: [String: String] = [
        "grok": "Grok CLI",
        "claude": "Claude Code",
        "codex": "Codex CLI",
        "gemini": "Gemini CLI",
        "muse": "Muse",
        "agy": "Antigravity",
        "openclaw": "OpenClaw"
    ]

    /// 可执行文件或脚本路径里带这些目录时，直接归到对应软件（它们不一定走 node_modules）。
    private static let knownPathMarkers: [(marker: String, owner: String)] = [
        ("/cursor-agent/", "Cursor Agent"),
        ("/.workbuddy-ai/", "WorkBuddy AI"),
        ("/.grok/", "Grok CLI")
    ]

    /// 会吞掉下一个参数的选项，避免把选项值误当成脚本路径。
    private static let valueOptions: Set<String> = [
        "-r", "--require", "--loader", "--experimental-loader", "--import",
        "--inspect-port", "--title", "--env-file", "--conditions", "-C"
    ]

    private static let inlineCodeOptions: Set<String> = [
        "-e", "--eval", "-p", "--print", "-c"
    ]

    /// 只有解释器和已知 CLI 才值得去读整段命令行，避免每 2 秒给所有进程多一次系统调用。
    public static func requiresArguments(executableName: String) -> Bool {
        if interpreterKind(executableName) != nil { return true }
        return knownCLIs[normalizedCLIName(executableName)] != nil
    }

    public static func requiresArguments(executablePath: String, executableName: String) -> Bool {
        if interpreterKind(executableName, executablePath: executablePath) != nil { return true }
        guard ProcessApplicationResolver.applicationBundlePath(forExecutablePath: executablePath) == nil else {
            return false
        }
        return knownCLIs[normalizedCLIName(executableName)] != nil
    }

    public static func resolve(
        executablePath: String,
        executableName: String,
        arguments: [String]?
    ) -> ProcessAttribution? {
        let script = arguments.flatMap { scriptArgument($0) }
        if let interpreter = interpreterKind(executableName, executablePath: executablePath) {
            // 自带的 node / python 运行时（如 cursor-agent、WorkBuddy AI）优先按所在目录归属。
            if let owner = pathMarkerOwner(in: executablePath) ?? script.flatMap({ pathMarkerOwner(in: $0) }) {
                let detail = script.map { ProcessDisplayNameResolver.executableName($0) }
                return cliAttribution(owner: owner, detail: detail)
            }
            guard let arguments, arguments.count > 1 else { return nil }
            if let script {
                return attribution(forScript: script, interpreter: interpreter)
            }
            if let snippet = inlineCode(arguments) {
                return ProcessAttribution(owner: interpreter.friendlyName, detail: snippet)
            }
            return nil
        }
        let normalized = normalizedCLIName(executableName)
        if let owner = knownCLIs[normalized] {
            let trimmedName = executableName.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = normalized == trimmedName.lowercased() ? nil : trimmedName
            return cliAttribution(owner: owner, detail: detail)
        }
        if let owner = pathMarkerOwner(in: executablePath) {
            return cliAttribution(owner: owner, detail: executableName)
        }
        if let service = systemServiceAttribution(executablePath: executablePath, executableName: executableName) {
            return service
        }
        return nil
    }

    // MARK: - 归属软件对应的 App

    private static let appLookupLock = NSLock()
    private static var appLookupCache: [String: String] = [:]
    private static var appLookupCacheOrder: [String] = []
    private static var appLookupMisses: Set<String> = []
    private static var appLookupMissOrder: [String] = []
    private static let maximumAppLookupEntries = 256
    private static let maximumAppLookupMisses = 512
    private static let appSearchRoots: [String] = [
        "/Applications",
        "/Applications/Utilities",
        "/System/Applications",
        "/System/Applications/Utilities",
        NSHomeDirectory() + "/Applications",
        NSHomeDirectory() + "/Applications/Utilities"
    ]

    private static func cliAttribution(owner: String, detail: String?) -> ProcessAttribution {
        ProcessAttribution(
            owner: owner,
            detail: detail,
            appBundlePath: installedApplicationBundle(named: owner)
        )
    }

    /// 归属软件名恰好是某个已安装 App 的文件夹名（如 Antigravity）时，返回它的 .app 路径。
    public static func installedApplicationBundle(named name: String, searchRoots: [String]? = nil) -> String? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty, !key.contains("/") else { return nil }
        let roots = searchRoots ?? appSearchRoots
        if searchRoots == nil {
            appLookupLock.lock()
            if let cached = appLookupCache[key] {
                appLookupLock.unlock()
                return cached
            }
            if appLookupMisses.contains(key) {
                appLookupLock.unlock()
                return nil
            }
            appLookupLock.unlock()
        }
        let target = key + ".app"
        var found: String?
        for root in roots {
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
            if let match = entries.first(where: { $0.lowercased() == target }) {
                found = (root as NSString).appendingPathComponent(match)
                break
            }
            let direct = (root as NSString).appendingPathComponent(name + ".app")
            if FileManager.default.fileExists(atPath: direct) {
                found = direct
                break
            }
        }
        if searchRoots == nil {
            appLookupLock.lock()
            if let found {
                if appLookupCache[key] == nil {
                    if appLookupCache.count >= maximumAppLookupEntries, !appLookupCacheOrder.isEmpty {
                        let evictCount = max(1, maximumAppLookupEntries / 4)
                        for oldKey in appLookupCacheOrder.prefix(evictCount) {
                            appLookupCache.removeValue(forKey: oldKey)
                        }
                        appLookupCacheOrder.removeFirst(min(evictCount, appLookupCacheOrder.count))
                    }
                    appLookupCacheOrder.append(key)
                }
                appLookupCache[key] = found
                if appLookupMisses.remove(key) != nil {
                    appLookupMissOrder.removeAll { $0 == key }
                }
            } else {
                if !appLookupMisses.contains(key) {
                    if appLookupMisses.count >= maximumAppLookupMisses, !appLookupMissOrder.isEmpty {
                        let evictCount = max(1, maximumAppLookupMisses / 4)
                        for oldKey in appLookupMissOrder.prefix(evictCount) {
                            appLookupMisses.remove(oldKey)
                        }
                        appLookupMissOrder.removeFirst(min(evictCount, appLookupMissOrder.count))
                    }
                    appLookupMisses.insert(key)
                    appLookupMissOrder.append(key)
                }
            }
            appLookupLock.unlock()
        }
        return found
    }

    // MARK: - 系统服务

    /// 系统自带 XPC / 后台服务：进程名通常很技术化，用一句话说明它在干什么。
    private static let systemServiceKeys: [String: String] = [
        "mtlcompilerservice": "memory.service.metal",
        "nsattributedstringagent": "memory.service.attributedString",
        "mdworker_shared": "memory.service.spotlight",
        "mdworker": "memory.service.spotlight",
        "mds": "memory.service.spotlight",
        "mds_stores": "memory.service.spotlight",
        "mdimport": "memory.service.spotlight",
        "credentialproviderextensionhelper": "memory.service.credentialAutofill",
        "com.apple.webkit.webcontent": "memory.service.webContent",
        "com.apple.webkit.networking": "memory.service.webNetworking",
        "com.apple.webkit.gpu": "memory.service.webGPU",
        "com.apple.appkit.xpc.openandsavepanelservice": "memory.service.openSavePanel",
        "themewidgetcontrolviewservice": "memory.service.appKitControls",
        "vtdecoderxpcservice": "memory.service.videoDecoder",
        "com.apple.icloudhelper": "memory.service.iCloud",
        "cloudd": "memory.service.iCloud",
        "helpd": "memory.service.helpIndex",
        "remindd": "memory.service.reminders",
        "biomesyncd": "memory.service.biome",
        "mdmclient": "memory.service.mdm",
        "nsurlsessiond": "memory.service.urlSession",
        "sharingd": "memory.service.sharing",
        "tccd": "memory.service.privacy",
        "com.apple.safariplatformsupport.helper": "memory.service.safariSupport"
    ]

    static func systemServiceAttribution(executablePath: String, executableName: String) -> ProcessAttribution? {
        // 已经在 .app 包里的按 App 归属，不当作系统服务。
        guard ProcessApplicationResolver.applicationBundlePath(forExecutablePath: executablePath) == nil else {
            return nil
        }
        let lowerName = executableName.lowercased()
        if let key = systemServiceKeys[lowerName] {
            return ProcessAttribution(owner: L(key), detail: executableName, kind: .systemService)
        }
        guard isSystemServicePath(executablePath) else { return nil }
        let subsystem = subsystemName(in: executablePath, fallback: executableName)
        return ProcessAttribution(
            owner: L("memory.service.generic", subsystem),
            detail: executableName,
            kind: .systemService
        )
    }

    static func isSystemServicePath(_ path: String) -> Bool {
        // 包含 /System/Volumes/Preboot/Cryptexes/OS/System/Library/... 这类系统卷路径。
        path.hasPrefix("/System/") || path.hasPrefix("/usr/libexec/")
    }

    /// 从系统服务路径里提取所属框架或 XPC 名称：`.../Metal.framework/...` → `Metal`。
    static func subsystemName(in path: String, fallback: String) -> String {
        let components = path.split(separator: "/")
        if let framework = components.first(where: { $0.hasSuffix(".framework") }) {
            return String(framework.dropLast(".framework".count))
        }
        if let xpc = components.first(where: { $0.hasSuffix(".xpc") }) {
            return String(xpc.dropLast(".xpc".count))
        }
        return fallback
    }

    static func pathMarkerOwner(in path: String) -> String? {
        let lower = path.lowercased()
        return knownPathMarkers.first { lower.contains($0.marker) }?.owner
    }

    // MARK: - 解释器

    private static func interpreterKind(_ executableName: String, executablePath: String? = nil) -> Interpreter? {
        if let executablePath,
           ProcessApplicationResolver.applicationBundlePath(forExecutablePath: executablePath) != nil {
            return nil
        }
        let lower = executableName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if matchesVersionedInterpreter(lower, base: "node") || matchesVersionedInterpreter(lower, base: "nodejs") {
            return .node
        }
        if matchesVersionedInterpreter(lower, base: "python") || matchesVersionedInterpreter(lower, base: "pythonw") {
            return .python
        }
        if matchesVersionedInterpreter(lower, base: "ruby") { return .ruby }
        if matchesVersionedInterpreter(lower, base: "perl") { return .perl }
        if matchesVersionedInterpreter(lower, base: "php") { return .php }
        if matchesVersionedInterpreter(lower, base: "bun") { return .bun }
        if matchesVersionedInterpreter(lower, base: "deno") { return .deno }
        if matchesVersionedInterpreter(lower, base: "java") { return .java }
        if lower == "tsx" || lower == "ts-node" { return .tsx }
        return nil
    }

    /// 精确匹配解释器及带版本号的变体（如 `python3.12`、`ruby3.3`、`php-8.3`），排除 `PhpStorm`/`RubyMine` 等无关应用名。
    private static func matchesVersionedInterpreter(_ lower: String, base: String) -> Bool {
        if lower == base { return true }
        guard lower.hasPrefix(base) else { return false }
        var rest = lower.dropFirst(base.count)
        if rest.first == "-" || rest.first == "_" {
            rest = rest.dropFirst()
        }
        guard let first = rest.first, first.isASCII && first.isNumber else { return false }
        return rest.range(of: #"^\d+(\.\d+)*([dt]|-[a-z0-9_]+)?$"#, options: .regularExpression) != nil
    }

    /// argv 第 0 项是可执行文件本身，从第 1 项开始找脚本路径。
    static func scriptArgument(_ arguments: [String]) -> String? {
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            if argument.isEmpty || argument == "--" {
                index += 1
                continue
            }
            if argument.hasPrefix("-") {
                if inlineCodeOptions.contains(argument) { return nil }
                if argument == "-m" || argument == "--module" {
                    let next = index + 1
                    guard next < arguments.count, !arguments[next].hasPrefix("-") else { return nil }
                    return arguments[next]
                }
                index += valueOptions.contains(argument) ? 2 : 1
                continue
            }
            return argument
        }
        return nil
    }

    private static func inlineCode(_ arguments: [String]) -> String? {
        guard let flagIndex = arguments.indices.first(where: { inlineCodeOptions.contains(arguments[$0]) }) else {
            return nil
        }
        let codeIndex = flagIndex + 1
        guard codeIndex < arguments.count else { return nil }
        let code = arguments[codeIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return nil }
        let limit = 80
        return code.count > limit ? String(code.prefix(limit)) + "…" : code
    }

    private static func attribution(forScript script: String, interpreter: Interpreter) -> ProcessAttribution? {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // 没有路径分隔符：`python -m http.server` 这类模块名，直接当归属名。
        if !trimmed.contains("/") {
            return ProcessAttribution(owner: trimmed, detail: interpreter.friendlyName)
        }
        if let package = packageName(in: trimmed) {
            let owner = knownPackages[package] ?? friendlyPackageName(package)
            return cliAttribution(owner: owner, detail: package)
        }
        if trimmed.contains(".app/") {
            let app = ProcessDisplayNameResolver.displayName(executablePath: trimmed)
            let file = ProcessDisplayNameResolver.executableName(trimmed)
            if !app.isEmpty, app != file {
                return ProcessAttribution(owner: app, detail: file)
            }
        }
        return ProcessAttribution(owner: abbreviatePath(trimmed), detail: interpreter.friendlyName)
    }

    // MARK: - 路径与包名

    /// 取最后一个 `node_modules/` 之后的包名，兼容 `@scope/name` 和 pnpm 的嵌套目录。
    public static func packageName(in path: String) -> String? {
        let marker = "/node_modules/"
        guard let range = path.range(of: marker, options: .backwards) else { return nil }
        let parts = path[range.upperBound...].split(separator: "/", omittingEmptySubsequences: true)
        guard let first = parts.first, first != ".bin" else { return nil }
        if first.hasPrefix("@") {
            guard parts.count >= 2 else { return String(first) }
            return "\(first)/\(parts[1])"
        }
        return String(first)
    }

    static func friendlyPackageName(_ package: String) -> String {
        package.hasPrefix("@") ? String(package.dropFirst()) : package
    }

    /// 去掉版本号和架构后缀：`grok-1.0.112-macos-aarch64` → `grok`。
    static func normalizedCLIName(_ executableName: String) -> String {
        let lower = executableName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let stripped = lower.replacingOccurrences(
            of: #"[-_]\d+(\.\d+)*(-[a-z0-9]+)*$"#,
            with: "",
            options: .regularExpression
        )
        return stripped.isEmpty ? lower : stripped
    }

    static func abbreviatePath(_ path: String, home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> String {
        var text = path
        let inHome: Bool
        if text == home {
            text = "~"
            inHome = true
        } else if home != "/", text.hasPrefix(home + "/") {
            text = "~" + text.dropFirst(home.count)
            inHome = true
        } else {
            inHome = false
        }
        let limit = 56
        if text.count > limit {
            let components = text.split(separator: "/")
            if components.count > 3 {
                let prefix = inHome ? "~/…/" : (path.hasPrefix("/") ? "/…/" : "…/")
                text = prefix + components.suffix(2).joined(separator: "/")
            }
        }
        return text
    }
}
