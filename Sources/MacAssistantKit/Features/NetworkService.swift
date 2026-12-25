import Foundation
import Darwin

public struct NetworkInterface: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let ipv4: String

    public init(name: String, ipv4: String) {
        self.id = name
        self.name = name
        self.ipv4 = ipv4
    }
}

public struct NetworkLinkCounter: Sendable, Equatable {
    public let name: String
    public let bytesIn: UInt64
    public let bytesOut: UInt64

    public init(name: String, bytesIn: UInt64, bytesOut: UInt64) {
        self.name = name
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }
}

public struct NetworkInterfaceRate: Identifiable, Sendable, Equatable {
    public var id: String { name }
    public let name: String
    public let bytesInPerSecond: Double
    public let bytesOutPerSecond: Double
}

public struct NetworkRateSnapshot: Sendable, Equatable {
    public let bytesInPerSecond: Double
    public let bytesOutPerSecond: Double
    public let sessionBytesIn: UInt64
    public let sessionBytesOut: UInt64
    public let interfaces: [NetworkInterfaceRate]

    public static let empty = NetworkRateSnapshot(
        bytesInPerSecond: 0,
        bytesOutPerSecond: 0,
        sessionBytesIn: 0,
        sessionBytesOut: 0,
        interfaces: []
    )
}

public struct ListeningPort: Identifiable, Sendable {
    public let id = UUID()
    public let command: String
    public let pid: String
    public let name: String
    public let node: String

    public init(command: String, pid: String, name: String, node: String) {
        self.command = command
        self.pid = pid
        self.name = name
        self.node = node
    }

    public func refers(to port: Int) -> Bool {
        name.hasSuffix(":\(port)")
    }
}

public struct NetworkRateTracker: Sendable {
    private var previousCounters: [NetworkLinkCounter]
    private var previousAt: Date
    private var sessionBytesIn: UInt64 = 0
    private var sessionBytesOut: UInt64 = 0

    public init(
        now: Date = Date(),
        counters: [NetworkLinkCounter] = NetworkService.linkCounters()
    ) {
        self.previousCounters = counters
        self.previousAt = now
    }

    public mutating func tick(
        now: Date = Date(),
        counters: [NetworkLinkCounter] = NetworkService.linkCounters()
    ) -> NetworkRateSnapshot {
        let interval = now.timeIntervalSince(previousAt)
        let snapshot = NetworkService.rates(
            previous: previousCounters,
            current: counters,
            interval: interval,
            accumulatedSessionIn: sessionBytesIn,
            accumulatedSessionOut: sessionBytesOut
        )
        sessionBytesIn = snapshot.sessionBytesIn
        sessionBytesOut = snapshot.sessionBytesOut
        previousCounters = counters
        previousAt = now
        return snapshot
    }
}

public enum NetworkService {

    /// 排除虚拟/隧道/P2P/桥接/回环网卡前缀，避免 VPN 或本地代理流量被重复计数。
    public static let excludedInterfacePrefixes: [String] = [
        "lo", "utun", "ipsec", "ppp", "awdl", "llw", "bridge", "vmenet", "anpi", "gif", "stf"
    ]

    /// 关键 macOS 系统进程，禁止通过端口工具结束，防止桌面/网络/登录服务崩溃。
    public static let protectedProcessNames: Set<String> = [
        "kernel_task",
        "launchd",
        "WindowServer",
        "loginwindow",
        "ControlCenter",
        "mDNSResponder",
        "rapportd",
        "opendirectoryd",
        "securityd",
        "taskgated",
        "runningboardd"
    ]

    public static func isExcludedInterface(_ name: String) -> Bool {
        let lower = name.lowercased()
        return excludedInterfacePrefixes.contains { lower.hasPrefix($0) }
    }

