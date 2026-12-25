import Foundation

// MARK: - IPC 常量（主程序与 FinderSync 扩展共享协议）

public enum FinderRightClickIPC {
    public static let hostBundleID = "com.opensource.macassistant"
    public static let extensionBundleID = "com.opensource.macassistant.FinderSync"
    public static let urlScheme = "macassistant"
    public static let urlActionHost = "finder-action"

    /// 主程序 → 扩展：推送最新配置（object = base64 JSON `FinderSyncPushPayload`）。
    public static let configPushNotification = "com.opensource.macassistant.findersync.configPush"
    /// 扩展 → 主程序：扩展启动后请求最新配置。
    public static let extensionHelloNotification = "com.opensource.macassistant.findersync.hello"
    /// 扩展 → 主程序：执行右键动作（object = base64 JSON `FinderSyncActionRequest`）。
    public static let actionRequestNotification = "com.opensource.macassistant.findersync.action"
}

// MARK: - 菜单排布与监听范围

public enum FinderRightClickLayoutMode: String, CaseIterable, Codable, Identifiable, Sendable {
    /// 高频核心动作（返回上一级、新建文件、打开终端等）置顶平铺，其余收纳进「Mac 小助手」子菜单。
    case hybrid
    /// 所有启用的项目直接平铺在访达右键菜单中。
    case flat
    /// 全部收纳进单个「Mac 小助手」子菜单，保持原生菜单极简。
    case submenu

    public var id: String { rawValue }

    public var title: String {
        L("rightclick.layout.\(rawValue)")
    }

    public var detail: String {
        L("rightclick.layout.\(rawValue).detail")
    }
}

public enum FinderMonitorScope: String, CaseIterable, Codable, Identifiable, Sendable {
    /// 监听 `/` 与挂载卷，全盘任意访达目录皆可用。
    case allVolumes
    /// 仅监听当前用户主目录、`/Applications` 与外接卷。
    case homeAndVolumes
    /// 仅监听用户自定义目录列表。
    case customFolders

    public var id: String { rawValue }

    public var title: String {
        L("rightclick.scope.\(rawValue)")
    }

    public var detail: String {
        L("rightclick.scope.\(rawValue).detail")
    }
}

// MARK: - 右键菜单动作标识

public enum FinderRightClickActionID: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case goParent
    case ancestorBreadcrumbs
    case pinnedFolders
    case newFile
    case clipboardTools
    case openTerminal
    case openEditor
    case openDisassembler
    case debTools
    case dylibTools
    case sendTo
    case copyTo
    case folderOps
    case archiveTools
    case folderIcon
    case copyPath
    case copyEscapedPath
    case copyFilename
    case copyChecksum
    case fileInfo
    case cutPaste
    case airDrop
    case qrCode
    case permanentDelete
    case toggleFileHidden
    case toggleSystemHidden
    case cleanDSStore
    case smartContextTools

    public var id: String { rawValue }

    public var title: String {
        L("rightclick.action.\(rawValue)")
    }

    public var detail: String {
        L("rightclick.action.\(rawValue).detail")
    }

    public var symbolName: String {
        switch self {
        case .goParent: return "arrow.up.to.line"
        case .ancestorBreadcrumbs: return "folder.badge.gearshape"
        case .pinnedFolders: return "star.square.on.square"
        case .newFile: return "doc.badge.plus"
        case .clipboardTools: return "doc.on.clipboard.fill"
        case .openTerminal: return "terminal"
        case .openEditor: return "chevron.left.forwardslash.chevron.right"
        case .openDisassembler: return "cpu"
        case .debTools: return "shippingbox"
        case .dylibTools: return "link"
        case .sendTo: return "paperplane"
        case .copyTo: return "doc.on.doc"
        case .folderOps: return "folder.badge.plus"
        case .archiveTools: return "archivebox"
        case .folderIcon: return "paintpalette"
        case .copyPath: return "doc.on.clipboard"
        case .copyEscapedPath: return "curlybraces"
        case .copyFilename: return "textformat"
        case .copyChecksum: return "number.square"
        case .fileInfo: return "info.circle"
        case .cutPaste: return "scissors"
        case .airDrop: return "airplayaudio"
        case .qrCode: return "qrcode"
        case .permanentDelete: return "trash.slash"
        case .toggleFileHidden: return "eye.slash"
        case .toggleSystemHidden: return "eye"
        case .cleanDSStore: return "sparkles"
        case .smartContextTools: return "wand.and.stars"
        }
    }

    /// 是否属于按文件类型动态出现的专属情境工具（仅选中对应文件/目录时出现）。
    public var isContextualFileTool: Bool {
        switch self {
        case .openDisassembler, .debTools, .dylibTools, .folderIcon, .smartContextTools:
            return true
        default:
            return false
        }
    }

    /// 混合模式下默认置顶在访达一级菜单中的高频项目。
    public static let defaultPinnedTopLevel: [FinderRightClickActionID] = [
        .goParent,
        .newFile,
        .openTerminal,
        .openEditor,
        .openDisassembler,
        .debTools,
        .dylibTools,
        .sendTo,
        .copyTo,
        .archiveTools,
        .folderIcon,
        .copyPath,
        .cutPaste
    ]

    public static let defaultEnabled: [FinderRightClickActionID] = [
        .goParent,
        .ancestorBreadcrumbs,
        .pinnedFolders,
        .newFile,
        .clipboardTools,
        .openTerminal,
        .openEditor,
        .openDisassembler,
        .debTools,
        .dylibTools,
        .sendTo,
        .copyTo,
        .folderOps,
        .archiveTools,
        .folderIcon,
        .copyPath,
        .copyEscapedPath,
        .copyFilename,
        .copyChecksum,
        .fileInfo,
        .cutPaste,
        .airDrop,
        .qrCode,
        .permanentDelete,
        .toggleFileHidden,
        .toggleSystemHidden,
        .cleanDSStore,
        .smartContextTools
    ]

    public static let defaultOrder: [FinderRightClickActionID] = defaultEnabled
}

