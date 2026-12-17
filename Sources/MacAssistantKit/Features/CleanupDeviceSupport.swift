import Foundation

/// 把 Xcode 的 iOS / watchOS / tvOS / visionOS DeviceSupport 按系统版本拆成独立可选项，
/// 方便保留当前主力真机对应的最新版本符号，只清理旧版本（通常可回收数 GB 至数十 GB）。
enum CleanupDeviceSupport {
    private struct PlatformRoot {
        let folder: String
        let platformLabel: String
    }

    private static let platforms: [PlatformRoot] = [
        PlatformRoot(folder: "iOS DeviceSupport", platformLabel: "iOS"),
        PlatformRoot(folder: "watchOS DeviceSupport", platformLabel: "watchOS"),
        PlatformRoot(folder: "tvOS DeviceSupport", platformLabel: "tvOS"),
        PlatformRoot(folder: "visionOS DeviceSupport", platformLabel: "visionOS")
    ]

    static func expand(
        _ definitions: [CleanupTargetDefinition],
        home: URL
    ) -> [CleanupTargetDefinition] {
        guard let index = definitions.firstIndex(where: { $0.id == "xcode-devicesupport" }) else {
            return definitions
        }
        let parent = definitions[index]
        let xcodeRoot = home.appendingPathComponent("Library/Developer/Xcode", isDirectory: true)
        var expanded: [CleanupTargetDefinition] = []

        for platform in platforms {
            let rootURL = xcodeRoot.appendingPathComponent(platform.folder, isDirectory: true)
            guard let realRoot = CleanupDiscovery.realDirectory(rootURL) else { continue }
            let rawChildren = CleanupDiscovery.listChildren(of: realRoot).compactMap { child -> (url: URL, version: String)? in
                guard let dir = CleanupDiscovery.realDirectory(child) else { return nil }
                if CleanupDeniedPaths.contains(dir, homeDirectory: home) { return nil }
                let folder = dir.lastPathComponent
                if folder.hasPrefix(".") { return nil }
                return (dir, folder)
            }
            guard !rawChildren.isEmpty else { continue }

            // 按版本号自然降序，标记最新版本，提示用户优先保留最新真机符号。
            let sorted = rawChildren.sorted {
                $0.version.localizedStandardCompare($1.version) == .orderedDescending
            }
            let newestVersion = sorted.count >= 2 ? sorted.first?.version : nil

            for entry in sorted {
                let isNewest = (newestVersion != nil && entry.version == newestVersion)
                let detail = isNewest
                    ? L("cleanup.xcode-devicesupport-item.newest", platform.platformLabel, entry.version)
                    : L("cleanup.xcode-devicesupport-item.detail", platform.platformLabel, entry.version)
                expanded.append(
                    CleanupTargetDefinition(
                        id: "xcode-devicesupport:\(platform.platformLabel):\(entry.version)",
                        name: L("cleanup.xcode-devicesupport-item.name", platform.platformLabel, entry.version),
                        detail: detail,
                        paths: [entry.url],
                        risk: parent.risk,
                        action: parent.action,
                        defaultSelected: false,
                        category: parent.category,
                        systemImage: parent.systemImage,
                        safetyDetails: parent.safetyDetails
                    )
                )
            }
        }

        guard !expanded.isEmpty else { return definitions }
        var result = definitions
        result.remove(at: index)
        result.insert(contentsOf: expanded, at: index)
        return result
    }
}