    /// 通过 getifaddrs 读取本机各网卡的 IPv4 地址(排除回环)。
    public static func localInterfaces() -> [NetworkInterface] {
        var result: [NetworkInterface] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let addr = current.pointee.ifa_addr
            if let addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: current.pointee.ifa_name)
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                               &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: host)
                    if ip != "127.0.0.1" {
                        result.append(NetworkInterface(name: name, ipv4: ip))
                    }
                }
            }
            pointer = current.pointee.ifa_next
        }
        return result
    }

    /// 非回环且非虚拟/隧道网卡的 64 位累计收发字节（通过 sysctl NET_RT_IFLIST2 / if_data64 读取，不会在 4 GiB 回绕）。
    public static func linkCounters() -> [NetworkLinkCounter] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &len, nil, 0) == 0, len > 0 else {
            return []
        }

        var buffer = [UInt8](repeating: 0, count: len + 2048)
        var actualLen = buffer.count
        if sysctl(&mib, UInt32(mib.count), &buffer, &actualLen, nil, 0) != 0 {
            guard errno == ENOMEM,
                  sysctl(&mib, UInt32(mib.count), nil, &len, nil, 0) == 0,
                  len > 0 else {
                return []
            }
            buffer = [UInt8](repeating: 0, count: len + 4096)
            actualLen = buffer.count
            guard sysctl(&mib, UInt32(mib.count), &buffer, &actualLen, nil, 0) == 0 else {
                return []
            }
        }

        var result: [String: NetworkLinkCounter] = [:]
        buffer.withUnsafeBytes { rawBuffer in
            var offset = 0
            while offset + 4 <= actualLen {
                let msgLen = Int(rawBuffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                let msgType = rawBuffer.loadUnaligned(fromByteOffset: offset + 3, as: UInt8.self)
                guard msgLen > 0, offset + msgLen <= actualLen else { break }
                defer { offset += msgLen }

                guard msgType == UInt8(RTM_IFINFO2),
                      msgLen >= MemoryLayout<if_msghdr2>.size else {
                    continue
                }
                let ifm = rawBuffer.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                guard (ifm.ifm_flags & IFF_LOOPBACK) == 0 else { continue }

                var nameBuf = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                guard if_indextoname(UInt32(ifm.ifm_index), &nameBuf) != nil else { continue }
                let name = String(cString: nameBuf)
                guard !name.isEmpty, !isExcludedInterface(name) else { continue }

                result[name] = NetworkLinkCounter(
                    name: name,
                    bytesIn: ifm.ifm_data.ifi_ibytes,
                    bytesOut: ifm.ifm_data.ifi_obytes
                )
            }
        }
        return result.values.sorted { $0.name < $1.name }
    }

    public static func rates(
        previous: [NetworkLinkCounter],
        current: [NetworkLinkCounter],
        interval: TimeInterval,
        sessionStart: [NetworkLinkCounter]
    ) -> NetworkRateSnapshot {
        let currentByName = Dictionary(uniqueKeysWithValues: current.filter { !isExcludedInterface($0.name) }.map { ($0.name, $0) })
        let previousByName = Dictionary(uniqueKeysWithValues: previous.filter { !isExcludedInterface($0.name) }.map { ($0.name, $0) })
        let startByName = Dictionary(uniqueKeysWithValues: sessionStart.filter { !isExcludedInterface($0.name) }.map { ($0.name, $0) })
        let measuredInterval = interval >= 0.15 ? interval : nil
        var interfaces: [NetworkInterfaceRate] = []
        var totalIn: Double = 0
        var totalOut: Double = 0
        var sessionIn: UInt64 = 0
        var sessionOut: UInt64 = 0

        for name in currentByName.keys.sorted() {
            guard let cur = currentByName[name] else { continue }
            let currentIn = cur.bytesIn
            let currentOut = cur.bytesOut
            let previousIn = previousByName[name]?.bytesIn ?? currentIn
            let previousOut = previousByName[name]?.bytesOut ?? currentOut
            let startIn = startByName[name]?.bytesIn ?? currentIn
            let startOut = startByName[name]?.bytesOut ?? currentOut

            let deltaIn = monotonicDelta64(previousIn, currentIn)
            let deltaOut = monotonicDelta64(previousOut, currentOut)
            let inbound = measuredInterval.map { Double(deltaIn) / $0 } ?? 0
            let outbound = measuredInterval.map { Double(deltaOut) / $0 } ?? 0
            totalIn += inbound
            totalOut += outbound
            sessionIn = saturatingAdd(sessionIn, monotonicDelta64(startIn, currentIn))
            sessionOut = saturatingAdd(sessionOut, monotonicDelta64(startOut, currentOut))

            if inbound >= 1 || outbound >= 1 {
                interfaces.append(
                    NetworkInterfaceRate(name: name, bytesInPerSecond: inbound, bytesOutPerSecond: outbound)
                )
            }
        }

        return NetworkRateSnapshot(
            bytesInPerSecond: totalIn,
            bytesOutPerSecond: totalOut,
            sessionBytesIn: sessionIn,
            sessionBytesOut: sessionOut,
            interfaces: interfaces
        )
    }

    /// 增量累加会话总流量：每次采样只把本周期正向差值加到会话累计值上，忽略网卡复位导致的负跳变且不会在 4 GiB 回绕。
    public static func rates(
        previous: [NetworkLinkCounter],
        current: [NetworkLinkCounter],
        interval: TimeInterval,
        accumulatedSessionIn: UInt64,
        accumulatedSessionOut: UInt64
    ) -> NetworkRateSnapshot {
        let currentByName = Dictionary(uniqueKeysWithValues: current.filter { !isExcludedInterface($0.name) }.map { ($0.name, $0) })
        let previousByName = Dictionary(uniqueKeysWithValues: previous.filter { !isExcludedInterface($0.name) }.map { ($0.name, $0) })
        let measuredInterval = interval >= 0.15 ? interval : nil
        var interfaces: [NetworkInterfaceRate] = []
        var totalIn: Double = 0
        var totalOut: Double = 0
        var sessionIn = accumulatedSessionIn
        var sessionOut = accumulatedSessionOut

        for name in currentByName.keys.sorted() {
            guard let cur = currentByName[name] else { continue }
            let currentIn = cur.bytesIn
            let currentOut = cur.bytesOut
            let previousIn = previousByName[name]?.bytesIn ?? currentIn
            let previousOut = previousByName[name]?.bytesOut ?? currentOut

            let deltaIn = monotonicDelta64(previousIn, currentIn)
            let deltaOut = monotonicDelta64(previousOut, currentOut)
            let inbound = measuredInterval.map { Double(deltaIn) / $0 } ?? 0
            let outbound = measuredInterval.map { Double(deltaOut) / $0 } ?? 0
            totalIn += inbound
            totalOut += outbound
            sessionIn = saturatingAdd(sessionIn, deltaIn)
            sessionOut = saturatingAdd(sessionOut, deltaOut)

            if inbound >= 1 || outbound >= 1 {
                interfaces.append(
                    NetworkInterfaceRate(name: name, bytesInPerSecond: inbound, bytesOutPerSecond: outbound)
                )
            }
        }

        return NetworkRateSnapshot(
            bytesInPerSecond: totalIn,
            bytesOutPerSecond: totalOut,
            sessionBytesIn: sessionIn,
            sessionBytesOut: sessionOut,
            interfaces: interfaces
        )
    }

    public static func formatBytesPerSecond(_ rate: Double) -> String {
        let bytes = Int64(max(0, rate.rounded()))
        return L("network.rate.perSecond", FileSystemHelper.humanReadableSize(bytes))
    }

    static func monotonicDelta64(_ previous: UInt64, _ current: UInt64) -> UInt64 {
        current >= previous ? (current - previous) : 0
    }

    private static func saturatingAdd(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? UInt64.max : sum
    }

    /// 列出占用某端口的进程（LISTEN 以外的状态也会出现），使用机器可读的 `-F pcnPt`。
    public static func processes(onPort port: Int) -> [PortProcess] {
        guard port > 0, port <= 65535 else { return [] }
        guard let r = try? Shell.run("/usr/sbin/lsof", ["-nP", "-i", ":\(port)", "-F", "pcnPt"]),
              r.succeeded || !r.stdout.isEmpty else { return [] }
        return parseLsofPortProcesses(r.stdout)
    }

    public static func killCommand(pids: [String], force: Bool) -> String {
        "kill \(force ? "-9" : "-15") \(pids.joined(separator: " "))"
    }

    @discardableResult
    public static func kill(pids: [String], force: Bool) throws -> CommandResult {
        let validated = try validateKillTargets(pids: pids)
        guard !validated.isEmpty else {
            return CommandResult(exitCode: 0, stdout: L("repair.kill.no-process"), stderr: "")
        }
        let arguments = [force ? "-9" : "-15"] + validated.map(String.init)
        let local = try Shell.run("/bin/kill", arguments)
        if needsPrivilege(local) {
            return try AdminRunner.run(executable: "/bin/kill", arguments: arguments)
        }
        return local
    }

    static func validateKillTargets(
        pids: [String],
        selfPid: Int32 = ProcessInfo.processInfo.processIdentifier,
        processNameLookup: (Int32) -> String? = NetworkService.processName(for:)
    ) throws -> [Int32] {
        let validated = pids.compactMap(Int32.init)
        guard validated.count == pids.count, validated.allSatisfy({ $0 > 1 && $0 != selfPid }) else {
            throw NSError(
                domain: "NetworkService",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L("repair.error.invalid-pid-list")]
            )
        }
        for pid in validated {
            if let name = processNameLookup(pid), protectedProcessNames.contains(name) {
                throw NSError(
                    domain: "NetworkService",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: L("memory.error.protected-process", name)]
                )
            }
        }
        return validated
    }

    static func processName(for pid: Int32) -> String? {
        guard pid > 0 else { return nil }
        var nameBuf = [CChar](repeating: 0, count: 256)
        let len = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
        if len > 0 {
            let name = String(cString: nameBuf)
            if !name.isEmpty { return name }
        }
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        if sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0,
           size >= MemoryLayout<kinfo_proc>.size {
            let comm = withUnsafeBytes(of: info.kp_proc.p_comm) { raw -> String in
                let bytes = raw.prefix { $0 != 0 }
                return String(decoding: bytes, as: UTF8.self)
            }
            if !comm.isEmpty { return comm }
        }
        return nil
    }

    private static func needsPrivilege(_ result: CommandResult) -> Bool {
        if result.succeeded { return false }
        let text = (result.stdout + result.stderr).lowercased()
        return text.contains("operation not permitted")
            || text.contains("permission denied")
            || text.contains("not permitted")
            || text.contains("eperm")
    }

    /// 列出处于 LISTEN 状态的 TCP 端口(基于机器可读的 `lsof -F pcnPt`)。
    public static func listeningPorts() -> [ListeningPort] {
        guard let result = try? Shell.run("/usr/sbin/lsof",
                                          ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcnPt"]),
              result.succeeded || !result.stdout.isEmpty else { return [] }
        return parseLsofListeningPorts(result.stdout)
    }

    static func parseLsofListeningPorts(_ output: String) -> [ListeningPort] {
        var ports: [ListeningPort] = []
        var currentPID = ""
        var currentCommand = ""
        var currentProto = ""
        var currentType = ""
        var currentName = ""

        func flushFD() {
            guard !currentPID.isEmpty, !currentCommand.isEmpty, !currentName.isEmpty else {
                currentProto = ""
                currentType = ""
                currentName = ""
                return
            }
            let node = currentProto.isEmpty ? currentType : currentProto
            ports.append(ListeningPort(
                command: currentCommand,
                pid: currentPID,
                name: currentName,
                node: node
            ))
            currentProto = ""
            currentType = ""
            currentName = ""
        }

        for rawLine in output.split(whereSeparator: \.isNewline) {
            guard let prefix = rawLine.first else { continue }
            let value = String(rawLine.dropFirst())
            switch prefix {
            case "p":
                flushFD()
                currentPID = value.trimmingCharacters(in: .whitespacesAndNewlines)
                currentCommand = ""
            case "c":
                currentCommand = unescapeLsofField(value)
            case "f":
                flushFD()
            case "P":
                currentProto = value.trimmingCharacters(in: .whitespacesAndNewlines)
            case "t":
                currentType = value.trimmingCharacters(in: .whitespacesAndNewlines)
            case "n":
                currentName = unescapeLsofField(value)
            default:
                continue
            }
        }
        flushFD()
        return ports
    }

    static func parseLsofPortProcesses(_ output: String) -> [PortProcess] {
        var seen = Set<String>()
        var result: [PortProcess] = []
        var currentPID = ""
        var currentCommand = ""

        func flushProcess() {
            guard !currentPID.isEmpty, !currentCommand.isEmpty else { return }
            if seen.insert(currentPID).inserted {
                result.append(PortProcess(pid: currentPID, command: currentCommand))
            }
        }

        for rawLine in output.split(whereSeparator: \.isNewline) {
            guard let prefix = rawLine.first else { continue }
            let value = String(rawLine.dropFirst())
            switch prefix {
            case "p":
                flushProcess()
                currentPID = value.trimmingCharacters(in: .whitespacesAndNewlines)
                currentCommand = ""
            case "c":
                currentCommand = unescapeLsofField(value)
            default:
                continue
            }
        }
        flushProcess()
        return result
    }

    /// 还原 `lsof -F` 中的 `\xHH` 字节转义（如空格 `\x20` 或多字节 UTF-8 进程名）。
    static func unescapeLsofField(_ value: String) -> String {
        let utf8 = Array(value.utf8)
        var output: [UInt8] = []
        output.reserveCapacity(utf8.count)
        var i = 0
        while i < utf8.count {
            if utf8[i] == 0x5C, // '\'
               i + 3 < utf8.count,
               utf8[i + 1] == 0x78, // 'x'
               let hi = hexNibble(utf8[i + 2]),
               let lo = hexNibble(utf8[i + 3]) {
                output.append((hi << 4) | lo)
                i += 4
            } else {
                output.append(utf8[i])
                i += 1
            }
        }
        return String(decoding: output, as: UTF8.self)
    }

    private static func hexNibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: return byte - 0x30
        case 0x41...0x46: return byte - 0x41 + 10
        case 0x61...0x66: return byte - 0x61 + 10
        default: return nil
        }
    }

    /// 使用 `inet_pton` 校验字符串是否为合法 IPv4 或 IPv6 地址。
    public static func isValidIPAddress(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count < 64, !trimmed.contains("\0") else { return false }
        var addr4 = in_addr()
        if inet_pton(AF_INET, trimmed, &addr4) == 1 {
            return true
        }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, trimmed, &addr6) == 1 {
            return true
        }
        return false
    }

    /// 尝试获取公网 IP(需要网络访问,可能失败)，启用 `-f` 并在返回前用 `inet_pton` 校验。
    public static func publicIP() -> String? {
        for host in ["https://api.ipify.org", "https://ifconfig.me/ip"] {
            if let result = try? Shell.run("/usr/bin/curl", ["-fs", "--max-time", "6", host]),
               result.succeeded {
                let ip = result.trimmedOutput
                if isValidIPAddress(ip) { return ip }
            }
        }
        return nil
    }

    static func pingInvocation(host: String, count: Int = 4) -> (executable: String, arguments: [String])? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("-"),
              trimmed.range(of: #"^[A-Za-z0-9._:%-]+$"#, options: .regularExpression) != nil else {
            return nil
        }
        let clampedCount = max(1, min(count, 20))
        if trimmed.contains(":") {
            // macOS /sbin/ping6 中 -t 是 ICMPv6 Node Information 查询开关，并非超时参数。
            return ("/sbin/ping6", ["-c", "\(clampedCount)", "--", trimmed])
        }
        return ("/sbin/ping", ["-c", "\(clampedCount)", "-t", "15", "--", trimmed])
    }

    public static func ping(host: String, count: Int = 4) throws -> CommandResult {
        guard let invocation = pingInvocation(host: host, count: count) else {
            return CommandResult(exitCode: 2, stdout: "", stderr: "Invalid host: \(host)")
        }
        return try Shell.run(invocation.executable, invocation.arguments)
    }

    /// 刷新 DNS 缓存需要管理员权限。
    public static let flushDNSCommand = "sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder"

    @discardableResult
    public static func flushDNS() throws -> CommandResult {
        try AdminRunner.runSequence([
            try AdminRunner.PrivilegedCommand(
                executable: "/usr/bin/dscacheutil",
                arguments: ["-flushcache"]
            ),
            try AdminRunner.PrivilegedCommand(
                executable: "/usr/bin/killall",
                arguments: ["-HUP", "mDNSResponder"]
            )
        ])
    }
}
