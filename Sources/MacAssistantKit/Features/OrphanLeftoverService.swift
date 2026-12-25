import Darwin
import Foundation
#if canImport(AppKit)
import AppKit
#endif

public struct OrphanLeftoverItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let path: String
    public let name: String
    public let kind: AppUninstallKind
    public let bundleIdentifier: String
    public let bytes: Int64

    public init(
        path: String,
        name: String,
        kind: AppUninstallKind,
        bundleIdentifier: String,
        bytes: Int64
    ) {
        self.id = path
        self.path = path
        self.name = name
        self.kind = kind
        self.bundleIdentifier = bundleIdentifier
        self.bytes = bytes
    }
}

public struct OrphanLeftoverGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let bundleIdentifier: String
    public let displayName: String
    public let items: [OrphanLeftoverItem]

    public var totalBytes: Int64 {
        items.reduce(0) { $0 + $1.bytes }
    }

    public init(bundleIdentifier: String, items: [OrphanLeftoverItem]) {
        self.id = bundleIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.displayName = OrphanLeftoverService.prettyDisplayName(for: bundleIdentifier)
        self.items = items.sorted { lhs, rhs in
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
        }
    }
}

public struct OrphanLeftoverSurvey: Sendable, Equatable {
    public let groups: [OrphanLeftoverGroup]
    public let unreadableRoots: [String]

    public init(groups: [OrphanLeftoverGroup], unreadableRoots: [String]) {
        self.groups = groups
        self.unreadableRoots = unreadableRoots
    }

    public var totalBytes: Int64 {
        groups.reduce(0) { $0 + $1.totalBytes }
    }

    public var totalItemCount: Int {
        groups.reduce(0) { $0 + $1.items.count }
    }
}

/// 扫描 `~/Library` 下已卸载第三方应用的 reverse-DNS 遗留数据。
/// 仅匹配高度确定的反向域名标识（如 `com.vendor.OldApp`），严格跳过 Apple 系统组件、当前运行应用、已安装应用及其子组件，并仅移入废纸篓。
public enum OrphanLeftoverService {

    private struct ScanRoot {
        let relative: String
        let kind: AppUninstallKind
        let plistOnly: Bool
        let savedStateOnly: Bool
    }

    private static let scanRoots: [ScanRoot] = [
        ScanRoot(relative: "Library/Application Support", kind: .support, plistOnly: false, savedStateOnly: false),
        ScanRoot(relative: "Library/Caches", kind: .cache, plistOnly: false, savedStateOnly: false),
        ScanRoot(relative: "Library/Preferences", kind: .preferences, plistOnly: true, savedStateOnly: false),
        ScanRoot(relative: "Library/Containers", kind: .container, plistOnly: false, savedStateOnly: false),
        ScanRoot(relative: "Library/Saved Application State", kind: .savedState, plistOnly: false, savedStateOnly: true),
        ScanRoot(relative: "Library/Logs", kind: .logs, plistOnly: false, savedStateOnly: false),
        ScanRoot(relative: "Library/WebKit", kind: .webData, plistOnly: false, savedStateOnly: false),
        ScanRoot(relative: "Library/HTTPStorages", kind: .webData, plistOnly: false, savedStateOnly: false),
        ScanRoot(relative: "Library/LaunchAgents", kind: .launchAgent, plistOnly: true, savedStateOnly: false)
    ]

    private static let knownTLDs: Set<String> = [
        "com", "org", "net", "io", "app", "dev", "co", "cn", "me", "tv", "ai", "so",
        "im", "cc", "uk", "de", "fr", "jp", "kr", "ru", "es", "in", "ch", "nl", "se",
        "eu", "info", "biz", "edu", "gov", "pro", "xyz", "gg", "sh", "fm", "to", "la",
        "vc", "ly", "us", "ca", "au", "nz", "hk", "tw", "sg", "tech", "cloud", "studio",
        "software", "tools", "work", "page", "run", "one", "top", "moe"
    ]