// MARK: - 新建文件模板与工具应用

public enum FinderTemplateCategory: String, CaseIterable, Codable, Sendable {
    case document
    case code
    case custom

    public var title: String {
        L("rightclick.template.category.\(rawValue)")
    }
}

public struct FinderFileTemplate: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var fileExtension: String
    public var category: FinderTemplateCategory
    public var isEnabled: Bool
    public var isBuiltIn: Bool
    public var customTemplatePath: String?

    public init(
        id: String,
        title: String,
        fileExtension: String,
        category: FinderTemplateCategory,
        isEnabled: Bool = true,
        isBuiltIn: Bool = true,
        customTemplatePath: String? = nil
    ) {
        self.id = id
        self.title = title
        self.fileExtension = fileExtension
        self.category = category
        self.isEnabled = isEnabled
        self.isBuiltIn = isBuiltIn
        self.customTemplatePath = customTemplatePath
    }

    public var displayBadge: String {
        fileExtension.isEmpty ? "FILE" : ".\(fileExtension)"
    }
}

public enum FinderExternalAppKind: String, Codable, Hashable, Sendable {
    case terminal
    case editor
    case disassembler
}

public struct FinderExternalApp: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var bundleID: String
    public var appPath: String
    public var kind: FinderExternalAppKind
    public var isEnabled: Bool
    public var isCustom: Bool

    public init(
        id: String,
        name: String,
        bundleID: String,
        appPath: String,
        kind: FinderExternalAppKind,
        isEnabled: Bool = true,
        isCustom: Bool = false
    ) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.appPath = appPath
        self.kind = kind
        self.isEnabled = isEnabled
        self.isCustom = isCustom
    }
}

public struct FinderPinnedFolder: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var path: String

    public init(id: String = UUID().uuidString, name: String, path: String) {
        self.id = id
        self.name = name
        self.path = path
    }
}

public struct FinderAncestorEntry: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let depthUp: Int

    public init(name: String, path: String, depthUp: Int) {
        self.name = name
        self.path = path
        self.depthUp = depthUp
    }
}

// MARK: - 完整配置模型

