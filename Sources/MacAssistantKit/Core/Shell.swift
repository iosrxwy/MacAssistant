import Darwin
import Foundation

/// 命令执行结果。
public struct CommandResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    public var succeeded: Bool { exitCode == 0 }

    /// stdout 去除首尾空白后的内容。
    public var trimmedOutput: String {
        stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 合并输出，优先 stdout，失败时补充 stderr，方便直接展示。
    public var combinedOutput: String {
        var text = stdout
        if !stderr.isEmpty {
            if !text.isEmpty { text += "\n" }
            text += stderr
        }
        return text
    }
}

/// 执行外部命令时抛出的错误。
public enum ShellError: LocalizedError {
    case launchFailed(path: String, underlying: String)
    case executableNotFound(String)

    public var errorDescription: String? {
        switch self {
        case let .launchFailed(path, underlying):
            return L("shell.error.launchFailed", path, underlying)
        case let .executableNotFound(name):
            return L("shell.error.executableNotFound", name)
        }
    }
}

/// 封装 `Process`,提供同步执行命令并安全读取 stdout/stderr 的能力。
///
/// 使用后台队列并发读取两个管道,避免大输出时的管道死锁问题。
public enum Shell {

    /// 直接执行指定路径的可执行文件。
    @discardableResult
    public static func run(
        _ launchPath: String,
        _ arguments: [String] = [],
        input: Data? = nil,
        currentDirectory: URL? = nil,
        environment: [String: String]? = nil
    ) throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        if let currentDirectory {
            process.currentDirectoryURL = currentDirectory
        }
        process.environment = sanitizedEnvironment(environment)

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let stdinPipe: Pipe? = input != nil ? Pipe() : nil
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        if let stdinPipe {
            process.standardInput = stdinPipe
        } else {
            process.standardInput = FileHandle.nullDevice
        }

        do {
            try process.run()
        } catch {
            try? stdoutPipe.fileHandleForReading.close()
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForWriting.close()
            if let stdinPipe {
                try? stdinPipe.fileHandleForReading.close()
                try? stdinPipe.fileHandleForWriting.close()
            }
            throw ShellError.launchFailed(path: launchPath, underlying: error.localizedDescription)
        }

        // 进程启动后再并发读取，避免 run() 失败时泄漏后台线程与管道句柄，同时防止管道缓冲区写满死锁。
        var stdoutData = Data()
        var stderrData = Data()
        let group = DispatchGroup()
        let ioQueue = DispatchQueue(label: "shell.io", attributes: .concurrent)

        group.enter()
        ioQueue.async {
            defer {
                try? stdoutPipe.fileHandleForReading.close()
                group.leave()
            }
            stdoutData = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
        }
        group.enter()
        ioQueue.async {
            defer {
                try? stderrPipe.fileHandleForReading.close()
                group.leave()
            }
            stderrData = (try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()
        }

        if let input, let stdinPipe {
            group.enter()
            ioQueue.async {
                defer {
                    try? stdinPipe.fileHandleForWriting.close()
                    group.leave()
                }
                // 抑制 SIGPIPE，避免子进程提前退出关闭读端时直接杀掉宿主进程。
                _ = fcntl(stdinPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                // 使用 throwing write(contentsOf:)，避免子进程提前退出触发不可捕获的 EPIPE NSException。
                try? stdinPipe.fileHandleForWriting.write(contentsOf: input)
            }
        }

        process.waitUntilExit()
        group.wait()

        return CommandResult(
            exitCode: process.terminationStatus,
            stdout: String(decoding: stdoutData, as: UTF8.self),
            stderr: String(decoding: stderrData, as: UTF8.self)
        )
    }

    /// 通过 `/usr/bin/env` 在 PATH 中查找并执行命令。
    @discardableResult
    public static func env(
        _ tool: String,
        _ arguments: [String] = [],
        input: Data? = nil,
        currentDirectory: URL? = nil
    ) throws -> CommandResult {
        try run("/usr/bin/env", [tool] + arguments, input: input, currentDirectory: currentDirectory)
    }

    /// 确保子进程拿到的 `TMPDIR` 指向真实存在且可写的目录。
    ///
    /// 当 App 从临时 shell 或构建脚本启动并长期驻留后台时，继承下来的 `TMPDIR`
    /// 可能在父进程退出后被清理，导致 `dpkg-deb` 等依赖 `TMPDIR` 的外部工具报错
    /// `unable to create temporary directory: No such file or directory`。
    static func sanitizedEnvironment(_ environment: [String: String]? = nil) -> [String: String] {
        var resolved = environment ?? ProcessInfo.processInfo.environment
        if let current = resolved["TMPDIR"], isWritableDirectory(current) {
            return resolved
        }
        resolved["TMPDIR"] = fallbackTempDirectoryPath()
        return resolved
    }

    private static func isWritableDirectory(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: trimmed, isDirectory: &isDir),
              isDir.boolValue else {
            return false
        }
        return FileManager.default.isWritableFile(atPath: trimmed)
    }