    private static let protectedPrefixes: [String] = [
        "com.apple.",
        "group.com.apple.",
        "org.swift.",
        "org.python.",
        "org.homebrew.",
        "com.openssh.",
        "org.xquartz.",
        "com.google.keystone",
        "com.google.googleupdater",
        "com.microsoft.autoupdate",
        "com.microsoft.office",
        "com.microsoft.shared",
        "com.adobe.acc.",
        "com.macassistant."
    ]

    /// 扫描用户主目录下的孤儿应用残留。可传入 `installedBundleIDs` 用于单元测试。
    public static func scan(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        installedBundleIDs: Set<String>? = nil
    ) -> OrphanLeftoverSurvey {
        let homeURL = home.standardizedFileURL
        let isLiveScan = (installedBundleIDs == nil)
        var knownIDs = (installedBundleIDs ?? collectInstalledAndRunningBundleIDs(home: homeURL))
            .map { $0.lowercased() }
        if let own = Bundle.main.bundleIdentifier?.lowercased() {
            knownIDs.append(own)
        }
        let installedSet = Set(knownIDs)

        var grouped: [String: [OrphanLeftoverItem]] = [:]
        var unreadable: [String] = []
        var launchServicesCache: [String: Bool] = [:]

        for spec in scanRoots {
            let rootURL = homeURL.appendingPathComponent(spec.relative, isDirectory: true)
            guard FileManager.default.fileExists(atPath: rootURL.path) else { continue }
            let entries: [URL]
            do {
                entries = try FileManager.default.contentsOfDirectory(
                    at: rootURL,
                    includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
                    options: [.skipsHiddenFiles]
                )
            } catch let error as NSError {
                if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError
                    || error.domain == NSPOSIXErrorDomain && (error.code == Int(EACCES) || error.code == Int(EPERM))
                {
                    unreadable.append(rootURL.path)
                }
                continue
            }

            for entry in entries {
                if Task.isCancelled { break }
                if isSymlink(entry) { continue }
                if CleanupDeniedPaths.contains(entry, homeDirectory: homeURL) { continue }

                let name = entry.lastPathComponent
                if spec.plistOnly && !name.lowercased().hasSuffix(".plist") { continue }
                if spec.savedStateOnly && !name.lowercased().hasSuffix(".savedstate") { continue }

                guard let rawID = rawReverseDNSBundleID(from: name, kind: spec.kind) else {
                    continue
                }
                let candidateID = rawID.lowercased()
                if isProtectedOrInstalled(candidateID: candidateID, installed: installedSet) {
                    continue
                }
                if isLiveScan && isRegisteredInLaunchServices(
                    rawID: rawID,
                    lowerID: candidateID,
                    cache: &launchServicesCache
                ) {
                    continue
                }
                if spec.kind == .launchAgent,
                   shouldSkipLaunchAgent(
                       at: entry,
                       installed: installedSet,
                       isLiveScan: isLiveScan,
                       launchServicesCache: &launchServicesCache
                   ) {
                    continue
                }

                let bytes = entrySize(at: entry)
                let item = OrphanLeftoverItem(
                    path: entry.standardizedFileURL.path,
                    name: name,
                    kind: spec.kind,
                    bundleIdentifier: candidateID,
                    bytes: bytes
                )
                grouped[candidateID, default: []].append(item)
            }
        }

        let groups = grouped
            .map { OrphanLeftoverGroup(bundleIdentifier: $0.key, items: $0.value) }
            .sorted { lhs, rhs in
                if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
                return lhs.bundleIdentifier.localizedStandardCompare(rhs.bundleIdentifier) == .orderedAscending
            }

        return OrphanLeftoverSurvey(groups: groups, unreadableRoots: unreadable.sorted())
    }