public struct FinderRightClickConfig: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 3

    public var schemaVersion: Int
    public var isEnabled: Bool
    public var layoutMode: FinderRightClickLayoutMode
    public var showIcons: Bool
    public var expandFileTools: Bool
    public var monitorScope: FinderMonitorScope
    public var customMonitoredFolders: [String]
    public var enabledActions: [FinderRightClickActionID]
    public var topLevelActions: [FinderRightClickActionID]
    public var actionOrder: [FinderRightClickActionID]
    public var hiddenIconActions: [FinderRightClickActionID]

    // 返回上一级专属增强
    public var showParentNameInMenu: Bool
    public var selectPreviousFolderOnGoParent: Bool
    public var enableBackspaceToParent: Bool
    public var openPinnedInNewTab: Bool

    // 新建文件行为
    public var revealAfterCreate: Bool
    public var openAfterCreate: Bool
    public var templates: [FinderFileTemplate]

    // 终端、编辑器与逆向工具
    public var disabledAppIDs: [String]
    public var customApps: [FinderExternalApp]

    // 常用目录
    public var pinnedFolders: [FinderPinnedFolder]

    public init(
        schemaVersion: Int = FinderRightClickConfig.currentSchemaVersion,
        isEnabled: Bool = true,
        layoutMode: FinderRightClickLayoutMode = .hybrid,
        showIcons: Bool = true,
        expandFileTools: Bool = true,
        monitorScope: FinderMonitorScope = .allVolumes,
        customMonitoredFolders: [String] = [],
        enabledActions: [FinderRightClickActionID] = FinderRightClickActionID.defaultEnabled,
        topLevelActions: [FinderRightClickActionID] = FinderRightClickActionID.defaultPinnedTopLevel,
        actionOrder: [FinderRightClickActionID] = FinderRightClickActionID.defaultOrder,
        hiddenIconActions: [FinderRightClickActionID] = [],
        showParentNameInMenu: Bool = true,
        selectPreviousFolderOnGoParent: Bool = true,
        enableBackspaceToParent: Bool = false,
        openPinnedInNewTab: Bool = false,
        revealAfterCreate: Bool = true,
        openAfterCreate: Bool = false,
        templates: [FinderFileTemplate] = FinderRightClickTemplates.defaultTemplates(),
        disabledAppIDs: [String] = [],
        customApps: [FinderExternalApp] = [],
        pinnedFolders: [FinderPinnedFolder] = FinderRightClickConfig.defaultPinnedFolders()
    ) {
        self.schemaVersion = schemaVersion
        self.isEnabled = isEnabled
        self.layoutMode = layoutMode
        self.showIcons = showIcons
        self.expandFileTools = expandFileTools
        self.monitorScope = monitorScope
        self.customMonitoredFolders = customMonitoredFolders
        self.enabledActions = enabledActions
        self.topLevelActions = topLevelActions
        self.actionOrder = Self.normalizedOrder(actionOrder)
        self.hiddenIconActions = hiddenIconActions
        self.showParentNameInMenu = showParentNameInMenu
        self.selectPreviousFolderOnGoParent = selectPreviousFolderOnGoParent
        self.enableBackspaceToParent = enableBackspaceToParent
        self.openPinnedInNewTab = openPinnedInNewTab
        self.revealAfterCreate = revealAfterCreate
        self.openAfterCreate = openAfterCreate
        self.templates = templates
        self.disabledAppIDs = disabledAppIDs
        self.customApps = customApps
        self.pinnedFolders = pinnedFolders
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, isEnabled, layoutMode, showIcons, expandFileTools
        case monitorScope, customMonitoredFolders, enabledActions, topLevelActions, actionOrder, hiddenIconActions
        case showParentNameInMenu, selectPreviousFolderOnGoParent, enableBackspaceToParent, openPinnedInNewTab
        case revealAfterCreate, openAfterCreate, templates
        case disabledAppIDs, customApps, pinnedFolders
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let savedVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.layoutMode = try c.decodeIfPresent(FinderRightClickLayoutMode.self, forKey: .layoutMode) ?? .hybrid
        self.showIcons = try c.decodeIfPresent(Bool.self, forKey: .showIcons) ?? true
        self.expandFileTools = try c.decodeIfPresent(Bool.self, forKey: .expandFileTools) ?? true
        self.monitorScope = try c.decodeIfPresent(FinderMonitorScope.self, forKey: .monitorScope) ?? .allVolumes
        self.customMonitoredFolders = try c.decodeIfPresent([String].self, forKey: .customMonitoredFolders) ?? []
        var loadedEnabled = try c.decodeIfPresent([FinderRightClickActionID].self, forKey: .enabledActions) ?? FinderRightClickActionID.defaultEnabled
        var loadedTop = try c.decodeIfPresent([FinderRightClickActionID].self, forKey: .topLevelActions) ?? FinderRightClickActionID.defaultPinnedTopLevel
        let loadedOrder = try c.decodeIfPresent([FinderRightClickActionID].self, forKey: .actionOrder) ?? FinderRightClickActionID.defaultOrder

        // v1 -> v2 自动补全新增的逆向工具、DEB 与 DYLIB 专属右键动作，不覆盖用户原有偏好
        if savedVersion < 2 {
            let v2Actions: [FinderRightClickActionID] = [.openDisassembler, .debTools, .dylibTools]
            for action in v2Actions {
                if !loadedEnabled.contains(action) {
                    loadedEnabled.append(action)
                }
                if !loadedTop.contains(action) {
                    loadedTop.append(action)
                }
            }
        }

        // v2 -> v3 自动补全对标超级右键的新增高效动作（发送到/复制到/文件夹整理/压缩解压/文件夹换标/隔空投送/文件详情/二维码/剪贴板新建）
        if savedVersion < 3 {
            let v3Actions: [FinderRightClickActionID] = [
                .clipboardTools, .sendTo, .copyTo, .folderOps,
                .archiveTools, .folderIcon, .fileInfo, .airDrop, .qrCode
            ]
            let v3Pinned: Set<FinderRightClickActionID> = [.sendTo, .copyTo, .archiveTools, .folderIcon]
            for action in v3Actions {
                if !loadedEnabled.contains(action) {
                    loadedEnabled.append(action)
                }
                if v3Pinned.contains(action), !loadedTop.contains(action) {
                    loadedTop.append(action)
                }
            }
        }

        self.schemaVersion = Self.currentSchemaVersion
        self.enabledActions = loadedEnabled
        self.topLevelActions = loadedTop
        self.actionOrder = Self.normalizedOrder(loadedOrder)
        self.hiddenIconActions = try c.decodeIfPresent([FinderRightClickActionID].self, forKey: .hiddenIconActions) ?? []
        self.showParentNameInMenu = try c.decodeIfPresent(Bool.self, forKey: .showParentNameInMenu) ?? true
        self.selectPreviousFolderOnGoParent = try c.decodeIfPresent(Bool.self, forKey: .selectPreviousFolderOnGoParent) ?? true
        self.enableBackspaceToParent = try c.decodeIfPresent(Bool.self, forKey: .enableBackspaceToParent) ?? false
        self.openPinnedInNewTab = try c.decodeIfPresent(Bool.self, forKey: .openPinnedInNewTab) ?? false
        self.revealAfterCreate = try c.decodeIfPresent(Bool.self, forKey: .revealAfterCreate) ?? true
        self.openAfterCreate = try c.decodeIfPresent(Bool.self, forKey: .openAfterCreate) ?? false
        self.templates = try c.decodeIfPresent([FinderFileTemplate].self, forKey: .templates) ?? FinderRightClickTemplates.defaultTemplates()
        self.disabledAppIDs = try c.decodeIfPresent([String].self, forKey: .disabledAppIDs) ?? []
        self.customApps = try c.decodeIfPresent([FinderExternalApp].self, forKey: .customApps) ?? []
        self.pinnedFolders = try c.decodeIfPresent([FinderPinnedFolder].self, forKey: .pinnedFolders) ?? Self.defaultPinnedFolders()
    }

    /// 保证 `actionOrder` 永远不丢项、不重复。
    public static func normalizedOrder(_ raw: [FinderRightClickActionID]) -> [FinderRightClickActionID] {
        var result: [FinderRightClickActionID] = []
        var seen = Set<FinderRightClickActionID>()
        for action in raw where seen.insert(action).inserted {
            result.append(action)
        }
        for action in FinderRightClickActionID.defaultOrder where seen.insert(action).inserted {
            result.append(action)
        }
        return result
    }

    public var orderedActions: [FinderRightClickActionID] {
        Self.normalizedOrder(actionOrder)
    }

    public mutating func moveAction(_ action: FinderRightClickActionID, offset: Int) {
        var list = orderedActions
        guard let idx = list.firstIndex(of: action) else { return }
        let target = idx + offset
        guard list.indices.contains(target) else { return }
        let item = list.remove(at: idx)
        list.insert(item, at: target)
        actionOrder = list
    }

    /// 任意模式下直接指定某项「一级平铺」还是「收进 Mac小助手子菜单」：
    /// 若当前处于全平铺或全收纳，会自动平滑切到混合模式并保留其余项的当前归属。
    public mutating func setPlacement(for action: FinderRightClickActionID, topLevel: Bool) {
        switch layoutMode {
        case .flat:
            if !topLevel {
                topLevelActions = enabledActions.filter { $0 != action }
                layoutMode = .hybrid
            }
        case .submenu:
            if topLevel {
                topLevelActions = [action]
                layoutMode = .hybrid
            }
        case .hybrid:
            setTopLevel(action, pinned: topLevel)
        }
    }

    /// 返回某项在当前排布模式下的实际展示位置（true = 访达一级菜单平铺，false = 收纳进子菜单）。
    public func effectiveIsTopLevel(_ action: FinderRightClickActionID) -> Bool {
        switch layoutMode {
        case .flat: return true
        case .submenu: return false
        case .hybrid: return isTopLevel(action)
        }
    }

    public static func defaultPinnedFolders(homePath: String = NSHomeDirectory()) -> [FinderPinnedFolder] {
        let home = URL(fileURLWithPath: homePath, isDirectory: true)
        return [
            FinderPinnedFolder(id: "pin.desktop", name: L("rightclick.pin.desktop"), path: home.appendingPathComponent("Desktop").path),
            FinderPinnedFolder(id: "pin.downloads", name: L("rightclick.pin.downloads"), path: home.appendingPathComponent("Downloads").path),
            FinderPinnedFolder(id: "pin.documents", name: L("rightclick.pin.documents"), path: home.appendingPathComponent("Documents").path),
            FinderPinnedFolder(id: "pin.applications", name: L("rightclick.pin.applications"), path: "/Applications"),
            FinderPinnedFolder(id: "pin.home", name: L("rightclick.pin.home"), path: home.path)
        ]
    }

    public func isActionEnabled(_ action: FinderRightClickActionID) -> Bool {
        enabledActions.contains(action)
    }

    public mutating func setAction(_ action: FinderRightClickActionID, enabled: Bool) {
        if enabled {
            if !enabledActions.contains(action) {
                enabledActions.append(action)
            }
        } else {
            enabledActions.removeAll { $0 == action }
        }
    }

    public func isTopLevel(_ action: FinderRightClickActionID) -> Bool {
        topLevelActions.contains(action)
    }

    public mutating func setTopLevel(_ action: FinderRightClickActionID, pinned: Bool) {
        if pinned {
            if !topLevelActions.contains(action) {
                topLevelActions.append(action)
            }
        } else {
            topLevelActions.removeAll { $0 == action }
        }
    }

    public func isActionIconHidden(_ action: FinderRightClickActionID) -> Bool {
        hiddenIconActions.contains(action)
    }

    public func showsIcon(for action: FinderRightClickActionID) -> Bool {
        showIcons && !isActionIconHidden(action)
    }

    public mutating func setActionIconHidden(_ hidden: Bool, for action: FinderRightClickActionID) {
        if hidden {
            if !hiddenIconActions.contains(action) {
                hiddenIconActions.append(action)
            }
        } else {
            hiddenIconActions.removeAll { $0 == action }
        }
    }

    /// 实际需要传递给 `FIFinderSyncController.directoryURLs` 的目录列表。
    /// macOS 的 FinderSync 按卷挂载点匹配，仅传 `/` 不会覆盖 `/Volumes/...` 下的外置硬盘，
    /// 因此 `.allVolumes` 与 `.homeAndVolumes` 都必须显式附带当前挂载的外置卷路径。
    public func resolvedMonitoredPaths(homePath: String = NSHomeDirectory(), mountedVolumes: [String] = []) -> [String] {
        let externalVolumes = Self.sanitizedExternalVolumes(mountedVolumes)
        switch monitorScope {
        case .allVolumes:
            var paths = ["/"]
            for volume in externalVolumes where !paths.contains(volume) {
                paths.append(volume)
            }
            return paths
        case .homeAndVolumes:
            var paths = [homePath, "/Applications"]
            for volume in externalVolumes where !paths.contains(volume) {
                paths.append(volume)
            }
            return paths
        case .customFolders:
            let cleaned = customMonitoredFolders
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return cleaned.isEmpty ? [homePath] : cleaned
        }
    }

    private static func sanitizedExternalVolumes(_ mountedVolumes: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for raw in mountedVolumes {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != "/", !trimmed.hasPrefix("/System/Volumes/") else {
                continue
            }
            let normalized = URL(fileURLWithPath: trimmed, isDirectory: true).standardizedFileURL.path
            guard normalized != "/", !normalized.hasPrefix("/System/Volumes/") else {
                continue
            }
            if seen.insert(normalized).inserted {
                result.append(normalized)
            }
        }
        return result
    }
}

