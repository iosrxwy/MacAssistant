import Cocoa
import Darwin
import FinderSync
import os.log
import UniformTypeIdentifiers

// MARK: - 共享 IPC 载荷（与 MacAssistantKit/FinderRightClickModels.swift 严格对齐）

private enum ExtensionIPC {
    static let hostBundleID = "com.opensource.macassistant"
    static let urlScheme = "macassistant"
    static let urlActionHost = "finder-action"
    static let configPushNotification = Notification.Name("com.opensource.macassistant.findersync.configPush")
    static let extensionHelloNotification = Notification.Name("com.opensource.macassistant.findersync.hello")
    static let actionRequestNotification = Notification.Name("com.opensource.macassistant.findersync.action")
    static let cachedPayloadDefaultsKey = "MacAssistantFinderSync.cachedPayload"
}

private struct PushTemplate: Codable {
    let id: String
    let title: String
    let ext: String
}

private struct PushApp: Codable {
    let id: String
    let name: String
    let path: String
}

private struct PushFolder: Codable {
    let name: String
    let path: String
}

private struct PushFolderIcon: Codable {
    let id: String
    let title: String
    let category: String
    let red: Double
    let green: Double
    let blue: Double
    let symbolName: String?
}

private struct PushPayload: Codable {
    let enabled: Bool
    let layoutMode: String
    let monitorScope: String
    let showIcons: Bool
    let expandFileTools: Bool
    let showParentName: Bool
    let monitoredPaths: [String]
    let enabledActions: [String]
    let topLevelActions: [String]
    let actionOrder: [String]
    let hiddenIconActions: [String]
    let templates: [PushTemplate]
    let terminals: [PushApp]
    let editors: [PushApp]
    let disassemblers: [PushApp]
    let pinnedFolders: [PushFolder]
    let quickFolderIcons: [PushFolderIcon]
    let cutItemCount: Int
    let strings: [String: String]
    let authToken: String?

    static let defaultActionOrder: [String] = [
        "goParent", "ancestorBreadcrumbs", "pinnedFolders",
        "newFile", "clipboardTools", "openTerminal", "openEditor",
        "openDisassembler", "debTools", "dylibTools",
        "sendTo", "copyTo", "folderOps", "archiveTools", "folderIcon",
        "copyPath", "copyEscapedPath", "copyFilename", "copyChecksum", "fileInfo",
        "cutPaste", "airDrop", "qrCode", "permanentDelete", "toggleFileHidden",
        "toggleSystemHidden", "cleanDSStore", "smartContextTools"
    ]

    init(
        enabled: Bool,
        layoutMode: String,
        monitorScope: String = "allVolumes",
        showIcons: Bool,
        expandFileTools: Bool,
        showParentName: Bool,
        monitoredPaths: [String],
        enabledActions: [String],
        topLevelActions: [String],
        actionOrder: [String],
        hiddenIconActions: [String] = [],
        templates: [PushTemplate],
        terminals: [PushApp],
        editors: [PushApp],
        disassemblers: [PushApp],
        pinnedFolders: [PushFolder],
        quickFolderIcons: [PushFolderIcon] = [],
        cutItemCount: Int,
        strings: [String: String],
        authToken: String? = nil
    ) {
        self.enabled = enabled
        self.layoutMode = layoutMode
        self.monitorScope = monitorScope
        self.showIcons = showIcons
        self.expandFileTools = expandFileTools
        self.showParentName = showParentName
        self.monitoredPaths = monitoredPaths
        self.enabledActions = enabledActions
        self.topLevelActions = topLevelActions
        self.actionOrder = actionOrder
        self.hiddenIconActions = hiddenIconActions
        self.templates = templates
        self.terminals = terminals
        self.editors = editors
        self.disassemblers = disassemblers
        self.pinnedFolders = pinnedFolders
        self.quickFolderIcons = quickFolderIcons
        self.cutItemCount = cutItemCount
        self.strings = strings
        self.authToken = authToken
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, layoutMode, monitorScope, showIcons, expandFileTools, showParentName
        case monitoredPaths, enabledActions, topLevelActions, actionOrder, hiddenIconActions
        case templates, terminals, editors, disassemblers, pinnedFolders, quickFolderIcons
        case cutItemCount, strings, authToken
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.layoutMode = try c.decodeIfPresent(String.self, forKey: .layoutMode) ?? "hybrid"
        self.monitorScope = try c.decodeIfPresent(String.self, forKey: .monitorScope) ?? "allVolumes"
        self.showIcons = try c.decodeIfPresent(Bool.self, forKey: .showIcons) ?? true
        self.expandFileTools = try c.decodeIfPresent(Bool.self, forKey: .expandFileTools) ?? true
        self.showParentName = try c.decodeIfPresent(Bool.self, forKey: .showParentName) ?? true
        self.monitoredPaths = try c.decodeIfPresent([String].self, forKey: .monitoredPaths) ?? ["/"]
        self.enabledActions = try c.decodeIfPresent([String].self, forKey: .enabledActions) ?? Self.defaultActionOrder
        self.topLevelActions = try c.decodeIfPresent([String].self, forKey: .topLevelActions) ?? [
            "goParent", "newFile", "openTerminal", "openEditor",
            "openDisassembler", "debTools", "dylibTools",
            "sendTo", "copyTo", "archiveTools", "folderIcon", "copyPath", "cutPaste"
        ]
        self.actionOrder = try c.decodeIfPresent([String].self, forKey: .actionOrder) ?? Self.defaultActionOrder
        self.hiddenIconActions = try c.decodeIfPresent([String].self, forKey: .hiddenIconActions) ?? []
        self.templates = try c.decodeIfPresent([PushTemplate].self, forKey: .templates) ?? []
        self.terminals = try c.decodeIfPresent([PushApp].self, forKey: .terminals) ?? []
        self.editors = try c.decodeIfPresent([PushApp].self, forKey: .editors) ?? []
        self.disassemblers = try c.decodeIfPresent([PushApp].self, forKey: .disassemblers) ?? []
        self.pinnedFolders = try c.decodeIfPresent([PushFolder].self, forKey: .pinnedFolders) ?? []
        self.quickFolderIcons = try c.decodeIfPresent([PushFolderIcon].self, forKey: .quickFolderIcons) ?? []
        self.cutItemCount = try c.decodeIfPresent(Int.self, forKey: .cutItemCount) ?? 0
        self.strings = try c.decodeIfPresent([String: String].self, forKey: .strings) ?? [:]
        self.authToken = try c.decodeIfPresent(String.self, forKey: .authToken)
    }

    func withoutAuthToken() -> PushPayload {
        PushPayload(
            enabled: enabled,
            layoutMode: layoutMode,
            monitorScope: monitorScope,
            showIcons: showIcons,
            expandFileTools: expandFileTools,
            showParentName: showParentName,
            monitoredPaths: monitoredPaths,
            enabledActions: enabledActions,
            topLevelActions: topLevelActions,
            actionOrder: actionOrder,
            hiddenIconActions: hiddenIconActions,
            templates: templates,
            terminals: terminals,
            editors: editors,
            disassemblers: disassemblers,
            pinnedFolders: pinnedFolders,
            quickFolderIcons: quickFolderIcons,
            cutItemCount: cutItemCount,
            strings: strings,
            authToken: nil
        )
    }

    private static func realUserHomeDirectory() -> String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            let path = String(cString: dir)
            if !path.isEmpty {
                return path
            }
        }
        return NSHomeDirectory()
    }

    static func fallbackDefault() -> PushPayload {
        let isChinese = Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? true
        let home = realUserHomeDirectory()
        return PushPayload(
            enabled: true,
            layoutMode: "hybrid",
            showIcons: true,
            expandFileTools: true,
            showParentName: true,
            monitoredPaths: ["/"],
            enabledActions: defaultActionOrder,
            topLevelActions: [
                "goParent", "newFile", "openTerminal", "openEditor",
                "openDisassembler", "debTools", "dylibTools", "copyPath", "cutPaste"
            ],
            actionOrder: defaultActionOrder,
            templates: [
                PushTemplate(id: "tpl.txt", title: isChinese ? "纯文本" : "Plain Text", ext: "txt"),
                PushTemplate(id: "tpl.md", title: "Markdown", ext: "md"),
                PushTemplate(id: "tpl.docx", title: "Word", ext: "docx"),
                PushTemplate(id: "tpl.xlsx", title: "Excel", ext: "xlsx"),
                PushTemplate(id: "tpl.pptx", title: "PowerPoint", ext: "pptx"),
                PushTemplate(id: "tpl.json", title: "JSON", ext: "json"),
                PushTemplate(id: "tpl.xml", title: "XML", ext: "xml"),
                PushTemplate(id: "tpl.sh", title: "Shell Script", ext: "sh"),
                PushTemplate(id: "tpl.py", title: "Python", ext: "py"),
                PushTemplate(id: "tpl.swift", title: "Swift", ext: "swift")
            ],
            terminals: [
                PushApp(id: "term.apple", name: "Terminal", path: "/System/Applications/Utilities/Terminal.app")
            ],
            editors: [],
            disassemblers: [],
            pinnedFolders: [
                PushFolder(name: isChinese ? "桌面" : "Desktop", path: home + "/Desktop"),
                PushFolder(name: isChinese ? "下载" : "Downloads", path: home + "/Downloads"),
                PushFolder(name: isChinese ? "文稿" : "Documents", path: home + "/Documents"),
                PushFolder(name: isChinese ? "应用程序" : "Applications", path: "/Applications")
            ],
            cutItemCount: 0,
            strings: defaultStrings(isChinese: isChinese)
        )
    }

    static func defaultStrings(isChinese: Bool) -> [String: String] {
        if isChinese {
            return [
                "submenuTitle": "Mac小助手",
                "goParent": "返回上一级文件夹",
                "goParentNamed": "返回上一级「%@」",
                "ancestors": "上级目录导航",
                "pinnedFolders": "常用目录直达",
                "addToPinned": "添加到常用目录",
                "newFile": "新建文件",
                "newCustomFile": "自定义创建新文件…",
                "createFromClipboard": "从剪贴板新建文件",
                "openTerminal": "打开终端",
                "openTerminalIn": "在 %@ 中打开",
                "openEditor": "用编辑器打开",
                "openEditorIn": "用 %@ 打开",
                "openDisassembler": "用逆向工具打开",
                "openDisassemblerIn": "用 %@ 打开",
                "debTools": "DEB 工具",
                "dylibTools": "DYLIB / 二进制工具",
                "sendTo": "发送到（移动）",
                "copyTo": "复制到",
                "chooseFolder": "选择其他文件夹…",
                "folderOps": "文件与目录整理",
                "folderFromSelection": "根据文件名新建文件夹",
                "dissolveFolder": "解散文件夹",
                "createDesktopAlias": "发送快捷方式到桌面",
                "grantWritePermission": "授予读写权限",
                "archiveTools": "压缩与解压",
                "compressZip": "压缩为 ZIP（纯净）",
                "compressEncryptedZip": "加密压缩为 ZIP…",
                "compressTarGz": "压缩为 TAR.GZ",
                "extractHere": "解压到当前目录",
                "extractToFolder": "解压到同名文件夹",
                "folderIcon": "自定义文件夹图标",
                "folderIconColors": "经典彩色",
                "folderIconTypes": "功能分类",
                "folderIconStyles": "AI 与萌趣",
                "folderIconChooseImage": "选择图片自定义…",
                "folderIconMoreInApp": "在 Mac小助手中定制更多…",
                "folderIconRestore": "还原默认图标",
                "copyPath": "复制路径",
                "copyEscapedPath": "复制转义路径（Shell）",
                "copyFilename": "复制文件名",
                "copyChecksum": "复制校验值",
                "copySHA256": "复制 SHA-256",
                "copyMD5": "复制 MD5",
                "copySHA1": "复制 SHA-1",
                "copySHA512": "复制 SHA-512",
                "fileInfo": "查看文件详情与哈希…",
                "cutItems": "剪切选中项",
                "pasteItems": "粘贴到此目录（%d 项）",
                "airDrop": "隔空投送 (AirDrop)",
                "qrCode": "生成二维码…",
                "permanentDelete": "彻底删除…",
                "hideFile": "隐藏此项",
                "unhideFile": "取消隐藏此项",
                "toggleSystemHidden": "切换显示隐藏文件",
                "cleanDSStore": "清理此目录 .DS_Store",
                "smartTools": "智能文件工具",
                "repairApp": "用 Mac小助手修复应用",
                "uninstallApp": "用 Mac小助手彻底卸载",
                "customizeIcon": "用 Mac小助手美化图标",
                "scanDiskSpace": "用 Mac小助手分析占用",
                "inspectIPA": "用 Mac小助手打开 IPA",
                "ipaExtractPayloads": "提取 IPA 内 DYLIB 与资源",
                "inspectDEB": "用 Mac小助手查看 DEB",
                "debExtractDylibs": "提取全部 DYLIB",
                "debExtractPayloads": "提取 DYLIB 与资源文件",
                "debExtractFull": "完整解包 DEB（含 DEBIAN）",
                "debConvertLayout": "转换 DEB 布局 (Rootless/Rootful)",
                "debRepackFolder": "重新打包为 DEB",
                "debRepackInApp": "用 Mac小助手检查并打包 DEB",
                "inspectDylib": "用 Mac小助手分析 DYLIB",
                "packDylibAsDeb": "打包为 DEB",
                "adhocResign": "Ad-hoc 重签名 (codesign)",
                "inspectMachO": "用 Mac小助手检查二进制",
                "convertPNG": "转换为 PNG 图片",
                "convertJPG": "转换为 JPG 图片",
                "convertWebP": "转换为 WebP 图片",
                "convertHEIC": "转换为 HEIC 图片",
                "convertTIFF": "转换为 TIFF 图片",
                "convertBMP": "转换为 BMP 图片",
                "convertPDF": "转换为 PDF 文档",
                "convertICNS": "生成 ICNS 图标",
                "convertIconset": "生成 AppIcon 图标集 (.iconset)",
                "stripImageExif": "移除 EXIF 隐私信息",
                "setDesktopWallpaper": "设为桌面壁纸",
                "makeExecutable": "添加可执行权限 (chmod +x)",
                "clearQuarantine": "清除隔离属性 (xattr)",
                "openSettings": "右键菜单设置…"
            ]
        } else {
            return [
                "submenuTitle": "Mac Assistant",
                "goParent": "Go to Parent Folder",
                "goParentNamed": "Up to \"%@\"",
                "ancestors": "Parent Folders",
                "pinnedFolders": "Pinned Folders",
                "addToPinned": "Add to Pinned Folders",
                "newFile": "New File",
                "newCustomFile": "Custom New File…",
                "createFromClipboard": "New File from Clipboard",
                "openTerminal": "Open in Terminal",
                "openTerminalIn": "Open in %@",
                "openEditor": "Open in Editor",
                "openEditorIn": "Open with %@",
                "openDisassembler": "Open in Reverse Tool",
                "openDisassemblerIn": "Open with %@",
                "debTools": "DEB Tools",
                "dylibTools": "DYLIB / Binary Tools",
                "sendTo": "Send To (Move)",
                "copyTo": "Copy To",
                "chooseFolder": "Choose Another Folder…",
                "folderOps": "Organize & Permissions",
                "folderFromSelection": "New Folder from Filename",
                "dissolveFolder": "Dissolve Folder",
                "createDesktopAlias": "Send Alias to Desktop",
                "grantWritePermission": "Grant Write Permission",
                "archiveTools": "Compress & Extract",
                "compressZip": "Compress to Clean ZIP",
                "compressEncryptedZip": "Compress to Encrypted ZIP…",
                "compressTarGz": "Compress to TAR.GZ",
                "extractHere": "Extract Here",
                "extractToFolder": "Extract to Folder",
                "folderIcon": "Customize Folder Icon",
                "folderIconColors": "Classic Colors",
                "folderIconTypes": "Categories",
                "folderIconStyles": "AI & Cute",
                "folderIconChooseImage": "Choose Image…",
                "folderIconMoreInApp": "More Icons in Mac Assistant…",
                "folderIconRestore": "Restore Default Icon",
                "copyPath": "Copy Path",
                "copyEscapedPath": "Copy Shell-Escaped Path",
                "copyFilename": "Copy Filename",
                "copyChecksum": "Copy Checksum",
                "copySHA256": "Copy SHA-256",
                "copyMD5": "Copy MD5",
                "copySHA1": "Copy SHA-1",
                "copySHA512": "Copy SHA-512",
                "fileInfo": "Inspect File Info & Hashes…",
                "cutItems": "Cut Items",
                "pasteItems": "Paste Here (%d)",
                "airDrop": "AirDrop",
                "qrCode": "Generate QR Code…",
                "permanentDelete": "Delete Permanently…",
                "hideFile": "Hide Item",
                "unhideFile": "Unhide Item",
                "toggleSystemHidden": "Toggle Hidden Files",
                "cleanDSStore": "Clean .DS_Store Here",
                "smartTools": "Smart Tools",
                "repairApp": "Repair App in Mac Assistant",
                "uninstallApp": "Uninstall App in Mac Assistant",
                "customizeIcon": "Customize Icon in Mac Assistant",
                "scanDiskSpace": "Analyze Disk Usage",
                "inspectIPA": "Open IPA in Mac Assistant",
                "ipaExtractPayloads": "Extract DYLIBs & Resources from IPA",
                "inspectDEB": "Inspect DEB in Mac Assistant",
                "debExtractDylibs": "Extract All DYLIBs",
                "debExtractPayloads": "Extract DYLIBs & Resources",
                "debExtractFull": "Unpack Full DEB (with DEBIAN)",
                "debConvertLayout": "Convert DEB Layout (Rootless/Rootful)",
                "debRepackFolder": "Repack Folder to DEB",
                "debRepackInApp": "Inspect & Repack in Mac Assistant",
                "inspectDylib": "Inspect DYLIB in Mac Assistant",
                "packDylibAsDeb": "Package as DEB",
                "adhocResign": "Ad-hoc Re-sign (codesign)",
                "inspectMachO": "Inspect Binary in Mac Assistant",
                "convertPNG": "Convert to PNG",
                "convertJPG": "Convert to JPG",
                "convertWebP": "Convert to WebP",
                "convertHEIC": "Convert to HEIC",
                "convertTIFF": "Convert to TIFF",
                "convertBMP": "Convert to BMP",
                "convertPDF": "Convert to PDF",
                "convertICNS": "Convert to ICNS Icon",
                "convertIconset": "Generate AppIcon Set (.iconset)",
                "stripImageExif": "Strip EXIF Privacy Metadata",
                "setDesktopWallpaper": "Set as Desktop Wallpaper",
                "makeExecutable": "Make Executable (chmod +x)",
                "clearQuarantine": "Clear Quarantine Attributes",
                "openSettings": "Right-Click Settings…"
            ]
        }
    }
}

