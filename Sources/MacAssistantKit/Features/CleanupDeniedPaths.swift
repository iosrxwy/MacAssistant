import Foundation

/// 硬安全拒绝名单：扫描与执行都必须挡，且不能被 UI / 用户配置关掉。
///
/// 同时检查路径字面值与 symlink 解析后的路径；CloudDocs 的 `com~apple~` 域名也拒。
public enum CleanupDeniedPaths: Sendable {
    /// 相对用户主目录的受保护前缀（目录本身及其子项）。
    public static let relativePrefixes: [String] = [
        "Documents",
        "Desktop",
        "Downloads",
        ".ssh",
        ".gnupg",
        "Library/Mail",
        "Library/Messages",
        "Library/Mobile Documents",
        "Library/CloudStorage",
        "Library/Application Support/FileProvider",
        "Library/Application Support/CloudDocs",
        "Library/Daemon Containers",
        "Library/Caches/CloudKit",
        "Library/Caches/com.apple.bird",
        "Library/Caches/com.apple.cloudkit",
        "Library/Caches/com.apple.cloudd",
        "Library/Caches/com.apple.FileProvider",
        "Library/Caches/com.apple.FontRegistry",
        "Library/Caches/com.apple.Spotlight",
        "Library/Caches/Homebrew",
        "Library/Caches/pypoetry",
        "Library/Caches/pypoetry/virtualenvs",
        ".cache/pypoetry",
        ".cache/pypoetry/virtualenvs"
    ]

    /// 任意层级出现这些路径分量即拒绝（Mole 额外保护）。
    public static let deniedPathComponents: Set<String> = [
        "com.apple.FontRegistry",
        "com.apple.Spotlight",
        "com.apple.bird",
        "com.apple.cloudkit",
        "com.apple.cloudd",
        "com.apple.FileProvider",
        "com.google.DriveFS",
        "pypoetry"
    ]

    /// 预拆分的路径分量（小写），避免在扫描数十万文件时重复 split，并适配 macOS 默认大小写不敏感文件系统。
    private static let deniedPathComponentsLowercased: Set<String> = Set(
        deniedPathComponents.map { $0.lowercased() }
    )

    private static let relativePrefixComponentsLowercased: [[String]] = relativePrefixes.map {
        $0.split(separator: "/").map { String($0).lowercased() }
    }

    public static func contains(
        _ url: URL,
        homeDirectory: URL,
        resolveSymlinks: Bool = true
    ) -> Bool {
        let home = homeDirectory.standardizedFileURL
        let homeComponentsLower = home.pathComponents.map { $0.lowercased() }
        let requested = url.standardizedFileURL
        if matches(requested, homeComponentsLower: homeComponentsLower) { return true }

        let canonicalHome = home.resolvingSymlinksInPath().standardizedFileURL
        let canonicalHomeComponentsLower = canonicalHome.pathComponents.map { $0.lowercased() }
        if canonicalHomeComponentsLower != homeComponentsLower,
           matches(requested, homeComponentsLower: canonicalHomeComponentsLower) {
            return true
        }

        guard resolveSymlinks else { return false }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        if resolved.path != requested.path {
            if matches(resolved, homeComponentsLower: canonicalHomeComponentsLower) { return true }
            if canonicalHomeComponentsLower != homeComponentsLower,
               matches(resolved, homeComponentsLower: homeComponentsLower) {
                return true
            }
        }
        return false
    }

    /// 供高频枚举热路径使用：调用方预计算 `homeComponents` 与规范化 `canonicalHomeComponents`，并在已确认非 symlink 的子树中跳过 `realpath`。
    static func containsFast(
        _ url: URL,
        homeComponents: [String],
        canonicalHomeComponents: [String]? = nil,
        resolveSymlinks: Bool
    ) -> Bool {
        let homeLower = homeComponents.map { $0.lowercased() }
        let canonicalLower = canonicalHomeComponents?.map { $0.lowercased() }
        let requested = url.standardizedFileURL
        if matches(requested, homeComponentsLower: homeLower) { return true }
        if let canonicalLower,
           canonicalLower != homeLower,
           matches(requested, homeComponentsLower: canonicalLower) {
            return true
        }
        guard resolveSymlinks else { return false }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        if resolved.path != requested.path {
            let primaryHome = canonicalLower ?? homeLower
            if matches(resolved, homeComponentsLower: primaryHome) { return true }
            if primaryHome != homeLower, matches(resolved, homeComponentsLower: homeLower) {
                return true
            }
        }
        return false
    }

    private static func matches(_ url: URL, homeComponentsLower: [String]) -> Bool {
        let components = url.pathComponents.map { $0.lowercased() }
        if components.contains(where: { $0.contains("com~apple~") }) {
            return true
        }
        if components.contains(where: { deniedPathComponentsLowercased.contains($0) }) {
            return true
        }
        if containsPoetryVirtualenvs(components) {
            return true
        }

        guard components.starts(with: homeComponentsLower), components.count > homeComponentsLower.count else {
            return false
        }
        let relative = components.dropFirst(homeComponentsLower.count)
        for prefixComponents in relativePrefixComponentsLowercased {
            if relative.starts(with: prefixComponents) {
                return true
            }
        }
        if relative.contains("cloudkit") {
            return true
        }
        return false
    }

    private static func containsPoetryVirtualenvs(_ lowercasedComponents: [String]) -> Bool {
        for index in lowercasedComponents.indices.dropLast() {
            if lowercasedComponents[index] == "pypoetry", lowercasedComponents[index + 1] == "virtualenvs" {
                return true
            }
        }
        return false
    }
}