// MARK: - 扩展通信载荷（主程序 <-> FinderSync）

public struct FinderSyncPushTemplate: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let ext: String

    public init(id: String, title: String, ext: String) {
        self.id = id
        self.title = title
        self.ext = ext
    }
}

public struct FinderSyncPushApp: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let path: String

    public init(id: String, name: String, path: String) {
        self.id = id
        self.name = name
        self.path = path
    }
}

public struct FinderSyncPushFolder: Codable, Equatable, Sendable {
    public let name: String
    public let path: String

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }
}

public struct FinderSyncPushPayload: Codable, Equatable, Sendable {
    public let enabled: Bool
    public let layoutMode: String
    public let monitorScope: String
    public let showIcons: Bool
    public let expandFileTools: Bool
    public let showParentName: Bool
    public let monitoredPaths: [String]
    public let enabledActions: [String]
    public let topLevelActions: [String]
    public let actionOrder: [String]
    public let hiddenIconActions: [String]
    public let templates: [FinderSyncPushTemplate]
    public let terminals: [FinderSyncPushApp]
    public let editors: [FinderSyncPushApp]
    public let disassemblers: [FinderSyncPushApp]
    public let pinnedFolders: [FinderSyncPushFolder]
    public let quickFolderIcons: [FinderQuickFolderIconOption]
    public let cutItemCount: Int
    public let strings: [String: String]
    public let authToken: String?