    private static func fallbackTempDirectoryPath() -> String {
        let systemTemp = FileManager.default.temporaryDirectory.path
        if isWritableDirectory(systemTemp) {
            return systemTemp
        }
        if (try? FileManager.default.createDirectory(
            atPath: systemTemp,
            withIntermediateDirectories: true
        )) != nil, isWritableDirectory(systemTemp) {
            return systemTemp
        }
        return "/tmp"
    }

    /// 使用 `/bin/zsh -lc` 执行一段 shell 脚本文本。
    @discardableResult
    public static func script(
        _ command: String,
        currentDirectory: URL? = nil
    ) throws -> CommandResult {
        try run("/bin/zsh", ["-lc", command], currentDirectory: currentDirectory)
    }

    /// 在 PATH 与常见目录中查找工具的绝对路径，找不到返回 nil。
    ///
    /// 只做文件系统探测，绝不拉起 `/usr/bin/which`：`Process.waitUntilExit`
    /// 会在主线程重入 runloop。SwiftUI 渲染期一碰就会
    /// `AG::precondition_failure` 闪退（系统清理页曾经因此必现）。
    public static func which(_ tool: String) -> String? {
        which(tool, pathEnvironment: ProcessInfo.processInfo.environment["PATH"])
    }

    static func which(_ tool: String, pathEnvironment: String?) -> String? {
        guard isSearchableToolName(tool) else { return nil }
        return candidatePaths(for: tool, pathEnvironment: pathEnvironment).first {
            isExecutableRegularPath($0)
        }
    }

    static func isExecutableRegularPath(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return false
        }
        return FileManager.default.isExecutableFile(atPath: path)
    }

    /// 拒绝带路径分隔符的名字，避免把 `which` 当成任意路径探测。
    static func isSearchableToolName(_ tool: String) -> Bool {
        !tool.isEmpty && !tool.hasPrefix(".") && !tool.contains("/")
    }

    static func candidatePaths(for tool: String) -> [String] {
        candidatePaths(for: tool, pathEnvironment: ProcessInfo.processInfo.environment["PATH"])
    }

    static func candidatePaths(for tool: String, pathEnvironment: String?) -> [String] {
        var seen = Set<String>()
        var paths: [String] = []

        func appendFile(_ path: String) {
            let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
            guard seen.insert(standardized).inserted else { return }
            paths.append(standardized)
        }

        func appendDirectory(_ directory: String) {
            appendFile(
                URL(fileURLWithPath: directory, isDirectory: true)
                    .appendingPathComponent(tool)
                    .path
            )
        }

        for raw in (pathEnvironment ?? "")
            .split(separator: ":", omittingEmptySubsequences: true)
        {
            let directory = String(raw)
            if directory == "." || directory == ".." { continue }
            appendDirectory(directory)
        }
        for path in HostArchitecture.homebrewBinaryPaths(tool) {
            appendFile(path)
        }
        for directory in ["/usr/bin", "/bin", "/usr/sbin", "/sbin", "/usr/libexec"] {
            appendDirectory(directory)
        }
        return paths
    }

    /// 判断某个工具是否可用。
    public static func isAvailable(_ tool: String) -> Bool {
        which(tool) != nil
    }
}
