import Darwin
import Foundation

public enum CleanupFullDiskAccessStatus: String, Equatable, Sendable {
    case granted
    case denied
    case unknown
}

/// 独立于逐项 scan 的 FDA 真读探测：用 `contentsOfDirectory` / `FileHandle`，不用 `isReadableFile`。
/// 只碰 TCC.db、Safari、Mail，避免注册到 Messages / Contacts / Calendars。
public struct CleanupFullDiskAccessProbe: Sendable {
    public var readDirectory: @Sendable (URL) throws -> Void
    public var openFile: @Sendable (URL) throws -> Void
    public var itemExists: @Sendable (URL) -> Bool

    public init(
        readDirectory: @escaping @Sendable (URL) throws -> Void,
        openFile: @escaping @Sendable (URL) throws -> Void,
        itemExists: @escaping @Sendable (URL) -> Bool
    ) {
        self.readDirectory = readDirectory
        self.openFile = openFile
        self.itemExists = itemExists
    }

    public static let live = CleanupFullDiskAccessProbe(
        readDirectory: { url in
            _ = try FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: []
            )
        },
        openFile: { url in
            let handle = try FileHandle(forReadingFrom: url)
            try handle.close()
        },
        itemExists: { FileManager.default.fileExists(atPath: $0.path) }
    )

    public func probe(homeDirectory: URL) -> CleanupFullDiskAccessStatus {
        let home = homeDirectory.standardizedFileURL
        let tccURL = home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")

        var attempted = 0
        var succeeded = 0
        var tccGranted = false
        var sawPermissionDenied = false

        // 不先用 fileExists 过滤 TCC.db：无 FDA 时 stat/access 本身就会因 EPERM 返回 false，
        // 必须直接尝试打开，并把 EPERM/EACCES 明确判为 .denied。
        do {
            try openFile(tccURL)
            tccGranted = true
            attempted += 1
            succeeded += 1
        } catch {
            if Self.isPermissionDeniedError(error) {
                return .denied
            }
            if !Self.isMissingError(error) {
                attempted += 1
            }
        }

        let directoryDoors: [URL] = [
            home.appendingPathComponent("Library/Safari"),
            home.appendingPathComponent("Library/Mail"),
            home.appendingPathComponent("Library/Containers/com.apple.Safari")
        ]

        for url in directoryDoors {
            guard itemExists(url) else { continue }
            do {
                try readDirectory(url)
                attempted += 1
                succeeded += 1
            } catch {
                if Self.isMissingError(error) {
                    continue
                }
                attempted += 1
                if Self.isPermissionDeniedError(error) {
                    sawPermissionDenied = true
                }
            }
        }

        if tccGranted {
            return .granted
        }
        if sawPermissionDenied {
            return .denied
        }
        if attempted == 0 {
            return .unknown
        }
        return succeeded == attempted ? .granted : .denied
    }

    private static func isPermissionDeniedError(_ error: Error) -> Bool {
        if FileSystemHelper.isAccessPermissionError(error) { return true }
        let nsError = error as NSError
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isPermissionDeniedError(underlying)
        }
        return false
    }

    private static func isMissingError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            let missingCodes: Set<Int> = [
                CocoaError.fileReadNoSuchFile.rawValue,
                CocoaError.fileNoSuchFile.rawValue
            ]
            if missingCodes.contains(nsError.code) { return true }
        }
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOENT) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isMissingError(underlying)
        }
        return false
    }
}