    public init(
        enabled: Bool,
        layoutMode: String,
        monitorScope: String = FinderMonitorScope.allVolumes.rawValue,
        showIcons: Bool,
        expandFileTools: Bool = true,
        showParentName: Bool,
        monitoredPaths: [String],
        enabledActions: [String],
        topLevelActions: [String],
        actionOrder: [String] = FinderRightClickActionID.defaultOrder.map(\.rawValue),
        hiddenIconActions: [String] = [],
        templates: [FinderSyncPushTemplate],
        terminals: [FinderSyncPushApp],
        editors: [FinderSyncPushApp],
        disassemblers: [FinderSyncPushApp] = [],
        pinnedFolders: [FinderSyncPushFolder],
        quickFolderIcons: [FinderQuickFolderIconOption] = [],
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

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.layoutMode = try c.decodeIfPresent(String.self, forKey: .layoutMode) ?? "hybrid"
        self.monitorScope = try c.decodeIfPresent(String.self, forKey: .monitorScope) ?? FinderMonitorScope.allVolumes.rawValue
        self.showIcons = try c.decodeIfPresent(Bool.self, forKey: .showIcons) ?? true
        self.expandFileTools = try c.decodeIfPresent(Bool.self, forKey: .expandFileTools) ?? true
        self.showParentName = try c.decodeIfPresent(Bool.self, forKey: .showParentName) ?? true
        self.monitoredPaths = try c.decodeIfPresent([String].self, forKey: .monitoredPaths) ?? ["/"]
        self.enabledActions = try c.decodeIfPresent([String].self, forKey: .enabledActions) ?? []
        self.topLevelActions = try c.decodeIfPresent([String].self, forKey: .topLevelActions) ?? []
        self.actionOrder = try c.decodeIfPresent([String].self, forKey: .actionOrder) ?? FinderRightClickActionID.defaultOrder.map(\.rawValue)
        self.hiddenIconActions = try c.decodeIfPresent([String].self, forKey: .hiddenIconActions) ?? []
        self.templates = try c.decodeIfPresent([FinderSyncPushTemplate].self, forKey: .templates) ?? []
        self.terminals = try c.decodeIfPresent([FinderSyncPushApp].self, forKey: .terminals) ?? []
        self.editors = try c.decodeIfPresent([FinderSyncPushApp].self, forKey: .editors) ?? []
        self.disassemblers = try c.decodeIfPresent([FinderSyncPushApp].self, forKey: .disassemblers) ?? []
        self.pinnedFolders = try c.decodeIfPresent([FinderSyncPushFolder].self, forKey: .pinnedFolders) ?? []
        self.quickFolderIcons = try c.decodeIfPresent([FinderQuickFolderIconOption].self, forKey: .quickFolderIcons) ?? []
        self.cutItemCount = try c.decodeIfPresent(Int.self, forKey: .cutItemCount) ?? 0
        self.strings = try c.decodeIfPresent([String: String].self, forKey: .strings) ?? [:]
        self.authToken = try c.decodeIfPresent(String.self, forKey: .authToken)
    }