    /// 把用户勾选的孤儿残留安全移入废纸篓（限定在 `~/Library` 内且拒绝符号链接）。
    public static func moveToTrash(
        items: [OrphanLeftoverItem],
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> AppUninstallResult {
        let libraryURL = home
            .standardizedFileURL
            .appendingPathComponent("Library", isDirectory: true)
        let libraryRoot = libraryURL.path
        let resolvedLibraryRoot = libraryURL.resolvingSymlinksInPath().standardizedFileURL.path
        var trashed: [String] = []
        var failures: [AppUninstallFailure] = []

        for item in items {
            let url = URL(fileURLWithPath: item.path).standardizedFileURL
            let resolvedURL = url.resolvingSymlinksInPath().standardizedFileURL
            guard url.path.hasPrefix(libraryRoot + "/"),
                  resolvedURL.path.hasPrefix(resolvedLibraryRoot + "/") else {
                failures.append(AppUninstallFailure(path: item.path, message: L("diskspace.error.protected")))
                continue
            }
            guard !CleanupDeniedPaths.contains(url, homeDirectory: home),
                  !CleanupDeniedPaths.contains(resolvedURL, homeDirectory: home) else {
                failures.append(AppUninstallFailure(path: item.path, message: L("diskspace.error.protected")))
                continue
            }
            guard !isSymlink(url) else {
                failures.append(AppUninstallFailure(path: item.path, message: L("appuninstall.error.symlink")))
                continue
            }
            if item.kind == .launchAgent {
                let uid = getuid()
                _ = try? Shell.run("/bin/launchctl", ["bootout", "gui/\(uid)", url.path])
            }
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                trashed.append(item.path)
            } catch {
                failures.append(AppUninstallFailure(path: item.path, message: error.localizedDescription))
            }
        }
        return AppUninstallResult(trashed: trashed, failures: failures)
    }

    /// 从目录或 plist 文件名中提取规范的第三方反向域名 Bundle ID；非反向域名返回 nil 以避免误报。
    public static func extractReverseDNSBundleID(from name: String, kind: AppUninstallKind) -> String? {
        rawReverseDNSBundleID(from: name, kind: kind)?.lowercased()
    }

    private static func rawReverseDNSBundleID(from name: String, kind: AppUninstallKind) -> String? {
        _ = kind
        var base = name
        let lower = base.lowercased()
        if lower.hasSuffix(".plist") {
            base = String(base.dropLast(".plist".count))
        } else if lower.hasSuffix(".savedstate") {
            base = String(base.dropLast(".savedState".count))
        } else if lower.hasSuffix(".binarycookies") {
            base = String(base.dropLast(".binarycookies".count))
        }

        // 跳过带空格或特殊字符的非标准 Bundle ID（偏好文件偶尔带宿主 UUID 后缀的跳过）
        guard !base.isEmpty,
              !base.contains(" "),
              !base.contains("/"),
              base.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil
        else {
            return nil
        }

        let parts = base.split(separator: ".").map(String.init)
        guard parts.count >= 3 else { return nil }
        guard knownTLDs.contains(parts[0].lowercased()) else { return nil }
        // 第二段与第三段均应含字母，排除纯版本号或 IP 样式
        guard parts[1].range(of: #"[A-Za-z]"#, options: .regularExpression) != nil,
              parts[2].range(of: #"[A-Za-z]"#, options: .regularExpression) != nil
        else {
            return nil
        }

        return base
    }

    public static func isProtectedOrInstalled(candidateID: String, installed: Set<String>) -> Bool {
        let lower = candidateID.lowercased()
        for prefix in protectedPrefixes where lower.hasPrefix(prefix) {
            return true
        }
        if installed.contains(lower) {
            return true
        }
        for appID in installed {
            if lower.hasPrefix(appID + ".") || appID.hasPrefix(lower + ".") {
                return true
            }
            // 同厂商辅助服务（如 com.vendor.AppHelper / com.vendor.App.daemon）如果主应用仍在，保守跳过。
            let candidateParts = lower.split(separator: ".")
            let appParts = appID.split(separator: ".")
            if candidateParts.count >= 3, appParts.count >= 3,
               candidateParts[0] == appParts[0],
               candidateParts[1] == appParts[1]
            {
                let cProduct = String(candidateParts[2])
                let aProduct = String(appParts[2])
                if cProduct.hasPrefix(aProduct) || aProduct.hasPrefix(cProduct) {
                    return true
                }
            }
        }
        return false
    }

    public static func prettyDisplayName(for bundleID: String) -> String {
        let parts = bundleID.split(separator: ".").map(String.init)
        guard let last = parts.last, !last.isEmpty else { return bundleID }
        return last
    }

    // MARK: - 内部扫描辅助

    internal static func collectInstalledAndRunningBundleIDs(home: URL) -> Set<String> {
        var ids: Set<String> = []
        var appRoots: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true),
            URL(fileURLWithPath: "/Library/Input Methods", isDirectory: true),
            URL(fileURLWithPath: "/Library/PreferencePanes", isDirectory: true),
            home.appendingPathComponent("Library/Input Methods", isDirectory: true),
            home.appendingPathComponent("Library/PreferencePanes", isDirectory: true),
            AppClonePaths.default.apps
        ]
        let homeCloneApps = home.appendingPathComponent(
            "Library/Application Support/Mac小助手/AppClones/Apps",
            isDirectory: true
        )
        if !appRoots.contains(where: { $0.standardizedFileURL.path == homeCloneApps.standardizedFileURL.path }) {
            appRoots.append(homeCloneApps)
        }

        for root in appRoots {
            collectBundleIDs(in: root, depth: 0, into: &ids)
        }

        #if canImport(AppKit)
        for running in NSWorkspace.shared.runningApplications {
            if let bid = running.bundleIdentifier, !bid.isEmpty {
                ids.insert(bid.lowercased())
            }
        }
        #endif
        return ids
    }

