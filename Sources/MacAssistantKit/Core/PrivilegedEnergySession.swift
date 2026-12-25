import CryptoKit
import Darwin
import Foundation
import Security

/// 快捷导航里的能耗模式。`pmset` 必须由 root 执行，系统授权框每次 `osascript` 都会再问一次。
/// 这里只在第一次切换时安装常驻 LaunchDaemon（或开发模式下拉起临时 root 辅助进程），之后切模式只往它的套接字写一行。
public final class PrivilegedEnergySession {
    public static let shared = PrivilegedEnergySession()

    public static let daemonLabel = "com.opensource.macassistant.energy"
    public static let daemonBinaryPath = "/Library/PrivilegedHelperTools/com.opensource.macassistant.energy"
    public static let daemonPlistPath = "/Library/LaunchDaemons/com.opensource.macassistant.energy.plist"
    public static let daemonSocketPath = "/var/run/com.opensource.macassistant.energy.sock"
    public static let expectedProtocolVersion = "2"

    public enum Outcome: Equatable {
        case applied
        case cancelled
        case failed
    }

    public enum BatteryHelperOutcome: Equatable, Sendable {
        case ok(String)
        case cancelled
        case failed
    }

    /// 通过 ARC 托管已连接的 Unix 套接字 fd，避免 `stop()` 与阻塞 I/O 并发关闭引发 fd 复用竞态。
    private final class ManagedSocket {
        let fd: Int32
        private let lock = NSLock()
        private var closed = false

        init(fd: Int32) {
            self.fd = fd
        }

        deinit {
            closeIfNeeded()
        }

        func shutdown() {
            lock.lock()
            let active = !closed && fd >= 0
            lock.unlock()
            if active {
                _ = Darwin.shutdown(fd, SHUT_RDWR)
            }
        }

        func closeIfNeeded() {
            lock.lock()
            let shouldClose = !closed && fd >= 0
            closed = true
            lock.unlock()
            if shouldClose {
                Darwin.close(fd)
            }
        }
    }

    /// 仅保护内存状态短读写，绝不跨 180s `openSession` 或 20s `readLine` 持有。
    private let stateLock = NSLock()
    /// 串行化所有发往辅助进程的请求与会话建立，防止命令交错。
    private let ioQueue = DispatchQueue(label: "com.macassistant.privileged-energy.io")
    private var launcher: Process?
    private var socket: ManagedSocket?
    private var usingDaemon = false
    private var outputPipe: Pipe?
    private var errorPipe: Pipe?
    private var generation: UInt64 = 0

    private init() {}