    public func encodeBase64() -> String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return data.base64EncodedString()
    }

    public static func decodeBase64(_ encoded: String) -> FinderSyncPushPayload? {
        guard let data = Data(base64Encoded: encoded) else { return nil }
        return try? JSONDecoder().decode(FinderSyncPushPayload.self, from: data)
    }
}

public struct FinderSyncActionRequest: Codable, Equatable, Sendable {
    public let action: String
    public let targetPath: String?
    public let itemPaths: [String]
    public let argument: String?
    public let authToken: String?

    public init(
        action: String,
        targetPath: String? = nil,
        itemPaths: [String] = [],
        argument: String? = nil,
        authToken: String? = nil
    ) {
        self.action = action
        self.targetPath = targetPath
        self.itemPaths = itemPaths
        self.argument = argument
        self.authToken = authToken
    }

    public func encodeBase64URL() -> String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decodeBase64URL(_ encoded: String) -> FinderSyncActionRequest? {
        var base64 = encoded
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder != 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return try? JSONDecoder().decode(FinderSyncActionRequest.self, from: data)
    }
}

// MARK: - 扩展状态模型

public struct FinderExtensionStatus: Equatable, Sendable {
    public let isBundled: Bool
    public let isRegistered: Bool
    public let isEnabled: Bool
    public let extensionPath: String?
    public let rawOutput: String