    private static let scannableBundleExtensions: Set<String> = [
        "app", "prefpane", "bundle", "appex", "xpc", "systemextension", "framework"
    ]

    internal static func collectBundleIDs(in directory: URL, depth: Int = 0, into ids: inout Set<String>) {
        guard depth <= 1 else { return }
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        for entry in entries {
            let ext = entry.pathExtension.lowercased()
            if scannableBundleExtensions.contains(ext) {
                if let bid = readBundleIdentifier(of: entry), !bid.isEmpty {
                    ids.insert(bid.lowercased())
                }
                if !isSymlink(entry) && (ext == "app" || ext == "prefpane" || ext == "framework") {
                    collectNestedBundleIDs(inApp: entry, into: &ids)
                }
            } else if depth == 0, !isSymlink(entry), FileSystemHelper.isDirectory(entry) {
                collectBundleIDs(in: entry, depth: 1, into: &ids)
            }
        }
    }

    internal static func collectNestedBundleIDs(inApp appURL: URL, into ids: inout Set<String>) {
        collectNestedBundleIDs(inBundle: appURL, depth: 0, into: &ids)
    }

    private static func collectNestedBundleIDs(inBundle bundleURL: URL, depth: Int, into ids: inout Set<String>) {
        guard depth <= 2 else { return }
        let isFramework = bundleURL.pathExtension.lowercased() == "framework"
        let subdirs: [String] = isFramework
            ? [
                "Versions/Current/XPCServices",
                "Versions/Current/Helpers",
                "Versions/Current/PlugIns",
                "Versions/Current/Frameworks",
                "XPCServices",
                "Helpers",
                "PlugIns",
                "Frameworks"
            ]
            : [
                "Contents/Library/LoginItems",
                "Contents/PlugIns",
                "Contents/XPCServices",
                "Contents/Frameworks",
                "Contents/Helpers",
                "Contents/Library/LaunchServices",
                "Contents/Library/SystemExtensions"
            ]

        for rel in subdirs {
            let dir = bundleURL.appendingPathComponent(rel, isDirectory: true)
            guard FileSystemHelper.isDirectory(dir) else { continue }
            let children = (try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for child in children {
                if let bid = readBundleIdentifier(of: child), !bid.isEmpty {
                    ids.insert(bid.lowercased())
                } else if rel == "Contents/Library/LaunchServices",
                          let toolID = extractReverseDNSBundleID(from: child.lastPathComponent, kind: .launchAgent) {
                    ids.insert(toolID)
                }
                if !isSymlink(child) {
                    let ext = child.pathExtension.lowercased()
                    if ext == "app" || ext == "framework" || ext == "appex" || ext == "xpc" {
                        collectNestedBundleIDs(inBundle: child, depth: depth + 1, into: &ids)
                    }
                }
            }
        }
    }

    private static func readBundleIdentifier(of bundleURL: URL) -> String? {
        if let bid = MacAppLibrary.bundleID(of: bundleURL), !bid.isEmpty {
            return bid
        }
        let candidates = [
            bundleURL.appendingPathComponent("Resources/Info.plist"),
            bundleURL.appendingPathComponent("Versions/Current/Resources/Info.plist"),
            bundleURL.appendingPathComponent("Contents/Info.plist"),
            bundleURL.appendingPathComponent("Info.plist")
        ]
        for plistURL in candidates {
            guard FileManager.default.isReadableFile(atPath: plistURL.path),
                  let data = try? Data(contentsOf: plistURL, options: [.mappedIfSafe]),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let bid = (plist["CFBundleIdentifier"] as? String)?
                      .trimmingCharacters(in: .whitespacesAndNewlines),
                  !bid.isEmpty
            else { continue }
            return bid
        }
        return nil
    }

    private static func isRegisteredInLaunchServices(
        rawID: String,
        lowerID: String,
        cache: inout [String: Bool]
    ) -> Bool {
        #if canImport(AppKit)
        if let cached = cache[lowerID] {
            return cached
        }
        let queries = rawID == lowerID ? [rawID] : [rawID, lowerID]
        var registered = false
        for query in queries {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: query) {
                let path = appURL.standardizedFileURL.path
                if FileManager.default.fileExists(atPath: path), !path.contains("/.Trash/") {
                    registered = true
                    break
                }
            }
        }
        cache[lowerID] = registered
        return registered
        #else
        return false
        #endif
    }