    /// 常驻 root 辅助进程当前是否已授权并在线。
    public var isAuthorized: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return isReadyLocked
    }

    /// 常驻 LaunchDaemon 是否已安装（磁盘文件就绪或当前正连接至常驻服务）。
    public var isDaemonInstalled: Bool {
        stateLock.lock()
        let connectedToDaemon = usingDaemon && socket != nil
        stateLock.unlock()
        if connectedToDaemon {
            return true
        }
        let fm = FileManager.default
        return fm.fileExists(atPath: Self.daemonPlistPath)
            && fm.fileExists(atPath: Self.daemonBinaryPath)
    }

    /// 尝试静默连接已安装的常驻 LaunchDaemon（零密码弹窗）。
    @discardableResult
    public func connectToDaemonIfAvailable() -> Bool {
        ioQueue.sync {
            connectToDaemonOnIOQueue()
        }
    }

    /// 改当前电源的能耗模式。0 自动，1 低电量，2 高电量。
    public func apply(onBattery: Bool, mode: Int) -> Outcome {
        guard let line = Self.commandLine(onBattery: onBattery, mode: mode) else {
            return .failed
        }
        switch ioQueue.sync(execute: { sendOnIOQueue(line, prompt: L("energy.auth.once")) }) {
        case .ok:
            return .applied
        case .cancelled:
            return .cancelled
        case .failed:
            return .failed
        }
    }

    /// 执行电池充电控制白名单 SMC 指令（复用同一个常驻 root 辅助进程，只弹一次授权框）。
    public func applyBatterySMC(_ command: String, prompt: String? = nil) -> BatteryHelperOutcome {
        guard Self.isAllowedBatterySMCCommand(command) else {
            return .failed
        }
        let message = prompt ?? L("battery.auth.once")
        return ioQueue.sync { sendOnIOQueue(command, prompt: message) }
    }

    /// 仅在已授权时发指令（不会弹出系统授权框），用于退出/休眠时的清理恢复。
    public func applyBatterySMCIfAuthorized(_ command: String) -> BatteryHelperOutcome {
        guard Self.isAllowedBatterySMCCommand(command) else {
            return .failed
        }
        return ioQueue.sync {
            if !isAuthorized && !connectToDaemonOnIOQueue() {
                return .failed
            }
            return sendOnExistingSocketOnIOQueue(command)
        }
    }

    /// 退出应用时断开与辅助进程的连接。若是常驻 LaunchDaemon 仅断开客户端套接字，绝不杀死常驻服务。
    public func stop() {
        let (sock, proc, wasDaemon) = detachSession()
        if let sock {
            _ = PrivilegedEnergyIO.sendQuitNonblocking(sock.fd)
            sock.shutdown()
        }
        if !wasDaemon, let proc, proc.isRunning {
            proc.terminate()
        }
    }

    /// 卸载常驻 LaunchDaemon 并恢复硬件正常充电。
    public func uninstallDaemon(prompt: String? = nil) -> BatteryHelperOutcome {
        ioQueue.sync {
            if isAuthorized || connectToDaemonOnIOQueue() {
                _ = sendOnExistingSocketOnIOQueue("smc reset")
            }
            let (sock, proc, wasDaemon) = detachSession()
            if let sock {
                _ = PrivilegedEnergyIO.sendQuitNonblocking(sock.fd)
                sock.shutdown()
            }
            if !wasDaemon, let proc, proc.isRunning {
                proc.terminate()
            }

            let script = Self.daemonUninstallScript()
            let appleScript = AdminRunner.makeScript(for: script, prompt: prompt ?? L("battery.auth.once"))
            do {
                let result = try Shell.run("/usr/bin/osascript", ["-e", appleScript])
                if result.succeeded {
                    return .ok("")
                }
                if AdminRunner.isCancelled(result) {
                    return .cancelled
                }
                return .failed
            } catch {
                return .failed
            }
        }
    }

    private func sendOnIOQueue(_ line: String, prompt: String) -> BatteryHelperOutcome {
        if !isAuthorized {
            invalidate()
            switch openSession(prompt: prompt) {
            case .ready:
                break
            case .cancelled:
                invalidate()
                return .cancelled
            case .failed:
                invalidate()
                return .failed
            }
        }
        return sendOnExistingSocketOnIOQueue(line)
    }

    private enum SocketSendResult {
        case outcome(BatteryHelperOutcome)
        case transportError(wasDaemon: Bool)
    }

    private func sendOnceOnExistingSocket(_ line: String) -> SocketSendResult {
        stateLock.lock()
        let sock = socket
        let gen = generation
        let outPipe = outputPipe
        let errPipe = errorPipe
        let ready = isReadyLocked
        let wasDaemon = usingDaemon
        stateLock.unlock()

        guard ready, let sock else {
            invalidate(expectedGeneration: gen)
            return .transportError(wasDaemon: wasDaemon)
        }

        if let outPipe { _ = PrivilegedEnergyIO.drain(outPipe) }
        if let errPipe { _ = PrivilegedEnergyIO.drain(errPipe) }

        guard PrivilegedEnergyIO.writeLine(sock.fd, line) else {
            invalidate(expectedGeneration: gen)
            return .transportError(wasDaemon: wasDaemon)
        }
        do {
            let reply = try PrivilegedEnergyIO.readLine(sock.fd, timeout: 20)
            if reply == "ok" {
                return .outcome(.ok(""))
            }
            if reply.hasPrefix("ok ") {
                return .outcome(.ok(String(reply.dropFirst(3))))
            }
            if reply == "no" {
                return .outcome(.failed)
            }
            invalidate(expectedGeneration: gen)
            return .transportError(wasDaemon: wasDaemon)
        } catch {
            invalidate(expectedGeneration: gen)
            return .transportError(wasDaemon: wasDaemon)
        }
    }

    private func sendOnExistingSocketOnIOQueue(_ line: String) -> BatteryHelperOutcome {
        switch sendOnceOnExistingSocket(line) {
        case let .outcome(result):
            return result
        case let .transportError(wasDaemon):
            // 常驻 daemon 空闲 30s 会断开客户端连接，此处无感重连一次并重试命令。
            if wasDaemon, connectToDaemonOnIOQueue() {
                switch sendOnceOnExistingSocket(line) {
                case let .outcome(retryResult):
                    return retryResult
                case .transportError:
                    return .failed
                }
            }
            return .failed
        }
    }

    /// 电池 SMC 白名单，与 `MacAssistantEnergyHelper/main.c` 里的 `apply_smc_line` 一一对应。
    public static func isAllowedBatterySMCCommand(_ command: String) -> Bool {
        switch command {
        case "smc probe",
             "smc charge pause",
             "smc charge resume",
             "smc adapter disable",
             "smc adapter enable",
             "smc led auto",
             "smc led off",
             "smc led green",
             "smc led amber",
             "smc reset":
            return true
        default:
            if command.hasPrefix("smc bclm ") {
                let raw = String(command.dropFirst("smc bclm ".count))
                guard !raw.isEmpty, raw.allSatisfy(\.isASCII), raw.allSatisfy(\.isNumber),
                      let value = Int(raw), (20...100).contains(value)
                else {
                    return false
                }
                return true
            }
            return false
        }
    }

    /// 和 `MacAssistantEnergyHelper` 里的 `strcmp` 是同一组指令。改文案时两边一起改。
    static func commandLine(onBattery: Bool, mode: Int) -> String? {
        let flag = onBattery ? "-b" : "-c"
        let line = "\(flag) \(mode)"
        let arguments = [flag, "powermode", String(mode)]
        guard AdminRunner.isAllowedPmsetInvocation(arguments) else { return nil }
        return line
    }

    static func launchShellCommand(helper: String, socketPath: String) -> String? {
        guard helper.hasPrefix("/"), socketPath.hasPrefix("/"),
              !helper.contains("\n"), !socketPath.contains("\n"),
              !helper.contains("\0"), !socketPath.contains("\0")
        else { return nil }
        return [
            "/usr/bin/env",
            "-i",
            "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
            helper,
            socketPath
        ].map(AdminRunner.shellQuote).joined(separator: " ")
    }

    static func helperPath() -> String? {
        guard let executable = Bundle.main.executableURL else { return nil }
        return helperPath(bundleURL: Bundle.main.bundleURL, executableURL: executable)
    }

    static func helperPath(bundleURL: URL, executableURL: URL) -> String? {
        let name = "MacAssistantEnergyHelper"
        let helpers = executableURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Helpers")
            .appendingPathComponent(name)
        let sibling = executableURL
            .deletingLastPathComponent()
            .appendingPathComponent(name)

        let resolvedBundle = bundleURL.resolvingSymlinksInPath().standardizedFileURL
        let resolvedExecDir = executableURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let resolvedExecutable = executableURL.resolvingSymlinksInPath().standardizedFileURL
        let isAppBundle = resolvedBundle.pathExtension.lowercased() == "app"

        for candidate in [helpers, sibling] {
            guard isRegularNonSymlinkExecutable(at: candidate) else { continue }
            let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
            guard isRegularNonSymlinkExecutable(at: resolved) else { continue }
            guard isContained(resolved, within: resolvedBundle) || isContained(resolved, within: resolvedExecDir) else {
                continue
            }
            if isAppBundle, !verifyHelperCodeSignatureIfHostSigned(helperURL: resolved, hostExecutableURL: resolvedExecutable) {
                continue
            }
            return resolved.path
        }
        return nil
    }

    private static func isRegularNonSymlinkExecutable(at url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        guard (st.st_mode & S_IFMT) == S_IFREG else { return false }
        return FileManager.default.isExecutableFile(atPath: url.path)
    }

    private static func isContained(_ url: URL, within root: URL) -> Bool {
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        return url.path.hasPrefix(prefix)
    }

    private static func verifyHelperCodeSignatureIfHostSigned(helperURL: URL, hostExecutableURL: URL) -> Bool {
        var hostCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(hostExecutableURL as CFURL, [], &hostCode) == errSecSuccess,
              let hostCode else {
            return true
        }
        // 只验证宿主可执行文件本身，避免恶意替换 Contents/Helpers 后反过来导致宿主校验失败而绕过检查。
        let hostCheckFlags = SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        guard SecStaticCodeCheckValidity(hostCode, hostCheckFlags, nil) == errSecSuccess else {
            return true
        }

        var helperCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(helperURL as CFURL, [], &helperCode) == errSecSuccess,
              let helperCode,
              SecStaticCodeCheckValidity(helperCode, [], nil) == errSecSuccess else {
            return false
        }

        let hostInfo = signingDetails(for: hostCode)
        let helperInfo = signingDetails(for: helperCode)
        if let hostTeam = hostInfo.teamID {
            guard helperInfo.teamID == hostTeam else { return false }
        }
        if !hostInfo.isAdHoc && helperInfo.isAdHoc {
            return false
        }
        return true
    }

    private static func signingDetails(for code: SecStaticCode) -> (teamID: String?, isAdHoc: Bool) {
        var info: CFDictionary?
        let noNetFlags = SecCSFlags(rawValue: kSecCSSigningInformation | (1 << 29))
        var status = SecCodeCopySigningInformation(code, noNetFlags, &info)
        if status != errSecSuccess || info == nil {
            status = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        }
        guard status == errSecSuccess, let dict = info as? [String: Any] else {
            return (nil, true)
        }
        let rawTeam = (dict[kSecCodeInfoTeamIdentifier as String] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let teamID = (rawTeam?.isEmpty == false) ? rawTeam : nil
        let flags = (dict[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let isAdHoc = (flags & SecCodeSignatureFlags.adhoc.rawValue) != 0
        return (teamID, isAdHoc)
    }

    static func daemonInstallScript(helperPath: String, expectedSHA256: String, uid: uid_t) -> String {
        let qHelper = AdminRunner.shellQuote(helperPath)
        let qHash = AdminRunner.shellQuote(expectedSHA256.lowercased())
        let qBinDir = AdminRunner.shellQuote("/Library/PrivilegedHelperTools")
        let qBin = AdminRunner.shellQuote(daemonBinaryPath)
        let qDaemonDir = AdminRunner.shellQuote("/Library/LaunchDaemons")
        let qPlist = AdminRunner.shellQuote(daemonPlistPath)
        let qTarget = AdminRunner.shellQuote("system/\(daemonLabel)")
        let plistLines = [
            #"<?xml version="1.0" encoding="UTF-8"?>"#,
            #"<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">"#,
            #"<plist version="1.0">"#,
            #"<dict>"#,
            #"    <key>Label</key>"#,
            #"    <string>\#(daemonLabel)</string>"#,
            #"    <key>ProgramArguments</key>"#,
            #"    <array>"#,
            #"        <string>\#(daemonBinaryPath)</string>"#,
            #"        <string>--daemon</string>"#,
            #"        <string>\#(daemonSocketPath)</string>"#,
            #"        <string>--uid</string>"#,
            #"        <string>\#(uid)</string>"#,
            #"    </array>"#,
            #"    <key>RunAtLoad</key>"#,
            #"    <true/>"#,
            #"    <key>KeepAlive</key>"#,
            #"    <true/>"#,
            #"</dict>"#,
            #"</plist>"#
        ]
        let quotedPlistLines = plistLines.map(AdminRunner.shellQuote).joined(separator: " ")
        return [
            "set -e",
            "ACTUAL=$(/usr/bin/shasum -a 256 \(qHelper) | /usr/bin/awk '{print $1}')",
            "[ \"$ACTUAL\" = \(qHash) ]",
            "/bin/launchctl bootout \(qTarget) 2>/dev/null || true",
            "/usr/bin/install -d -o root -g wheel -m 0755 \(qBinDir)",
            "/usr/bin/install -o root -g wheel -m 0755 \(qHelper) \(qBin)",
            "/usr/bin/install -d -o root -g wheel -m 0755 \(qDaemonDir)",
            "TMP_PLIST=\(AdminRunner.shellQuote(daemonPlistPath + ".tmp."))$$",
            "/usr/bin/printf '%s\\n' \(quotedPlistLines) > \"$TMP_PLIST\"",
            "/usr/sbin/chown root:wheel \"$TMP_PLIST\"",
            "/bin/chmod 0644 \"$TMP_PLIST\"",
            "/bin/mv -f \"$TMP_PLIST\" \(qPlist)",
            "/bin/launchctl enable \(qTarget) 2>/dev/null || true",
            "/bin/launchctl bootstrap system \(qPlist)"
        ].joined(separator: "; ")
    }

    static func daemonUninstallScript() -> String {
        let qTarget = AdminRunner.shellQuote("system/\(daemonLabel)")
        let qPlist = AdminRunner.shellQuote(daemonPlistPath)
        let qBin = AdminRunner.shellQuote(daemonBinaryPath)
        let qSock = AdminRunner.shellQuote(daemonSocketPath)
        return [
            "/bin/launchctl bootout \(qTarget) 2>/dev/null || true",
            "/bin/rm -f \(qPlist) \(qBin) \(qSock)"
        ].joined(separator: "; ")
    }

    private static func sha256Hex(ofFileAt path: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private var isReadyLocked: Bool {
        socket != nil && (usingDaemon || launcher?.isRunning == true)
    }

    private enum Start {
        case ready
        case cancelled
        case failed
    }

    private func connectToDaemonOnIOQueue() -> Bool {
        if isAuthorized {
            return true
        }
        var st = stat()
        guard lstat(Self.daemonSocketPath, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFSOCK
        else {
            return false
        }
        let fd = PrivilegedEnergyIO.connect(Self.daemonSocketPath)
        guard fd >= 0 else {
            return false
        }
        guard PrivilegedEnergyIO.isRootPeer(fd) else {
            Darwin.close(fd)
            return false
        }
        guard PrivilegedEnergyIO.writeLine(fd, "version") else {
            Darwin.close(fd)
            return false
        }
        do {
            let reply = try PrivilegedEnergyIO.readLine(fd, timeout: 2)
            guard reply == "ok \(Self.expectedProtocolVersion)" else {
                Darwin.close(fd)
                return false
            }
        } catch {
            Darwin.close(fd)
            return false
        }

        stateLock.lock()
        generation &+= 1
        let oldSock = socket
        let oldProc = launcher
        let oldWasDaemon = usingDaemon
        socket = ManagedSocket(fd: fd)
        usingDaemon = true
        launcher = nil
        outputPipe = nil
        errorPipe = nil
        stateLock.unlock()

        oldSock?.shutdown()
        if !oldWasDaemon, let oldProc, oldProc.isRunning {
            oldProc.terminate()
        }
        return true
    }

    private func openSession(prompt: String) -> Start {
        if connectToDaemonOnIOQueue() {
            return .ready
        }
        if Bundle.main.bundleURL.pathExtension.lowercased() == "app" {
            switch installAndConnectDaemon(prompt: prompt) {
            case .ready:
                return .ready
            case .cancelled:
                return .cancelled
            case .failed:
                return openTemporarySession(prompt: prompt)
            }
        }
        return openTemporarySession(prompt: prompt)
    }

    private func installAndConnectDaemon(prompt: String) -> Start {
        guard let helper = Self.helperPath(),
              let hash = Self.sha256Hex(ofFileAt: helper)
        else {
            return .failed
        }

        stateLock.lock()
        let startGeneration = generation
        stateLock.unlock()

        let script = Self.daemonInstallScript(helperPath: helper, expectedSHA256: hash, uid: getuid())
        let appleScript = AdminRunner.makeScript(for: script, prompt: prompt)
        do {
            let result = try Shell.run("/usr/bin/osascript", ["-e", appleScript])
            if !result.succeeded {
                if AdminRunner.isCancelled(result) {
                    return .cancelled
                }
                return .failed
            }
        } catch {
            return .failed
        }

        let deadline = Date().addingTimeInterval(3.5)
        while Date() < deadline {
            stateLock.lock()
            let invalidated = generation != startGeneration
            stateLock.unlock()
            if invalidated {
                return .failed
            }
            if connectToDaemonOnIOQueue() {
                return .ready
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return connectToDaemonOnIOQueue() ? .ready : .failed
    }

    private func openTemporarySession(prompt: String) -> Start {
        guard let helper = Self.helperPath(),
              let listener = PrivilegedEnergyIO.makeListener()
        else { return .failed }
        defer { PrivilegedEnergyIO.closeListener(listener) }
        guard let command = Self.launchShellCommand(helper: helper, socketPath: listener.socketPath) else {
            return .failed
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", AdminRunner.makeScript(for: command, prompt: prompt)]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        PrivilegedEnergyIO.setNonblocking(output)
        PrivilegedEnergyIO.setNonblocking(errors)

        stateLock.lock()
        let startGeneration = generation
        stateLock.unlock()

        do {
            try process.run()
        } catch {
            return .failed
        }

        stateLock.lock()
        let stoppedBeforeLaunch = generation != startGeneration
        if !stoppedBeforeLaunch {
            launcher = process
            usingDaemon = false
            outputPipe = output
            errorPipe = errors
        }
        stateLock.unlock()
        if stoppedBeforeLaunch {
            if process.isRunning { process.terminate() }
            return .failed
        }

        var notes = ""
        func appendPipes() {
            notes += PrivilegedEnergyIO.drain(output)
            notes += PrivilegedEnergyIO.drain(errors)
            if notes.count > 4000 {
                notes = String(notes.suffix(2000))
            }
        }

        let deadline = Date().addingTimeInterval(180)
        while true {
            stateLock.lock()
            let invalidated = generation != startGeneration
            stateLock.unlock()
            if invalidated {
                if process.isRunning { process.terminate() }
                return .failed
            }

            appendPipes()
            if !process.isRunning {
                appendPipes()
                let text = notes
                if AdminRunner.isCancelled(CommandResult(exitCode: process.terminationStatus, stdout: text, stderr: text)) {
                    return .cancelled
                }
                return .failed
            }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                process.terminate()
                return .failed
            }
            do {
                let fd = try PrivilegedEnergyIO.acceptOne(listener.fd, timeout: min(0.2, remaining))
                if PrivilegedEnergyIO.isRootPeer(fd) {
                    stateLock.lock()
                    let stillValid = generation == startGeneration && launcher === process
                    if stillValid {
                        socket = ManagedSocket(fd: fd)
                        usingDaemon = false
                    }
                    stateLock.unlock()
                    if stillValid {
                        return .ready
                    }
                    Darwin.close(fd)
                    if process.isRunning { process.terminate() }
                    return .failed
                }
                Darwin.close(fd)
            } catch EnergyPipeError.timeout {
                continue
            } catch {
                process.terminate()
                return .failed
            }
        }
    }

    private func detachSession(expectedGeneration: UInt64? = nil) -> (ManagedSocket?, Process?, Bool) {
        stateLock.lock()
        defer { stateLock.unlock() }
        if let expectedGeneration, generation != expectedGeneration {
            return (nil, nil, false)
        }
        generation &+= 1
        let sock = socket
        socket = nil
        let proc = launcher
        launcher = nil
        let wasDaemon = usingDaemon
        usingDaemon = false
        outputPipe = nil
        errorPipe = nil
        return (sock, proc, wasDaemon)
    }

    private func invalidate(expectedGeneration: UInt64? = nil) {
        let (sock, proc, wasDaemon) = detachSession(expectedGeneration: expectedGeneration)
        sock?.shutdown()
        if !wasDaemon, let proc, proc.isRunning {
            proc.terminate()
        }
    }
}

enum EnergyPipeError: Error {
    case timeout
    case failed
    case eof
}

enum PrivilegedEnergyIO {
    struct Listener {
        var fd: Int32
        var directory: String
        var socketPath: String
    }

    static func makeListener() -> Listener? {
        guard let directory = makeDirectory() else { return nil }
        let socketPath = directory + "/s"
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            removeDirectory(directory)
            return nil
        }
        guard configure(fd), bindUnix(fd, socketPath), Darwin.listen(fd, 8) == 0 else {
            Darwin.close(fd)
            unlinkPath(socketPath)
            removeDirectory(directory)
            return nil
        }
        _ = socketPath.withCString { chmod($0, mode_t(0o600)) }
        return Listener(fd: fd, directory: directory, socketPath: socketPath)
    }

    static func closeListener(_ listener: Listener) {
        if listener.fd >= 0 {
            Darwin.close(listener.fd)
        }
        unlinkPath(listener.socketPath)
        removeDirectory(listener.directory)
    }

    static func connect(_ path: String) -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        guard configure(fd), varAddress(path, connect: fd) else {
            Darwin.close(fd)
            return -1
        }
        return fd
    }

    static func acceptOne(_ listener: Int32, timeout: TimeInterval) throws -> Int32 {
        var item = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
        let milliseconds = Int32((timeout * 1000).rounded(.up))
        while true {
            let ready = poll(&item, 1, max(milliseconds, 0))
            if ready == 0 { throw EnergyPipeError.timeout }
            if ready < 0 {
                if errno == EINTR { continue }
                throw EnergyPipeError.failed
            }
            let fd = Darwin.accept(listener, nil, nil)
            if fd < 0 {
                if errno == EINTR { continue }
                throw EnergyPipeError.failed
            }
            if !configure(fd) {
                Darwin.close(fd)
                throw EnergyPipeError.failed
            }
            return fd
        }
    }

    static func isRootPeer(_ fd: Int32) -> Bool {
        var uid: uid_t = 1
        var gid: gid_t = 1
        return getpeereid(fd, &uid, &gid) == 0 && uid == 0
    }

    static func sendQuitNonblocking(_ fd: Int32) -> Bool {
        let bytes = Array("quit\n".utf8)
        return bytes.withUnsafeBytes { buffer -> Bool in
            guard let base = buffer.baseAddress else { return false }
            let sent = Darwin.send(fd, base, bytes.count, MSG_DONTWAIT)
            return sent == bytes.count
        }
    }

    static func writeLine(_ fd: Int32, _ line: String) -> Bool {
        let bytes = Array(line.utf8) + [UInt8(10)]
        var sent = 0
        while sent < bytes.count {
            let count = bytes.withUnsafeBytes { buffer -> Int in
                guard let base = buffer.baseAddress else { return -1 }
                return Darwin.write(fd, base.advanced(by: sent), bytes.count - sent)
            }
            if count < 0 {
                if errno == EINTR { continue }
                return false
            }
            if count == 0 { return false }
            sent += count
        }
        return true
    }

    static func readLine(_ fd: Int32, timeout: TimeInterval?) throws -> String {
        var data = Data()
        let deadline = timeout.map { Date().addingTimeInterval($0) }
        while data.count <= 256 {
            if let deadline {
                let left = deadline.timeIntervalSinceNow
                if left <= 0 { throw EnergyPipeError.timeout }
                var item = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let ready = poll(&item, 1, Int32((left * 1000).rounded(.up)))
                if ready == 0 { throw EnergyPipeError.timeout }
                if ready < 0 {
                    if errno == EINTR { continue }
                    throw EnergyPipeError.failed
                }
            }
            var byte: UInt8 = 0
            let count = Darwin.read(fd, &byte, 1)
            if count == 0 { throw EnergyPipeError.eof }
            if count < 0 {
                if errno == EINTR { continue }
                throw EnergyPipeError.failed
            }
            if byte == 10 {
                return String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            if byte != 13 {
                data.append(byte)
            }
        }
        throw EnergyPipeError.failed
    }

    static func setNonblocking(_ pipe: Pipe) {
        let fd = pipe.fileHandleForReading.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
    }

    static func drain(_ pipe: Pipe) -> String {
        let fd = pipe.fileHandleForReading.fileDescriptor
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 512)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count > 0 {
                data.append(contentsOf: buffer.prefix(count))
                continue
            }
            if count < 0 && errno == EINTR { continue }
            break
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func configure(_ fd: Int32) -> Bool {
        var nosigpipe: Int32 = 1
        let flags = fcntl(fd, F_GETFD)
        guard flags >= 0, fcntl(fd, F_SETFD, flags | FD_CLOEXEC) >= 0 else { return false }
        return setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout.size(ofValue: nosigpipe))) == 0
    }

    private static func makeDirectory() -> String? {
        let bases = [FileManager.default.temporaryDirectory.path, "/tmp"]
        for base in bases {
            let template = base + "/macassistant-energy.XXXXXX"
            guard template.utf8.count < 80 else { continue }
            var buffer = Array(template.utf8CString)
            let created = buffer.withUnsafeMutableBufferPointer { pointer -> Bool in
                guard let address = pointer.baseAddress else { return false }
                return mkdtemp(address) != nil
            }
            guard created else { continue }
            let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let path = String(decoding: bytes, as: UTF8.self)
            if !path.isEmpty { return path }
        }
        return nil
    }

    private static func bindUnix(_ fd: Int32, _ path: String) -> Bool {
        varAddress(path, bind: fd)
    }

    private static func varAddress(_ path: String, bind fd: Int32) -> Bool {
        var addr = sockaddr_un()
        guard fill(&addr, path) else { return false }
        return withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
    }

    private static func varAddress(_ path: String, connect fd: Int32) -> Bool {
        var addr = sockaddr_un()
        guard fill(&addr, path) else { return false }
        return withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
    }

    private static func fill(_ addr: inout sockaddr_un, _ path: String) -> Bool {
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return false }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutablePointer(to: &addr.sun_path) { raw in
            raw.withMemoryRebound(to: UInt8.self, capacity: bytes.count + 1) { destination in
                for (index, byte) in bytes.enumerated() {
                    destination[index] = byte
                }
                destination[bytes.count] = 0
            }
        }
        return true
    }

    private static func unlinkPath(_ path: String) {
        _ = path.withCString { unlink($0) }
    }

    private static func removeDirectory(_ path: String) {
        _ = path.withCString { rmdir($0) }
    }
}