private struct ActionRequest: Codable {
    let action: String
    let targetPath: String?
    let itemPaths: [String]
    let argument: String?
    let authToken: String?

    init(
        action: String,
        targetPath: String?,
        itemPaths: [String],
        argument: String?,
        authToken: String? = nil
    ) {
        self.action = action
        self.targetPath = targetPath
        self.itemPaths = itemPaths
        self.argument = argument
        self.authToken = authToken
    }

    func encodeBase64URL() -> String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

private let logger = Logger(subsystem: "com.opensource.macassistant.FinderSync", category: "menu")

// MARK: - 精致彩色 Retina 16×16 菜单图标渲染器

private enum MenuIconFactory {
    private static let iconSize = NSSize(width: 16, height: 16)
    private static let cacheLock = NSLock()
    private static var cache: [String: NSImage] = [:]

    private static func cached(_ key: String, build: () -> NSImage) -> NSImage {
        cacheLock.lock()
        if let hit = cache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()
        let img = build()
        img.isTemplate = false
        cacheLock.lock()
        cache[key] = img
        cacheLock.unlock()
        return img
    }

    static func appBrandIcon() -> NSImage {
        cached("brand") {
            if let url = Bundle.main.url(forResource: "MenuAppIcon", withExtension: "png"),
               let raw = NSImage(contentsOf: url) {
                return resized(raw, to: iconSize)
            }
            return squircleSymbol("sparkles", bgTop: rgb(0.20, 0.56, 0.98), bgBottom: rgb(0.38, 0.34, 0.96), fg: .white, symbolPointSize: 9.5)
        }
    }

    static func realAppIcon(atPath path: String, fallbackSymbol: String) -> NSImage {
        cached("app:\(path)") {
            if FileManager.default.fileExists(atPath: path) {
                let raw = NSWorkspace.shared.icon(forFile: path)
                return resized(raw, to: iconSize)
            }
            return squircleSymbol(fallbackSymbol, bgTop: rgb(0.20, 0.23, 0.28), bgBottom: rgb(0.11, 0.13, 0.16), fg: .white, symbolPointSize: 9)
        }
    }

    static func realFolderIcon(atPath path: String? = nil) -> NSImage {
        let key = "folder:\(path ?? "_generic")"
        return cached(key) {
            if let path, FileManager.default.fileExists(atPath: path) {
                return resized(NSWorkspace.shared.icon(forFile: path), to: iconSize)
            }
            return resized(NSWorkspace.shared.icon(for: .folder), to: iconSize)
        }
    }

    /// 返回上一级：系统蓝色文件夹 + 右下角翠蓝上升箭头徽章
    static func goParentIcon() -> NSImage {
        cached("action.goParent") {
            let folder = NSWorkspace.shared.icon(for: .folder)
            let img = NSImage(size: iconSize, flipped: false) { _ in
                folder.draw(in: NSRect(x: 0.5, y: 0.5, width: 14.5, height: 14.5))
                let badgeRect = NSRect(x: 7.2, y: 0.6, width: 8.2, height: 8.2)
                NSColor.white.setFill()
                NSBezierPath(ovalIn: badgeRect.insetBy(dx: -0.7, dy: -0.7)).fill()
                let grad = NSGradient(starting: rgb(0.14, 0.56, 0.98), ending: rgb(0.06, 0.39, 0.88))
                grad?.draw(in: NSBezierPath(ovalIn: badgeRect), angle: -90)
                drawSymbol("arrow.up", in: badgeRect.insetBy(dx: 1.5, dy: 1.5), color: .white, weight: .bold)
                return true
            }
            img.isTemplate = false
            return img
        }
    }

    /// 上级目录导航
    static func ancestorsIcon() -> NSImage {
        cached("action.ancestors") {
            squircleSymbol("arrow.turn.left.up", bgTop: rgb(0.22, 0.64, 0.99), bgBottom: rgb(0.10, 0.45, 0.90), fg: .white, symbolPointSize: 9.5)
        }
    }

    /// 新建文件父级图标：经典白纸折角 + 左下角绿色「+」徽章
    static func newFileParentIcon() -> NSImage {
        cached("action.newFileParent") {
            let img = NSImage(size: iconSize, flipped: false) { _ in
                drawDocumentPage(in: NSRect(x: 3.0, y: 1.0, width: 11.5, height: 14.0), withLines: true)
                let badge = NSRect(x: 0.6, y: 1.0, width: 7.8, height: 7.8)
                NSColor.white.setFill()
                NSBezierPath(ovalIn: badge.insetBy(dx: -0.7, dy: -0.7)).fill()
                let grad = NSGradient(starting: rgb(0.26, 0.82, 0.40), ending: rgb(0.14, 0.68, 0.28))
                grad?.draw(in: NSBezierPath(ovalIn: badge), angle: -90)
                drawSymbol("plus", in: badge.insetBy(dx: 1.5, dy: 1.5), color: .white, weight: .bold)
                return true
            }
            img.isTemplate = false
            return img
        }
    }

    /// 自定义创建新文件图标：洁白折角空白文档
    static func customNewFileIcon() -> NSImage {
        cached("tpl.customPrompt") {
            let img = NSImage(size: iconSize, flipped: false) { _ in
                drawDocumentPage(in: NSRect(x: 2.2, y: 0.8, width: 11.6, height: 14.4), withLines: false)
                return true
            }
            img.isTemplate = false
            return img
        }
    }

    /// 新建文件子菜单内各类文件格式的精致彩色图标
    static func fileTemplateIcon(ext rawExt: String) -> NSImage {
        let ext = rawExt.lowercased()
        return cached("tpl.\(ext)") {
            switch ext {
            case "txt":
                return resized(NSWorkspace.shared.icon(for: .plainText), to: iconSize)
            case "rtf":
                return resized(NSWorkspace.shared.icon(for: .rtf), to: iconSize)
            case "docx", "doc":
                return documentWithCornerBadge(letter: "W", topColor: rgb(0.16, 0.45, 0.88), bottomColor: rgb(0.10, 0.33, 0.74), accentLines: rgb(0.16, 0.45, 0.88))
            case "xlsx", "xls":
                return documentWithCornerBadge(letter: "X", topColor: rgb(0.16, 0.65, 0.38), bottomColor: rgb(0.09, 0.50, 0.27), accentLines: rgb(0.16, 0.65, 0.38))
            case "pptx", "ppt":
                return documentWithCornerBadge(letter: "P", topColor: rgb(0.91, 0.38, 0.20), bottomColor: rgb(0.78, 0.25, 0.12), accentLines: rgb(0.91, 0.38, 0.20))
            case "md", "markdown":
                return documentWithPill(label: "MD", bg: rgb(0.24, 0.36, 0.85), fg: .white)
            case "json":
                return documentWithPill(label: "{}", bg: rgb(0.88, 0.56, 0.06), fg: .white)
            case "xml":
                return documentWithPill(label: "</>", bg: rgb(0.04, 0.56, 0.84), fg: .white)
            case "yaml", "yml":
                return documentWithPill(label: "YML", bg: rgb(0.86, 0.16, 0.44), fg: .white)
            case "sh", "zsh", "bash":
                return documentWithPill(label: ">_", bg: rgb(0.16, 0.19, 0.23), fg: rgb(0.36, 0.92, 0.52))
            case "py":
                return documentWithPill(label: "PY", bg: rgb(0.19, 0.47, 0.74), fg: rgb(1.0, 0.86, 0.32))
            case "swift":
                return documentWithPill(label: "SW", bg: rgb(0.95, 0.33, 0.21), fg: .white)
            case "html", "htm":
                return documentWithPill(label: "HTM", bg: rgb(0.90, 0.32, 0.15), fg: .white)
            case "css":
                return documentWithPill(label: "CSS", bg: rgb(0.16, 0.44, 0.90), fg: .white)
            case "js":
                return documentWithPill(label: "JS", bg: rgb(0.94, 0.78, 0.12), fg: rgb(0.15, 0.15, 0.15))
            case "ts":
                return documentWithPill(label: "TS", bg: rgb(0.18, 0.47, 0.80), fg: .white)
            case "csv":
                return documentWithPill(label: "CSV", bg: rgb(0.13, 0.63, 0.34), fg: .white)
            case "wps":
                return documentWithCornerBadge(letter: "W", topColor: rgb(0.22, 0.54, 0.96), bottomColor: rgb(0.12, 0.36, 0.84), accentLines: rgb(0.22, 0.54, 0.96))
            case "et":
                return documentWithCornerBadge(letter: "E", topColor: rgb(0.16, 0.72, 0.44), bottomColor: rgb(0.08, 0.54, 0.30), accentLines: rgb(0.16, 0.72, 0.44))
            case "dps":
                return documentWithCornerBadge(letter: "P", topColor: rgb(0.96, 0.46, 0.18), bottomColor: rgb(0.84, 0.28, 0.10), accentLines: rgb(0.96, 0.46, 0.18))
            case "svg":
                return documentWithPill(label: "SVG", bg: rgb(0.92, 0.52, 0.12), fg: .white)
            case "sql":
                return documentWithPill(label: "SQL", bg: rgb(0.32, 0.42, 0.86), fg: .white)
            case "plist":
                return documentWithPill(label: "PL", bg: rgb(0.46, 0.36, 0.84), fg: .white)
            case "ini", "env":
                return documentWithPill(label: "CFG", bg: rgb(0.34, 0.40, 0.48), fg: .white)
            case "dockerfile":
                return documentWithPill(label: "DKR", bg: rgb(0.12, 0.58, 0.92), fg: .white)
            case "mk":
                return documentWithPill(label: "MK", bg: rgb(0.56, 0.32, 0.22), fg: .white)
            default:
                if !ext.isEmpty, let ut = UTType(filenameExtension: ext) {
                    return resized(NSWorkspace.shared.icon(for: ut), to: iconSize)
                }
                return customNewFileIcon()
            }
        }
    }

    /// 常用目录：暖珊瑚红爱心圆角图标
    static func pinnedFoldersIcon() -> NSImage {
        cached("action.pinned") {
            softBadgeSymbol("heart.fill", tint: rgb(0.96, 0.28, 0.38), symbolPointSize: 9.8)
        }
    }

    /// 添加到常用目录：红心 + 绿色小加号
    static func addToPinnedIcon() -> NSImage {
        cached("action.addPinned") {
            let img = NSImage(size: iconSize, flipped: false) { _ in
                let base = softBadgeSymbol("heart.fill", tint: rgb(0.96, 0.32, 0.38), symbolPointSize: 9.5)
                base.draw(in: NSRect(origin: .zero, size: iconSize))
                let dot = NSRect(x: 9.2, y: 9.2, width: 6.2, height: 6.2)
                NSColor.white.setFill()
                NSBezierPath(ovalIn: dot.insetBy(dx: -0.6, dy: -0.6)).fill()
                rgb(0.20, 0.78, 0.35).setFill()
                NSBezierPath(ovalIn: dot).fill()
                drawSymbol("plus", in: dot.insetBy(dx: 1.2, dy: 1.2), color: .white, weight: .bold)
                return true
            }
            img.isTemplate = false
            return img
        }
    }

