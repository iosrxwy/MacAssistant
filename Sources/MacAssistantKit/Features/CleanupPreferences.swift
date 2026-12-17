import Foundation

/// 系统清理的用户偏好：白名单（忽略项）、时间保护窗口与自定义工程根目录。
/// 拒绝名单仍由 `CleanupDeniedPaths` 硬保护，无法通过偏好绕过。
public struct CleanupPreferences: Codable, Equatable, Sendable {
    /// 被用户暂时忽略（加入白名单）的目标 ID。
    public var ignoredTargetIDs: Set<String>
    /// 时间保护（天）：> 0 时，跳过最近 N 天内有修改的工程产物与用户日志。0 表示不限。
    public var minimumAgeDays: Int
    /// 用户额外添加的工程扫描根目录（绝对路径，必须位于用户主目录内且不在拒绝名单内）。
    public var customProjectRoots: [String]
    /// 扫描完成后是否自动勾选「安全可再生」项（绝不自动勾选需谨慎项、废纸篓或外部工具）。
    public var autoSelectSafeItems: Bool

    public static let defaultPreferences = CleanupPreferences(
        ignoredTargetIDs: [],
        minimumAgeDays: 0,
        customProjectRoots: [],
        autoSelectSafeItems: true
    )

    public init(
        ignoredTargetIDs: Set<String> = [],
        minimumAgeDays: Int = 0,
        customProjectRoots: [String] = [],
        autoSelectSafeItems: Bool = true
    ) {
        self.ignoredTargetIDs = ignoredTargetIDs
        self.minimumAgeDays = max(0, minimumAgeDays)
        self.customProjectRoots = customProjectRoots
        self.autoSelectSafeItems = autoSelectSafeItems
    }

    private enum CodingKeys: String, CodingKey {
        case ignoredTargetIDs, minimumAgeDays, customProjectRoots, autoSelectSafeItems
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ignoredTargetIDs = try container.decodeIfPresent(Set<String>.self, forKey: .ignoredTargetIDs) ?? []
        minimumAgeDays = max(0, try container.decodeIfPresent(Int.self, forKey: .minimumAgeDays) ?? 0)
        customProjectRoots = try container.decodeIfPresent([String].self, forKey: .customProjectRoots) ?? []
        autoSelectSafeItems = try container.decodeIfPresent(Bool.self, forKey: .autoSelectSafeItems) ?? true
    }

    public static var storageURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MacAssistant/Cleanup/preferences.json")
    }

    public static func load(from url: URL = storageURL) -> CleanupPreferences {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(CleanupPreferences.self, from: data)
        else {
            return .defaultPreferences
        }
        return decoded
    }

    @discardableResult
    public static func save(_ preferences: CleanupPreferences, to url: URL = storageURL) throws -> URL {
        let manager = FileManager.default
        let directory = url.deletingLastPathComponent()
        try manager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(preferences)
        try data.write(to: url, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return url
    }

    public enum CustomRootValidationError: LocalizedError, Equatable {
        case outsideHome
        case protectedRoot
        case denied
        case notDirectory
        case symbolicLink

        public var errorDescription: String? {
            switch self {
            case .outsideHome:
                return L("cleanup.preferences.error.outside-home")
            case .protectedRoot:
                return L("cleanup.preferences.error.protected-root")
            case .denied:
                return L("cleanup.preferences.error.denied")
            case .notDirectory:
                return L("cleanup.preferences.error.not-directory")
            case .symbolicLink:
                return L("cleanup.preferences.error.symlink")
            }
        }
    }

    /// 校验用户手动添加的工程扫描根目录：必须在主目录内、不能是主目录本身、不能是符号链接，也不能命中硬拒绝名单。
    public static func validateCustomProjectRoot(
        _ url: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> URL {
        let home = homeDirectory.standardizedFileURL
        let requested = url.standardizedFileURL
        let homeComponents = home.pathComponents
        let requestedComponents = requested.pathComponents

        if requestedComponents == homeComponents {
            throw CustomRootValidationError.protectedRoot
        }
        guard requestedComponents.count > homeComponents.count,
              requestedComponents.starts(with: homeComponents)
        else {
            throw CustomRootValidationError.outsideHome
        }
        if CleanupDeniedPaths.contains(requested, homeDirectory: home) {
            throw CustomRootValidationError.denied
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: requested.path, isDirectory: &isDir),
              isDir.boolValue
        else {
            throw CustomRootValidationError.notDirectory
        }
        guard let real = CleanupDiscovery.realDirectory(requested) else {
            throw CustomRootValidationError.symbolicLink
        }
        if CleanupDeniedPaths.contains(real, homeDirectory: home) {
            throw CustomRootValidationError.denied
        }
        return real
    }

    public func validatedCustomProjectRootURLs(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        var seen = Set<String>()
        return customProjectRoots.compactMap { raw in
            let url = URL(fileURLWithPath: raw, isDirectory: true)
            guard let valid = try? Self.validateCustomProjectRoot(url, homeDirectory: homeDirectory) else {
                return nil
            }
            guard seen.insert(valid.path).inserted else { return nil }
            return valid
        }
    }
}