    private static func shouldSkipLaunchAgent(
        at plistURL: URL,
        installed: Set<String>,
        isLiveScan: Bool,
        launchServicesCache: inout [String: Bool]
    ) -> Bool {
        guard let data = try? Data(contentsOf: plistURL, options: [.mappedIfSafe]),
              data.count < 1_000_000,
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            return false
        }

        if let program = (plist["Program"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           program.hasPrefix("/"),
           FileManager.default.fileExists(atPath: program) {
            return true
        }
        if let args = plist["ProgramArguments"] as? [String],
           let first = args.first?.trimmingCharacters(in: .whitespacesAndNewlines),
           first.hasPrefix("/"),
           FileManager.default.fileExists(atPath: first) {
            return true
        }

        var associatedIDs: [String] = []
        if let single = plist["AssociatedBundleIdentifiers"] as? String {
            associatedIDs.append(single)
        } else if let list = plist["AssociatedBundleIdentifiers"] as? [String] {
            associatedIDs.append(contentsOf: list)
        }
        for rawAssociated in associatedIDs {
            let trimmed = rawAssociated.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let lower = trimmed.lowercased()
            if isProtectedOrInstalled(candidateID: lower, installed: installed) {
                return true
            }
            if isLiveScan && isRegisteredInLaunchServices(
                rawID: trimmed,
                lowerID: lower,
                cache: &launchServicesCache
            ) {
                return true
            }
        }
        return false
    }

    private static func isSymlink(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    private static func entrySize(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [
            .isDirectoryKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey
        ])
        if values?.isDirectory != true {
            return Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? values?.fileSize ?? 0)
        }
        var total: Int64 = 0
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey],
            options: []
        ) else {
            return 0
        }
        for case let file as URL in enumerator {
            guard let fv = try? file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]) else {
                continue
            }
            if fv.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if fv.isRegularFile == true {
                total += Int64(fv.totalFileAllocatedSize ?? fv.fileAllocatedSize ?? fv.fileSize ?? 0)
            }
        }
        return total
    }
}