    static func copyPathIcon() -> NSImage {
        cached("action.copyPath") {
            softBadgeSymbol("point.topleft.down.curvedto.point.bottomright.up", tint: rgb(0.11, 0.66, 0.46), symbolPointSize: 9.2)
        }
    }

    static func copyEscapedIcon() -> NSImage {
        cached("action.copyEscaped") {
            softBadgeSymbol("curlybraces", tint: rgb(0.28, 0.44, 0.94), symbolPointSize: 9.2)
        }
    }

    static func copyFilenameIcon() -> NSImage {
        cached("action.copyFilename") {
            softBadgeSymbol("textformat", tint: rgb(0.08, 0.54, 0.88), symbolPointSize: 9.0)
        }
    }

    static func checksumIcon() -> NSImage {
        cached("action.checksum") {
            softBadgeSymbol("checkmark.shield.fill", tint: rgb(0.54, 0.34, 0.92), symbolPointSize: 9.5)
        }
    }

    static func cutIcon() -> NSImage {
        cached("action.cut") {
            softBadgeSymbol("scissors", tint: rgb(0.94, 0.50, 0.12), symbolPointSize: 9.5)
        }
    }

    static func pasteIcon() -> NSImage {
        cached("action.paste") {
            softBadgeSymbol("doc.on.clipboard.fill", tint: rgb(0.16, 0.54, 0.96), symbolPointSize: 9.2)
        }
    }

    static func hideIcon(unhide: Bool) -> NSImage {
        cached("action.hide.\(unhide)") {
            softBadgeSymbol(unhide ? "eye.fill" : "eye.slash.fill", tint: unhide ? rgb(0.16, 0.56, 0.90) : rgb(0.36, 0.40, 0.48), symbolPointSize: 9.0)
        }
    }

    static func systemHiddenIcon() -> NSImage {
        cached("action.sysHidden") {
            softBadgeSymbol("eye.fill", tint: rgb(0.24, 0.28, 0.34), symbolPointSize: 9.0)
        }
    }

    static func cleanDSStoreIcon() -> NSImage {
        cached("action.cleanDS") {
            squircleSymbol("sparkles", bgTop: rgb(0.98, 0.72, 0.18), bgBottom: rgb(0.92, 0.48, 0.10), fg: .white, symbolPointSize: 9.5)
        }
    }

    static func permanentDeleteIcon() -> NSImage {
        cached("action.permDelete") {
            squircleSymbol("trash.fill", bgTop: rgb(0.96, 0.32, 0.30), bgBottom: rgb(0.82, 0.16, 0.18), fg: .white, symbolPointSize: 9.2)
        }
    }

    static func smartToolsIcon() -> NSImage {
        cached("action.smart") {
            squircleSymbol("wand.and.stars", bgTop: rgb(0.64, 0.34, 0.96), bgBottom: rgb(0.38, 0.28, 0.92), fg: .white, symbolPointSize: 9.5)
        }
    }

    static func coloredActionIcon(key: String, symbol: String, top: NSColor, bottom: NSColor) -> NSImage {
        cached("colored.\(key)") {
            squircleSymbol(symbol, bgTop: top, bgBottom: bottom, fg: .white, symbolPointSize: 9.2)
        }
    }

    static func settingsIcon() -> NSImage {
        cached("action.settings") {
            softBadgeSymbol("gearshape.fill", tint: rgb(0.45, 0.48, 0.54), symbolPointSize: 9.5)
        }
    }

    static func sendToIcon() -> NSImage {
        cached("action.sendTo") {
            squircleSymbol("paperplane.fill", bgTop: rgb(0.22, 0.60, 0.98), bgBottom: rgb(0.12, 0.42, 0.88), fg: .white, symbolPointSize: 8.8)
        }
    }

    static func copyToIcon() -> NSImage {
        cached("action.copyTo") {
            squircleSymbol("doc.on.doc.fill", bgTop: rgb(0.16, 0.72, 0.72), bgBottom: rgb(0.08, 0.52, 0.58), fg: .white, symbolPointSize: 8.8)
        }
    }

    static func folderOpsIcon() -> NSImage {
        cached("action.folderOps") {
            squircleSymbol("folder.badge.plus", bgTop: rgb(0.36, 0.46, 0.94), bgBottom: rgb(0.24, 0.30, 0.80), fg: .white, symbolPointSize: 9.0)
        }
    }

    static func archiveIcon() -> NSImage {
        cached("action.archive") {
            squircleSymbol("archivebox.fill", bgTop: rgb(0.86, 0.56, 0.22), bgBottom: rgb(0.68, 0.38, 0.12), fg: .white, symbolPointSize: 9.0)
        }
    }

    static func folderIconRoot() -> NSImage {
        cached("action.folderIcon") {
            squircleSymbol("paintpalette.fill", bgTop: rgb(0.96, 0.36, 0.62), bgBottom: rgb(0.74, 0.22, 0.58), fg: .white, symbolPointSize: 9.2)
        }
    }

    static func airDropIcon() -> NSImage {
        cached("action.airDrop") {
            squircleSymbol("airplayaudio", bgTop: rgb(0.18, 0.58, 0.98), bgBottom: rgb(0.08, 0.38, 0.88), fg: .white, symbolPointSize: 9.2)
        }
    }

    static func fileInfoIcon() -> NSImage {
        cached("action.fileInfo") {
            softBadgeSymbol("info.circle.fill", tint: rgb(0.14, 0.52, 0.94), symbolPointSize: 9.5)
        }
    }

    static func qrCodeIcon() -> NSImage {
        cached("action.qrCode") {
            softBadgeSymbol("qrcode", tint: rgb(0.18, 0.20, 0.24), symbolPointSize: 9.8)
        }
    }

    static func clipboardFileIcon() -> NSImage {
        cached("action.clipboardFile") {
            squircleSymbol("doc.on.clipboard.fill", bgTop: rgb(0.16, 0.70, 0.92), bgBottom: rgb(0.08, 0.48, 0.82), fg: .white, symbolPointSize: 9.0)
        }
    }

    static func folderSwatchIcon(id: String, red: Double, green: Double, blue: Double, symbol: String?) -> NSImage {
        cached("folderSwatch.\(id)") {
            let base = rgb(CGFloat(red), CGFloat(green), CGFloat(blue))
            let lighter = base.blended(withFraction: 0.22, of: .white) ?? base
            let darker = base.blended(withFraction: 0.16, of: .black) ?? base
            let img = NSImage(size: iconSize, flipped: false) { _ in
                // 迷你彩色文件夹剪影
                let tab = NSBezierPath(roundedRect: NSRect(x: 1.4, y: 10.2, width: 5.6, height: 3.4), xRadius: 1.1, yRadius: 1.1)
                darker.setFill()
                tab.fill()

                let body = NSBezierPath(roundedRect: NSRect(x: 1.2, y: 2.0, width: 13.6, height: 9.6), xRadius: 2.0, yRadius: 2.0)
                NSGradient(starting: lighter, ending: darker)?.draw(in: body, angle: -90)

                if let symbol, !symbol.isEmpty {
                    let lum = 0.299 * red + 0.587 * green + 0.114 * blue
                    let symColor: NSColor = lum > 0.72 ? NSColor.black.withAlphaComponent(0.72) : NSColor.white.withAlphaComponent(0.92)
                    drawSymbol(symbol, in: NSRect(x: 4.5, y: 3.5, width: 7.0, height: 6.8), color: symColor, weight: .semibold)
                }
                return true
            }
            img.isTemplate = false
            return img
        }
    }

    // MARK: - 底层矢量绘制辅助

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    private static func resized(_ source: NSImage, to size: NSSize) -> NSImage {
        let out = NSImage(size: size, flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .high
            source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        out.isTemplate = false
        return out
    }

    /// 柔和白底圆角方框 + 彩色符号（类似原生 macOS 精致右键图标风格）
    private static func softBadgeSymbol(_ symbolName: String, tint: NSColor, symbolPointSize: CGFloat) -> NSImage {
        let img = NSImage(size: iconSize, flipped: false) { _ in
            let cardRect = NSRect(x: 0.75, y: 0.75, width: 14.5, height: 14.5)
            let path = NSBezierPath(roundedRect: cardRect, xRadius: 3.6, yRadius: 3.6)
            NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.92).setFill()
            path.fill()
            NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.08).setStroke()
            path.lineWidth = 0.65
            path.stroke()

            let inset = (16.0 - symbolPointSize - 1.5) / 2.0
            drawSymbol(symbolName, in: NSRect(x: inset, y: inset, width: 16.0 - inset * 2, height: 16.0 - inset * 2), color: tint, weight: .semibold)
            return true
        }
        img.isTemplate = false
        return img
    }

    /// 饱和渐变圆角方框 + 白色符号
    private static func squircleSymbol(_ symbolName: String, bgTop: NSColor, bgBottom: NSColor, fg: NSColor, symbolPointSize: CGFloat) -> NSImage {
        let img = NSImage(size: iconSize, flipped: false) { _ in
            let rect = NSRect(x: 0.75, y: 0.75, width: 14.5, height: 14.5)
            let path = NSBezierPath(roundedRect: rect, xRadius: 3.8, yRadius: 3.8)
            NSGradient(starting: bgTop, ending: bgBottom)?.draw(in: path, angle: -90)
            let inset = (16.0 - symbolPointSize - 1.5) / 2.0
            drawSymbol(symbolName, in: NSRect(x: inset, y: inset, width: 16.0 - inset * 2, height: 16.0 - inset * 2), color: fg, weight: .semibold)
            return true
        }
        img.isTemplate = false
        return img
    }

    /// 绘制带右上角折角的精致 macOS 白纸页面
    private static func drawDocumentPage(in rect: NSRect, withLines: Bool, lineAccent: NSColor? = nil) {
        let fold: CGFloat = 3.4
        let r: CGFloat = 1.6
        let minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY

        let page = NSBezierPath()
        page.move(to: NSPoint(x: minX + r, y: minY))
        page.line(to: NSPoint(x: maxX - r, y: minY))
        page.curve(to: NSPoint(x: maxX, y: minY + r), controlPoint1: NSPoint(x: maxX, y: minY), controlPoint2: NSPoint(x: maxX, y: minY))
        page.line(to: NSPoint(x: maxX, y: maxY - fold))
        page.line(to: NSPoint(x: maxX - fold, y: maxY))
        page.line(to: NSPoint(x: minX + r, y: maxY))
        page.curve(to: NSPoint(x: minX, y: maxY - r), controlPoint1: NSPoint(x: minX, y: maxY), controlPoint2: NSPoint(x: minX, y: maxY))
        page.line(to: NSPoint(x: minX, y: minY + r))
        page.curve(to: NSPoint(x: minX + r, y: minY), controlPoint1: NSPoint(x: minX, y: minY), controlPoint2: NSPoint(x: minX, y: minY))
        page.close()

        let grad = NSGradient(starting: rgb(1.0, 1.0, 1.0), ending: rgb(0.95, 0.96, 0.98))
        grad?.draw(in: page, angle: -90)
        rgb(0.70, 0.73, 0.78, 0.85).setStroke()
        page.lineWidth = 0.7
        page.stroke()

        // 折角三角
        let ear = NSBezierPath()
        ear.move(to: NSPoint(x: maxX - fold, y: maxY))
        ear.line(to: NSPoint(x: maxX - fold, y: maxY - fold))
        ear.line(to: NSPoint(x: maxX, y: maxY - fold))
        ear.close()
        rgb(0.84, 0.86, 0.90).setFill()
        ear.fill()
        rgb(0.70, 0.73, 0.78, 0.75).setStroke()
        ear.lineWidth = 0.55
        ear.stroke()

        if withLines {
            let color = (lineAccent ?? rgb(0.55, 0.60, 0.68)).withAlphaComponent(0.35)
            color.setFill()
            let lx = minX + 2.2
            let fullW = rect.width - 4.4
            NSBezierPath(roundedRect: NSRect(x: lx, y: maxY - 5.8, width: fullW * 0.65, height: 1.0), xRadius: 0.4, yRadius: 0.4).fill()
            NSBezierPath(roundedRect: NSRect(x: lx, y: maxY - 8.0, width: fullW, height: 1.0), xRadius: 0.4, yRadius: 0.4).fill()
            NSBezierPath(roundedRect: NSRect(x: lx, y: maxY - 10.2, width: fullW * 0.82, height: 1.0), xRadius: 0.4, yRadius: 0.4).fill()
        }
    }

    /// Office 风格：白纸折角 + 左侧彩色方块字母徽章（W / X / P）
    private static func documentWithCornerBadge(letter: String, topColor: NSColor, bottomColor: NSColor, accentLines: NSColor) -> NSImage {
        let img = NSImage(size: iconSize, flipped: false) { _ in
            drawDocumentPage(in: NSRect(x: 3.4, y: 0.9, width: 11.4, height: 14.2), withLines: true, lineAccent: accentLines)

            let badgeRect = NSRect(x: 0.8, y: 3.2, width: 8.4, height: 8.4)
            let badgePath = NSBezierPath(roundedRect: badgeRect, xRadius: 2.0, yRadius: 2.0)
            NSGradient(starting: topColor, ending: bottomColor)?.draw(in: badgePath, angle: -90)

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 6.4, weight: .heavy),
                .foregroundColor: NSColor.white
            ]
            let str = NSAttributedString(string: letter, attributes: attrs)
            let size = str.size()
            str.draw(at: NSPoint(x: badgeRect.midX - size.width / 2.0, y: badgeRect.midY - size.height / 2.0 - 0.2))
            return true
        }
        img.isTemplate = false
        return img
    }

    /// 代码与数据格式风格：白纸折角 + 底部彩色扩展名胶囊标签
    private static func documentWithPill(label: String, bg: NSColor, fg: NSColor) -> NSImage {
        let img = NSImage(size: iconSize, flipped: false) { _ in
            drawDocumentPage(in: NSRect(x: 2.4, y: 0.9, width: 11.4, height: 14.2), withLines: true, lineAccent: bg)

            let pillRect = NSRect(x: 0.6, y: 2.0, width: 13.6, height: 6.4)
            let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 2.0, yRadius: 2.0)
            bg.setFill()
            pillPath.fill()

            let fontSize: CGFloat = label.count >= 3 ? 4.8 : 5.5
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold),
                .foregroundColor: fg
            ]
            let str = NSAttributedString(string: label, attributes: attrs)
            let size = str.size()
            str.draw(at: NSPoint(x: pillRect.midX - size.width / 2.0, y: pillRect.midY - size.height / 2.0 - 0.2))
            return true
        }
        img.isTemplate = false
        return img
    }

    private static func drawSymbol(_ name: String, in rect: NSRect, color: NSColor, weight: NSFont.Weight) {
        let pointSize = max(6.0, min(rect.width, rect.height) * 0.95)
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
            return
        }
        let s = sym.size
        let scale = min(rect.width / max(s.width, 1), rect.height / max(s.height, 1), 1.0)
        let drawW = s.width * scale
        let drawH = s.height * scale
        let drawRect = NSRect(
            x: rect.midX - drawW / 2.0,
            y: rect.midY - drawH / 2.0,
            width: drawW,
            height: drawH
        )
        sym.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }
}

