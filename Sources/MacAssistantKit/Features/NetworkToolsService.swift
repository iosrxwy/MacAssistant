import Foundation
import SystemConfiguration

// MARK: - 本机代理状态

public struct ProxyEndpoint: Equatable, Hashable, Sendable {
    public let host: String
    public let port: Int

    public init(host: String, port: Int) {
        self.host = host
        self.port = port
    }

    public var address: String {
        "\(host):\(port)"
    }
}

public struct SystemProxySnapshot: Equatable, Sendable {
    public let http: ProxyEndpoint?
    public let https: ProxyEndpoint?
    public let socks: ProxyEndpoint?
    public let pacURL: String?
    public let exceptions: [String]

    public init(
        http: ProxyEndpoint? = nil,
        https: ProxyEndpoint? = nil,
        socks: ProxyEndpoint? = nil,
        pacURL: String? = nil,
        exceptions: [String] = []
    ) {
        self.http = http
        self.https = https
        self.socks = socks
        self.pacURL = pacURL
        self.exceptions = exceptions
    }

    public var hasAnyActiveProxy: Bool {
        http != nil || https != nil || socks != nil || pacURL != nil
    }

    /// 生成可直接粘贴到 zsh/bash 终端的代理环境变量命令。
    public var shellExportSnippet: String? {
        var lines: [String] = []
        if let http {
            lines.append("export http_proxy=\"http://\(http.address)\"")
        }
        if let https {
            lines.append("export https_proxy=\"http://\(https.address)\"")
        } else if let http {
            lines.append("export https_proxy=\"http://\(http.address)\"")
        }
        if let socks {
            lines.append("export all_proxy=\"socks5://\(socks.address)\"")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    public static let shellUnsetSnippet = "unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY"

    /// 读取 macOS 当前生效的系统代理配置（只读，无需权限）。
    public static func readCurrent() -> SystemProxySnapshot {
        guard let raw = SCDynamicStoreCopyProxies(nil) as? [String: Any] else {
            return SystemProxySnapshot()
        }
        return parse(dictionary: raw)
    }

    /// 纯解析函数，方便单元测试。
    public static func parse(dictionary: [String: Any]) -> SystemProxySnapshot {
        func endpoint(enableKey: String, hostKey: String, portKey: String) -> ProxyEndpoint? {
            let enabled = (dictionary[enableKey] as? NSNumber)?.intValue == 1
            guard enabled,
                  let host = (dictionary[hostKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !host.isEmpty,
                  let port = (dictionary[portKey] as? NSNumber)?.intValue,
                  (1...65535).contains(port)
            else {
                return nil
            }
            return ProxyEndpoint(host: host, port: port)
        }

        let http = endpoint(
            enableKey: kSCPropNetProxiesHTTPEnable as String,
            hostKey: kSCPropNetProxiesHTTPProxy as String,
            portKey: kSCPropNetProxiesHTTPPort as String
        )
        let https = endpoint(
            enableKey: kSCPropNetProxiesHTTPSEnable as String,
            hostKey: kSCPropNetProxiesHTTPSProxy as String,
            portKey: kSCPropNetProxiesHTTPSPort as String
        )
        let socks = endpoint(
            enableKey: kSCPropNetProxiesSOCKSEnable as String,
            hostKey: kSCPropNetProxiesSOCKSProxy as String,
            portKey: kSCPropNetProxiesSOCKSPort as String
        )

        let pacEnabled = (dictionary[kSCPropNetProxiesProxyAutoConfigEnable as String] as? NSNumber)?.intValue == 1
        let pacURL: String? = {
            guard pacEnabled,
                  let url = (dictionary[kSCPropNetProxiesProxyAutoConfigURLString as String] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                  !url.isEmpty
            else {
                return nil
            }
            return url
        }()

        let exceptions = (dictionary[kSCPropNetProxiesExceptionsList as String] as? [String]) ?? []

        return SystemProxySnapshot(
            http: http,
            https: https,
            socks: socks,
            pacURL: pacURL,
            exceptions: exceptions
        )
    }
}

// MARK: - Hosts 方案管理

public struct HostsProfile: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var content: String
    public var updatedAt: Date

    public init(id: UUID = UUID(), name: String, content: String, updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.content = content
        self.updatedAt = updatedAt
    }
}

public struct HostsProfileStoreState: Codable, Equatable, Sendable {
    public var profiles: [HostsProfile]
    public var originalBackup: String?
    public var lastAppliedProfileID: UUID?

    public init(
        profiles: [HostsProfile] = [],
        originalBackup: String? = nil,
        lastAppliedProfileID: UUID? = nil
    ) {
        self.profiles = profiles
        self.originalBackup = originalBackup
        self.lastAppliedProfileID = lastAppliedProfileID
    }
}

public enum HostsProfileError: LocalizedError, Equatable {
    case invalidContent
    case cancelled
    case applyFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidContent: return L("network.hosts.error.invalid")
        case .cancelled: return L("network.hosts.error.cancelled")
        case let .applyFailed(msg): return msg
        }
    }
}

public enum HostsProfileService {

    public static let systemHostsPath = "/etc/hosts"

    public static func defaultStoreURL(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory
            .appendingPathComponent("Library/Application Support/MacAssistant", isDirectory: true)
            .appendingPathComponent("hosts-profiles.json")
    }

    public static func readSystemHosts(path: String = systemHostsPath) -> String {
        (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }

    public static func loadState(storeURL: URL? = nil) -> HostsProfileStoreState {
        let url = storeURL ?? defaultStoreURL()
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(HostsProfileStoreState.self, from: data)
        else {
            return HostsProfileStoreState()
        }
        return state
    }

    public static func saveState(_ state: HostsProfileStoreState, storeURL: URL? = nil) throws {
        let url = storeURL ?? defaultStoreURL()
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func validateContent(_ content: String) throws {
        guard !content.contains("\0") else {
            throw HostsProfileError.invalidContent
        }
    }

    /// 检查内容里是否保留了 `127.0.0.1` 的 `localhost` 映射，便于在 UI 提示防误删。
    public static func containsLocalhostMapping(_ content: String) -> Bool {
        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first?
                .trimmingCharacters(in: .whitespaces) ?? ""
            guard !line.isEmpty else { continue }
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if fields.count >= 2, fields[0] == "127.0.0.1", fields.dropFirst().contains("localhost") {
                return true
            }
        }
        return false
    }

    /// 统计有效 hosts 规则行数（忽略空行和注释行）。
    public static func activeRuleCount(in content: String) -> Int {
        content.split(separator: "\n").reduce(0) { count, rawLine in
            let line = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first?
                .trimmingCharacters(in: .whitespaces) ?? ""
            return count + (line.isEmpty ? 0 : 1)
        }
    }

    /// 首次写入前自动保存原始 `/etc/hosts` 备份，随后经系统授权框覆盖 `/etc/hosts` 并刷新 DNS 缓存。
    @discardableResult
    public static func applyHostsContent(
        _ content: String,
        appliedProfileID: UUID? = nil,
        storeURL: URL? = nil
    ) throws -> CommandResult {
        try validateContent(content)

        var state = loadState(storeURL: storeURL)
        if state.originalBackup == nil {
            state.originalBackup = readSystemHosts()
            try? saveState(state, storeURL: storeURL)
        }

        let normalized = content.hasSuffix("\n") ? content : content + "\n"
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("macassistant-hosts-\(UUID().uuidString).tmp")
        try Data(normalized.utf8).write(to: tempURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tempURL.path)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let copyCmd = try AdminRunner.PrivilegedCommand(
            executable: "/bin/cp",
            arguments: [tempURL.standardizedFileURL.path, systemHostsPath]
        )
        let flushCmd = try AdminRunner.PrivilegedCommand(
            executable: "/usr/bin/dscacheutil",
            arguments: ["-flushcache"]
        )
        let hupCmd = try AdminRunner.PrivilegedCommand(
            executable: "/usr/bin/killall",
            arguments: ["-HUP", "mDNSResponder"]
        )

        let result = try AdminRunner.runSequence([copyCmd, flushCmd, hupCmd])
        if AdminRunner.isCancelled(result) {
            throw HostsProfileError.cancelled
        }
        guard result.succeeded else {
            let out = result.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            throw HostsProfileError.applyFailed(out.isEmpty ? "cp /etc/hosts failed (\(result.exitCode))" : out)
        }

        state.lastAppliedProfileID = appliedProfileID
        try? saveState(state, storeURL: storeURL)
        return result
    }
}