    public init(
        isBundled: Bool,
        isRegistered: Bool,
        isEnabled: Bool,
        extensionPath: String?,
        rawOutput: String = ""
    ) {
        self.isBundled = isBundled
        self.isRegistered = isRegistered
        self.isEnabled = isEnabled
        self.extensionPath = extensionPath
        self.rawOutput = rawOutput
    }
}

// MARK: - 智能情境动作

public enum FinderSmartContextKind: String, Sendable {
    case repairApp
    case uninstallApp
    case customizeIcon
    case scanDiskSpace
    case inspectIPA
    case ipaExtractPayloads
    case inspectDEB
    case debExtractDylibs
    case debExtractPayloads
    case debExtractFull
    case debConvertLayout
    case debRepackFolder
    case debRepackInApp
    case inspectDylib
    case packDylibAsDeb
    case adhocResign
    case inspectMachO
    case convertImagePNG
    case convertImageJPG
    case convertImageWebP
    case convertImageHEIC
    case convertImageTIFF
    case convertImageBMP
    case convertImagePDF
    case convertImageICNS
    case convertImageIconset
    case stripImageExif
    case setDesktopWallpaper
    case makeExecutable
    case clearQuarantine
}

// MARK: - 主程序深度联动路由

public enum FinderAppHandoffAction: String, Codable, Equatable, Sendable {
    case openDefault
    case debInspect
    case debConvert
    case debPackDylibs
    case debRepackDirectory
    case dylibInspect
    case binaryInspect
}