// MARK: - FinderSync 主控制器

@objc(MacAssistantFinderSync)
final class MacAssistantFinderSync: FIFinderSync {
    private var payload: PushPayload
    private let stateLock = NSLock()
    private var observers: [NSObjectProtocol] = []
    private var dynamicMountedVolumes: Set<URL> = []
    /// Finder 通过 XPC 序列化 NSMenu 时会剥离 `representedObject`，只保留整数 `tag`。
    /// 用递增 tag 映射到内存动作表，彻底避免点击无响应。
    private var nextActionTag: Int = 1000
    private var actionTable: [Int: ActionRequest] = [:]

    override init() {
        if let saved = UserDefaults.standard.string(forKey: ExtensionIPC.cachedPayloadDefaultsKey),
           let data = Data(base64Encoded: saved),
           let decoded = try? JSONDecoder().decode(PushPayload.self, from: data) {
            self.payload = decoded
        } else {
            self.payload = PushPayload.fallbackDefault()
        }

        super.init()
        applyMonitoredDirectories()
        registerObservers()
        requestConfigFromHost()
    }

    deinit {
        for token in observers {
            DistributedNotificationCenter.default().removeObserver(token)
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
    }

    // MARK: - 访达工具栏按钮（点击展开含「返回上一级」的快捷菜单）

    override var toolbarItemName: String {
        text("submenuTitle")
    }

    override var toolbarItemToolTip: String {
        text("goParent")
    }

    override var toolbarItemImage: NSImage {
        if let img = NSImage(systemSymbolName: "arrow.up.to.line.circle", accessibilityDescription: text("goParent")) {
            img.isTemplate = true
            return img
        }
        return NSImage(named: NSImage.goBackTemplateName) ?? NSImage()
    }

    // MARK: - 右键菜单构建

    private struct BuiltMenuEntry {
        let id: String
        let compactItems: [NSMenuItem]
        let expandedItems: [NSMenuItem]
        let isContextualGroup: Bool

        init(id: String, item: NSMenuItem) {
            self.id = id
            self.compactItems = [item]
            self.expandedItems = [item]
            self.isContextualGroup = false
        }

        init(id: String, items: [NSMenuItem]) {
            self.id = id
            self.compactItems = items
            self.expandedItems = items
            self.isContextualGroup = false
        }

        init(id: String, compactItem: NSMenuItem, expandedItems: [NSMenuItem]) {
            self.id = id
            self.compactItems = [compactItem]
            self.expandedItems = expandedItems
            self.isContextualGroup = true
        }
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        let cfg = currentPayload()
        guard cfg.enabled else { return nil }

        let controller = FIFinderSyncController.default()
        let targetedURL = controller.targetedURL()
        let selectedURLs = controller.selectedItemURLs() ?? []

        let currentDirURL: URL? = {
            if let targetedURL {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: targetedURL.path, isDirectory: &isDir) {
                    return isDir.boolValue ? targetedURL : targetedURL.deletingLastPathComponent()
                }
                return targetedURL
            }
            if let first = selectedURLs.first {
                return first.deletingLastPathComponent()
            }
            return nil
        }()

        let itemPaths = selectedURLs.map(\.path)
        let currentDirPath = currentDirURL?.path
        let enabledSet = Set(cfg.enabledActions)
        let topLevelSet = Set(cfg.topLevelActions)

        let builtEntries: [BuiltMenuEntry] = buildEntries(
            menuKind: menuKind,
            cfg: cfg,
            enabledSet: enabledSet,
            currentDirPath: currentDirPath,
            selectedURLs: selectedURLs,
            itemPaths: itemPaths
        )

        guard !builtEntries.isEmpty else { return nil }

        func appendEntries(_ entries: [BuiltMenuEntry], to menu: NSMenu, expandContextual: Bool, hoistContextualFirst: Bool) {
            let contextual = entries.filter(\.isContextualGroup)
            let regular = entries.filter { !$0.isContextualGroup }

            // 访达扩展菜单经 XPC 拷贝后，separator 会变成整行空白，这里不再插入分隔线。
            if hoistContextualFirst && expandContextual && !contextual.isEmpty {
                for entry in contextual {
                    for item in entry.expandedItems {
                        menu.addItem(item)
                    }
                }
                for entry in regular {
                    for item in entry.compactItems {
                        menu.addItem(item)
                    }
                }
                return
            }

            for entry in entries {
                let items = (expandContextual && entry.isContextualGroup) ? entry.expandedItems : entry.compactItems
                for item in items {
                    menu.addItem(item)
                }
            }
        }

        let rootMenu = NSMenu(title: "")
        switch cfg.layoutMode {
        case "flat":
            appendEntries(builtEntries, to: rootMenu, expandContextual: cfg.expandFileTools, hoistContextualFirst: false)

        case "submenu":
            let container = NSMenuItem(title: text("submenuTitle", in: cfg), action: nil, keyEquivalent: "")
            if cfg.showIcons {
                container.image = MenuIconFactory.appBrandIcon()
            }
            let sub = NSMenu(title: container.title)
            appendEntries(builtEntries, to: sub, expandContextual: cfg.expandFileTools, hoistContextualFirst: true)
            sub.addItem(makeSettingsItem(cfg: cfg, targetPath: currentDirPath))
            container.submenu = sub
            rootMenu.addItem(container)

        default: // "hybrid"
            var topEntries: [BuiltMenuEntry] = []
            var subEntries: [BuiltMenuEntry] = []

            for entry in builtEntries {
                if menuKind == .toolbarItemMenu || topLevelSet.contains(entry.id) {
                    topEntries.append(entry)
                } else {
                    subEntries.append(entry)
                }
            }

            appendEntries(topEntries, to: rootMenu, expandContextual: cfg.expandFileTools, hoistContextualFirst: false)

            if !subEntries.isEmpty {
                if menuKind == .toolbarItemMenu {
                    appendEntries(subEntries, to: rootMenu, expandContextual: false, hoistContextualFirst: false)
                } else {
                    let moreItem = NSMenuItem(title: text("submenuTitle", in: cfg), action: nil, keyEquivalent: "")
                    if cfg.showIcons {
                        moreItem.image = MenuIconFactory.appBrandIcon()
                    }
                    let sub = NSMenu(title: moreItem.title)
                    appendEntries(subEntries, to: sub, expandContextual: cfg.expandFileTools, hoistContextualFirst: true)
                    sub.addItem(makeSettingsItem(cfg: cfg, targetPath: currentDirPath))
                    moreItem.submenu = sub
                    rootMenu.addItem(moreItem)
                }
            }
        }

        return rootMenu
    }

    // MARK: - 组装各项菜单

