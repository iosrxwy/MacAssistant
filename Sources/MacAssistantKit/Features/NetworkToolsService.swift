import CryptoKit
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
        let formattedHost: String
        if host.contains(":"), !(host.hasPrefix("[") && host.hasSuffix("]")) {
            formattedHost = "[\(host)]"
        } else {
            formattedHost = host
        }
        return "\(formattedHost):\(port)"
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

    public static func isValidProxyHost(_ host: String) -> Bool {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed == host, trimmed.count <= 255 else { return false }
        let unwrapped: String
        if trimmed.hasPrefix("[") || trimmed.hasSuffix("]") {
            guard trimmed.hasPrefix("["), trimmed.hasSuffix("]"), trimmed.count > 2 else { return false }
            unwrapped = String(trimmed.dropFirst().dropLast())
        } else {
            unwrapped = trimmed
        }
        if unwrapped.contains(":") {
            return NetworkService.isValidIPAddress(unwrapped)
        }
        guard !unwrapped.hasPrefix("-") else { return false }
        return unwrapped.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39)
                || (v >= 0x41 && v <= 0x5A)
                || (v >= 0x61 && v <= 0x7A)
                || v == 0x2E
                || v == 0x2D
        }
    }

    private static func validatedEndpoint(_ endpoint: ProxyEndpoint?) -> ProxyEndpoint? {
        guard let endpoint,
              (1...65535).contains(endpoint.port),
              isValidProxyHost(endpoint.host) else {
            return nil
        }
        return endpoint
    }

    /// 生成可直接粘贴到 zsh/bash 终端的代理环境变量命令（单引号包裹并校验主机名/IPv6）。
    public var shellExportSnippet: String? {
        var lines: [String] = []
        let safeHTTP = Self.validatedEndpoint(http)
        let safeHTTPS = Self.validatedEndpoint(https)
        let safeSOCKS = Self.validatedEndpoint(socks)

        if let safeHTTP {
            lines.append("export http_proxy=\(AdminRunner.shellQuote("http://\(safeHTTP.address)"))")
        }
        if let safeHTTPS {
            lines.append("export https_proxy=\(AdminRunner.shellQuote("http://\(safeHTTPS.address)"))")
        } else if let safeHTTP {
            lines.append("export https_proxy=\(AdminRunner.shellQuote("http://\(safeHTTP.address)"))")
        }
        if let safeSOCKS {
            lines.append("export all_proxy=\(AdminRunner.shellQuote("socks5://\(safeSOCKS.address)"))")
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

    public static func decodeHostsData(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    public static func readSystemHostsChecked(path: String = systemHostsPath) throws -> String {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return decodeHostsData(data)
    }

    public static func readSystemHosts(path: String = systemHostsPath) -> String {
        (try? readSystemHostsChecked(path: path)) ?? ""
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

    /// 统一将 `\r\n` 和孤立 `\r` 规范为 `\n`，并确保末尾带换行符。
    public static func normalizeHostsContent(_ content: String) -> String {
        let unix = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return unix.hasSuffix("\n") ? unix : unix + "\n"
    }

    /// 检查内容里是否保留了 `127.0.0.1` 的 `localhost` 映射，便于在 UI 提示防误删。
    public static func containsLocalhostMapping(_ content: String) -> Bool {
        let unix = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimSet = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\r"))
        for rawLine in unix.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first?
                .trimmingCharacters(in: trimSet) ?? ""
            guard !line.isEmpty else { continue }
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" })
            if fields.count >= 2, fields[0] == "127.0.0.1", fields.dropFirst().contains("localhost") {
                return true
            }
        }
        return false
    }

    /// 统计有效 hosts 规则行数（忽略空行和注释行，兼容 CRLF/CR）。
    public static func activeRuleCount(in content: String) -> Int {
        let unix = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimSet = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\r"))
        return unix.split(separator: "\n").reduce(0) { count, rawLine in
            let line = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first?
                .trimmingCharacters(in: trimSet) ?? ""
            return count + (line.isEmpty ? 0 : 1)
        }
    }

    static func preserveOriginalBackupIfNeeded(
        state: inout HostsProfileStoreState,
        hostsPath: String = systemHostsPath,
        storeURL: URL? = nil
    ) throws {
        guard state.originalBackup == nil else { return }
        let existing: String
        do {
            existing = try readSystemHostsChecked(path: hostsPath)
        } catch {
            throw HostsProfileError.applyFailed(error.localizedDescription)
        }
        if !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            state.originalBackup = existing
            try? saveState(state, storeURL: storeURL)
        }
    }

    static func buildPrivilegedApplyScript(
        sourcePath: String,
        expectedSHA256: String,
        stagingPath: String
    ) throws -> String {
        guard sourcePath.hasPrefix("/"),
              !sourcePath.contains("\0"),
              !sourcePath.contains("..") else {
            throw HostsProfileError.invalidContent
        }
        guard expectedSHA256.count == 64,
              expectedSHA256.unicodeScalars.allSatisfy({
                  ($0.value >= 0x30 && $0.value <= 0x39) || ($0.value >= 0x61 && $0.value <= 0x66)
              }) else {
            throw HostsProfileError.invalidContent
        }
        guard stagingPath.hasPrefix("/etc/.hosts.macassistant."),
              !stagingPath.contains("\0"),
              !stagingPath.contains(".."),
              stagingPath.range(of: #"^/etc/\.hosts\.macassistant\.[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else {
            throw HostsProfileError.invalidContent
        }

        let qSrc = AdminRunner.shellQuote(sourcePath)
        let qStage = AdminRunner.shellQuote(stagingPath)
        let qDest = AdminRunner.shellQuote(systemHostsPath)
        let qHash = AdminRunner.shellQuote(expectedSHA256)

        // 先以 root:wheel 0644 安装到 /etc/ 下的 root 独占暂存文件，再对暂存文件校验 SHA-256，
        // 校验通过后原子 mv -f 覆盖 /etc/hosts，彻底消除 TOCTOU 与半写风险。
        return "set -eu; SRC=\(qSrc); STAGE=\(qStage); trap '/bin/rm -f \"$STAGE\"' EXIT; [ ! -L \"$SRC\" ]; /usr/bin/install -o root -g wheel -m 0644 \"$SRC\" \"$STAGE\"; ACTUAL=$(/usr/bin/shasum -a 256 \"$STAGE\" | /usr/bin/cut -d ' ' -f 1); [ \"$ACTUAL\" = \(qHash) ]; /bin/mv -f \"$STAGE\" \(qDest); trap - EXIT; /usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder || true"
    }

    /// 首次写入前自动保存原始 `/etc/hosts` 备份，随后经系统授权框原子校验替换 `/etc/hosts` 并刷新 DNS 缓存。
    @discardableResult
    public static func applyHostsContent(
        _ content: String,
        appliedProfileID: UUID? = nil,
        storeURL: URL? = nil
    ) throws -> CommandResult {
        try validateContent(content)

        var state = loadState(storeURL: storeURL)
        try preserveOriginalBackupIfNeeded(state: &state, hostsPath: systemHostsPath, storeURL: storeURL)

        let normalized = normalizeHostsContent(content)
        let payload = Data(normalized.utf8)
        let expectedSHA256 = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()

        let token = UUID().uuidString
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("macassistant-hosts-\(token).tmp")
        try payload.write(to: tempURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let stagingPath = "/etc/.hosts.macassistant.\(token).tmp"
        let shellCommand = try buildPrivilegedApplyScript(
            sourcePath: tempURL.standardizedFileURL.path,
            expectedSHA256: expectedSHA256,
            stagingPath: stagingPath
        )
        let script = AdminRunner.makeScript(for: shellCommand)
        let result = try Shell.run("/usr/bin/osascript", ["-e", script])
        if AdminRunner.isCancelled(result) {
            throw HostsProfileError.cancelled
        }
        guard result.succeeded else {
            let out = result.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            throw HostsProfileError.applyFailed(out.isEmpty ? "install /etc/hosts failed (\(result.exitCode))" : out)
        }

        state.lastAppliedProfileID = appliedProfileID
        try? saveState(state, storeURL: storeURL)
        return result
    }
}
