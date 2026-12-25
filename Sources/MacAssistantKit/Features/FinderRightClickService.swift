import AppKit
import CryptoKit
import Darwin
import Foundation
import Security

/// 右键增强（FinderSync + 访达导航与效率动作）的核心服务层。
public enum FinderRightClickService {
    private static let configFilename = "finder-right-click.json"

    // MARK: - 配置持久化

    public static var configFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent(FinderRightClickIPC.hostBundleID, isDirectory: true)
            .appendingPathComponent(configFilename, isDirectory: false)
    }

    public static func loadConfig(from url: URL = configFileURL) -> FinderRightClickConfig {
        guard let data = try? Data(contentsOf: url),
              var decoded = try? JSONDecoder().decode(FinderRightClickConfig.self, from: data)
        else {
            return FinderRightClickConfig()
        }
        decoded.templates = FinderRightClickTemplates.mergedTemplates(saved: decoded.templates)
        return decoded
    }

    public static func saveConfig(_ config: FinderRightClickConfig, to url: URL = configFileURL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(config) else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - 上级目录与路径工具

    /// 计算某个目录的所有上级目录列表（按从近到远顺序，depthUp = 1 为直接父目录）。
    public static func ancestorFolders(for path: String) -> [FinderAncestorEntry] {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        guard !standardized.isEmpty, standardized != "/" else { return [] }

        var result: [FinderAncestorEntry] = []
        var current = URL(fileURLWithPath: standardized, isDirectory: true)
        var depth = 0

        while current.path != "/" {
            let parent = current.deletingLastPathComponent().standardizedFileURL
            if parent.path == current.path { break }
            depth += 1
            let displayName = parent.path == "/" ? "/" : parent.lastPathComponent
            result.append(FinderAncestorEntry(name: displayName, path: parent.path, depthUp: depth))
            current = parent
            if depth > 64 { break }
        }
        return result
    }

    /// 计算直接上级目录；若已在 `/` 则返回 `nil`。
    public static func parentFolder(of path: String) -> URL? {
        guard let first = ancestorFolders(for: path).first else { return nil }
        return URL(fileURLWithPath: first.path, isDirectory: true)
    }

    /// Shell 安全转义路径：纯安全字符原样返回，含空格/中文/符号时用单引号精确转义。
    public static func shellEscapedPath(_ path: String) -> String {
        guard !path.isEmpty else { return "''" }
        let safeScalars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/_.-:+@")
        if path.unicodeScalars.allSatisfy({ safeScalars.contains($0) }) {
            return path
        }
        let escaped = path.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    /// 计算文件 SHA-256 / SHA-512 / SHA-1 / MD5 十六进制摘要（流式分块读取，不把大文件整份塞进内存）。
    public static func fileDigest(at url: URL, algorithm: String) throws -> String {
        try FinderRightClickFileOps.fileDigest(at: url, algorithm: algorithm)
    }

    // MARK: - 终端与编辑器自动探测

    private struct AppCandidate {
        let id: String
        let name: String
        let bundleID: String
        let fallbackPaths: [String]
        let kind: FinderExternalAppKind
    }

    private static let knownApps: [AppCandidate] = [
        // 终端
        AppCandidate(id: "term.apple", name: "Terminal", bundleID: "com.apple.Terminal", fallbackPaths: ["/System/Applications/Utilities/Terminal.app"], kind: .terminal),
        AppCandidate(id: "term.iterm2", name: "iTerm2", bundleID: "com.googlecode.iterm2", fallbackPaths: ["/Applications/iTerm.app"], kind: .terminal),
        AppCandidate(id: "term.warp", name: "Warp", bundleID: "dev.warp.Warp-Stable", fallbackPaths: ["/Applications/Warp.app"], kind: .terminal),
        AppCandidate(id: "term.ghostty", name: "Ghostty", bundleID: "com.mitchellh.ghostty", fallbackPaths: ["/Applications/Ghostty.app"], kind: .terminal),
        AppCandidate(id: "term.wezterm", name: "WezTerm", bundleID: "com.github.wez.wezterm", fallbackPaths: ["/Applications/WezTerm.app"], kind: .terminal),
        AppCandidate(id: "term.kitty", name: "Kitty", bundleID: "net.kovidgoyal.kitty", fallbackPaths: ["/Applications/kitty.app"], kind: .terminal),
        AppCandidate(id: "term.alacritty", name: "Alacritty", bundleID: "org.alacritty", fallbackPaths: ["/Applications/Alacritty.app"], kind: .terminal),
        AppCandidate(id: "term.tabby", name: "Tabby", bundleID: "org.tabby", fallbackPaths: ["/Applications/Tabby.app"], kind: .terminal),
        AppCandidate(id: "term.hyper", name: "Hyper", bundleID: "co.zeit.hyper", fallbackPaths: ["/Applications/Hyper.app"], kind: .terminal),

        // 编辑器与 IDE
        AppCandidate(id: "edit.vscode", name: "VS Code", bundleID: "com.microsoft.VSCode", fallbackPaths: ["/Applications/Visual Studio Code.app"], kind: .editor),
        AppCandidate(id: "edit.cursor", name: "Cursor", bundleID: "com.todesktop.230313mzl4w4u92", fallbackPaths: ["/Applications/Cursor.app"], kind: .editor),
        AppCandidate(id: "edit.windsurf", name: "Windsurf", bundleID: "com.exafunction.windsurf", fallbackPaths: ["/Applications/Windsurf.app"], kind: .editor),
        AppCandidate(id: "edit.zed", name: "Zed", bundleID: "dev.zed.Zed", fallbackPaths: ["/Applications/Zed.app"], kind: .editor),
        AppCandidate(id: "edit.xcode", name: "Xcode", bundleID: "com.apple.dt.Xcode", fallbackPaths: ["/Applications/Xcode.app"], kind: .editor),
        AppCandidate(id: "edit.sublime", name: "Sublime Text", bundleID: "com.sublimetext.4", fallbackPaths: ["/Applications/Sublime Text.app"], kind: .editor),
        AppCandidate(id: "edit.trae", name: "Trae", bundleID: "com.trae.app", fallbackPaths: ["/Applications/Trae.app"], kind: .editor),
        AppCandidate(id: "edit.antigravity", name: "Antigravity", bundleID: "com.google.antigravity", fallbackPaths: ["/Applications/Antigravity.app"], kind: .editor),
        AppCandidate(id: "edit.orca", name: "Orca", bundleID: "com.orca.app", fallbackPaths: ["/Applications/Orca.app"], kind: .editor),
        AppCandidate(id: "edit.idea", name: "IntelliJ IDEA", bundleID: "com.jetbrains.intellij", fallbackPaths: ["/Applications/IntelliJ IDEA.app"], kind: .editor),
        AppCandidate(id: "edit.webstorm", name: "WebStorm", bundleID: "com.jetbrains.WebStorm", fallbackPaths: ["/Applications/WebStorm.app"], kind: .editor),
        AppCandidate(id: "edit.pycharm", name: "PyCharm", bundleID: "com.jetbrains.pycharm", fallbackPaths: ["/Applications/PyCharm.app"], kind: .editor),
        AppCandidate(id: "edit.goland", name: "GoLand", bundleID: "com.jetbrains.goland", fallbackPaths: ["/Applications/GoLand.app"], kind: .editor),
        AppCandidate(id: "edit.androidstudio", name: "Android Studio", bundleID: "com.google.android.studio", fallbackPaths: ["/Applications/Android Studio.app"], kind: .editor),
        AppCandidate(id: "edit.coteditor", name: "CotEditor", bundleID: "com.coteditor.CotEditor", fallbackPaths: ["/Applications/CotEditor.app"], kind: .editor),
        AppCandidate(id: "edit.bbedit", name: "BBEdit", bundleID: "com.barebones.bbedit", fallbackPaths: ["/Applications/BBEdit.app"], kind: .editor),
        AppCandidate(id: "edit.typora", name: "Typora", bundleID: "abnerworks.Typora", fallbackPaths: ["/Applications/Typora.app"], kind: .editor),
        AppCandidate(id: "edit.obsidian", name: "Obsidian", bundleID: "md.obsidian", fallbackPaths: ["/Applications/Obsidian.app"], kind: .editor),
        AppCandidate(id: "edit.emacs", name: "Emacs", bundleID: "org.gnu.Emacs", fallbackPaths: ["/Applications/Emacs.app"], kind: .editor),
        AppCandidate(id: "edit.nova", name: "Nova", bundleID: "com.panic.Nova", fallbackPaths: ["/Applications/Nova.app"], kind: .editor),
        AppCandidate(id: "edit.textedit", name: "TextEdit", bundleID: "com.apple.TextEdit", fallbackPaths: ["/System/Applications/TextEdit.app"], kind: .editor),

        // 逆向与二进制分析工具（IDA / Hopper / Binary Ninja / Ghidra / Cutter 等）
        AppCandidate(id: "re.ida", name: "IDA Pro", bundleID: "com.hexrays.ida", fallbackPaths: ["/Applications/IDA Pro.app", "/Applications/IDA64.app", "/Applications/IDA Free.app"], kind: .disassembler),
        AppCandidate(id: "re.ida64", name: "IDA64", bundleID: "com.hexrays.ida64", fallbackPaths: [], kind: .disassembler),
        AppCandidate(id: "re.idafree", name: "IDA Free", bundleID: "com.hexrays.idafree", fallbackPaths: ["/Applications/IDA Freeware.app"], kind: .disassembler),
        AppCandidate(id: "re.hopper", name: "Hopper Disassembler", bundleID: "com.cryptic-apps.hopper-web-4", fallbackPaths: ["/Applications/Hopper Disassembler.app", "/Applications/Hopper Disassembler v5.app", "/Applications/Hopper Disassembler v4.app"], kind: .disassembler),
        AppCandidate(id: "re.hopper5", name: "Hopper Disassembler", bundleID: "com.cryptic-apps.hopper-web-5", fallbackPaths: [], kind: .disassembler),
        AppCandidate(id: "re.hopper3", name: "Hopper Disassembler", bundleID: "com.cryptic-apps.hopper-web-3", fallbackPaths: [], kind: .disassembler),
        AppCandidate(id: "re.binja", name: "Binary Ninja", bundleID: "com.vector35.binaryninja", fallbackPaths: ["/Applications/Binary Ninja.app"], kind: .disassembler),
        AppCandidate(id: "re.binja.free", name: "Binary Ninja Free", bundleID: "com.vector35.binaryninja.free", fallbackPaths: ["/Applications/Binary Ninja Free.app"], kind: .disassembler),
        AppCandidate(id: "re.ghidra", name: "Ghidra", bundleID: "org.ghidra.Ghidra", fallbackPaths: ["/Applications/Ghidra.app"], kind: .disassembler),
        AppCandidate(id: "re.cutter", name: "Cutter", bundleID: "re.rizin.cutter", fallbackPaths: ["/Applications/Cutter.app"], kind: .disassembler),
        AppCandidate(id: "re.machoview", name: "MachOView", bundleID: "com.machoview.MachOView", fallbackPaths: ["/Applications/MachOView.app"], kind: .disassembler),
        AppCandidate(id: "re.imhex", name: "ImHex", bundleID: "net.werwolv.imhex", fallbackPaths: ["/Applications/ImHex.app"], kind: .disassembler),
        AppCandidate(id: "re.hexfiend", name: "Hex Fiend", bundleID: "com.ridiculousfish.HexFiend", fallbackPaths: ["/Applications/Hex Fiend.app"], kind: .disassembler),
        AppCandidate(id: "re.010editor", name: "010 Editor", bundleID: "com.sweetscape.010editor", fallbackPaths: ["/Applications/010 Editor.app"], kind: .disassembler),
        AppCandidate(id: "re.synalyzeit", name: "Synalyze It! Pro", bundleID: "com.synalysis.SynalyzeItPro", fallbackPaths: ["/Applications/Synalyze It! Pro.app"], kind: .disassembler)
    ]

    public static func detectInstalledApps(
        customApps: [FinderExternalApp] = [],
        disabledAppIDs: [String] = []
    ) -> [FinderExternalApp] {
        let disabled = Set(disabledAppIDs)
        let fm = FileManager.default
        var found: [FinderExternalApp] = []
        var seenPaths = Set<String>()

        func canonicalPath(_ path: String) -> String {
            URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        }

        // 先扫描版本化目录中的逆向工具（如 IDA Professional 9.5.app、IDA Pro 8.4/ida64.app、Hopper Disassembler v5.app）
        let appDirs = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent("Applications", isDirectory: true)
        ]
        let dynamicDisassemblers = discoverDisassemblerApps(in: appDirs, disabledAppIDs: disabledAppIDs)

        for candidate in knownApps where candidate.kind != .disassembler {
            var resolvedPath: String?
            if let url = onMain({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: candidate.bundleID) }),
               fm.fileExists(atPath: url.path) {
                resolvedPath = url.path
            } else {
                for fallback in candidate.fallbackPaths {
                    if fm.fileExists(atPath: fallback) {
                        resolvedPath = fallback
                        break
                    }
                    let userFallback = NSHomeDirectory() + fallback
                    if fm.fileExists(atPath: userFallback) {
                        resolvedPath = userFallback
                        break
                    }
                }
            }

            if let path = resolvedPath, seenPaths.insert(canonicalPath(path)).inserted {
                found.append(
                    FinderExternalApp(
                        id: candidate.id,
                        name: candidate.name,
                        bundleID: candidate.bundleID,
                        appPath: path,
                        kind: candidate.kind,
                        isEnabled: !disabled.contains(candidate.id),
                        isCustom: false
                    )
                )
            }
        }

        // 逆向工具优先按动态扫描结果（保留精确版本名如 "IDA Professional 9.5"），再用 LaunchServices 补全非常规路径安装
        for app in dynamicDisassemblers {
            if seenPaths.insert(canonicalPath(app.appPath)).inserted {
                found.append(app)
            }
        }

        for candidate in knownApps where candidate.kind == .disassembler {
            var resolvedPath: String?
            if let url = onMain({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: candidate.bundleID) }),
               fm.fileExists(atPath: url.path) {
                resolvedPath = url.path
            } else {
                for fallback in candidate.fallbackPaths {
                    if fm.fileExists(atPath: fallback) {
                        resolvedPath = fallback
                        break
                    }
                    let userFallback = NSHomeDirectory() + fallback
                    if fm.fileExists(atPath: userFallback) {
                        resolvedPath = userFallback
                        break
                    }
                }
            }

            if let path = resolvedPath, seenPaths.insert(canonicalPath(path)).inserted {
                let displayName = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                let finalName = displayName.isEmpty ? candidate.name : displayName
                found.append(
                    FinderExternalApp(
                        id: candidate.id,
                        name: finalName,
                        bundleID: Bundle(path: path)?.bundleIdentifier ?? candidate.bundleID,
                        appPath: path,
                        kind: .disassembler,
                        isEnabled: !disabled.contains(candidate.id),
                        isCustom: false
                    )
                )
            }
        }

        for custom in customApps where fm.fileExists(atPath: custom.appPath) {
            if seenPaths.insert(canonicalPath(custom.appPath)).inserted {
                var copy = custom
                copy.isEnabled = !disabled.contains(custom.id)
                found.append(copy)
            }
        }

        return found
    }

    /// 扫描指定应用程序目录（含 IDA 多版本子目录）中已安装的逆向与反编译应用。
    public static func discoverDisassemblerApps(
        in directories: [URL],
        disabledAppIDs: [String] = []
    ) -> [FinderExternalApp] {
        let disabled = Set(disabledAppIDs)
        let fm = FileManager.default
        var collected: [(priority: Int, app: FinderExternalApp)] = []
        var seenPaths = Set<String>()

        func inspectBundle(_ url: URL) {
            guard url.pathExtension.lowercased() == "app" else { return }
            let canonical = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard seenPaths.insert(canonical).inserted else { return }

            let stem = url.deletingPathExtension().lastPathComponent
            let lower = stem.lowercased()
            let bundleID = Bundle(url: url)?.bundleIdentifier ?? ""
            let lowerBundle = bundleID.lowercased()

            let match: (priority: Int, idPrefix: String, fallbackBundle: String)? = {
                if lowerBundle.hasPrefix("com.hexrays.ida")
                    || lower == "ida"
                    || lower == "ida64"
                    || lower.hasPrefix("ida ")
                    || lower.hasPrefix("ida pro")
                    || lower.hasPrefix("ida professional")
                    || lower.hasPrefix("ida home")
                    || lower.hasPrefix("ida free") {
                    // 优先 IDA Professional / IDA Pro / 新版本
                    let score = lower.contains("professional") || lower.contains("pro") ? 10 : 15
                    return (score, "re.ida", "com.hexrays.ida")
                }
                if lowerBundle.hasPrefix("com.cryptic-apps.hopper")
                    || lower.hasPrefix("hopper disassembler")
                    || lower == "hopper" {
                    return (20, "re.hopper", "com.cryptic-apps.hopper-web-4")
                }
                if lowerBundle.hasPrefix("com.vector35.binaryninja")
                    || lower.hasPrefix("binary ninja") {
                    return (30, "re.binja", "com.vector35.binaryninja")
                }
                if lowerBundle.contains("ghidra") || lower.hasPrefix("ghidra") {
                    return (40, "re.ghidra", "org.ghidra.Ghidra")
                }
                if lowerBundle == "re.rizin.cutter" || lowerBundle == "org.radare.cutter" || lower == "cutter" {
                    return (50, "re.cutter", "re.rizin.cutter")
                }
                if lowerBundle.contains("machoview") || lower == "machoview" {
                    return (60, "re.machoview", "com.machoview.MachOView")
                }
                if lowerBundle == "net.werwolv.imhex" || lower == "imhex" {
                    return (70, "re.imhex", "net.werwolv.imhex")
                }
                if lowerBundle == "com.ridiculousfish.hexfiend" || lower == "hex fiend" {
                    return (80, "re.hexfiend", "com.ridiculousfish.HexFiend")
                }
                if lowerBundle == "com.sweetscape.010editor" || lower == "010 editor" {
                    return (90, "re.010editor", "com.sweetscape.010editor")
                }
                if lowerBundle == "com.synalysis.synalyzeitpro" || lower.hasPrefix("synalyze it") {
                    return (95, "re.synalyzeit", "com.synalysis.SynalyzeItPro")
                }
                return nil
            }()

            guard let match else { return }

            let slug = lower
                .replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let id = "\(match.idPrefix).\(slug.isEmpty ? "app" : slug)"

            // 对于装在 `/Applications/IDA Pro 8.4/ida64.app` 子目录里的旧版 IDA，用父目录名补充版本辨识度
            let displayName: String = {
                if (lower == "ida" || lower == "ida64") {
                    let parentName = url.deletingLastPathComponent().lastPathComponent
                    if parentName.lowercased().hasPrefix("ida") {
                        return "\(parentName) (\(stem))"
                    }
                }
                return stem
            }()

            let app = FinderExternalApp(
                id: id,
                name: displayName,
                bundleID: bundleID.isEmpty ? match.fallbackBundle : bundleID,
                appPath: url.path,
                kind: .disassembler,
                isEnabled: !disabled.contains(id),
                isCustom: false
            )
            collected.append((match.priority, app))
        }

        for dir in directories {
            guard let items = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in items {
                let ext = item.pathExtension.lowercased()
                if ext == "app" {
                    inspectBundle(item)
                } else {
                    // 兼容旧版 IDA 目录结构：/Applications/IDA Pro 8.4/ida64.app
                    let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    let nameLower = item.lastPathComponent.lowercased()
                    if isDir && (nameLower.hasPrefix("ida") || nameLower.hasPrefix("hopper") || nameLower.hasPrefix("ghidra")) {
                        if let children = try? fm.contentsOfDirectory(
                            at: item,
                            includingPropertiesForKeys: nil,
                            options: [.skipsHiddenFiles]
                        ) {
                            for child in children where child.pathExtension.lowercased() == "app" {
                                inspectBundle(child)
                            }
                        }
                    }
                }
            }
        }

        return collected
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
                // 同类工具（如多版本 IDA）按名称降序，较新版本排前面
                return lhs.app.name.localizedStandardCompare(rhs.app.name) == .orderedDescending
            }
            .map(\.app)
    }

    // MARK: - FinderSync 扩展注册与状态检测（pluginkit）

    public static func bundledExtensionURL(mainBundle: Bundle = .main) -> URL? {
        if let plugIns = mainBundle.builtInPlugInsURL {
            let candidate = plugIns.appendingPathComponent("MacAssistantFinderSync.appex", isDirectory: true)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    public static func parsePluginKitStatus(
        output: String,
        extensionID: String = FinderRightClickIPC.extensionBundleID,
        bundledPath: String?
    ) -> FinderExtensionStatus {
        func normalized(_ raw: String) -> String {
            URL(fileURLWithPath: raw).standardizedFileURL.path
        }
        func resolved(_ raw: String) -> String {
            URL(fileURLWithPath: raw).resolvingSymlinksInPath().standardizedFileURL.path
        }

        let lines = output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var matched: [(isEnabled: Bool, path: String?)] = []
        for line in lines where line.contains(extensionID) {
            let isEnabled = line.hasPrefix("+")
            let path: String? = {
                let tabs = line.components(separatedBy: "\t")
                if let last = tabs.last?.trimmingCharacters(in: .whitespacesAndNewlines), last.hasPrefix("/") {
                    return last
                }
                if let range = line.range(of: "/") {
                    return String(line[range.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return nil
            }()
            matched.append((isEnabled: isEnabled, path: path))
        }

        if !matched.isEmpty {
            if let bundledPath, !bundledPath.isEmpty {
                let targetNorm = normalized(bundledPath)
                let targetResolved = resolved(bundledPath)
                let exactMatches = matched.filter { entry in
                    guard let entryPath = entry.path else { return false }
                    return normalized(entryPath) == targetNorm || resolved(entryPath) == targetResolved
                }
                if let exact = exactMatches.first(where: \.isEnabled) ?? exactMatches.first {
                    return FinderExtensionStatus(
                        isBundled: true,
                        isRegistered: true,
                        isEnabled: exact.isEnabled,
                        extensionPath: exact.path ?? bundledPath,
                        rawOutput: output
                    )
                }
                let fallback = matched.first(where: \.isEnabled) ?? matched[0]
                let enabledForBundled = fallback.path == nil ? fallback.isEnabled : false
                return FinderExtensionStatus(
                    isBundled: true,
                    isRegistered: true,
                    isEnabled: enabledForBundled,
                    extensionPath: fallback.path ?? bundledPath,
                    rawOutput: output
                )
            }

            let selected = matched.first(where: \.isEnabled) ?? matched[0]
            return FinderExtensionStatus(
                isBundled: false,
                isRegistered: true,
                isEnabled: selected.isEnabled,
                extensionPath: selected.path,
                rawOutput: output
            )
        }

        return FinderExtensionStatus(
            isBundled: bundledPath != nil,
            isRegistered: false,
            isEnabled: false,
            extensionPath: bundledPath,
            rawOutput: output
        )
    }

    public static func probeExtensionStatus(mainBundle: Bundle = .main) -> FinderExtensionStatus {
        let bundled = bundledExtensionURL(mainBundle: mainBundle)?.path
        let result = try? Shell.run("/usr/bin/pluginkit", ["-m", "-v", "-i", FinderRightClickIPC.extensionBundleID])
        let output = result?.combinedOutput ?? ""
        return parsePluginKitStatus(output: output, bundledPath: bundled)
    }

    @discardableResult
    public static func registerAndEnableExtension(mainBundle: Bundle = .main) -> (ok: Bool, message: String) {
        guard let extURL = bundledExtensionURL(mainBundle: mainBundle) else {
            return (false, L("rightclick.status.notBundled"))
        }
        _ = try? Shell.run("/usr/bin/pluginkit", ["-a", extURL.path])
        let enable = try? Shell.run("/usr/bin/pluginkit", ["-e", "use", "-i", FinderRightClickIPC.extensionBundleID])
        let status = probeExtensionStatus(mainBundle: mainBundle)
        if status.isEnabled {
            return (true, L("rightclick.status.enabledOK"))
        }
        let detail = enable?.trimmedOutput ?? ""
        return (false, detail.isEmpty ? L("rightclick.status.enableNeedSettings") : detail)
    }

    @discardableResult
    public static func disableExtension() -> (ok: Bool, message: String) {
        _ = try? Shell.run("/usr/bin/pluginkit", ["-e", "ignore", "-i", FinderRightClickIPC.extensionBundleID])
        let status = probeExtensionStatus()
        if !status.isEnabled {
            return (true, L("rightclick.status.disabledOK"))
        }
        return (false, L("rightclick.status.disableFailed"))
    }

    public static func restartFinder() {
        _ = try? Shell.run("/usr/bin/killall", ["Finder"])
    }

    // MARK: - 推送给 FinderSync 扩展的精简载荷

    /// 枚举当前挂载的非系统根卷（外置硬盘、U 盘、DMG、网络卷等），跳过指向 `/` 的符号链接与内部系统卷。
    public static func mountedExternalVolumePaths() -> [String] {
        var result: [String] = []
        var seen = Set<String>()

        func appendIfExternal(_ url: URL) {
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard !resolved.isEmpty, resolved != "/", !resolved.hasPrefix("/System/Volumes/") else {
                return
            }
            let standardized = url.standardizedFileURL.path
            guard !standardized.isEmpty, standardized != "/", !standardized.hasPrefix("/System/Volumes/") else {
                return
            }
            if seen.insert(standardized).inserted {
                result.append(standardized)
            }
        }

        if let mounted = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeIsRootFileSystemKey],
            options: [.skipHiddenVolumes]
        ) {
            for volumeURL in mounted {
                let isRoot = (try? volumeURL.resourceValues(forKeys: [.volumeIsRootFileSystemKey]).volumeIsRootFileSystem) ?? false
                if isRoot { continue }
                appendIfExternal(volumeURL)
            }
        }

        let volumesRoot = URL(fileURLWithPath: "/Volumes", isDirectory: true)
        if let entries = try? FileManager.default.contentsOfDirectory(
            at: volumesRoot,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for entry in entries {
                let values = try? entry.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
                if values?.isSymbolicLink == true { continue }
                if values?.isDirectory == true {
                    appendIfExternal(entry)
                }
            }
        }

        return result.sorted()
    }

    /// 生成每会话 256-bit 随机十六进制认证令牌，用于主程序与 FinderSync 扩展之间的 IPC 鉴权。
    public static func generateSessionAuthToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            var rng = SystemRandomNumberGenerator()
            for idx in bytes.indices {
                bytes[idx] = UInt8.random(in: 0...255, using: &rng)
            }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// 常量时间校验来自 FinderSync 的动作请求是否携带有效的会话认证令牌。
    public static func isAuthorizedRequest(
        _ request: FinderSyncActionRequest,
        expectedToken: String
    ) -> Bool {
        guard !expectedToken.isEmpty,
              let provided = request.authToken,
              !provided.isEmpty
        else {
            return false
        }
        let lhs = Array(expectedToken.utf8)
        let rhs = Array(provided.utf8)
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for idx in lhs.indices {
            diff |= lhs[idx] ^ rhs[idx]
        }
        return diff == 0
    }

    public static func makePushPayload(
        config: FinderRightClickConfig,
        installedApps: [FinderExternalApp],
        cutItemCount: Int,
        authToken: String? = nil
    ) -> FinderSyncPushPayload {
        let mountedVolumes = mountedExternalVolumePaths()

        let activeTemplates = config.templates
            .filter(\.isEnabled)
            .map { FinderSyncPushTemplate(id: $0.id, title: $0.title, ext: $0.fileExtension) }

        let terminals = installedApps
            .filter { $0.kind == .terminal && $0.isEnabled }
            .map { FinderSyncPushApp(id: $0.id, name: $0.name, path: $0.appPath) }

        let editors = installedApps
            .filter { $0.kind == .editor && $0.isEnabled }
            .map { FinderSyncPushApp(id: $0.id, name: $0.name, path: $0.appPath) }

        let disassemblers = installedApps
            .filter { $0.kind == .disassembler && $0.isEnabled }
            .map { FinderSyncPushApp(id: $0.id, name: $0.name, path: $0.appPath) }

        let pins = config.pinnedFolders.map { FinderSyncPushFolder(name: $0.name, path: $0.path) }

        return FinderSyncPushPayload(
            enabled: config.isEnabled,
            layoutMode: config.layoutMode.rawValue,
            monitorScope: config.monitorScope.rawValue,
            showIcons: config.showIcons,
            expandFileTools: config.expandFileTools,
            showParentName: config.showParentNameInMenu,
            monitoredPaths: config.resolvedMonitoredPaths(mountedVolumes: mountedVolumes),
            enabledActions: config.enabledActions.map(\.rawValue),
            topLevelActions: config.topLevelActions.map(\.rawValue),
            actionOrder: config.orderedActions.map(\.rawValue),
            hiddenIconActions: config.hiddenIconActions.map(\.rawValue),
            templates: activeTemplates,
            terminals: terminals,
            editors: editors,
            disassemblers: disassemblers,
            pinnedFolders: pins,
            quickFolderIcons: FinderRightClickMediaOps.curatedQuickFolderIconOptions(),
            cutItemCount: cutItemCount,
            strings: extensionLocalizedStrings(),
            authToken: authToken
        )
    }

    public static func extensionLocalizedStrings() -> [String: String] {
        [
            "submenuTitle": L("rightclick.ext.submenuTitle"),
            "goParent": L("rightclick.ext.goParent"),
            "goParentNamed": L("rightclick.ext.goParentNamed"),
            "ancestors": L("rightclick.ext.ancestors"),
            "pinnedFolders": L("rightclick.ext.pinnedFolders"),
            "addToPinned": L("rightclick.ext.addToPinned"),
            "newFile": L("rightclick.ext.newFile"),
            "newCustomFile": L("rightclick.ext.newCustomFile"),
            "createFromClipboard": L("rightclick.ext.createFromClipboard"),
            "openTerminal": L("rightclick.ext.openTerminal"),
            "openTerminalIn": L("rightclick.ext.openTerminalIn"),
            "openEditor": L("rightclick.ext.openEditor"),
            "openEditorIn": L("rightclick.ext.openEditorIn"),
            "openDisassembler": L("rightclick.ext.openDisassembler"),
            "openDisassemblerIn": L("rightclick.ext.openDisassemblerIn"),
            "debTools": L("rightclick.ext.debTools"),
            "dylibTools": L("rightclick.ext.dylibTools"),
            "sendTo": L("rightclick.ext.sendTo"),
            "copyTo": L("rightclick.ext.copyTo"),
            "chooseFolder": L("rightclick.ext.chooseFolder"),
            "folderOps": L("rightclick.ext.folderOps"),
            "folderFromSelection": L("rightclick.ext.folderFromSelection"),
            "dissolveFolder": L("rightclick.ext.dissolveFolder"),
            "createDesktopAlias": L("rightclick.ext.createDesktopAlias"),
            "grantWritePermission": L("rightclick.ext.grantWritePermission"),
            "archiveTools": L("rightclick.ext.archiveTools"),
            "compressZip": L("rightclick.ext.compressZip"),
            "compressEncryptedZip": L("rightclick.ext.compressEncryptedZip"),
            "compressTarGz": L("rightclick.ext.compressTarGz"),
            "extractHere": L("rightclick.ext.extractHere"),
            "extractToFolder": L("rightclick.ext.extractToFolder"),
            "folderIcon": L("rightclick.ext.folderIcon"),
            "folderIconColors": L("rightclick.ext.folderIconColors"),
            "folderIconTypes": L("rightclick.ext.folderIconTypes"),
            "folderIconStyles": L("rightclick.ext.folderIconStyles"),
            "folderIconChooseImage": L("rightclick.ext.folderIconChooseImage"),
            "folderIconMoreInApp": L("rightclick.ext.folderIconMoreInApp"),
            "folderIconRestore": L("rightclick.ext.folderIconRestore"),
            "copyPath": L("rightclick.ext.copyPath"),
            "copyEscapedPath": L("rightclick.ext.copyEscapedPath"),
            "copyFilename": L("rightclick.ext.copyFilename"),
            "copyChecksum": L("rightclick.ext.copyChecksum"),
            "copySHA256": L("rightclick.ext.copySHA256"),
            "copyMD5": L("rightclick.ext.copyMD5"),
            "copySHA1": L("rightclick.ext.copySHA1"),
            "copySHA512": L("rightclick.ext.copySHA512"),
            "fileInfo": L("rightclick.ext.fileInfo"),
            "cutItems": L("rightclick.ext.cutItems"),
            "pasteItems": L("rightclick.ext.pasteItems"),
            "airDrop": L("rightclick.ext.airDrop"),
            "qrCode": L("rightclick.ext.qrCode"),
            "permanentDelete": L("rightclick.ext.permanentDelete"),
            "hideFile": L("rightclick.ext.hideFile"),
            "unhideFile": L("rightclick.ext.unhideFile"),
            "toggleSystemHidden": L("rightclick.ext.toggleSystemHidden"),
            "cleanDSStore": L("rightclick.ext.cleanDSStore"),
            "smartTools": L("rightclick.ext.smartTools"),
            "repairApp": L("rightclick.ext.repairApp"),
            "uninstallApp": L("rightclick.ext.uninstallApp"),
            "customizeIcon": L("rightclick.ext.customizeIcon"),
            "scanDiskSpace": L("rightclick.ext.scanDiskSpace"),
            "inspectIPA": L("rightclick.ext.inspectIPA"),
            "ipaExtractPayloads": L("rightclick.ext.ipaExtractPayloads"),
            "inspectDEB": L("rightclick.ext.inspectDEB"),
            "debExtractDylibs": L("rightclick.ext.debExtractDylibs"),
            "debExtractPayloads": L("rightclick.ext.debExtractPayloads"),
            "debExtractFull": L("rightclick.ext.debExtractFull"),
            "debConvertLayout": L("rightclick.ext.debConvertLayout"),
            "debRepackFolder": L("rightclick.ext.debRepackFolder"),
            "debRepackInApp": L("rightclick.ext.debRepackInApp"),
            "inspectDylib": L("rightclick.ext.inspectDylib"),
            "packDylibAsDeb": L("rightclick.ext.packDylibAsDeb"),
            "adhocResign": L("rightclick.ext.adhocResign"),
            "inspectMachO": L("rightclick.ext.inspectMachO"),
            "convertPNG": L("rightclick.ext.convertPNG"),
            "convertJPG": L("rightclick.ext.convertJPG"),
            "convertWebP": L("rightclick.ext.convertWebP"),
            "convertHEIC": L("rightclick.ext.convertHEIC"),
            "convertTIFF": L("rightclick.ext.convertTIFF"),
            "convertBMP": L("rightclick.ext.convertBMP"),
            "convertPDF": L("rightclick.ext.convertPDF"),
            "convertICNS": L("rightclick.ext.convertICNS"),
            "convertIconset": L("rightclick.ext.convertIconset"),
            "stripImageExif": L("rightclick.ext.stripImageExif"),
            "setDesktopWallpaper": L("rightclick.ext.setDesktopWallpaper"),
            "makeExecutable": L("rightclick.ext.makeExecutable"),
            "clearQuarantine": L("rightclick.ext.clearQuarantine"),
            "openSettings": L("rightclick.ext.openSettings")
        ]
    }

    // MARK: - 访达原地跳转（返回上一级 / 面包屑 / 常用目录）

    /// 将当前访达窗口原地切换到 `destinationPath`；若无法控制访达则优雅降级到系统打开。
    @discardableResult
    public static func navigateFinder(
        to destinationPath: String,
        selecting selectPath: String? = nil,
        openInNewWindow: Bool = false
    ) -> Bool {
        let destURL = URL(fileURLWithPath: destinationPath, isDirectory: true)
        guard FileManager.default.fileExists(atPath: destURL.path) else { return false }

        if openInNewWindow {
            onMain {
                _ = NSWorkspace.shared.open(destURL)
            }
            return true
        }

        let script = """
        on run argv
          set targetPath to item 1 of argv
          set selectPath to ""
          if (count of argv) >= 2 then
            set selectPath to item 2 of argv
          end if
          tell application "Finder"
            set targetFolder to (POSIX file targetPath) as alias
            if (count of Finder windows) > 0 then
              set target of front Finder window to targetFolder
              if selectPath is not "" then
                try
                  select ((POSIX file selectPath) as alias)
                end try
              end if
            else
              if selectPath is not "" then
                reveal ((POSIX file selectPath) as alias)
              else
                open targetFolder
              end if
            end if
            activate
          end tell
        end run
        """

        var args = ["-e", script, "--", destURL.path]
        if let selectPath, !selectPath.isEmpty, FileManager.default.fileExists(atPath: selectPath) {
            args.append(selectPath)
        }

        if let res = try? Shell.run("/usr/bin/osascript", args), res.succeeded {
            return true
        }

        // 降级：若访达自动化权限尚未授予，仍可通过 NSWorkspace 稳定打开目标目录
        onMain {
            if let selectPath, FileManager.default.fileExists(atPath: selectPath) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: selectPath)])
            } else {
                _ = NSWorkspace.shared.open(destURL)
            }
        }
        return true
    }

    // MARK: - 动作执行器

    public static func execute(
        request: FinderSyncActionRequest,
        config: FinderRightClickConfig,
        cutPaths: [String],
        installedApps: [FinderExternalApp]? = nil
    ) -> FinderActionExecutionResult {
        let targetDirPath = resolvedDirectoryPath(targetPath: request.targetPath, itemPaths: request.itemPaths)

        switch request.action {
        case "goParent":
            guard let current = request.targetPath ?? targetDirPath,
                  let parent = parentFolder(of: current)
            else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.alreadyAtRoot"))
            }
            let selectChild = config.selectPreviousFolderOnGoParent ? current : nil
            let ok = navigateFinder(to: parent.path, selecting: selectChild, openInNewWindow: false)
            return FinderActionExecutionResult(
                succeeded: ok,
                message: ok ? L("rightclick.exec.wentParent", parent.lastPathComponent.isEmpty ? "/" : parent.lastPathComponent) : L("rightclick.exec.navigationFailed")
            )

        case "goFolder":
            guard let folder = request.argument, !folder.isEmpty else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.invalidPath"))
            }
            let openNew = request.targetPath == "__pinned__" && config.openPinnedInNewTab
            let ok = navigateFinder(to: folder, selecting: nil, openInNewWindow: openNew)
            let name = folder == "/" ? "/" : URL(fileURLWithPath: folder).lastPathComponent
            return FinderActionExecutionResult(
                succeeded: ok,
                message: ok ? L("rightclick.exec.openedFolder", name) : L("rightclick.exec.navigationFailed")
            )

        case "newFile":
            guard let dirPath = targetDirPath,
                  let templateID = request.argument,
                  let template = config.templates.first(where: { $0.id == templateID })
            else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.templateNotFound"))
            }
            do {
                let created = try FinderRightClickTemplates.createFile(
                    from: template,
                    in: URL(fileURLWithPath: dirPath, isDirectory: true)
                )
                if config.revealAfterCreate {
                    onMain {
                        NSWorkspace.shared.activateFileViewerSelecting([created])
                    }
                }
                if config.openAfterCreate {
                    onMain {
                        _ = NSWorkspace.shared.open(created)
                    }
                }
                return FinderActionExecutionResult(
                    succeeded: true,
                    message: L("rightclick.exec.createdFile", created.lastPathComponent)
                )
            } catch {
                return FinderActionExecutionResult(succeeded: false, message: error.localizedDescription)
            }

        case "newCustomFile":
            guard let dirPath = targetDirPath,
                  let filename = request.argument,
                  !filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.invalidPath"))
            }
            do {
                let created = try FinderRightClickTemplates.createCustomFile(
                    named: filename,
                    in: URL(fileURLWithPath: dirPath, isDirectory: true)
                )
                if config.revealAfterCreate {
                    onMain {
                        NSWorkspace.shared.activateFileViewerSelecting([created])
                    }
                }
                if config.openAfterCreate {
                    onMain {
                        _ = NSWorkspace.shared.open(created)
                    }
                }
                return FinderActionExecutionResult(
                    succeeded: true,
                    message: L("rightclick.exec.createdFile", created.lastPathComponent)
                )
            } catch {
                return FinderActionExecutionResult(succeeded: false, message: error.localizedDescription)
            }

        case "openTerminal":
            guard let dirPath = targetDirPath,
                  let rawAppPath = request.argument,
                  let appPath = validateExternalAppPath(
                      rawAppPath,
                      kind: .terminal,
                      config: config,
                      installedApps: installedApps
                  )
            else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.appNotFound"), shouldShowHUD: true)
            }
            let ok = openDirectory(dirPath, inTerminalAt: appPath)
            let appName = URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent
            return FinderActionExecutionResult(
                succeeded: ok,
                message: ok ? L("rightclick.exec.openedInApp", appName) : L("rightclick.exec.openAppFailed", appName)
            )

        case "openEditor":
            guard let rawAppPath = request.argument,
                  let appPath = validateExternalAppPath(
                      rawAppPath,
                      kind: .editor,
                      config: config,
                      installedApps: installedApps
                  )
            else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.appNotFound"), shouldShowHUD: true)
            }
            let targets: [String]
            if !request.itemPaths.isEmpty {
                targets = request.itemPaths
            } else if let targetDirPath {
                targets = [targetDirPath]
            } else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.invalidPath"))
            }
            let ok = openTargets(targets, inApplicationAt: appPath)
            let appName = URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent
            return FinderActionExecutionResult(
                succeeded: ok,
                message: ok ? L("rightclick.exec.openedInApp", appName) : L("rightclick.exec.openAppFailed", appName)
            )

        case "openDisassembler":
            guard let rawAppPath = request.argument,
                  let appPath = validateExternalAppPath(
                      rawAppPath,
                      kind: .disassembler,
                      config: config,
                      installedApps: installedApps
                  )
            else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.appNotFound"), shouldShowHUD: true)
            }
            let rawTargets = !request.itemPaths.isEmpty ? request.itemPaths : (targetDirPath.map { [$0] } ?? [])
            guard !rawTargets.isEmpty else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.selectFileFirst"))
            }
            let resolvedTargets = rawTargets.map { resolveDisassemblerTarget(for: URL(fileURLWithPath: $0)).path }
            let ok = openTargets(resolvedTargets, inDisassemblerAt: appPath)
            let appName = URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent
            return FinderActionExecutionResult(
                succeeded: ok,
                message: ok ? L("rightclick.exec.openedInApp", appName) : L("rightclick.exec.openAppFailed", appName),
                shouldShowHUD: !ok
            )

        case "copyPath":
            let paths = effectivePaths(request)
            guard !paths.isEmpty else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.invalidPath"))
            }
            writeClipboard(paths.joined(separator: "\n"))
            return FinderActionExecutionResult(succeeded: true, message: L("rightclick.exec.copiedPaths", paths.count))

        case "copyEscapedPath":
            let paths = effectivePaths(request)
            guard !paths.isEmpty else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.invalidPath"))
            }
            let escaped = paths.map(shellEscapedPath).joined(separator: " ")
            writeClipboard(escaped)
            return FinderActionExecutionResult(succeeded: true, message: L("rightclick.exec.copiedEscaped", paths.count))

        case "copyFilename":
            let paths = effectivePaths(request)
            guard !paths.isEmpty else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.invalidPath"))
            }
            let names = paths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "\n")
            writeClipboard(names)
            return FinderActionExecutionResult(succeeded: true, message: L("rightclick.exec.copiedNames", paths.count))

        case "copyChecksum":
            guard let path = request.itemPaths.first else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.selectFileFirst"))
            }
            let algo = (request.argument ?? "sha256").uppercased()
            do {
                let digest = try fileDigest(at: URL(fileURLWithPath: path), algorithm: algo)
                writeClipboard(digest)
                return FinderActionExecutionResult(succeeded: true, message: L("rightclick.exec.copiedChecksum", algo, String(digest.prefix(12))), shouldShowHUD: true)
            } catch {
                return FinderActionExecutionResult(succeeded: false, message: error.localizedDescription, shouldShowHUD: true)
            }

        case "cutItems":
            let items = request.itemPaths.filter { FinderRightClickTemplates.entryExists(atPath: $0) }
            guard !items.isEmpty else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.selectFileFirst"))
            }
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.cutReady", items.count),
                updatedCutPaths: items
            )

        case "pasteCutItems":
            guard let destDir = targetDirPath else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.invalidPath"))
            }
            guard !cutPaths.isEmpty else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.cutBufferEmpty"))
            }
            let result = moveCutItems(cutPaths, into: URL(fileURLWithPath: destDir, isDirectory: true))
            return FinderActionExecutionResult(
                succeeded: result.moved > 0,
                message: result.message,
                updatedCutPaths: result.remaining
            )

        case "permanentDelete":
            let items = request.itemPaths.filter { FinderRightClickTemplates.entryExists(atPath: $0) }
            guard !items.isEmpty else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.selectFileFirst"))
            }
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.confirmDelete", items.count),
                pendingPermanentDeletePaths: items
            )

        case "toggleFileHidden":
            let items = request.itemPaths.filter { FinderRightClickTemplates.entryExists(atPath: $0) }
            guard !items.isEmpty else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.selectFileFirst"))
            }
            let shouldHide = request.argument != "unhide"
            let flag = shouldHide ? "hidden" : "nohidden"
            var okCount = 0
            for path in items {
                let args = isSymbolicLink(atPath: path) ? ["-h", "--", flag, path] : ["--", flag, path]
                if let res = try? Shell.run("/usr/bin/chflags", args), res.succeeded {
                    okCount += 1
                }
            }
            return FinderActionExecutionResult(
                succeeded: okCount > 0,
                message: shouldHide
                    ? L("rightclick.exec.hiddenItems", okCount)
                    : L("rightclick.exec.unhiddenItems", okCount)
            )

        case "toggleSystemHidden":
            let current = (try? Shell.run("/usr/bin/defaults", ["read", "com.apple.finder", "AppleShowAllFiles"]))?.trimmedOutput.lowercased() ?? "0"
            let isShown = current == "1" || current == "true" || current == "yes"
            let next = !isShown
            _ = try? Shell.run("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", next ? "true" : "false"])
            restartFinder()
            return FinderActionExecutionResult(
                succeeded: true,
                message: next ? L("rightclick.exec.systemHiddenShown") : L("rightclick.exec.systemHiddenOff")
            )

        case "cleanDSStore":
            guard let dirPath = targetDirPath else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.invalidPath"))
            }
            let removed = cleanDSStoreFiles(in: URL(fileURLWithPath: dirPath, isDirectory: true))
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.cleanedDSStore", removed),
                shouldShowHUD: true
            )

        case "sendTo":
            guard let destPath = request.argument, !destPath.isEmpty else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.invalidPath"), shouldShowHUD: true)
            }
            return FinderRightClickFileOps.moveItems(request.itemPaths, to: URL(fileURLWithPath: destPath, isDirectory: true))

        case "copyTo":
            guard let destPath = request.argument, !destPath.isEmpty else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.invalidPath"), shouldShowHUD: true)
            }
            return FinderRightClickFileOps.copyItems(request.itemPaths, to: URL(fileURLWithPath: destPath, isDirectory: true))

        case "createDesktopAlias":
            return FinderRightClickFileOps.createDesktopAliases(for: effectivePaths(request))

        case "folderFromSelection":
            return FinderRightClickFileOps.createFolderFromSelection(request.itemPaths)

        case "dissolveFolder":
            return FinderRightClickFileOps.dissolveFolders(request.itemPaths)

        case "grantWritePermission":
            return FinderRightClickFileOps.grantWritePermission(to: effectivePaths(request))

        case "createFromClipboard":
            guard let dirPath = targetDirPath else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.invalidPath"), shouldShowHUD: true)
            }
            return FinderRightClickFileOps.createFileFromClipboard(in: URL(fileURLWithPath: dirPath, isDirectory: true))

        case "compressZip":
            let destDir = targetDirPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
            return FinderRightClickArchiveOps.compressToZip(
                paths: effectivePaths(request),
                destinationDirectory: destDir,
                password: request.argument
            )

        case "compressTarGz":
            let destDir = targetDirPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
            return FinderRightClickArchiveOps.compressToTarGz(
                paths: effectivePaths(request),
                destinationDirectory: destDir
            )

        case "extractHere":
            return FinderRightClickArchiveOps.extractArchives(request.itemPaths, intoSubfolder: false)

        case "extractToFolder":
            return FinderRightClickArchiveOps.extractArchives(request.itemPaths, intoSubfolder: true)

        case "applyFolderIcon":
            guard let presetID = request.argument, !presetID.isEmpty else {
                return FinderActionExecutionResult(succeeded: false, message: L("rightclick.media.presetNotFound"), shouldShowHUD: true)
            }
            return FinderRightClickMediaOps.applyQuickFolderIcon(presetID: presetID, to: effectivePaths(request))

        case "restoreFolderIcon":
            return FinderRightClickMediaOps.restoreDefaultFolderIcons(at: effectivePaths(request))

        case "smartContext":
            return executeSmartContext(request: request)

        case "openSettings":
            return FinderActionExecutionResult(
                succeeded: true,
                message: "",
                handoff: FinderAppHandoffRequest(destination: .finderRightClick, fileURL: URL(fileURLWithPath: targetDirPath ?? NSHomeDirectory()))
            )

        default:
            return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.unknownAction"))
        }
    }

    // MARK: - 彻底删除确认执行

    public static func confirmPermanentDelete(paths: [String]) -> (deleted: Int, failed: Int, errors: [String]) {
        let fm = FileManager.default
        var deleted = 0
        var failed = 0
        var errors: [String] = []

        for path in paths {
            let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
            // 保护系统关键根路径，防止任何异常参数误删根目录或用户主目录
            if standardized == "/" || standardized == NSHomeDirectory() || standardized == "/System" || standardized == "/Applications" || standardized == "/Users" {
                failed += 1
                errors.append(L("rightclick.exec.protectedPath", standardized))
                continue
            }
            do {
                try fm.removeItem(atPath: standardized)
                deleted += 1
            } catch {
                failed += 1
                errors.append("\(URL(fileURLWithPath: standardized).lastPathComponent): \(error.localizedDescription)")
            }
        }
        return (deleted, failed, errors)
    }

    // MARK: - 私有辅助实现

    private static func resolvedDirectoryPath(targetPath: String?, itemPaths: [String]) -> String? {
        let fm = FileManager.default
        if let targetPath, !targetPath.isEmpty, targetPath != "__pinned__" {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: targetPath, isDirectory: &isDir) {
                return isDir.boolValue ? targetPath : URL(fileURLWithPath: targetPath).deletingLastPathComponent().path
            }
        }
        if let first = itemPaths.first {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: first, isDirectory: &isDir) {
                return isDir.boolValue ? first : URL(fileURLWithPath: first).deletingLastPathComponent().path
            }
        }
        return nil
    }

    private static func effectivePaths(_ request: FinderSyncActionRequest) -> [String] {
        if !request.itemPaths.isEmpty { return request.itemPaths }
        if let target = request.targetPath, !target.isEmpty, target != "__pinned__" {
            return [target]
        }
        return []
    }

    private static func writeClipboard(_ text: String) {
        onMain {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
    }

    private static func isSymbolicLink(atPath path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }

    private static func onMain<T: Sendable>(_ work: @MainActor () -> T) -> T {
        if Thread.isMainThread {
            return MainActor.assumeIsolated(work)
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated(work)
        }
    }

    /// 校验外部应用路径是否属于已探测的可用应用或已知白名单路径，防止恶意 IPC 启动任意可执行体。
    internal static func validateExternalAppPath(
        _ rawAppPath: String,
        kind: FinderExternalAppKind,
        config: FinderRightClickConfig,
        installedApps: [FinderExternalApp]?
    ) -> String? {
        let trimmed = rawAppPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let url = URL(fileURLWithPath: trimmed).standardizedFileURL
        guard url.pathExtension.lowercased() == "app",
              FileSystemHelper.isDirectory(url)
        else {
            return nil
        }

        func canonical(_ path: String) -> String {
            URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        }

        let targetCanonical = canonical(url.path)
        let allowedApps = installedApps ?? detectInstalledApps(
            customApps: config.customApps,
            disabledAppIDs: config.disabledAppIDs
        )
        if let match = allowedApps.first(where: {
            $0.kind == kind && $0.isEnabled && canonical($0.appPath) == targetCanonical
        }) {
            return match.appPath
        }

        let disabled = Set(config.disabledAppIDs)
        for custom in config.customApps where custom.kind == kind && !disabled.contains(custom.id) {
            if canonical(custom.appPath) == targetCanonical {
                return custom.appPath
            }
        }
        for candidate in knownApps where candidate.kind == kind && !disabled.contains(candidate.id) {
            for fallback in candidate.fallbackPaths {
                if canonical(fallback) == targetCanonical
                    || canonical(NSHomeDirectory() + fallback) == targetCanonical {
                    return url.path
                }
            }
        }
        return nil
    }

    /// 构造 Warp 新标签页 URL（使用 `URLComponents` + `URLQueryItem` 正确编码 `&`、`=`、`#` 等字符）。
    public static func warpNewTabURL(for directoryPath: String) -> URL? {
        var components = URLComponents()
        components.scheme = "warp"
        components.host = "action"
        components.path = "/new_tab"
        components.queryItems = [URLQueryItem(name: "path", value: directoryPath)]
        return components.url
    }

    internal static func terminalOpenArguments(dirPath: String, appPath: String, bundleID: String) -> [String] {
        switch bundleID.lowercased() {
        case "com.mitchellh.ghostty":
            return ["-na", appPath, "--args", "--working-directory=\(dirPath)"]
        case "com.github.wez.wezterm":
            return ["-na", appPath, "--args", "start", "--cwd", dirPath]
        case "net.kovidgoyal.kitty":
            return ["-na", appPath, "--args", "--directory", dirPath]
        case "org.alacritty":
            return ["-na", appPath, "--args", "--working-directory", dirPath]
        default:
            return ["-a", appPath, dirPath]
        }
    }

    private static func openDirectory(_ dirPath: String, inTerminalAt appPath: String) -> Bool {
        let normalizedDir = URL(fileURLWithPath: dirPath).standardizedFileURL.path
        let bundleID = Bundle(path: appPath)?.bundleIdentifier?.lowercased() ?? ""
        if bundleID == "dev.warp.warp-stable" || bundleID.hasPrefix("dev.warp.warp") {
            if let url = warpNewTabURL(for: normalizedDir),
               onMain({ NSWorkspace.shared.open(url) }) {
                return true
            }
        }
        let args = terminalOpenArguments(dirPath: normalizedDir, appPath: appPath, bundleID: bundleID)
        if let res = try? Shell.run("/usr/bin/open", args), res.succeeded {
            return true
        }
        if args != ["-a", appPath, normalizedDir],
           let fallback = try? Shell.run("/usr/bin/open", ["-a", appPath, normalizedDir]),
           fallback.succeeded {
            return true
        }
        return false
    }

    private static func openTargets(_ paths: [String], inApplicationAt appPath: String) -> Bool {
        var args = ["-a", appPath]
        args.append(contentsOf: paths)
        if let res = try? Shell.run("/usr/bin/open", args), res.succeeded {
            return true
        }
        return false
    }

    /// 针对逆向工具（IDA / Hopper / Binary Ninja 等）打开目标二进制：
    /// 若 IDA 已有实例正在运行，使用 `open -n -a <IDA> --args <file>` 打开独立新窗口，避免覆盖当前 IDB。
    private static func openTargets(_ paths: [String], inDisassemblerAt appPath: String) -> Bool {
        let bundleID = Bundle(path: appPath)?.bundleIdentifier ?? ""
        let lowerBundle = bundleID.lowercased()
        let appNameLower = URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent.lowercased()
        let isIDA = lowerBundle.hasPrefix("com.hexrays.ida")
            || appNameLower == "ida"
            || appNameLower == "ida64"
            || appNameLower.hasPrefix("ida ")

        if isIDA {
            let alreadyRunning = !bundleID.isEmpty
                && onMain { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
            if alreadyRunning || paths.count > 1 {
                var anyOK = false
                for path in paths {
                    if let res = try? Shell.run("/usr/bin/open", ["-n", "-a", appPath, "--args", path]), res.succeeded {
                        anyOK = true
                    }
                }
                if anyOK { return true }
            }
        }
        return openTargets(paths, inApplicationAt: appPath)
    }

    /// 若选中目标是 `.framework` / `.bundle` / `.app` 目录，自动定位内部的实际 Mach-O 主二进制，
    /// 让 IDA / Hopper 可以直接加载而不会因传入目录报错。
    public static func resolveDisassemblerTarget(for url: URL) -> URL {
        let ext = url.pathExtension.lowercased()
        let fm = FileManager.default
        guard ["framework", "bundle", "app", "appex", "xpc"].contains(ext),
              FileSystemHelper.isDirectory(url)
        else {
            return url
        }

        if let exec = Bundle(url: url)?.executableURL,
           fm.fileExists(atPath: exec.path),
           !FileSystemHelper.isDirectory(exec) {
            return exec
        }

        let stem = url.deletingPathExtension().lastPathComponent
        let candidates = [
            url.appendingPathComponent(stem),
            url.appendingPathComponent("Versions/Current/\(stem)"),
            url.appendingPathComponent("Versions/A/\(stem)"),
            url.appendingPathComponent("Contents/MacOS/\(stem)")
        ]
        for candidate in candidates {
            let resolved = candidate.resolvingSymlinksInPath()
            if fm.fileExists(atPath: resolved.path), !FileSystemHelper.isDirectory(resolved) {
                return resolved
            }
        }
        return url
    }

    /// 判断目录是否为包含 `DEBIAN/control` 的 DEB 解包工程目录。
    public static func isDebPackageFolder(_ url: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let controlPath = url.appendingPathComponent("DEBIAN/control").path
        return fm.fileExists(atPath: controlPath, isDirectory: &isDir) && !isDir.boolValue
    }

    // MARK: - DEB / DYLIB / IPA 一键提取与重新打包

    /// 从一个或多个 `.deb` 中提取全部动态库（含同名 filter `.plist`）到同级 `*-dylibs/` 目录。
    public static func extractDylibsFromDebs(
        _ debURLs: [URL],
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        let validDebs = debURLs.filter {
            $0.pathExtension.lowercased() == "deb" && FileManager.default.fileExists(atPath: $0.path)
        }
        guard !validDebs.isEmpty else {
            return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.selectFileFirst"), shouldShowHUD: true)
        }

        var outputDirs: [URL] = []
        var totalDylibs = 0
        var totalPlists = 0
        var failures: [String] = []
        var noDylibCount = 0

        for debURL in validDebs {
            do {
                let session = try DebArchiveWorkflow.scan(debAt: debURL)
                var includeFrameworks = false
                var found = DebArchiveWorkflow.dylibArtifacts(in: session, includeFrameworks: false)
                if found.isEmpty {
                    found = DebArchiveWorkflow.dylibArtifacts(in: session, includeFrameworks: true)
                    includeFrameworks = !found.isEmpty
                }
                guard !found.isEmpty else {
                    noDylibCount += 1
                    continue
                }

                let stem = debURL.deletingPathExtension().lastPathComponent
                let dest = FinderRightClickTemplates.nextAvailableURL(
                    in: debURL.deletingLastPathComponent(),
                    baseName: "\(stem)-dylibs",
                    fileExtension: ""
                )
                let extracted = try DebArchiveWorkflow.summarizeDylibs(
                    from: session,
                    includeFrameworks: includeFrameworks,
                    to: dest
                )
                outputDirs.append(extracted.outputDirectory)
                totalDylibs += extracted.manifest.entries.filter { $0.companionForArtifactID == nil }.count
                totalPlists += extracted.manifest.entries.filter { $0.companionForArtifactID != nil }.count
            } catch {
                failures.append("\(debURL.lastPathComponent): \(error.localizedDescription)")
            }
        }

        if !outputDirs.isEmpty {
            if revealInFinder {
                onMain {
                    NSWorkspace.shared.activateFileViewerSelecting(outputDirs)
                }
            }
            let targetLabel = outputDirs.count == 1
                ? outputDirs[0].lastPathComponent
                : L("rightclick.exec.folderCount", outputDirs.count)
            let msg = totalPlists > 0
                ? L("rightclick.exec.debExtractedDylibsWithPlist", totalDylibs, totalPlists, targetLabel)
                : L("rightclick.exec.debExtractedDylibs", totalDylibs, targetLabel)
            return FinderActionExecutionResult(
                succeeded: true,
                message: msg,
                revealedURLs: outputDirs,
                shouldShowHUD: true
            )
        }

        if noDylibCount > 0 && failures.isEmpty {
            return FinderActionExecutionResult(
                succeeded: false,
                message: L("rightclick.exec.debNoDylibsFound"),
                shouldShowHUD: true
            )
        }
        return FinderActionExecutionResult(
            succeeded: false,
            message: failures.first ?? L("rightclick.exec.debExtractFailed"),
            shouldShowHUD: true
        )
    }

    /// 从一个或多个 `.deb` 中提取全部 DYLIB、Framework、Bundle 与资源文件到同级 `*-extracted/` 目录；
    /// 若包内只有非常规路径的纯资源文件，则自动回退到 data 解包，确保永不空跑。
    public static func extractPayloadsFromDebs(
        _ debURLs: [URL],
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        let validDebs = debURLs.filter {
            $0.pathExtension.lowercased() == "deb" && FileManager.default.fileExists(atPath: $0.path)
        }
        guard !validDebs.isEmpty else {
            return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.selectFileFirst"), shouldShowHUD: true)
        }

        var outputDirs: [URL] = []
        var totalItems = 0
        var totalDylibs = 0
        var usedDataFallback = false
        var failures: [String] = []

        for debURL in validDebs {
            do {
                let stem = debURL.deletingPathExtension().lastPathComponent
                let dest = FinderRightClickTemplates.nextAvailableURL(
                    in: debURL.deletingLastPathComponent(),
                    baseName: "\(stem)-extracted",
                    fileExtension: ""
                )
                let result = try DylibService.extractPayloads(from: debURL, to: dest)
                if !result.items.isEmpty {
                    outputDirs.append(result.destination)
                    totalItems += result.items.count
                    totalDylibs += result.items.filter { $0.kind == .dylib }.count
                } else {
                    // 纯资源包回退：完整解出 data 文件系统
                    let unpacked = try DebService.extract(debAt: debURL, to: dest, dataOnly: true)
                    outputDirs.append(unpacked)
                    usedDataFallback = true
                }
            } catch {
                failures.append("\(debURL.lastPathComponent): \(error.localizedDescription)")
            }
        }

        if !outputDirs.isEmpty {
            if revealInFinder {
                onMain {
                    NSWorkspace.shared.activateFileViewerSelecting(outputDirs)
                }
            }
            let targetLabel = outputDirs.count == 1
                ? outputDirs[0].lastPathComponent
                : L("rightclick.exec.folderCount", outputDirs.count)
            let msg: String
            if totalItems > 0 {
                let resourceCount = max(0, totalItems - totalDylibs)
                msg = L("rightclick.exec.debExtractedPayloads", totalDylibs, resourceCount, targetLabel)
            } else if usedDataFallback {
                msg = L("rightclick.exec.debExtractedData", targetLabel)
            } else {
                msg = L("rightclick.exec.debExtractedData", targetLabel)
            }
            return FinderActionExecutionResult(
                succeeded: true,
                message: msg,
                revealedURLs: outputDirs,
                shouldShowHUD: true
            )
        }

        return FinderActionExecutionResult(
            succeeded: false,
            message: failures.first ?? L("rightclick.exec.debExtractFailed"),
            shouldShowHUD: true
        )
    }

    /// 完整解包 `.deb`（包含 `DEBIAN/` 控制脚本与目录结构）到同级 `*-unpacked/`，方便编辑后右键重新打包。
    public static func extractFullDebs(
        _ debURLs: [URL],
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        let validDebs = debURLs.filter {
            $0.pathExtension.lowercased() == "deb" && FileManager.default.fileExists(atPath: $0.path)
        }
        guard !validDebs.isEmpty else {
            return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.selectFileFirst"), shouldShowHUD: true)
        }

        var outputDirs: [URL] = []
        var failures: [String] = []
        for debURL in validDebs {
            do {
                let stem = debURL.deletingPathExtension().lastPathComponent
                let dest = FinderRightClickTemplates.nextAvailableURL(
                    in: debURL.deletingLastPathComponent(),
                    baseName: "\(stem)-unpacked",
                    fileExtension: ""
                )
                let out = try DebService.extract(debAt: debURL, to: dest, dataOnly: false)
                outputDirs.append(out)
            } catch {
                failures.append("\(debURL.lastPathComponent): \(error.localizedDescription)")
            }
        }

        if !outputDirs.isEmpty {
            if revealInFinder {
                onMain {
                    NSWorkspace.shared.activateFileViewerSelecting(outputDirs)
                }
            }
            let targetLabel = outputDirs.count == 1
                ? outputDirs[0].lastPathComponent
                : L("rightclick.exec.folderCount", outputDirs.count)
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.debUnpackedFull", targetLabel),
                revealedURLs: outputDirs,
                shouldShowHUD: true
            )
        }

        return FinderActionExecutionResult(
            succeeded: false,
            message: failures.first ?? L("rightclick.exec.debExtractFailed"),
            shouldShowHUD: true
        )
    }

    /// 将包含 `DEBIAN/control` 的目录安全重新打包为 `.deb`：
    /// 在临时副本中自动清理 `.DS_Store` / `._*`、补齐 `control` 末尾换行与 `DEBIAN` 权限，再校验输出包。
    public static func repackDebFolder(
        at folderURL: URL,
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        guard isDebPackageFolder(folderURL) else {
            return FinderActionExecutionResult(
                succeeded: false,
                message: L("rightclick.exec.debMissingControl"),
                shouldShowHUD: true
            )
        }

        let fm = FileManager.default
        do {
            let tempRoot = try FileSystemHelper.makeTemporaryDirectory(prefix: "rc-deb-repack")
            defer { try? fm.removeItem(at: tempRoot) }

            let stage = tempRoot.appendingPathComponent("package", isDirectory: true)
            try fm.copyItem(at: folderURL, to: stage)

            // 清理 Finder 留下的 .DS_Store 与 AppleDouble 垃圾文件
            if let enumerator = fm.enumerator(at: stage, includingPropertiesForKeys: nil) {
                var toDelete: [URL] = []
                for case let file as URL in enumerator {
                    let name = file.lastPathComponent
                    if name == ".DS_Store" || name.hasPrefix("._") {
                        toDelete.append(file)
                    }
                }
                for junk in toDelete {
                    try? fm.removeItem(at: junk)
                }
            }

            // 规范 DEBIAN 目录、control 末尾换行及维护脚本权限，避免 dpkg-deb 因 macOS 权限/换行报错
            let debianDir = stage.appendingPathComponent("DEBIAN", isDirectory: true)
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: debianDir.path)

            let controlURL = debianDir.appendingPathComponent("control")
            if let rawControl = try? String(contentsOf: controlURL, encoding: .utf8) {
                var normalized = rawControl
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
                if !normalized.hasSuffix("\n") {
                    normalized.append("\n")
                }
                try normalized.write(to: controlURL, atomically: true, encoding: .utf8)
            }
            try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: controlURL.path)

            for script in DebMaintainerScript.allCases {
                let scriptURL = debianDir.appendingPathComponent(script.rawValue)
                if fm.fileExists(atPath: scriptURL.path) {
                    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
                }
            }

            // 计算不覆盖原包的输出文件名
            let parentDir = folderURL.deletingLastPathComponent()
            var baseName = folderURL.lastPathComponent
            for suffix in ["-unpacked", ".full", "-full", "_unpacked"] {
                if baseName.hasSuffix(suffix), baseName.count > suffix.count {
                    baseName = String(baseName.dropLast(suffix.count))
                    break
                }
            }
            let directCandidate = parentDir.appendingPathComponent("\(baseName).deb")
            let outputURL: URL
            if !fm.fileExists(atPath: directCandidate.path) {
                outputURL = directCandidate
            } else {
                outputURL = FinderRightClickTemplates.nextAvailableURL(
                    in: parentDir,
                    baseName: "\(baseName)-repacked",
                    fileExtension: "deb"
                )
            }

            _ = try DebService.repack(directory: stage, to: outputURL)
            let verified = try DebService.inspect(debAt: outputURL)
            guard verified.control.package != nil else {
                try? fm.removeItem(at: outputURL)
                return FinderActionExecutionResult(
                    succeeded: false,
                    message: L("rightclick.exec.debRepackVerifyFailed"),
                    shouldShowHUD: true
                )
            }

            if revealInFinder {
                onMain {
                    NSWorkspace.shared.activateFileViewerSelecting([outputURL])
                }
            }
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.debRepacked", outputURL.lastPathComponent),
                revealedURLs: [outputURL],
                shouldShowHUD: true
            )
        } catch {
            return FinderActionExecutionResult(
                succeeded: false,
                message: error.localizedDescription,
                shouldShowHUD: true
            )
        }
    }

    /// 从 `.ipa` 一键提取全部 DYLIB、Framework、Bundle 与资源文件到同级 `*-extracted/` 目录。
    public static func extractPayloadsFromIPAs(
        _ ipaURLs: [URL],
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        let valid = ipaURLs.filter {
            $0.pathExtension.lowercased() == "ipa" && FileManager.default.fileExists(atPath: $0.path)
        }
        guard !valid.isEmpty else {
            return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.selectFileFirst"), shouldShowHUD: true)
        }

        var outputDirs: [URL] = []
        var totalItems = 0
        var totalDylibs = 0
        var failures: [String] = []

        for ipaURL in valid {
            do {
                let stem = ipaURL.deletingPathExtension().lastPathComponent
                let dest = FinderRightClickTemplates.nextAvailableURL(
                    in: ipaURL.deletingLastPathComponent(),
                    baseName: "\(stem)-extracted",
                    fileExtension: ""
                )
                let result = try DylibService.extractPayloads(from: ipaURL, to: dest)
                if !result.items.isEmpty {
                    outputDirs.append(result.destination)
                    totalItems += result.items.count
                    totalDylibs += result.items.filter { $0.kind == .dylib }.count
                }
            } catch {
                failures.append("\(ipaURL.lastPathComponent): \(error.localizedDescription)")
            }
        }

        if !outputDirs.isEmpty {
            if revealInFinder {
                onMain {
                    NSWorkspace.shared.activateFileViewerSelecting(outputDirs)
                }
            }
            let label = outputDirs.count == 1 ? outputDirs[0].lastPathComponent : L("rightclick.exec.folderCount", outputDirs.count)
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.debExtractedPayloads", totalDylibs, max(0, totalItems - totalDylibs), label),
                revealedURLs: outputDirs,
                shouldShowHUD: true
            )
        }

        return FinderActionExecutionResult(
            succeeded: false,
            message: failures.first ?? L("rightclick.exec.debExtractFailed"),
            shouldShowHUD: true
        )
    }

    /// 对选中的 `.dylib` / `.framework` / Mach-O 执行 Ad-hoc 重签名（`codesign -f -s -`）。
    public static func adhocResignTargets(_ paths: [String]) -> FinderActionExecutionResult {
        guard !paths.isEmpty else {
            return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.selectFileFirst"), shouldShowHUD: true)
        }
        var okCount = 0
        var lastError: String?
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            do {
                let res = try Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", "--", url.path])
                if res.succeeded {
                    okCount += 1
                } else {
                    lastError = res.trimmedOutput
                }
            } catch {
                lastError = error.localizedDescription
            }
        }
        if okCount > 0 {
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.adhocResignDone", okCount),
                shouldShowHUD: true
            )
        }
        return FinderActionExecutionResult(
            succeeded: false,
            message: lastError ?? L("rightclick.exec.adhocResignFailed"),
            shouldShowHUD: true
        )
    }

    internal static func moveCutItems(_ sourcePaths: [String], into destinationDir: URL) -> (moved: Int, remaining: [String], message: String) {
        let fm = FileManager.default
        guard let validDest = FinderRightClickFileOps.validatedDirectory(destinationDir) else {
            return (0, sourcePaths, L("rightclick.exec.destinationNotFolder"))
        }
        var moved = 0
        var skippedInPlace = 0
        var remaining: [String] = []
        var movedURLs: [URL] = []

        for src in sourcePaths {
            guard FinderRightClickTemplates.entryExists(atPath: src) else { continue }
            let srcURL = URL(fileURLWithPath: src).standardizedFileURL
            // 保护系统关键根路径
            if FinderRightClickFileOps.isProtectedRoot(srcURL) {
                remaining.append(src)
                continue
            }
            // 符号链接安全的自嵌套拦截：禁止把目录移进自己内部
            if FinderRightClickFileOps.wouldNest(destination: validDest, source: srcURL) {
                remaining.append(src)
                continue
            }
            // 同目录跳过时保留剪切缓冲区，避免原地粘贴误清空剪切项
            if FinderRightClickFileOps.sameDirectory(srcURL.deletingLastPathComponent(), validDest) {
                skippedInPlace += 1
                remaining.append(src)
                continue
            }
            let target = FinderRightClickFileOps.collisionDestination(
                for: srcURL,
                in: validDest,
                fileManager: fm
            )
            do {
                try fm.moveItem(at: srcURL, to: target)
                moved += 1
                movedURLs.append(target)
            } catch {
                remaining.append(src)
            }
        }

        if !movedURLs.isEmpty {
            onMain {
                NSWorkspace.shared.activateFileViewerSelecting(movedURLs)
            }
        }
        let message: String
        if moved > 0 {
            message = L("rightclick.exec.pastedItems", moved)
        } else if skippedInPlace > 0 {
            message = L("rightclick.exec.alreadyInPlace")
        } else {
            message = L("rightclick.exec.pasteFailed")
        }
        return (moved, remaining, message)
    }

    public static func cleanDSStoreFiles(in directory: URL, maxDepth: Int = 6) -> Int {
        let fm = FileManager.default
        let rootStd = directory.standardizedFileURL.path
        let rootDepth = rootStd.split(separator: "/").count
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsPackageDescendants]
        ) else {
            return 0
        }

        var removed = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            let depth = url.standardizedFileURL.path.split(separator: "/").count - rootDepth
            if values?.isDirectory == true, depth >= maxDepth {
                enumerator.skipDescendants()
                continue
            }
            if url.lastPathComponent == ".DS_Store" {
                if (try? fm.removeItem(at: url)) != nil {
                    removed += 1
                }
            }
        }
        return removed
    }

    private static func executeSmartContext(request: FinderSyncActionRequest) -> FinderActionExecutionResult {
        guard let rawKind = request.argument,
              let kind = FinderSmartContextKind(rawValue: rawKind)
        else {
            return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.unknownAction"))
        }

        let targets = effectivePaths(request)
        guard let firstPath = targets.first else {
            return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.selectFileFirst"))
        }
        let firstURL = URL(fileURLWithPath: firstPath)

        switch kind {
        case .repairApp:
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.handoff", firstURL.lastPathComponent),
                handoff: FinderAppHandoffRequest(destination: .repair, fileURL: firstURL)
            )
        case .uninstallApp:
            let appName = firstURL.deletingPathExtension().lastPathComponent
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.handoff", firstURL.lastPathComponent),
                handoff: FinderAppHandoffRequest(destination: .appUninstall, fileURL: firstURL, searchQuery: appName)
            )
        case .customizeIcon:
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.handoff", firstURL.lastPathComponent),
                handoff: FinderAppHandoffRequest(destination: .desktopIcons, fileURL: firstURL)
            )
        case .scanDiskSpace:
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.handoff", firstURL.lastPathComponent),
                handoff: FinderAppHandoffRequest(destination: .diskSpace, fileURL: firstURL)
            )
        case .inspectIPA:
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.handoff", firstURL.lastPathComponent),
                handoff: FinderAppHandoffRequest(destination: .ipa, fileURL: firstURL)
            )
        case .ipaExtractPayloads:
            return extractPayloadsFromIPAs(targets.map { URL(fileURLWithPath: $0) })
        case .inspectDEB:
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.handoff", firstURL.lastPathComponent),
                handoff: FinderAppHandoffRequest(destination: .deb, fileURL: firstURL, action: .debInspect)
            )
        case .debExtractDylibs:
            return extractDylibsFromDebs(targets.map { URL(fileURLWithPath: $0) })
        case .debExtractPayloads:
            return extractPayloadsFromDebs(targets.map { URL(fileURLWithPath: $0) })
        case .debExtractFull:
            return extractFullDebs(targets.map { URL(fileURLWithPath: $0) })
        case .debConvertLayout:
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.handoff", firstURL.lastPathComponent),
                handoff: FinderAppHandoffRequest(destination: .deb, fileURL: firstURL, action: .debConvert)
            )
        case .debRepackFolder:
            return repackDebFolder(at: firstURL)
        case .debRepackInApp:
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.handoff", firstURL.lastPathComponent),
                handoff: FinderAppHandoffRequest(destination: .deb, fileURL: firstURL, action: .debRepackDirectory)
            )
        case .inspectDylib:
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.handoff", firstURL.lastPathComponent),
                handoff: FinderAppHandoffRequest(destination: .dylib, fileURL: firstURL, action: .dylibInspect)
            )
        case .packDylibAsDeb:
            let urls = targets.map { URL(fileURLWithPath: $0) }
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.handoff", firstURL.lastPathComponent),
                handoff: FinderAppHandoffRequest(destination: .deb, fileURL: firstURL, fileURLs: urls, action: .debPackDylibs)
            )
        case .adhocResign:
            return adhocResignTargets(targets)
        case .inspectMachO:
            return FinderActionExecutionResult(
                succeeded: true,
                message: L("rightclick.exec.handoff", firstURL.lastPathComponent),
                handoff: FinderAppHandoffRequest(destination: .binary, fileURL: firstURL, action: .binaryInspect)
            )
        case .convertImagePNG:
            return FinderRightClickMediaOps.convertImages(targets, to: .png)
        case .convertImageJPG:
            return FinderRightClickMediaOps.convertImages(targets, to: .jpg)
        case .convertImageWebP:
            return FinderRightClickMediaOps.convertImages(targets, to: .webp)
        case .convertImageHEIC:
            return FinderRightClickMediaOps.convertImages(targets, to: .heic)
        case .convertImageTIFF:
            return FinderRightClickMediaOps.convertImages(targets, to: .tiff)
        case .convertImageBMP:
            return FinderRightClickMediaOps.convertImages(targets, to: .bmp)
        case .convertImagePDF:
            return FinderRightClickMediaOps.convertImages(targets, to: .pdf)
        case .convertImageICNS:
            return convertImageToICNS(firstURL)
        case .convertImageIconset:
            return FinderRightClickMediaOps.generateIconset(from: firstURL.path)
        case .stripImageExif:
            return FinderRightClickMediaOps.stripImageExif(targets)
        case .setDesktopWallpaper:
            return FinderRightClickMediaOps.setDesktopWallpaper(imagePath: firstURL.path)
        case .makeExecutable:
            var count = 0
            for path in targets {
                if let res = try? Shell.run("/bin/chmod", ["--", "+x", path]), res.succeeded {
                    count += 1
                }
            }
            return FinderActionExecutionResult(succeeded: count > 0, message: L("rightclick.exec.chmodDone", count), shouldShowHUD: true)
        case .clearQuarantine:
            var count = 0
            for path in targets {
                guard FinderRightClickTemplates.entryExists(atPath: path) else { continue }
                if let res = try? Shell.run("/usr/bin/xattr", ["-rd", "--", "com.apple.quarantine", path]), res.succeeded {
                    _ = try? Shell.run("/usr/bin/xattr", ["-rd", "--", "com.apple.provenance", path])
                    count += 1
                }
            }
            return FinderActionExecutionResult(succeeded: count > 0, message: L("rightclick.exec.quarantineCleared", count), shouldShowHUD: true)
        }
    }

    private static func convertImageToICNS(_ sourceURL: URL) -> FinderActionExecutionResult {
        guard let tempDir = try? FileSystemHelper.makeTemporaryDirectory(prefix: "rc-icns") else {
            return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.convertFailed"), shouldShowHUD: true)
        }
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let iconset = tempDir.appendingPathComponent("icon.iconset", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        } catch {
            return FinderActionExecutionResult(succeeded: false, message: error.localizedDescription, shouldShowHUD: true)
        }

        for size in [16, 32, 128, 256, 512] {
            let s1 = iconset.appendingPathComponent("icon_\(size)x\(size).png")
            let s2 = iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png")
            _ = try? Shell.run("/usr/bin/sips", ["-s", "format", "png", "-z", "\(size)", "\(size)", sourceURL.path, "--out", s1.path])
            _ = try? Shell.run("/usr/bin/sips", ["-s", "format", "png", "-z", "\(size * 2)", "\(size * 2)", sourceURL.path, "--out", s2.path])
        }

        let dest = FinderRightClickTemplates.nextAvailableURL(
            in: sourceURL.deletingLastPathComponent(),
            baseName: sourceURL.deletingPathExtension().lastPathComponent,
            fileExtension: "icns"
        )
        if let res = try? Shell.run("/usr/bin/iconutil", ["-c", "icns", iconset.path, "-o", dest.path]),
           res.succeeded,
           FileManager.default.fileExists(atPath: dest.path) {
            onMain {
                NSWorkspace.shared.activateFileViewerSelecting([dest])
            }
            return FinderActionExecutionResult(succeeded: true, message: L("rightclick.exec.convertedImages", 1, "ICNS"), revealedURLs: [dest], shouldShowHUD: true)
        }
        return FinderActionExecutionResult(succeeded: false, message: L("rightclick.exec.convertFailed"), shouldShowHUD: true)
    }
}