    private func buildEntries(
        menuKind: FIMenuKind,
        cfg: PushPayload,
        enabledSet: Set<String>,
        currentDirPath: String?,
        selectedURLs: [URL],
        itemPaths: [String]
    ) -> [BuiltMenuEntry] {
        var entriesByID: [String: BuiltMenuEntry] = [:]
        let hasItems = !selectedURLs.isEmpty

        // 1. 返回上一级文件夹（最高优先级）
        if enabledSet.contains("goParent"),
           let dirPath = currentDirPath,
           let parent = parentFolder(of: dirPath) {
            let showIcon = showsIcon(for: "goParent", in: cfg)
            let parentName = parent.path == "/" ? "/" : parent.lastPathComponent
            let title: String
            if cfg.showParentName {
                title = String(format: text("goParentNamed", in: cfg), parentName)
            } else {
                title = text("goParent", in: cfg)
            }
            let item = makeActionItem(
                title: title,
                image: showIcon ? MenuIconFactory.goParentIcon() : nil,
                request: ActionRequest(action: "goParent", targetPath: dirPath, itemPaths: [], argument: parent.path)
            )
            entriesByID["goParent"] = BuiltMenuEntry(id: "goParent", item: item)
        }

        // 2. 新建文件（含「自定义创建新文件…」+ 精致彩色文件格式图标）
        if enabledSet.contains("newFile"),
           menuKind != .contextualMenuForSidebar,
           let dirPath = currentDirPath,
           !cfg.templates.isEmpty {
            let showIcon = showsIcon(for: "newFile", in: cfg)
            let newFileItem = NSMenuItem(title: text("newFile", in: cfg), action: nil, keyEquivalent: "")
            if showIcon { newFileItem.image = MenuIconFactory.newFileParentIcon() }
            let sub = NSMenu(title: newFileItem.title)

            // 顶部：自定义创建新文件
            let customPromptRow = makeActionItem(
                title: text("newCustomFile", in: cfg),
                image: showIcon ? MenuIconFactory.customNewFileIcon() : nil,
                request: ActionRequest(action: "newCustomFilePrompt", targetPath: dirPath, itemPaths: [], argument: nil)
            )
            sub.addItem(customPromptRow)

            for tpl in cfg.templates {
                let row = makeActionItem(
                    title: displayTemplateLabel(tpl),
                    image: showIcon ? MenuIconFactory.fileTemplateIcon(ext: tpl.ext) : nil,
                    request: ActionRequest(action: "newFile", targetPath: dirPath, itemPaths: [], argument: tpl.id)
                )
                sub.addItem(row)
            }
            newFileItem.submenu = sub
            entriesByID["newFile"] = BuiltMenuEntry(id: "newFile", item: newFileItem)
        }

        // 3. 上级目录导航（多级面包屑直达，带真实系统文件夹图标）
        if enabledSet.contains("ancestorBreadcrumbs"),
           let dirPath = currentDirPath {
            let showIcon = showsIcon(for: "ancestorBreadcrumbs", in: cfg)
            let ancestors = ancestorFolders(of: dirPath)
            if ancestors.count > 1 {
                let menuItem = NSMenuItem(title: text("ancestors", in: cfg), action: nil, keyEquivalent: "")
                if showIcon { menuItem.image = MenuIconFactory.ancestorsIcon() }
                let sub = NSMenu(title: menuItem.title)
                for (idx, ancestor) in ancestors.enumerated() {
                    let prefix = idx == 0 ? "↑ " : "↑\(idx + 1) "
                    let row = makeActionItem(
                        title: "\(prefix)\(ancestor.name)",
                        image: showIcon ? MenuIconFactory.realFolderIcon(atPath: ancestor.path) : nil,
                        request: ActionRequest(action: "goFolder", targetPath: dirPath, itemPaths: [], argument: ancestor.path)
                    )
                    row.toolTip = ancestor.path
                    sub.addItem(row)
                }
                menuItem.submenu = sub
                entriesByID["ancestorBreadcrumbs"] = BuiltMenuEntry(id: "ancestorBreadcrumbs", item: menuItem)
            }
        }

        // 4. 常用目录直达（带真实系统文件夹图标 + 一键添加到常用目录）
        if enabledSet.contains("pinnedFolders") {
            let showIcon = showsIcon(for: "pinnedFolders", in: cfg)
            let root = NSMenuItem(title: text("pinnedFolders", in: cfg), action: nil, keyEquivalent: "")
            if showIcon { root.image = MenuIconFactory.pinnedFoldersIcon() }
            let sub = NSMenu(title: root.title)
            for pin in cfg.pinnedFolders {
                let row = makeActionItem(
                    title: pin.name,
                    image: showIcon ? MenuIconFactory.realFolderIcon(atPath: pin.path) : nil,
                    request: ActionRequest(action: "goFolder", targetPath: "__pinned__", itemPaths: [], argument: pin.path)
                )
                row.toolTip = pin.path
                sub.addItem(row)
            }
            if let dirPath = currentDirPath, !cfg.pinnedFolders.contains(where: { $0.path == dirPath }) {
                let addRow = makeActionItem(
                    title: text("addToPinned", in: cfg),
                    image: showIcon ? MenuIconFactory.addToPinnedIcon() : nil,
                    request: ActionRequest(action: "pinCurrentFolder", targetPath: dirPath, itemPaths: [], argument: nil)
                )
                sub.addItem(addRow)
            }
            if sub.numberOfItems > 0 {
                root.submenu = sub
                entriesByID["pinnedFolders"] = BuiltMenuEntry(id: "pinnedFolders", item: root)
            }
        }

        // 5. 打开终端（使用真实 App 图标！）
        if enabledSet.contains("openTerminal"),
           let dirPath = currentDirPath,
           !cfg.terminals.isEmpty {
            let showIcon = showsIcon(for: "openTerminal", in: cfg)
            if cfg.terminals.count == 1, let term = cfg.terminals.first {
                let title = String(format: text("openTerminalIn", in: cfg), term.name)
                let item = makeActionItem(
                    title: title,
                    image: showIcon ? MenuIconFactory.realAppIcon(atPath: term.path, fallbackSymbol: "terminal") : nil,
                    request: ActionRequest(action: "openTerminal", targetPath: dirPath, itemPaths: itemPaths, argument: term.path)
                )
                entriesByID["openTerminal"] = BuiltMenuEntry(id: "openTerminal", item: item)
            } else {
                let root = NSMenuItem(title: text("openTerminal", in: cfg), action: nil, keyEquivalent: "")
                if showIcon, let first = cfg.terminals.first {
                    root.image = MenuIconFactory.realAppIcon(atPath: first.path, fallbackSymbol: "terminal")
                }
                let sub = NSMenu(title: root.title)
                for term in cfg.terminals {
                    let row = makeActionItem(
                        title: term.name,
                        image: showIcon ? MenuIconFactory.realAppIcon(atPath: term.path, fallbackSymbol: "terminal") : nil,
                        request: ActionRequest(action: "openTerminal", targetPath: dirPath, itemPaths: itemPaths, argument: term.path)
                    )
                    sub.addItem(row)
                }
                root.submenu = sub
                entriesByID["openTerminal"] = BuiltMenuEntry(id: "openTerminal", item: root)
            }
        }

        // 6. 打开编辑器 / IDE（使用真实 App 图标！）
        if enabledSet.contains("openEditor"),
           !cfg.editors.isEmpty,
           (currentDirPath != nil || hasItems) {
            let showIcon = showsIcon(for: "openEditor", in: cfg)
            if cfg.editors.count == 1, let editor = cfg.editors.first {
                let title = String(format: text("openEditorIn", in: cfg), editor.name)
                let item = makeActionItem(
                    title: title,
                    image: showIcon ? MenuIconFactory.realAppIcon(atPath: editor.path, fallbackSymbol: "chevron.left.forwardslash.chevron.right") : nil,
                    request: ActionRequest(action: "openEditor", targetPath: currentDirPath, itemPaths: itemPaths, argument: editor.path)
                )
                entriesByID["openEditor"] = BuiltMenuEntry(id: "openEditor", item: item)
            } else {
                let root = NSMenuItem(title: text("openEditor", in: cfg), action: nil, keyEquivalent: "")
                if showIcon, let first = cfg.editors.first {
                    root.image = MenuIconFactory.realAppIcon(atPath: first.path, fallbackSymbol: "chevron.left.forwardslash.chevron.right")
                }
                let sub = NSMenu(title: root.title)
                for editor in cfg.editors {
                    let row = makeActionItem(
                        title: editor.name,
                        image: showIcon ? MenuIconFactory.realAppIcon(atPath: editor.path, fallbackSymbol: "chevron.left.forwardslash.chevron.right") : nil,
                        request: ActionRequest(action: "openEditor", targetPath: currentDirPath, itemPaths: itemPaths, argument: editor.path)
                    )
                    sub.addItem(row)
                }
                root.submenu = sub
                entriesByID["openEditor"] = BuiltMenuEntry(id: "openEditor", item: root)
            }
        }

        // 7. 用逆向工具打开（IDA / Hopper / Binary Ninja / Ghidra / Cutter 等，仅本机存在时显示！）
        if enabledSet.contains("openDisassembler"),
           !cfg.disassemblers.isEmpty {
            if let entry = buildDisassemblerEntry(cfg: cfg, currentDirPath: currentDirPath, selectedURLs: selectedURLs) {
                entriesByID["openDisassembler"] = entry
            }
        }

        // 8. DEB 专属工具（提取 DYLIB / 提取资源 / 完整解包 / 转换布局 / 重新打包 DEB）
        if enabledSet.contains("debTools") {
            if let entry = buildDebToolsEntry(cfg: cfg, currentDirPath: currentDirPath, selectedURLs: selectedURLs) {
                entriesByID["debTools"] = entry
            }
        }

        // 9. DYLIB / Mach-O 专属工具（分析依赖 / 打包为 DEB / Ad-hoc 重签名 / 深度检查二进制）
        if enabledSet.contains("dylibTools") {
            if let entry = buildDylibToolsEntry(cfg: cfg, currentDirPath: currentDirPath, selectedURLs: selectedURLs) {
                entriesByID["dylibTools"] = entry
            }
        }

        // 10. 复制路径 / 转义路径 / 文件名 / 校验值
        if enabledSet.contains("copyPath"), (hasItems || currentDirPath != nil) {
            let item = makeActionItem(
                title: text("copyPath", in: cfg),
                image: showsIcon(for: "copyPath", in: cfg) ? MenuIconFactory.copyPathIcon() : nil,
                request: ActionRequest(action: "copyPath", targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
            )
            entriesByID["copyPath"] = BuiltMenuEntry(id: "copyPath", item: item)
        }

        if enabledSet.contains("copyEscapedPath"), (hasItems || currentDirPath != nil) {
            let item = makeActionItem(
                title: text("copyEscapedPath", in: cfg),
                image: showsIcon(for: "copyEscapedPath", in: cfg) ? MenuIconFactory.copyEscapedIcon() : nil,
                request: ActionRequest(action: "copyEscapedPath", targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
            )
            entriesByID["copyEscapedPath"] = BuiltMenuEntry(id: "copyEscapedPath", item: item)
        }

        if enabledSet.contains("copyFilename"), (hasItems || currentDirPath != nil) {
            let item = makeActionItem(
                title: text("copyFilename", in: cfg),
                image: showsIcon(for: "copyFilename", in: cfg) ? MenuIconFactory.copyFilenameIcon() : nil,
                request: ActionRequest(action: "copyFilename", targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
            )
            entriesByID["copyFilename"] = BuiltMenuEntry(id: "copyFilename", item: item)
        }

        if enabledSet.contains("copyChecksum"),
           selectedURLs.count == 1,
           let single = selectedURLs.first,
           !isDirectoryURL(single) {
            let showIcon = showsIcon(for: "copyChecksum", in: cfg)
            let root = NSMenuItem(title: text("copyChecksum", in: cfg), action: nil, keyEquivalent: "")
            if showIcon { root.image = MenuIconFactory.checksumIcon() }
            let sub = NSMenu(title: root.title)
            for (labelKey, algo) in [("copySHA256", "sha256"), ("copyMD5", "md5"), ("copySHA1", "sha1"), ("copySHA512", "sha512")] {
                sub.addItem(makeActionItem(
                    title: text(labelKey, in: cfg),
                    image: showIcon ? MenuIconFactory.checksumIcon() : nil,
                    request: ActionRequest(action: "copyChecksum", targetPath: currentDirPath, itemPaths: [single.path], argument: algo)
                ))
            }
            sub.addItem(makeActionItem(
                title: text("fileInfo", in: cfg),
                image: showIcon ? MenuIconFactory.fileInfoIcon() : nil,
                request: ActionRequest(action: "fileInfo", targetPath: currentDirPath, itemPaths: [single.path], argument: nil)
            ))
            root.submenu = sub
            entriesByID["copyChecksum"] = BuiltMenuEntry(id: "copyChecksum", item: root)
        }

        // 10B. 从剪贴板新建文件
        if enabledSet.contains("clipboardTools"),
           menuKind != .contextualMenuForSidebar,
           let dirPath = currentDirPath {
            let item = makeActionItem(
                title: text("createFromClipboard", in: cfg),
                image: showsIcon(for: "clipboardTools", in: cfg) ? MenuIconFactory.clipboardFileIcon() : nil,
                request: ActionRequest(action: "createFromClipboard", targetPath: dirPath, itemPaths: [], argument: nil)
            )
            entriesByID["clipboardTools"] = BuiltMenuEntry(id: "clipboardTools", item: item)
        }

        // 10C. 发送到（移动）与复制到（常用目录 + 自选目录）
        if enabledSet.contains("sendTo"), hasItems {
            entriesByID["sendTo"] = buildTransferEntry(
                id: "sendTo",
                isCopy: false,
                cfg: cfg,
                currentDirPath: currentDirPath,
                itemPaths: itemPaths
            )
        }

        if enabledSet.contains("copyTo"), hasItems {
            entriesByID["copyTo"] = buildTransferEntry(
                id: "copyTo",
                isCopy: true,
                cfg: cfg,
                currentDirPath: currentDirPath,
                itemPaths: itemPaths
            )
        }

        // 10D. 文件与目录整理（根据文件名新建文件夹 / 解散文件夹 / 桌面快捷方式 / 授予读写权限）
        if enabledSet.contains("folderOps"), hasItems {
            entriesByID["folderOps"] = buildFolderOpsEntry(
                cfg: cfg,
                currentDirPath: currentDirPath,
                selectedURLs: selectedURLs,
                itemPaths: itemPaths
            )
        }

        // 10E. 压缩与解压（纯净 ZIP / 加密 ZIP / TAR.GZ / 解压到当前目录或同名文件夹）
        if enabledSet.contains("archiveTools"), hasItems {
            entriesByID["archiveTools"] = buildArchiveToolsEntry(
                cfg: cfg,
                currentDirPath: currentDirPath,
                selectedURLs: selectedURLs,
                itemPaths: itemPaths
            )
        }

        // 10F. 自定义文件夹图标（右键直达彩色 / 分类 / AI / 自选图 / 还原默认）
        if enabledSet.contains("folderIcon") {
            if let entry = buildFolderIconEntry(
                cfg: cfg,
                currentDirPath: currentDirPath,
                selectedURLs: selectedURLs
            ) {
                entriesByID["folderIcon"] = entry
            }
        }

        // 10G. 文件详情与哈希校验浮窗 / 隔空投送 / 二维码生成
        if enabledSet.contains("fileInfo"),
           (selectedURLs.count == 1 || (selectedURLs.isEmpty && currentDirPath != nil)) {
            let targetPaths = selectedURLs.count == 1 ? [selectedURLs[0].path] : (currentDirPath.map { [$0] } ?? [])
            if !targetPaths.isEmpty {
                let item = makeActionItem(
                    title: text("fileInfo", in: cfg),
                    image: showsIcon(for: "fileInfo", in: cfg) ? MenuIconFactory.fileInfoIcon() : nil,
                    request: ActionRequest(action: "fileInfo", targetPath: currentDirPath, itemPaths: targetPaths, argument: nil)
                )
                entriesByID["fileInfo"] = BuiltMenuEntry(id: "fileInfo", item: item)
            }
        }

        if enabledSet.contains("airDrop"), hasItems {
            let item = makeActionItem(
                title: text("airDrop", in: cfg),
                image: showsIcon(for: "airDrop", in: cfg) ? MenuIconFactory.airDropIcon() : nil,
                request: ActionRequest(action: "airDrop", targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
            )
            entriesByID["airDrop"] = BuiltMenuEntry(id: "airDrop", item: item)
        }

        if enabledSet.contains("qrCode"), (hasItems || currentDirPath != nil) {
            let item = makeActionItem(
                title: text("qrCode", in: cfg),
                image: showsIcon(for: "qrCode", in: cfg) ? MenuIconFactory.qrCodeIcon() : nil,
                request: ActionRequest(action: "qrCode", targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
            )
            entriesByID["qrCode"] = BuiltMenuEntry(id: "qrCode", item: item)
        }

        // 11. Windows 式剪切 / 粘贴到这里
        if enabledSet.contains("cutPaste") {
            let showIcon = showsIcon(for: "cutPaste", in: cfg)
            var cutPasteItems: [NSMenuItem] = []
            if hasItems {
                cutPasteItems.append(makeActionItem(
                    title: text("cutItems", in: cfg),
                    image: showIcon ? MenuIconFactory.cutIcon() : nil,
                    request: ActionRequest(action: "cutItems", targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
                ))
            }
            if cfg.cutItemCount > 0, let dirPath = currentDirPath {
                let pasteTitle = String(format: text("pasteItems", in: cfg), cfg.cutItemCount)
                cutPasteItems.append(makeActionItem(
                    title: pasteTitle,
                    image: showIcon ? MenuIconFactory.pasteIcon() : nil,
                    request: ActionRequest(action: "pasteCutItems", targetPath: dirPath, itemPaths: [], argument: nil)
                ))
            }
            if !cutPasteItems.isEmpty {
                entriesByID["cutPaste"] = BuiltMenuEntry(id: "cutPaste", items: cutPasteItems)
            }
        }

        // 12. 智能情境工具（App / 文件夹 / IPA / 图片 / 脚本 / 压缩包）
        if enabledSet.contains("smartContextTools") {
            let showIcon = showsIcon(for: "smartContextTools", in: cfg)
            let smartItems = buildSmartContextItems(
                cfg: cfg,
                currentDirPath: currentDirPath,
                selectedURLs: selectedURLs,
                itemPaths: itemPaths
            )
            if smartItems.count == 1, let single = smartItems.first {
                entriesByID["smartContextTools"] = BuiltMenuEntry(id: "smartContextTools", compactItem: single, expandedItems: [single])
            } else if smartItems.count > 1 {
                let root = NSMenuItem(title: text("smartTools", in: cfg), action: nil, keyEquivalent: "")
                if showIcon { root.image = MenuIconFactory.smartToolsIcon() }
                let sub = NSMenu(title: root.title)
                for item in smartItems { sub.addItem(item) }
                root.submenu = sub
                // 保持与 compact 一致，同时允许平铺展开
                let expandedCopy = buildSmartContextItems(
                    cfg: cfg,
                    currentDirPath: currentDirPath,
                    selectedURLs: selectedURLs,
                    itemPaths: itemPaths
                )
                entriesByID["smartContextTools"] = BuiltMenuEntry(id: "smartContextTools", compactItem: root, expandedItems: expandedCopy)
            }
        }

        // 13. 隐藏/显示单项、全局切换隐藏文件、清理 .DS_Store、彻底删除
        if enabledSet.contains("toggleFileHidden"), hasItems {
            let firstHidden = (try? selectedURLs.first?.resourceValues(forKeys: [.isHiddenKey]).isHidden) ?? false
            let title = firstHidden ? text("unhideFile", in: cfg) : text("hideFile", in: cfg)
            let arg = firstHidden ? "unhide" : "hide"
            let item = makeActionItem(
                title: title,
                image: showsIcon(for: "toggleFileHidden", in: cfg) ? MenuIconFactory.hideIcon(unhide: firstHidden) : nil,
                request: ActionRequest(action: "toggleFileHidden", targetPath: currentDirPath, itemPaths: itemPaths, argument: arg)
            )
            entriesByID["toggleFileHidden"] = BuiltMenuEntry(id: "toggleFileHidden", item: item)
        }

        if enabledSet.contains("toggleSystemHidden") {
            let item = makeActionItem(
                title: text("toggleSystemHidden", in: cfg),
                image: showsIcon(for: "toggleSystemHidden", in: cfg) ? MenuIconFactory.systemHiddenIcon() : nil,
                request: ActionRequest(action: "toggleSystemHidden", targetPath: currentDirPath, itemPaths: [], argument: nil)
            )
            entriesByID["toggleSystemHidden"] = BuiltMenuEntry(id: "toggleSystemHidden", item: item)
        }

        if enabledSet.contains("cleanDSStore"), let dirPath = currentDirPath {
            let item = makeActionItem(
                title: text("cleanDSStore", in: cfg),
                image: showsIcon(for: "cleanDSStore", in: cfg) ? MenuIconFactory.cleanDSStoreIcon() : nil,
                request: ActionRequest(action: "cleanDSStore", targetPath: dirPath, itemPaths: [], argument: nil)
            )
            entriesByID["cleanDSStore"] = BuiltMenuEntry(id: "cleanDSStore", item: item)
        }

        if enabledSet.contains("permanentDelete"), hasItems {
            let item = makeActionItem(
                title: text("permanentDelete", in: cfg),
                image: showsIcon(for: "permanentDelete", in: cfg) ? MenuIconFactory.permanentDeleteIcon() : nil,
                request: ActionRequest(action: "permanentDelete", targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
            )
            entriesByID["permanentDelete"] = BuiltMenuEntry(id: "permanentDelete", item: item)
        }

        // 按配置顺序输出（自动补全未在 actionOrder 中出现的项）
        var ordered: [BuiltMenuEntry] = []
        var emitted = Set<String>()
        let orderSource = cfg.actionOrder.isEmpty ? PushPayload.defaultActionOrder : cfg.actionOrder
        for id in orderSource {
            if let entry = entriesByID[id], emitted.insert(id).inserted {
                ordered.append(entry)
            }
        }
        for id in PushPayload.defaultActionOrder {
            if let entry = entriesByID[id], emitted.insert(id).inserted {
                ordered.append(entry)
            }
        }
        return ordered
    }

    // MARK: - 逆向工具 / DEB / DYLIB 专属菜单构造器

    private static let disassemblerExtensions: Set<String> = [
        "dylib", "framework", "o", "a", "so", "elf", "exe", "dll",
        "idb", "i64", "hop", "bndb", "macho", "bin", "kext", "bundle", "appex", "xpc"
    ]

    private func isBinaryTarget(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if Self.disassemblerExtensions.contains(ext) { return true }
        if ext.isEmpty && !isDirectoryURL(url) { return true }
        return false
    }

    private func isDebPackageFolder(_ url: URL) -> Bool {
        guard isDirectoryURL(url) else { return false }
        var isDir: ObjCBool = false
        let control = url.appendingPathComponent("DEBIAN/control").path
        return FileManager.default.fileExists(atPath: control, isDirectory: &isDir) && !isDir.boolValue
    }

    private func buildDisassemblerEntry(
        cfg: PushPayload,
        currentDirPath: String?,
        selectedURLs: [URL]
    ) -> BuiltMenuEntry? {
        let binaryPaths = selectedURLs.filter(isBinaryTarget).map(\.path)
        guard !binaryPaths.isEmpty else { return nil }
        let showIcon = showsIcon(for: "openDisassembler", in: cfg)

        func makeRows() -> [NSMenuItem] {
            cfg.disassemblers.map { app in
                let title = String(format: text("openDisassemblerIn", in: cfg), app.name)
                return makeActionItem(
                    title: title,
                    image: showIcon ? MenuIconFactory.realAppIcon(atPath: app.path, fallbackSymbol: "cpu") : nil,
                    request: ActionRequest(action: "openDisassembler", targetPath: currentDirPath, itemPaths: binaryPaths, argument: app.path)
                )
            }
        }

        if cfg.disassemblers.count == 1, let single = makeRows().first {
            return BuiltMenuEntry(id: "openDisassembler", compactItem: single, expandedItems: [single])
        }

        let compact = NSMenuItem(title: text("openDisassembler", in: cfg), action: nil, keyEquivalent: "")
        if showIcon, let first = cfg.disassemblers.first {
            compact.image = MenuIconFactory.realAppIcon(atPath: first.path, fallbackSymbol: "cpu")
        }
        let sub = NSMenu(title: compact.title)
        for app in cfg.disassemblers {
            let row = makeActionItem(
                title: app.name,
                image: showIcon ? MenuIconFactory.realAppIcon(atPath: app.path, fallbackSymbol: "cpu") : nil,
                request: ActionRequest(action: "openDisassembler", targetPath: currentDirPath, itemPaths: binaryPaths, argument: app.path)
            )
            sub.addItem(row)
        }
        compact.submenu = sub

        // 1~4 个逆向工具直接平铺（例如同时装了 IDA + Hopper 时一键直达）；超过 4 个保留紧凑子菜单防刷屏
        let expanded = cfg.disassemblers.count <= 4 ? makeRows() : [compact]
        return BuiltMenuEntry(id: "openDisassembler", compactItem: compact, expandedItems: expanded)
    }

    private func buildDebToolsEntry(
        cfg: PushPayload,
        currentDirPath: String?,
        selectedURLs: [URL]
    ) -> BuiltMenuEntry? {
        let showIcon = showsIcon(for: "debTools", in: cfg)
        let orangeTop = NSColor(srgbRed: 0.98, green: 0.56, blue: 0.16, alpha: 1)
        let orangeBot = NSColor(srgbRed: 0.88, green: 0.36, blue: 0.08, alpha: 1)
        let blueTop = NSColor(srgbRed: 0.24, green: 0.62, blue: 0.98, alpha: 1)
        let blueBot = NSColor(srgbRed: 0.14, green: 0.40, blue: 0.90, alpha: 1)
        let greenTop = NSColor(srgbRed: 0.20, green: 0.78, blue: 0.48, alpha: 1)
        let greenBot = NSColor(srgbRed: 0.10, green: 0.60, blue: 0.34, alpha: 1)
        let purpleTop = NSColor(srgbRed: 0.66, green: 0.36, blue: 0.96, alpha: 1)
        let purpleBot = NSColor(srgbRed: 0.44, green: 0.22, blue: 0.86, alpha: 1)
        let tealTop = NSColor(srgbRed: 0.14, green: 0.74, blue: 0.76, alpha: 1)
        let tealBot = NSColor(srgbRed: 0.06, green: 0.54, blue: 0.62, alpha: 1)

        // 情况 A：选中了一个或多个 .deb 包
        let debURLs = selectedURLs.filter { $0.pathExtension.lowercased() == "deb" }
        if !debURLs.isEmpty {
            let debPaths = debURLs.map(\.path)
            let firstDeb = debPaths[0]

            func makeDebItems() -> [NSMenuItem] {
                [
                    makeActionItem(
                        title: text("debExtractDylibs", in: cfg),
                        image: showIcon ? MenuIconFactory.coloredActionIcon(key: "debDylib", symbol: "tray.and.arrow.down.fill", top: blueTop, bottom: blueBot) : nil,
                        request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: debPaths, argument: "debExtractDylibs")
                    ),
                    makeActionItem(
                        title: text("debExtractPayloads", in: cfg),
                        image: showIcon ? MenuIconFactory.coloredActionIcon(key: "debPayloads", symbol: "folder.badge.plus", top: greenTop, bottom: greenBot) : nil,
                        request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: debPaths, argument: "debExtractPayloads")
                    ),
                    makeActionItem(
                        title: text("debExtractFull", in: cfg),
                        image: showIcon ? MenuIconFactory.coloredActionIcon(key: "debFull", symbol: "archivebox.fill", top: tealTop, bottom: tealBot) : nil,
                        request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: debPaths, argument: "debExtractFull")
                    ),
                    makeActionItem(
                        title: text("inspectDEB", in: cfg),
                        image: showIcon ? MenuIconFactory.coloredActionIcon(key: "deb", symbol: "shippingbox.fill", top: orangeTop, bottom: orangeBot) : nil,
                        request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [firstDeb], argument: "inspectDEB")
                    ),
                    makeActionItem(
                        title: text("debConvertLayout", in: cfg),
                        image: showIcon ? MenuIconFactory.coloredActionIcon(key: "debConv", symbol: "arrow.triangle.2.circlepath", top: purpleTop, bottom: purpleBot) : nil,
                        request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [firstDeb], argument: "debConvertLayout")
                    )
                ]
            }

            let compact = NSMenuItem(title: text("debTools", in: cfg), action: nil, keyEquivalent: "")
            if showIcon {
                compact.image = MenuIconFactory.coloredActionIcon(key: "debRoot", symbol: "shippingbox.fill", top: orangeTop, bottom: orangeBot)
            }
            let sub = NSMenu(title: compact.title)
            for item in makeDebItems() { sub.addItem(item) }
            compact.submenu = sub
            return BuiltMenuEntry(id: "debTools", compactItem: compact, expandedItems: makeDebItems())
        }

        // 情况 B：选中了含 DEBIAN/control 的目录，或在该目录空白处右键
        let repackFolder: URL? = {
            if selectedURLs.count == 1, let single = selectedURLs.first, isDebPackageFolder(single) {
                return single
            }
            if selectedURLs.isEmpty, let dirPath = currentDirPath {
                let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
                if isDebPackageFolder(dirURL) {
                    return dirURL
                }
            }
            return nil
        }()

        if let folder = repackFolder {
            func makeRepackItems() -> [NSMenuItem] {
                [
                    makeActionItem(
                        title: text("debRepackFolder", in: cfg),
                        image: showIcon ? MenuIconFactory.coloredActionIcon(key: "debRepack", symbol: "shippingbox.fill", top: orangeTop, bottom: orangeBot) : nil,
                        request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [folder.path], argument: "debRepackFolder")
                    ),
                    makeActionItem(
                        title: text("debRepackInApp", in: cfg),
                        image: showIcon ? MenuIconFactory.coloredActionIcon(key: "debRepackApp", symbol: "wrench.and.screwdriver.fill", top: blueTop, bottom: blueBot) : nil,
                        request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [folder.path], argument: "debRepackInApp")
                    )
                ]
            }

            let compact = NSMenuItem(title: text("debTools", in: cfg), action: nil, keyEquivalent: "")
            if showIcon {
                compact.image = MenuIconFactory.coloredActionIcon(key: "debRoot", symbol: "shippingbox.fill", top: orangeTop, bottom: orangeBot)
            }
            let sub = NSMenu(title: compact.title)
            for item in makeRepackItems() { sub.addItem(item) }
            compact.submenu = sub
            return BuiltMenuEntry(id: "debTools", compactItem: compact, expandedItems: makeRepackItems())
        }

        return nil
    }

