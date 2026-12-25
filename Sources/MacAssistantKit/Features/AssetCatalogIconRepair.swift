import AssetCatalogSupport
import Foundation

/// injectipa `-f`：从主包 `Assets.car` 删除 `AppIcon_1024_dark.png` / `AppIcon_1024_tinted.png`
/// 的每一条 key（同一名字通常有一对，scale 不同）。文件共享是另一项，不在这里开。
public enum AssetCatalogIconRepair {
    public static var targetRenditionNames: [String] {
        MAAssetCatalogIconRepair.targetRenditionNames()
    }

    public struct Removal: Equatable, Sendable {
        public var catalogFileName: String
        public var renditionName: String
    }

    public static func catalogURLs(in app: URL) -> [URL] {
        [
            app.appendingPathComponent("Assets.car"),
            app.appendingPathComponent("Contents/Resources/Assets.car")
        ].filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    public static func containsTargetRendition(in catalogData: Data) -> [String] {
        targetRenditionNames.filter { name in
            guard let needle = name.data(using: .utf8) else { return false }
            return catalogData.range(of: needle) != nil
        }
    }

    public static func repair(in app: URL) throws -> [Removal] {
        let fm = FileManager.default
        var removals: [Removal] = []
        for catalog in catalogURLs(in: app) {
            let stagingURL = catalog
                .deletingLastPathComponent()
                .appendingPathComponent(".\(catalog.lastPathComponent).repair-\(UUID().uuidString).tmp")
            defer {
                try? fm.removeItem(at: stagingURL)
            }
            try fm.copyItem(at: catalog, to: stagingURL)
            let names = try MAAssetCatalogIconRepair.removeTargetRenditionsInCatalog(
                atPath: stagingURL.path
            )
            if !names.isEmpty {
                _ = try fm.replaceItemAt(catalog, withItemAt: stagingURL, backupItemName: nil, options: [])
            }
            removals += names.map {
                Removal(catalogFileName: catalog.lastPathComponent, renditionName: $0)
            }
        }
        return removals
    }
}