public struct FinderAppHandoffRequest: Equatable, Sendable {
    public let destination: AppDestination
    public let fileURL: URL
    public let fileURLs: [URL]
    public let searchQuery: String?
    public let action: FinderAppHandoffAction

    public init(
        destination: AppDestination,
        fileURL: URL,
        fileURLs: [URL] = [],
        searchQuery: String? = nil,
        action: FinderAppHandoffAction = .openDefault
    ) {
        self.destination = destination
        self.fileURL = fileURL
        self.fileURLs = fileURLs.isEmpty ? [fileURL] : fileURLs
        self.searchQuery = searchQuery
        self.action = action
    }
}

// MARK: - 执行结果

public struct FinderActionExecutionResult: Equatable, Sendable {
    public let succeeded: Bool
    public let message: String
    public let handoff: FinderAppHandoffRequest?
    public let pendingPermanentDeletePaths: [String]
    public let updatedCutPaths: [String]?
    public let revealedURLs: [URL]
    public let shouldShowHUD: Bool

    public init(
        succeeded: Bool,
        message: String,
        handoff: FinderAppHandoffRequest? = nil,
        pendingPermanentDeletePaths: [String] = [],
        updatedCutPaths: [String]? = nil,
        revealedURLs: [URL] = [],
        shouldShowHUD: Bool = false
    ) {
        self.succeeded = succeeded
        self.message = message
        self.handoff = handoff
        self.pendingPermanentDeletePaths = pendingPermanentDeletePaths
        self.updatedCutPaths = updatedCutPaths
        self.revealedURLs = revealedURLs
        self.shouldShowHUD = shouldShowHUD
    }
}

/// 访达轻量浮层（HUD）的结构化展示内容：自动拆分标题与精简说明，避免长报错或命令行输出撑爆浮层。
public struct FinderActionHUDContent: Equatable, Sendable {
    public let title: String
    public let detail: String?

    public init(title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    public static func format(message: String, succeeded: Bool) -> FinderActionHUDContent {
        let rawLines = message
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard let first = rawLines.first else {
            return FinderActionHUDContent(title: "")
        }

        // 失败消息常见格式为 `"文件名.deb: 错误原因"`，拆分为两层提升可读性。
        if !succeeded, let split = splitTitleAndDetail(first) {
            let extra = rawLines.dropFirst().first(where: { !looksLikeArchiveListingLine($0) })
            let mergedDetail: String
            if let extra, !split.detail.contains(extra) {
                mergedDetail = "\(split.detail) \(extra)"
            } else {
                mergedDetail = split.detail
            }
            return FinderActionHUDContent(
                title: split.title,
                detail: truncate(mergedDetail, maxLength: 160)
            )
        }

        if rawLines.count > 1 {
            let detailCandidates = rawLines.dropFirst().filter { !looksLikeArchiveListingLine($0) }
            let detail = detailCandidates.first.map { truncate($0, maxLength: 160) }
            return FinderActionHUDContent(
                title: truncate(first, maxLength: 120),
                detail: detail
            )
        }

        return FinderActionHUDContent(title: truncate(first, maxLength: 140), detail: nil)
    }

    private static func splitTitleAndDetail(_ line: String) -> (title: String, detail: String)? {
        for separator in [": ", "："] {
            guard let range = line.range(of: separator) else { continue }
            let prefix = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prefix.isEmpty, !suffix.isEmpty, prefix.count <= 64 else { continue }
            return (prefix, suffix)
        }
        return nil
    }

    /// 过滤 `tar -tvf` / `dpkg-deb -c` 风格的文件权限列表行，避免刷屏。
    private static func looksLikeArchiveListingLine(_ line: String) -> Bool {
        guard line.count >= 10 else { return false }
        let prefix = String(line.prefix(10))
        let first = prefix.first
        guard first == "d" || first == "-" || first == "l" || first == "h" else { return false }
        let rest = prefix.dropFirst()
        return rest.allSatisfy { "rwxstST-".contains($0) }
    }

    private static func truncate(_ text: String, maxLength: Int) -> String {
        let collapsed = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count > maxLength else { return collapsed }
        return String(collapsed.prefix(maxLength - 1)) + "…"
    }
}