    private func buildDylibToolsEntry(
        cfg: PushPayload,
        currentDirPath: String?,
        selectedURLs: [URL]
    ) -> BuiltMenuEntry? {
        guard !selectedURLs.isEmpty else { return nil }
        let showIcon = showsIcon(for: "dylibTools", in: cfg)

        let dylibURLs = selectedURLs.filter { $0.pathExtension.lowercased() == "dylib" }
        let packableURLs = selectedURLs.filter {
            ["dylib", "framework", "bundle", "plist"].contains($0.pathExtension.lowercased())
        }
        let otherBinaryURLs = selectedURLs.filter { url in
            let ext = url.pathExtension.lowercased()
            if ext == "dylib" { return false }
            return ["framework", "o", "a", "macho"].contains(ext) || (ext.isEmpty && !isDirectoryURL(url))
        }

        guard !dylibURLs.isEmpty || !otherBinaryURLs.isEmpty else { return nil }

        let orangeTop = NSColor(srgbRed: 0.98, green: 0.56, blue: 0.16, alpha: 1)
        let orangeBot = NSColor(srgbRed: 0.88, green: 0.36, blue: 0.08, alpha: 1)
        let blueTop = NSColor(srgbRed: 0.24, green: 0.62, blue: 0.98, alpha: 1)
        let blueBot = NSColor(srgbRed: 0.14, green: 0.40, blue: 0.90, alpha: 1)
        let greenTop = NSColor(srgbRed: 0.20, green: 0.78, blue: 0.48, alpha: 1)
        let greenBot = NSColor(srgbRed: 0.10, green: 0.60, blue: 0.34, alpha: 1)
        let purpleTop = NSColor(srgbRed: 0.66, green: 0.36, blue: 0.96, alpha: 1)
        let purpleBot = NSColor(srgbRed: 0.44, green: 0.22, blue: 0.86, alpha: 1)

        let binaryPaths = (dylibURLs + otherBinaryURLs).map(\.path)
        let firstBinary = binaryPaths[0]

        func makeItems() -> [NSMenuItem] {
            var items: [NSMenuItem] = []
            if let firstDylib = dylibURLs.first {
                items.append(makeActionItem(
                    title: text("inspectDylib", in: cfg),
                    image: showIcon ? MenuIconFactory.coloredActionIcon(key: "dylib", symbol: "link", top: orangeTop, bottom: orangeBot) : nil,
                    request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [firstDylib.path], argument: "inspectDylib")
                ))
            }
            if !dylibURLs.isEmpty || packableURLs.contains(where: { $0.pathExtension.lowercased() == "framework" }) {
                let packPaths = packableURLs.isEmpty ? binaryPaths : packableURLs.map(\.path)
                items.append(makeActionItem(
                    title: text("packDylibAsDeb", in: cfg),
                    image: showIcon ? MenuIconFactory.coloredActionIcon(key: "packDeb", symbol: "shippingbox.fill", top: blueTop, bottom: blueBot) : nil,
                    request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: packPaths, argument: "packDylibAsDeb")
                ))
            }
            items.append(makeActionItem(
                title: text("adhocResign", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "resign", symbol: "checkmark.seal.fill", top: greenTop, bottom: greenBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: binaryPaths, argument: "adhocResign")
            ))
            items.append(makeActionItem(
                title: text("inspectMachO", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "macho", symbol: "cpu.fill", top: purpleTop, bottom: purpleBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [firstBinary], argument: "inspectMachO")
            ))
            return items
        }

        let compact = NSMenuItem(title: text("dylibTools", in: cfg), action: nil, keyEquivalent: "")
        if showIcon {
            compact.image = MenuIconFactory.coloredActionIcon(key: "dylibRoot", symbol: "link", top: orangeTop, bottom: orangeBot)
        }
        let sub = NSMenu(title: compact.title)
        for item in makeItems() { sub.addItem(item) }
        compact.submenu = sub
        return BuiltMenuEntry(id: "dylibTools", compactItem: compact, expandedItems: makeItems())
    }

    private func displayTemplateLabel(_ tpl: PushTemplate) -> String {
        switch tpl.ext.lowercased() {
        case "txt": return "TXT"
        case "rtf": return "RTF"
        case "docx": return "Word"
        case "xlsx": return "Excel"
        case "pptx": return "PowerPoint"
        case "md": return "Markdown"
        case "json": return "JSON"
        case "xml": return "XML"
        case "yaml": return "YAML"
        case "sh": return "Shell (.sh)"
        case "py": return "Python (.py)"
        case "swift": return "Swift (.swift)"
        case "html": return "HTML"
        case "css": return "CSS"
        case "js": return "JavaScript"
        case "ts": return "TypeScript"
        case "csv": return "CSV"
        case "svg": return "SVG"
        case "sql": return "SQL"
        case "plist": return "Property List (.plist)"
        case "ini": return "INI / Config"
        case "env": return ".env"
        case "dockerfile": return "Dockerfile"
        case "mk": return "Makefile"
        default:
            return tpl.ext.isEmpty ? tpl.title : "\(tpl.title) (.\(tpl.ext))"
        }
    }

    // MARK: - 超级右键扩展分组构造器（发送/复制、目录整理、压缩解压、文件夹换标）

    private func buildTransferEntry(
        id: String,
        isCopy: Bool,
        cfg: PushPayload,
        currentDirPath: String?,
        itemPaths: [String]
    ) -> BuiltMenuEntry {
        let showIcon = showsIcon(for: id, in: cfg)
        let title = text(isCopy ? "copyTo" : "sendTo", in: cfg)
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if showIcon {
            root.image = isCopy ? MenuIconFactory.copyToIcon() : MenuIconFactory.sendToIcon()
        }
        let sub = NSMenu(title: title)
        let directAction = isCopy ? "copyTo" : "sendTo"
        let promptAction = isCopy ? "copyToPrompt" : "sendToPrompt"

        for pin in cfg.pinnedFolders {
            let row = makeActionItem(
                title: pin.name,
                image: showIcon ? MenuIconFactory.realFolderIcon(atPath: pin.path) : nil,
                request: ActionRequest(action: directAction, targetPath: currentDirPath, itemPaths: itemPaths, argument: pin.path)
            )
            row.toolTip = pin.path
            sub.addItem(row)
        }
        sub.addItem(makeActionItem(
            title: text("chooseFolder", in: cfg),
            image: showIcon ? MenuIconFactory.pinnedFoldersIcon() : nil,
            request: ActionRequest(action: promptAction, targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
        ))
        root.submenu = sub
        return BuiltMenuEntry(id: id, item: root)
    }

    private func buildFolderOpsEntry(
        cfg: PushPayload,
        currentDirPath: String?,
        selectedURLs: [URL],
        itemPaths: [String]
    ) -> BuiltMenuEntry {
        let showIcon = showsIcon(for: "folderOps", in: cfg)
        let blueTop = NSColor(srgbRed: 0.24, green: 0.62, blue: 0.98, alpha: 1)
        let blueBot = NSColor(srgbRed: 0.14, green: 0.40, blue: 0.90, alpha: 1)
        let orangeTop = NSColor(srgbRed: 0.98, green: 0.56, blue: 0.16, alpha: 1)
        let orangeBot = NSColor(srgbRed: 0.88, green: 0.36, blue: 0.08, alpha: 1)
        let greenTop = NSColor(srgbRed: 0.20, green: 0.78, blue: 0.48, alpha: 1)
        let greenBot = NSColor(srgbRed: 0.10, green: 0.60, blue: 0.34, alpha: 1)
        let purpleTop = NSColor(srgbRed: 0.66, green: 0.36, blue: 0.96, alpha: 1)
        let purpleBot = NSColor(srgbRed: 0.44, green: 0.22, blue: 0.86, alpha: 1)

        let root = NSMenuItem(title: text("folderOps", in: cfg), action: nil, keyEquivalent: "")
        if showIcon { root.image = MenuIconFactory.folderOpsIcon() }
        let sub = NSMenu(title: root.title)

        sub.addItem(makeActionItem(
            title: text("folderFromSelection", in: cfg),
            image: showIcon ? MenuIconFactory.coloredActionIcon(key: "mkFolderSel", symbol: "folder.badge.plus", top: blueTop, bottom: blueBot) : nil,
            request: ActionRequest(action: "folderFromSelection", targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
        ))

        let plainFolders = selectedURLs.filter { isDirectoryURL($0) }.map(\.path)
        if !plainFolders.isEmpty {
            sub.addItem(makeActionItem(
                title: text("dissolveFolder", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "dissolve", symbol: "arrow.up.right.and.arrow.down.left.rectangle", top: orangeTop, bottom: orangeBot) : nil,
                request: ActionRequest(action: "dissolveFolder", targetPath: currentDirPath, itemPaths: plainFolders, argument: nil)
            ))
        }

        sub.addItem(makeActionItem(
            title: text("createDesktopAlias", in: cfg),
            image: showIcon ? MenuIconFactory.coloredActionIcon(key: "alias", symbol: "arrowshape.turn.up.right.fill", top: purpleTop, bottom: purpleBot) : nil,
            request: ActionRequest(action: "createDesktopAlias", targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
        ))

        sub.addItem(makeActionItem(
            title: text("grantWritePermission", in: cfg),
            image: showIcon ? MenuIconFactory.coloredActionIcon(key: "chmodRW", symbol: "lock.open.fill", top: greenTop, bottom: greenBot) : nil,
            request: ActionRequest(action: "grantWritePermission", targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
        ))

        root.submenu = sub
        return BuiltMenuEntry(id: "folderOps", item: root)
    }

    private func isArchiveFileURL(_ url: URL) -> Bool {
        guard !isDirectoryURL(url) else { return false }
        let name = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        if ["deb", "ipa", "docx", "xlsx", "pptx"].contains(ext) { return false }
        let compound = [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst"]
        if compound.contains(where: { name.hasSuffix($0) }) { return true }
        return ["zip", "tar", "tgz", "tbz2", "txz", "7z", "rar", "gz"].contains(ext)
    }

    private func buildArchiveToolsEntry(
        cfg: PushPayload,
        currentDirPath: String?,
        selectedURLs: [URL],
        itemPaths: [String]
    ) -> BuiltMenuEntry {
        let showIcon = showsIcon(for: "archiveTools", in: cfg)
        let orangeTop = NSColor(srgbRed: 0.94, green: 0.60, blue: 0.18, alpha: 1)
        let orangeBot = NSColor(srgbRed: 0.78, green: 0.40, blue: 0.10, alpha: 1)
        let blueTop = NSColor(srgbRed: 0.24, green: 0.62, blue: 0.98, alpha: 1)
        let blueBot = NSColor(srgbRed: 0.14, green: 0.40, blue: 0.90, alpha: 1)
        let greenTop = NSColor(srgbRed: 0.20, green: 0.78, blue: 0.48, alpha: 1)
        let greenBot = NSColor(srgbRed: 0.10, green: 0.60, blue: 0.34, alpha: 1)
        let purpleTop = NSColor(srgbRed: 0.66, green: 0.36, blue: 0.96, alpha: 1)
        let purpleBot = NSColor(srgbRed: 0.44, green: 0.22, blue: 0.86, alpha: 1)

        let archivePaths = selectedURLs.filter(isArchiveFileURL).map(\.path)
        let root = NSMenuItem(title: text("archiveTools", in: cfg), action: nil, keyEquivalent: "")
        if showIcon { root.image = MenuIconFactory.archiveIcon() }
        let sub = NSMenu(title: root.title)

        if !archivePaths.isEmpty {
            sub.addItem(makeActionItem(
                title: text("extractToFolder", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "unarchDir", symbol: "folder.badge.plus", top: greenTop, bottom: greenBot) : nil,
                request: ActionRequest(action: "extractToFolder", targetPath: currentDirPath, itemPaths: archivePaths, argument: nil)
            ))
            sub.addItem(makeActionItem(
                title: text("extractHere", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "unarchHere", symbol: "tray.and.arrow.up.fill", top: blueTop, bottom: blueBot) : nil,
                request: ActionRequest(action: "extractHere", targetPath: currentDirPath, itemPaths: archivePaths, argument: nil)
            ))
        }

        sub.addItem(makeActionItem(
            title: text("compressZip", in: cfg),
            image: showIcon ? MenuIconFactory.coloredActionIcon(key: "zipClean", symbol: "archivebox.fill", top: orangeTop, bottom: orangeBot) : nil,
            request: ActionRequest(action: "compressZip", targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
        ))
        sub.addItem(makeActionItem(
            title: text("compressEncryptedZip", in: cfg),
            image: showIcon ? MenuIconFactory.coloredActionIcon(key: "zipEnc", symbol: "lock.doc.fill", top: purpleTop, bottom: purpleBot) : nil,
            request: ActionRequest(action: "compressEncryptedZipPrompt", targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
        ))
        sub.addItem(makeActionItem(
            title: text("compressTarGz", in: cfg),
            image: showIcon ? MenuIconFactory.coloredActionIcon(key: "tarGz", symbol: "shippingbox.fill", top: blueTop, bottom: blueBot) : nil,
            request: ActionRequest(action: "compressTarGz", targetPath: currentDirPath, itemPaths: itemPaths, argument: nil)
        ))

        root.submenu = sub
        return BuiltMenuEntry(id: "archiveTools", item: root)
    }

    private func buildFolderIconEntry(
        cfg: PushPayload,
        currentDirPath: String?,
        selectedURLs: [URL]
    ) -> BuiltMenuEntry? {
        let showIcon = showsIcon(for: "folderIcon", in: cfg)
        let targetPaths: [String]
        if !selectedURLs.isEmpty {
            let folderPaths = selectedURLs.filter { isDirectoryURL($0) }.map(\.path)
            guard !folderPaths.isEmpty else { return nil }
            targetPaths = folderPaths
        } else if let dirPath = currentDirPath {
            targetPaths = [dirPath]
        } else {
            return nil
        }

        let root = NSMenuItem(title: text("folderIcon", in: cfg), action: nil, keyEquivalent: "")
        if showIcon { root.image = MenuIconFactory.folderIconRoot() }
        let sub = NSMenu(title: root.title)

        let colors = cfg.quickFolderIcons.filter { $0.category == "color" }
        let types = cfg.quickFolderIcons.filter { $0.category == "type" }
        let styles = cfg.quickFolderIcons.filter { $0.category == "style" }

        func addPresetGroup(titleKey: String, items: [PushFolderIcon], symbol: String, top: NSColor, bottom: NSColor) {
            guard !items.isEmpty else { return }
            let groupItem = NSMenuItem(title: text(titleKey, in: cfg), action: nil, keyEquivalent: "")
            if showIcon {
                groupItem.image = MenuIconFactory.coloredActionIcon(key: "fi.\(titleKey)", symbol: symbol, top: top, bottom: bottom)
            }
            let groupMenu = NSMenu(title: groupItem.title)
            for opt in items {
                let row = makeActionItem(
                    title: opt.title,
                    image: showIcon ? MenuIconFactory.folderSwatchIcon(id: opt.id, red: opt.red, green: opt.green, blue: opt.blue, symbol: opt.symbolName) : nil,
                    request: ActionRequest(action: "applyFolderIcon", targetPath: currentDirPath, itemPaths: targetPaths, argument: opt.id)
                )
                groupMenu.addItem(row)
            }
            groupItem.submenu = groupMenu
            sub.addItem(groupItem)
        }

        addPresetGroup(
            titleKey: "folderIconColors",
            items: colors,
            symbol: "paintpalette.fill",
            top: NSColor(srgbRed: 0.96, green: 0.42, blue: 0.46, alpha: 1),
            bottom: NSColor(srgbRed: 0.84, green: 0.24, blue: 0.36, alpha: 1)
        )
        addPresetGroup(
            titleKey: "folderIconTypes",
            items: types,
            symbol: "folder.fill",
            top: NSColor(srgbRed: 0.24, green: 0.62, blue: 0.98, alpha: 1),
            bottom: NSColor(srgbRed: 0.14, green: 0.40, blue: 0.90, alpha: 1)
        )
        addPresetGroup(
            titleKey: "folderIconStyles",
            items: styles,
            symbol: "sparkles",
            top: NSColor(srgbRed: 0.66, green: 0.36, blue: 0.96, alpha: 1),
            bottom: NSColor(srgbRed: 0.44, green: 0.22, blue: 0.86, alpha: 1)
        )

        sub.addItem(makeActionItem(
            title: text("folderIconChooseImage", in: cfg),
            image: showIcon ? MenuIconFactory.coloredActionIcon(key: "fi.img", symbol: "photo.fill", top: NSColor(srgbRed: 0.20, green: 0.78, blue: 0.48, alpha: 1), bottom: NSColor(srgbRed: 0.10, green: 0.60, blue: 0.34, alpha: 1)) : nil,
            request: ActionRequest(action: "folderIconChooseImage", targetPath: currentDirPath, itemPaths: targetPaths, argument: nil)
        ))
        sub.addItem(makeActionItem(
            title: text("folderIconMoreInApp", in: cfg),
            image: showIcon ? MenuIconFactory.appBrandIcon() : nil,
            request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [targetPaths[0]], argument: "customizeIcon")
        ))
        sub.addItem(makeActionItem(
            title: text("folderIconRestore", in: cfg),
            image: showIcon ? MenuIconFactory.coloredActionIcon(key: "fi.reset", symbol: "arrow.uturn.backward", top: NSColor(srgbRed: 0.46, green: 0.50, blue: 0.56, alpha: 1), bottom: NSColor(srgbRed: 0.30, green: 0.34, blue: 0.40, alpha: 1)) : nil,
            request: ActionRequest(action: "restoreFolderIcon", targetPath: currentDirPath, itemPaths: targetPaths, argument: nil)
        ))

        root.submenu = sub
        return BuiltMenuEntry(id: "folderIcon", item: root)
    }

    private func buildSmartContextItems(
        cfg: PushPayload,
        currentDirPath: String?,
        selectedURLs: [URL],
        itemPaths: [String]
    ) -> [NSMenuItem] {
        let showIcon = showsIcon(for: "smartContextTools", in: cfg)
        let orangeTop = NSColor(srgbRed: 0.98, green: 0.56, blue: 0.16, alpha: 1)
        let orangeBot = NSColor(srgbRed: 0.88, green: 0.36, blue: 0.08, alpha: 1)
        let redTop = NSColor(srgbRed: 0.96, green: 0.30, blue: 0.36, alpha: 1)
        let redBot = NSColor(srgbRed: 0.80, green: 0.14, blue: 0.24, alpha: 1)
        let blueTop = NSColor(srgbRed: 0.24, green: 0.62, blue: 0.98, alpha: 1)
        let blueBot = NSColor(srgbRed: 0.14, green: 0.40, blue: 0.90, alpha: 1)
        let purpleTop = NSColor(srgbRed: 0.66, green: 0.36, blue: 0.96, alpha: 1)
        let purpleBot = NSColor(srgbRed: 0.44, green: 0.22, blue: 0.86, alpha: 1)
        let greenTop = NSColor(srgbRed: 0.20, green: 0.78, blue: 0.48, alpha: 1)
        let greenBot = NSColor(srgbRed: 0.10, green: 0.60, blue: 0.34, alpha: 1)
        let darkTop = NSColor(srgbRed: 0.24, green: 0.27, blue: 0.32, alpha: 1)
        let darkBot = NSColor(srgbRed: 0.12, green: 0.14, blue: 0.18, alpha: 1)

        guard let first = selectedURLs.first else {
            guard let dirPath = currentDirPath else { return [] }
            return [
                makeActionItem(
                    title: text("customizeIcon", in: cfg),
                    image: showIcon ? MenuIconFactory.coloredActionIcon(key: "icon", symbol: "paintpalette.fill", top: blueTop, bottom: purpleBot) : nil,
                    request: ActionRequest(action: "smartContext", targetPath: dirPath, itemPaths: [dirPath], argument: "customizeIcon")
                ),
                makeActionItem(
                    title: text("scanDiskSpace", in: cfg),
                    image: showIcon ? MenuIconFactory.coloredActionIcon(key: "disk", symbol: "chart.pie.fill", top: purpleTop, bottom: purpleBot) : nil,
                    request: ActionRequest(action: "smartContext", targetPath: dirPath, itemPaths: [dirPath], argument: "scanDiskSpace")
                )
            ]
        }

        let ext = first.pathExtension.lowercased()
        let isDir = isDirectoryURL(first)
        var items: [NSMenuItem] = []

        if ext == "app" {
            items.append(makeActionItem(
                title: text("repairApp", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "repair", symbol: "bandage.fill", top: orangeTop, bottom: orangeBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [first.path], argument: "repairApp")
            ))
            items.append(makeActionItem(
                title: text("clearQuarantine", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "xattr", symbol: "lock.open.fill", top: greenTop, bottom: greenBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: itemPaths, argument: "clearQuarantine")
            ))
            items.append(makeActionItem(
                title: text("uninstallApp", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "uninst", symbol: "xmark.app.fill", top: redTop, bottom: redBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [first.path], argument: "uninstallApp")
            ))
            items.append(makeActionItem(
                title: text("customizeIcon", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "icon", symbol: "paintpalette.fill", top: blueTop, bottom: purpleBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [first.path], argument: "customizeIcon")
            ))
        } else if isDir {
            items.append(makeActionItem(
                title: text("customizeIcon", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "icon", symbol: "paintpalette.fill", top: blueTop, bottom: purpleBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [first.path], argument: "customizeIcon")
            ))
            items.append(makeActionItem(
                title: text("scanDiskSpace", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "disk", symbol: "chart.pie.fill", top: purpleTop, bottom: purpleBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [first.path], argument: "scanDiskSpace")
            ))
        } else if ext == "ipa" {
            items.append(makeActionItem(
                title: text("inspectIPA", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "ipa", symbol: "syringe.fill", top: redTop, bottom: purpleBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [first.path], argument: "inspectIPA")
            ))
            items.append(makeActionItem(
                title: text("ipaExtractPayloads", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "ipaExtract", symbol: "folder.badge.plus", top: greenTop, bottom: greenBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: itemPaths, argument: "ipaExtractPayloads")
            ))
        } else if ["png", "jpg", "jpeg", "webp", "heic", "heif", "tiff", "tif", "bmp", "gif"].contains(ext) {
            if ext != "png" {
                items.append(makeActionItem(
                    title: text("convertPNG", in: cfg),
                    image: showIcon ? MenuIconFactory.coloredActionIcon(key: "imgPNG", symbol: "photo.fill", top: greenTop, bottom: greenBot) : nil,
                    request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: itemPaths, argument: "convertImagePNG")
                ))
            }
            if ext != "jpg" && ext != "jpeg" {
                items.append(makeActionItem(
                    title: text("convertJPG", in: cfg),
                    image: showIcon ? MenuIconFactory.coloredActionIcon(key: "imgJPG", symbol: "photo.fill", top: blueTop, bottom: blueBot) : nil,
                    request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: itemPaths, argument: "convertImageJPG")
                ))
            }
            if ext != "webp" {
                items.append(makeActionItem(
                    title: text("convertWebP", in: cfg),
                    image: showIcon ? MenuIconFactory.coloredActionIcon(key: "imgWebP", symbol: "photo.badge.arrow.down", top: orangeTop, bottom: orangeBot) : nil,
                    request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: itemPaths, argument: "convertImageWebP")
                ))
            }
            if ext != "heic" && ext != "heif" {
                items.append(makeActionItem(
                    title: text("convertHEIC", in: cfg),
                    image: showIcon ? MenuIconFactory.coloredActionIcon(key: "imgHEIC", symbol: "camera.aperture", top: blueTop, bottom: purpleBot) : nil,
                    request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: itemPaths, argument: "convertImageHEIC")
                ))
            }
            items.append(makeActionItem(
                title: text("convertPDF", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "imgPDF", symbol: "doc.richtext.fill", top: redTop, bottom: redBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: itemPaths, argument: "convertImagePDF")
            ))
            items.append(makeActionItem(
                title: text("convertICNS", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "icns", symbol: "app.badge.fill", top: purpleTop, bottom: purpleBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [first.path], argument: "convertImageICNS")
            ))
            items.append(makeActionItem(
                title: text("convertIconset", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "iconset", symbol: "square.grid.2x2.fill", top: purpleTop, bottom: blueBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [first.path], argument: "convertImageIconset")
            ))
            items.append(makeActionItem(
                title: text("stripImageExif", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "exif", symbol: "hand.raised.fill", top: darkTop, bottom: darkBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: itemPaths, argument: "stripImageExif")
            ))
            items.append(makeActionItem(
                title: text("setDesktopWallpaper", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "wallpaper", symbol: "desktopcomputer", top: greenTop, bottom: blueBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: [first.path], argument: "setDesktopWallpaper")
            ))
        } else if ["sh", "zsh", "bash", "command", "py", "rb", "pl"].contains(ext) {
            items.append(makeActionItem(
                title: text("makeExecutable", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "chmod", symbol: "terminal.fill", top: darkTop, bottom: darkBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: itemPaths, argument: "makeExecutable")
            ))
            items.append(makeActionItem(
                title: text("clearQuarantine", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "xattr", symbol: "lock.open.fill", top: greenTop, bottom: greenBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: itemPaths, argument: "clearQuarantine")
            ))
        } else if ext == "dylib" || ext == "framework" || ext == "o" || ext == "a" || ext.isEmpty || ext == "dmg" || ext == "pkg" || ext == "zip" {
            items.append(makeActionItem(
                title: text("clearQuarantine", in: cfg),
                image: showIcon ? MenuIconFactory.coloredActionIcon(key: "xattr", symbol: "lock.open.fill", top: greenTop, bottom: greenBot) : nil,
                request: ActionRequest(action: "smartContext", targetPath: currentDirPath, itemPaths: itemPaths, argument: "clearQuarantine")
            ))
        }

        return items
    }

    // MARK: - 动作分发

    @objc private func handleMenuAction(_ sender: NSMenuItem) {
        let tag = sender.tag
        stateLock.lock()
        let stored = actionTable[tag]
        stateLock.unlock()

        guard var req = stored else {
            logger.error("Missing action for menu tag=\(tag, privacy: .public) title=\(sender.title, privacy: .public)")
            return
        }

        // 若构造菜单时未拿到路径，点击时再向 FIFinderSyncController 补查一次
        if req.itemPaths.isEmpty && (req.targetPath == nil || req.targetPath?.isEmpty == true) {
            let controller = FIFinderSyncController.default()
            let fallbackItems = (controller.selectedItemURLs() ?? []).map(\.path)
            let fallbackTarget = controller.targetedURL()?.path
            req = ActionRequest(
                action: req.action,
                targetPath: fallbackTarget,
                itemPaths: fallbackItems,
                argument: req.argument
            )
        }

        logger.info("Executing FinderSync action=\(req.action, privacy: .public) target=\(req.targetPath ?? "", privacy: .public) items=\(req.itemPaths.count, privacy: .public)")

        // 剪贴板操作先在扩展内立刻写入（零延迟、主程序关闭也能用）；
        // 若主程序正在运行，同时通知主程序再兜底写入并更新最近操作记录。
        if handleLocalClipboardAction(req) {
            let hostRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: ExtensionIPC.hostBundleID).isEmpty
            if hostRunning {
                dispatchToHost(req, allowColdLaunch: false)
            }
            return
        }

        dispatchToHost(req, allowColdLaunch: true)
    }

    private func handleLocalClipboardAction(_ req: ActionRequest) -> Bool {
        let targets: [String] = !req.itemPaths.isEmpty
            ? req.itemPaths
            : (req.targetPath.map { [$0] } ?? [])

        switch req.action {
        case "copyPath":
            guard !targets.isEmpty else { return false }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(targets.joined(separator: "\n"), forType: .string)
            return true

        case "copyEscapedPath":
            guard !targets.isEmpty else { return false }
            let escaped = targets.map(shellEscapedPath).joined(separator: " ")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(escaped, forType: .string)
            return true

        case "copyFilename":
            guard !targets.isEmpty else { return false }
            let names = targets.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "\n")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(names, forType: .string)
            return true

        default:
            return false
        }
    }

    private func dispatchToHost(_ req: ActionRequest, allowColdLaunch: Bool) {
        let authenticated = ActionRequest(
            action: req.action,
            targetPath: req.targetPath,
            itemPaths: req.itemPaths,
            argument: req.argument,
            authToken: req.authToken ?? currentPayload().authToken
        )
        guard let encoded = authenticated.encodeBase64URL() else { return }

        let hostRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: ExtensionIPC.hostBundleID).isEmpty
        if hostRunning {
            DistributedNotificationCenter.default().postNotificationName(
                ExtensionIPC.actionRequestNotification,
                object: encoded,
                userInfo: nil,
                deliverImmediately: true
            )
            return
        }

        guard allowColdLaunch else { return }

        var components = URLComponents()
        components.scheme = ExtensionIPC.urlScheme
        components.host = ExtensionIPC.urlActionHost
        components.queryItems = [URLQueryItem(name: "p", value: encoded)]
        if let url = components.url, NSWorkspace.shared.open(url) {
            return
        }

        if (req.action == "goParent" || req.action == "goFolder"), let path = req.argument {
            NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    // MARK: - 配置同步与监听范围

    private func registerObservers() {
        let distCenter = DistributedNotificationCenter.default()
        let pushToken = distCenter.addObserver(
            forName: ExtensionIPC.configPushNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self, let encoded = notification.object as? String else { return }
            self.applyConfigPush(encoded)
        }
        observers.append(pushToken)

        let wsCenter = NSWorkspace.shared.notificationCenter
        let mountToken = wsCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] note in
            let volumeURL = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            self?.applyMonitoredDirectories(addedVolume: volumeURL)
            self?.requestConfigFromHost()
        }
        let unmountToken = wsCenter.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] note in
            let volumeURL = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            self?.applyMonitoredDirectories(removedVolume: volumeURL)
        }
        observers.append(contentsOf: [mountToken, unmountToken])
    }

    private func requestConfigFromHost() {
        DistributedNotificationCenter.default().postNotificationName(
            ExtensionIPC.extensionHelloNotification,
            object: Bundle.main.bundleIdentifier,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    private func applyConfigPush(_ base64: String) {
        guard let data = Data(base64Encoded: base64),
              let decoded = try? JSONDecoder().decode(PushPayload.self, from: data)
        else {
            return
        }
        stateLock.lock()
        payload = decoded
        stateLock.unlock()

        if let sanitizedData = try? JSONEncoder().encode(decoded.withoutAuthToken()) {
            UserDefaults.standard.set(
                sanitizedData.base64EncodedString(),
                forKey: ExtensionIPC.cachedPayloadDefaultsKey
            )
        }
        applyMonitoredDirectories()
    }

    private func showsIcon(for actionID: String, in cfg: PushPayload) -> Bool {
        cfg.showIcons && !cfg.hiddenIconActions.contains(actionID)
    }

    private func isExternalVolumeURL(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        guard !path.isEmpty, path != "/", !path.hasPrefix("/System/Volumes/") else {
            return false
        }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
        return !resolved.isEmpty && resolved != "/" && !resolved.hasPrefix("/System/Volumes/")
    }

    private func liveExternalVolumeURLs() -> [URL] {
        guard let mounted = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeIsRootFileSystemKey],
            options: [.skipHiddenVolumes]
        ) else {
            return []
        }
        return mounted.compactMap { url -> URL? in
            let isRoot = (try? url.resourceValues(forKeys: [.volumeIsRootFileSystemKey]).volumeIsRootFileSystem) ?? false
            guard !isRoot, isExternalVolumeURL(url) else { return nil }
            return URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: true)
        }
    }

    private func applyMonitoredDirectories(addedVolume: URL? = nil, removedVolume: URL? = nil) {
        let cfg = currentPayload()
        guard cfg.enabled else {
            FIFinderSyncController.default().directoryURLs = []
            return
        }

        let normalizedRemoved = removedVolume.map { URL(fileURLWithPath: $0.standardizedFileURL.path, isDirectory: true) }
        if let addedVolume, isExternalVolumeURL(addedVolume) {
            let normalized = URL(fileURLWithPath: addedVolume.standardizedFileURL.path, isDirectory: true)
            stateLock.lock()
            dynamicMountedVolumes.insert(normalized)
            stateLock.unlock()
        }
        if let normalizedRemoved {
            stateLock.lock()
            dynamicMountedVolumes.remove(normalizedRemoved)
            stateLock.unlock()
        }

        var urls = Set(cfg.monitoredPaths.map { URL(fileURLWithPath: $0, isDirectory: true) })
        if let normalizedRemoved {
            urls.remove(normalizedRemoved)
        }

        // macOS FinderSync 按卷挂载点匹配，监听 `/` 不会覆盖外置硬盘；
        // 在全卷 / 主目录与外置卷模式下，实时合入所有当前挂载的外置卷 URL。
        if cfg.monitorScope != "customFolders" {
            let liveVolumes = liveExternalVolumeURLs()
            stateLock.lock()
            dynamicMountedVolumes = dynamicMountedVolumes.union(liveVolumes)
            if let normalizedRemoved {
                dynamicMountedVolumes.remove(normalizedRemoved)
            }
            let tracked = dynamicMountedVolumes
            stateLock.unlock()
            for volume in tracked {
                urls.insert(volume)
            }
        }

        if urls.isEmpty {
            urls.insert(URL(fileURLWithPath: "/", isDirectory: true))
        }
        FIFinderSyncController.default().directoryURLs = urls
    }

    private func currentPayload() -> PushPayload {
        stateLock.lock()
        defer { stateLock.unlock() }
        return payload
    }

    // MARK: - 辅助工具

    private func registerActionTag(for request: ActionRequest) -> Int {
        stateLock.lock()
        defer { stateLock.unlock() }
        nextActionTag += 1
        let tag = nextActionTag
        actionTable[tag] = request
        // 仅保留最近 512 条，避免长时间运行内存增长，同时支持连续右键打开菜单不冲突
        if actionTable.count > 512 {
            let cutoff = tag - 512
            actionTable = actionTable.filter { $0.key > cutoff }
        }
        return tag
    }

    private func makeActionItem(title: String, image: NSImage?, request: ActionRequest) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(handleMenuAction(_:)), keyEquivalent: "")
        item.target = self
        item.tag = registerActionTag(for: request)
        if let image {
            image.isTemplate = false
            item.image = image
        }
        return item
    }

    private func makeSettingsItem(cfg: PushPayload, targetPath: String?) -> NSMenuItem {
        makeActionItem(
            title: text("openSettings", in: cfg),
            image: cfg.showIcons ? MenuIconFactory.settingsIcon() : nil,
            request: ActionRequest(action: "openSettings", targetPath: targetPath, itemPaths: [], argument: nil)
        )
    }

    private func text(_ key: String, in cfg: PushPayload? = nil) -> String {
        let active = cfg ?? currentPayload()
        if let value = active.strings[key], !value.isEmpty {
            return value
        }
        let isChinese = Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? true
        return PushPayload.defaultStrings(isChinese: isChinese)[key] ?? key
    }

    private func parentFolder(of path: String) -> URL? {
        let standardized = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        guard standardized.path != "/" else { return nil }
        let parent = standardized.deletingLastPathComponent().standardizedFileURL
        return parent.path == standardized.path ? nil : parent
    }

    private func ancestorFolders(of path: String) -> [(name: String, path: String)] {
        let standardized = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        guard standardized.path != "/" else { return [] }
        var result: [(String, String)] = []
        var current = standardized
        var depth = 0
        while current.path != "/" && depth < 32 {
            let parent = current.deletingLastPathComponent().standardizedFileURL
            if parent.path == current.path { break }
            let name = parent.path == "/" ? "/" : parent.lastPathComponent
            result.append((name, parent.path))
            current = parent
            depth += 1
        }
        return result
    }

    private func isDirectoryURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ["app", "framework", "bundle", "appex", "xpc", "kext"].contains(ext) {
            return false
        }
        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) {
            if values.isPackage == true { return false }
            return values.isDirectory == true
        }
        return url.hasDirectoryPath
    }

    private func shellEscapedPath(_ path: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/_.-:+@")
        if !path.isEmpty && path.unicodeScalars.allSatisfy({ safe.contains($0) }) {
            return path
        }
        return "'\(path.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}
