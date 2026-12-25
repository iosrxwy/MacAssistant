import Foundation

// MARK: - 导航管理分区与外观模型

/// 菜单栏图标所在的逻辑分区。
public enum MenuBarZone: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    /// 始终保留在分隔符右侧，随时可见。
    case visible
    /// 位于折叠分隔符左侧，收起时隐藏，展开时显示。
    case hidden
    /// 位于第三分区「始终隐藏」分隔符左侧，仅在按住 Option 或显式显示全部时出现。
    case alwaysHidden
    /// 系统锁定的固定项（控制中心、时钟等）或无法拖动的系统保留项。
    case systemFixed

    public var id: String { rawValue }

    public var title: String {
        L("menubar.zone.\(rawValue)")
    }

    public var subtitle: String {
        L("menubar.zone.\(rawValue).detail")
    }

    public var icon: String {
        switch self {
        case .visible: return "eye"
        case .hidden: return "eye.slash"
        case .alwaysHidden: return "archivebox"
        case .systemFixed: return "lock"
        }
    }
}

/// 顶部折叠开关的展开状态。
public enum MenuBarRevealState: String, Equatable, Sendable {
    /// 折叠：隐藏「折叠隐藏」与「始终隐藏」分区。
    case collapsed
    /// 展开普通隐藏区：「始终隐藏」仍保持隐藏。
    case expanded
    /// 全部展开：连同「始终隐藏」一起显示。
    case expandedAll
}

/// 点击顶部导航管理按钮时的展示方式。
public enum MenuBarRevealMode: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    /// 直接在原生菜单栏中收缩分隔符，把隐藏图标展开到顶部。零权限可用。
    case inline
    /// 在按钮下方弹出毛玻璃图标浮窗栏，支持搜索与点击，对刘海屏特别友好。
    case floatingBar

    public var id: String { rawValue }

    public var title: String {
        L("menubar.revealMode.\(rawValue)")
    }

    public var detail: String {
        L("menubar.revealMode.\(rawValue).detail")
    }

    public var icon: String {
        switch self {
        case .inline: return "menubar.rectangle"
        case .floatingBar: return "macwindow.on.rectangle"
        }
    }
}

/// 顶部菜单栏折叠按钮的图标样式。
public enum MenuBarToggleIconStyle: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case chevron
    case ellipsis
    case bars
    case dot
    case grid

    public var id: String { rawValue }

    public var title: String {
        L("menubar.iconStyle.\(rawValue)")
    }

    public func symbolName(expanded: Bool) -> String {
        switch self {
        case .chevron:
            return expanded ? "chevron.right" : "chevron.left"
        case .ellipsis:
            return expanded ? "chevron.right" : "ellipsis"
        case .bars:
            return expanded ? "chevron.right" : "line.3.horizontal.decrease"
        case .dot:
            return expanded ? "circle" : "circle.fill"
        case .grid:
            return expanded ? "chevron.right" : "square.grid.2x2"
        }
    }
}

/// 展开状态下可见分隔符的视觉样式。
public enum MenuBarDividerStyle: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case none
    case line
    case dot
    case chevron

    public var id: String { rawValue }

    public var title: String {
        L("menubar.dividerStyle.\(rawValue)")
    }

    public var glyph: String {
        switch self {
        case .none: return ""
        case .line: return "│"
        case .dot: return "•"
        case .chevron: return "‹"
        }
    }

    public var alwaysHiddenGlyph: String {
        switch self {
        case .none: return "•"
        case .line: return "‖"
        case .dot: return "••"
        case .chevron: return "«"
        }
    }
}

/// 展开隐藏图标后的自动重新折叠时间。
public enum MenuBarAutoRehideOption: Int, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case off = 0
    case seconds5 = 5
    case seconds10 = 10
    case seconds20 = 20
    case seconds30 = 30

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .off: return L("menubar.rehide.off")
        case .seconds5: return L("menubar.rehide.seconds", 5)
        case .seconds10: return L("menubar.rehide.seconds", 10)
        case .seconds20: return L("menubar.rehide.seconds", 20)
        case .seconds30: return L("menubar.rehide.seconds", 30)
        }
    }

    public var interval: TimeInterval? {
        rawValue > 0 ? TimeInterval(rawValue) : nil
    }
}

/// macOS 菜单栏原生图标间距预设（对应 NSGlobalDomain 的 NSStatusItemSpacing / NSStatusItemSelectionPadding）。
public enum MenuBarSpacingPreset: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case systemDefault
    case compact
    case balanced
    case spacious

    public var id: String { rawValue }

    public var title: String {
        L("menubar.spacing.\(rawValue)")
    }

    public var spacingValue: Int? {
        switch self {
        case .systemDefault: return nil
        case .compact: return 6
        case .balanced: return 10
        case .spacious: return 14
        }
    }

    public var paddingValue: Int? {
        switch self {
        case .systemDefault: return nil
        case .compact: return 4
        case .balanced: return 6
        case .spacious: return 8
        }
    }
}

/// 导航管理完整配置。
public struct MenuBarManagerConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var enableAlwaysHiddenSection: Bool
    public var revealMode: MenuBarRevealMode
    public var autoRehide: MenuBarAutoRehideOption
    public var rehideOnAppSwitch: Bool
    public var showOnHover: Bool
    public var scrollToToggle: Bool
    public var toggleIconStyle: MenuBarToggleIconStyle
    public var dividerStyle: MenuBarDividerStyle
    public var globalHotkeyEnabled: Bool
    public var onboardingDismissed: Bool

    public init(
        isEnabled: Bool = false,
        enableAlwaysHiddenSection: Bool = false,
        revealMode: MenuBarRevealMode = .inline,
        autoRehide: MenuBarAutoRehideOption = .seconds10,
        rehideOnAppSwitch: Bool = true,
        showOnHover: Bool = false,
        scrollToToggle: Bool = true,
        toggleIconStyle: MenuBarToggleIconStyle = .chevron,
        dividerStyle: MenuBarDividerStyle = .none,
        globalHotkeyEnabled: Bool = false,
        onboardingDismissed: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.enableAlwaysHiddenSection = enableAlwaysHiddenSection
        self.revealMode = revealMode
        self.autoRehide = autoRehide
        self.rehideOnAppSwitch = rehideOnAppSwitch
        self.showOnHover = showOnHover
        self.scrollToToggle = scrollToToggle
        self.toggleIconStyle = toggleIconStyle
        self.dividerStyle = dividerStyle
        self.globalHotkeyEnabled = globalHotkeyEnabled
        self.onboardingDismissed = onboardingDismissed
    }

    public static let `default` = MenuBarManagerConfig()
}

// MARK: - 扫描到的菜单栏图标描述

/// 扫描得到的单个菜单栏图标信息（纯值类型，便于测试与 UI 渲染）。
public struct MenuBarItemDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let pid: Int32
    public let ownerName: String
    public let bundleIdentifier: String?
    public let title: String
    public let accessibilityIdentifier: String
    public let elementIndex: Int
    public let frameX: Double
    public let frameY: Double
    public let frameWidth: Double
    public let frameHeight: Double
    public let zone: MenuBarZone
    public let isMovable: Bool
    public let isOffscreen: Bool

    public init(
        id: String,
        pid: Int32,
        ownerName: String,
        bundleIdentifier: String?,
        title: String,
        accessibilityIdentifier: String,
        elementIndex: Int,
        frameX: Double,
        frameY: Double,
        frameWidth: Double,
        frameHeight: Double,
        zone: MenuBarZone,
        isMovable: Bool,
        isOffscreen: Bool
    ) {
        self.id = id
        self.pid = pid
        self.ownerName = ownerName
        self.bundleIdentifier = bundleIdentifier
        self.title = title
        self.accessibilityIdentifier = accessibilityIdentifier
        self.elementIndex = elementIndex
        self.frameX = frameX
        self.frameY = frameY
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.zone = zone
        self.isMovable = isMovable
        self.isOffscreen = isOffscreen
    }

    public var displayName: String {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if isControlCenterItem {
            if !trimmedTitle.isEmpty { return trimmedTitle }
            if accessibilityIdentifier.contains("clock") { return L("menubar.system.clock") }
            if accessibilityIdentifier.contains("controlcenter") { return L("menubar.system.controlCenter") }
            if accessibilityIdentifier.contains("focusmode") { return L("menubar.system.focus") }
            if accessibilityIdentifier.contains("siri") { return L("menubar.system.siri") }
        }
        if bundleIdentifier == "com.apple.TextInputMenuAgent" && !trimmedTitle.isEmpty {
            return trimmedTitle
        }
        if ownerName == "Mac小助手" || ownerName == "MacAssistant" {
            return L("menubar.own.duoStatus")
        }
        return ownerName.isEmpty ? (trimmedTitle.isEmpty ? L("menubar.item.unnamed") : trimmedTitle) : ownerName
    }

    public var subtitle: String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != displayName, trimmed != ownerName else { return nil }
        if trimmed.count > 36 {
            return String(trimmed.prefix(36)) + "…"
        }
        return trimmed
    }

    public var isControlCenterItem: Bool {
        bundleIdentifier == "com.apple.controlcenter"
    }

    public var centerX: Double { frameX + frameWidth / 2 }
    public var centerY: Double { frameY + frameHeight / 2 }
}

/// 未分类的原始扫描记录，供 `MenuBarLayoutClassifier` 归类。
public struct RawMenuBarItem: Hashable, Sendable {
    public let pid: Int32
    public let ownerName: String
    public let bundleIdentifier: String?
    public let title: String
    public let accessibilityIdentifier: String
    public let elementIndex: Int
    public let frameX: Double
    public let frameY: Double
    public let frameWidth: Double
    public let frameHeight: Double

    public init(
        pid: Int32,
        ownerName: String,
        bundleIdentifier: String?,
        title: String,
        accessibilityIdentifier: String,
        elementIndex: Int,
        frameX: Double,
        frameY: Double,
        frameWidth: Double,
        frameHeight: Double
    ) {
        self.pid = pid
        self.ownerName = ownerName
        self.bundleIdentifier = bundleIdentifier
        self.title = title
        self.accessibilityIdentifier = accessibilityIdentifier
        self.elementIndex = elementIndex
        self.frameX = frameX
        self.frameY = frameY
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
    }
}

/// 分隔符在屏幕上的 X 坐标参考，用于判定每个图标的分区与分隔符顺序是否异常。
public struct MenuBarDividerGeometry: Equatable, Sendable {
    public let toggleMinX: Double?
    public let toggleMaxX: Double?
    public let hiddenDividerMinX: Double?
    public let hiddenDividerMaxX: Double?
    public let hiddenDividerWidth: Double
    public let alwaysHiddenDividerMinX: Double?
    public let alwaysHiddenDividerMaxX: Double?
    public let alwaysHiddenDividerWidth: Double
    public let screenMinX: Double

    public init(
        toggleMinX: Double? = nil,
        toggleMaxX: Double? = nil,
        hiddenDividerMinX: Double? = nil,
        hiddenDividerMaxX: Double? = nil,
        hiddenDividerWidth: Double = 0,
        alwaysHiddenDividerMinX: Double? = nil,
        alwaysHiddenDividerMaxX: Double? = nil,
        alwaysHiddenDividerWidth: Double = 0,
        screenMinX: Double = 0
    ) {
        self.toggleMinX = toggleMinX
        self.toggleMaxX = toggleMaxX
        self.hiddenDividerMinX = hiddenDividerMinX
        self.hiddenDividerMaxX = hiddenDividerMaxX
        self.hiddenDividerWidth = hiddenDividerWidth
        self.alwaysHiddenDividerMinX = alwaysHiddenDividerMinX
        self.alwaysHiddenDividerMaxX = alwaysHiddenDividerMaxX
        self.alwaysHiddenDividerWidth = alwaysHiddenDividerWidth
        self.screenMinX = screenMinX
    }

    /// 折叠态下分隔符宽度会拉伸到数千 pt，此时其右边缘（maxX）才是与常驻区的真实分界线。
    public var effectiveHiddenBoundaryX: Double? {
        if hiddenDividerWidth > 500 {
            if let hiddenDividerMaxX, !isHiddenDividerOutOfOrder {
                return hiddenDividerMaxX
            }
            return toggleMinX
        }
        if let hiddenDividerMinX, hiddenDividerMinX >= screenMinX, !isHiddenDividerOutOfOrder {
            return hiddenDividerMinX
        }
        return toggleMinX
    }

    /// 始终隐藏分隔符的真实分界 X 坐标。
    public var effectiveAlwaysHiddenBoundaryX: Double? {
        if alwaysHiddenDividerWidth > 500 {
            return alwaysHiddenDividerMaxX
        }
        return alwaysHiddenDividerMinX
    }

    /// 折叠分隔符应当位于开关按钮左侧；若被用户误拖到右侧或系统错位，则视为乱序。
    public var isHiddenDividerOutOfOrder: Bool {
        guard let toggleMinX else { return false }
        // 折叠态时 divider 宽度上千，其 minX 必然为负，必须用右边缘 maxX 判断是否越过 toggleMinX。
        if hiddenDividerWidth > 500 {
            if let hiddenDividerMaxX {
                return hiddenDividerMaxX > toggleMinX + 12
            }
            guard let hiddenDividerMinX else { return false }
            return hiddenDividerMinX > toggleMinX
        }
        guard let hiddenDividerMinX else { return false }
        return hiddenDividerMinX > toggleMinX + 4
    }

    /// 始终隐藏分隔符应当位于普通折叠分隔符左侧。
    public var isAlwaysHiddenDividerOutOfOrder: Bool {
        let hiddenAnchorX = hiddenDividerWidth > 500 ? hiddenDividerMaxX : hiddenDividerMinX
        guard let hiddenAnchorX else { return false }
        if alwaysHiddenDividerWidth > 500 {
            if let alwaysHiddenDividerMaxX {
                return alwaysHiddenDividerMaxX > hiddenAnchorX + 12
            }
            guard let alwaysHiddenDividerMinX else { return false }
            return alwaysHiddenDividerMinX > hiddenAnchorX
        }
        guard let alwaysHiddenDividerMinX else { return false }
        return alwaysHiddenDividerMinX > hiddenAnchorX + 4
    }

    public var isOutOfOrder: Bool {
        isHiddenDividerOutOfOrder || isAlwaysHiddenDividerOutOfOrder
    }

    /// 折叠分隔符右边缘与开关按钮左边缘之间存在明显空隙（足以夹进聚焦搜索等图标，导致折叠时图标残留在开关左侧）。
    public var hasGapBetweenHiddenDividerAndToggle: Bool {
        guard let toggleMinX, let hiddenDividerMaxX else { return false }
        return (toggleMinX - hiddenDividerMaxX) > 12
    }

    /// 计算让隐藏分隔符紧贴折叠按钮左侧的 Preferred Position。
    /// macOS 的 `NSStatusItem Preferred Position` 为图标右边缘（`maxX`）到屏幕右边缘（`screenMaxX`）的距离，
    /// 数值越大越靠左；取开关右边缘距离 + 1pt，确保隐藏分隔符排在开关紧左侧且位于任何夹缝图标右侧。
    public static func expectedHiddenDividerPreferredPosition(
        toggleFrameMaxX: Double?,
        screenMaxX: Double,
        defaultsTogglePos: Double
    ) -> Double {
        let toggleRightInset: Double = {
            if let toggleFrameMaxX, screenMaxX.isFinite, screenMaxX >= toggleFrameMaxX - 4 {
                return max(0, screenMaxX - toggleFrameMaxX)
            }
            return max(0, defaultsTogglePos)
        }()
        return toggleRightInset + 1.0
    }

    /// 计算一键移动图标到目标分区时的目标 X 坐标。
    /// 按图标自身宽度加深跨界距离，确保 macOS 26 ControlCenter 稳定完成跨分隔符换位。
    public static func computeMoveTargetX(
        for destination: MenuBarZone,
        geometry: MenuBarDividerGeometry,
        itemWidth: Double,
        extraOffset: Double = 0
    ) -> Double? {
        let safeWidth = max(16.0, itemWidth)
        let minSafeX = geometry.screenMinX + 12.0
        switch destination {
        case .visible:
            let offset = max(18.0, safeWidth / 2.0 + 8.0) + extraOffset
            if let toggleMaxX = geometry.toggleMaxX {
                return toggleMaxX + offset
            }
            guard let hiddenMaxX = geometry.hiddenDividerMaxX else { return nil }
            return hiddenMaxX + offset
        case .hidden:
            let boundaryX: Double? = {
                if let hiddenMin = geometry.hiddenDividerMinX,
                   geometry.hiddenDividerWidth <= 500,
                   hiddenMin > geometry.screenMinX + 20,
                   !geometry.isHiddenDividerOutOfOrder
                {
                    return hiddenMin
                }
                return geometry.toggleMinX
            }()
            guard let boundaryX else { return nil }
            let desired = boundaryX - max(36.0, safeWidth + 14.0) - extraOffset
            let upperBound = boundaryX - 4.0
            if let alwaysMaxX = geometry.alwaysHiddenDividerMaxX,
               !geometry.isAlwaysHiddenDividerOutOfOrder
            {
                guard alwaysMaxX < boundaryX else { return nil }
                let lowerBound = max(minSafeX, alwaysMaxX + 4.0)
                if lowerBound <= upperBound {
                    return min(upperBound, max(lowerBound, desired))
                }
                let midpoint = (alwaysMaxX + boundaryX) / 2.0
                return midpoint >= minSafeX && midpoint > alwaysMaxX && midpoint < boundaryX ? midpoint : nil
            }
            let target = max(minSafeX, desired)
            return target < upperBound ? target : nil
        case .alwaysHidden:
            guard let alwaysMinX = geometry.alwaysHiddenDividerMinX,
                  geometry.alwaysHiddenDividerWidth <= 500
            else { return nil }
            let desired = alwaysMinX - max(36.0, safeWidth + 14.0) - extraOffset
            let target = max(minSafeX, desired)
            return target < alwaysMinX - 4 ? target : nil
        case .systemFixed:
            return nil
        }
    }

    /// 校验图标拖动后是否真正进入目标分区。
    public static func isItem(
        _ itemCenterX: Double,
        inDestination destination: MenuBarZone,
        geometry: MenuBarDividerGeometry
    ) -> Bool {
        switch destination {
        case .visible:
            if let toggleMinX = geometry.toggleMinX {
                return itemCenterX > toggleMinX + 2
            }
            if let hiddenMaxX = geometry.hiddenDividerMaxX {
                return itemCenterX > hiddenMaxX + 2
            }
            return false
        case .hidden:
            if let alwaysMaxX = geometry.alwaysHiddenDividerMaxX,
               !geometry.isAlwaysHiddenDividerOutOfOrder,
               itemCenterX <= alwaysMaxX
            {
                return false
            }
            if let hiddenMinX = geometry.hiddenDividerMinX,
               geometry.hiddenDividerWidth <= 500,
               !geometry.isHiddenDividerOutOfOrder
            {
                return itemCenterX < hiddenMinX
            }
            if let toggleMinX = geometry.toggleMinX {
                return itemCenterX < toggleMinX
            }
            return false
        case .alwaysHidden:
            guard let alwaysMinX = geometry.alwaysHiddenDividerMinX,
                  geometry.alwaysHiddenDividerWidth <= 500
            else { return false }
            return itemCenterX < alwaysMinX
        case .systemFixed:
            return false
        }
    }
}

/// 分区分类结果。
public struct MenuBarClassificationResult: Equatable, Sendable {
    public let items: [MenuBarItemDescriptor]
    public let dividersOutOfOrder: Bool

    public init(items: [MenuBarItemDescriptor], dividersOutOfOrder: Bool) {
        self.items = items
        self.dividersOutOfOrder = dividersOutOfOrder
    }

    public func items(in zone: MenuBarZone) -> [MenuBarItemDescriptor] {
        items.filter { $0.zone == zone }
    }
}

// MARK: - 纯逻辑分类器

public enum MenuBarLayoutClassifier {
    /// Mac小助手自身的导航管理控制项前缀，扫描列表里自动过滤，避免用户把开关自己隐藏掉。
    public static let ownControlMarkerPrefix = "MacAssistantBar"

    /// 这些系统固定项在 macOS 中位于最右侧，无法通过 Command+拖动移到控制中心左侧。
    public static let fixedControlCenterIdentifiers: Set<String> = [
        "com.apple.menuextra.clock",
        "com.apple.menuextra.controlcenter",
        "com.apple.menuextra.siri",
        "com.apple.menuextra.notificationcenter"
    ]

    public static func isSystemFixed(_ item: RawMenuBarItem) -> Bool {
        if fixedControlCenterIdentifiers.contains(item.accessibilityIdentifier) {
            return true
        }
        if item.bundleIdentifier == "com.apple.controlcenter" {
            let id = item.accessibilityIdentifier.lowercased()
            if id.contains("clock") || id.contains("controlcenter") || id.contains("siri") || id.contains("bentobox") {
                return true
            }
        }
        if item.bundleIdentifier == "com.apple.Siri" || item.bundleIdentifier == "com.apple.notificationcenterui" {
            return true
        }
        return false
    }

    public static func isOwnManagerControlItem(_ item: RawMenuBarItem, ownPID: Int32) -> Bool {
        guard item.pid == ownPID else { return false }
        if item.accessibilityIdentifier.hasPrefix(ownControlMarkerPrefix) {
            return true
        }
        if item.title.hasPrefix(ownControlMarkerPrefix) {
            return true
        }
        return false
    }

    /// 把原始扫描结果按分隔符几何信息分类为 常驻 / 隐藏 / 始终隐藏 / 系统固定。
    public static func classify(
        rawItems: [RawMenuBarItem],
        geometry: MenuBarDividerGeometry,
        managerEnabled: Bool,
        alwaysHiddenEnabled: Bool,
        ownPID: Int32
    ) -> MenuBarClassificationResult {
        var descriptors: [MenuBarItemDescriptor] = []
        descriptors.reserveCapacity(rawItems.count)

        let hiddenBoundaryX: Double? = {
            guard managerEnabled else { return nil }
            return geometry.effectiveHiddenBoundaryX
        }()

        let alwaysHiddenBoundaryX: Double? = {
            guard managerEnabled, alwaysHiddenEnabled else { return nil }
            return geometry.effectiveAlwaysHiddenBoundaryX
        }()

        for raw in rawItems {
            // 过滤零宽高幽灵项（macOS 26 控制中心会为未启用的模块暴露 0x0 占位元素）
            guard raw.frameWidth > 1, raw.frameHeight > 1 else { continue }
            // 过滤巨大的隐藏占位分隔符（宽度超过 500pt）
            guard raw.frameWidth < 500 else { continue }
            // 过滤导航管理自身的按钮与分隔符
            guard !isOwnManagerControlItem(raw, ownPID: ownPID) else { continue }

            let fixed = isSystemFixed(raw)
            let centerX = raw.frameX + raw.frameWidth / 2
            let isOffscreen = raw.frameX + raw.frameWidth <= geometry.screenMinX + 1

            let zone: MenuBarZone
            if fixed {
                zone = .systemFixed
            } else if managerEnabled {
                if let alwaysX = alwaysHiddenBoundaryX, centerX < alwaysX - 1 {
                    zone = .alwaysHidden
                } else if let hiddenX = hiddenBoundaryX, centerX < hiddenX - 1 {
                    zone = .hidden
                } else if isOffscreen {
                    zone = .hidden
                } else {
                    zone = .visible
                }
            } else {
                zone = isOffscreen ? .hidden : .visible
            }

            let keyPrefix = raw.bundleIdentifier ?? raw.ownerName
            let idPart = raw.accessibilityIdentifier.isEmpty ? "#\(raw.elementIndex)" : raw.accessibilityIdentifier
            let stableID = "\(keyPrefix)|\(raw.pid)|\(idPart)"

            descriptors.append(
                MenuBarItemDescriptor(
                    id: stableID,
                    pid: raw.pid,
                    ownerName: raw.ownerName,
                    bundleIdentifier: raw.bundleIdentifier,
                    title: raw.title,
                    accessibilityIdentifier: raw.accessibilityIdentifier,
                    elementIndex: raw.elementIndex,
                    frameX: raw.frameX,
                    frameY: raw.frameY,
                    frameWidth: raw.frameWidth,
                    frameHeight: raw.frameHeight,
                    zone: zone,
                    isMovable: !fixed,
                    isOffscreen: isOffscreen
                )
            )
        }

        // 同一分区内按 X 坐标从左到右排列，贴近菜单栏真实顺序。
        descriptors.sort { lhs, rhs in
            if lhs.frameX != rhs.frameX {
                return lhs.frameX < rhs.frameX
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }

        return MenuBarClassificationResult(
            items: descriptors,
            dividersOutOfOrder: managerEnabled && geometry.isOutOfOrder
        )
    }
}

// MARK: - 同类工具冲突检测

public struct MenuBarConflictApp: Identifiable, Hashable, Sendable {
    public let bundleIdentifier: String
    public let displayName: String

    public var id: String { bundleIdentifier }

    public init(bundleIdentifier: String, displayName: String) {
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
    }
}

public enum MenuBarConflictDetector {
    public static let knownManagers: [String: String] = [
        "com.surteesstudios.Bartender": "Bartender",
        "com.surteesstudios.Bartender-setapp": "Bartender (Setapp)",
        "com.jordanbaird.Ice": "Ice",
        "com.dwarvesv.minimalbar": "Hidden Bar",
        "com.mortennn.Dozer": "Dozer",
        "com.hyperartflow.Barbee": "Barbee",
        "com.hyperartflow.Barbee.Lite": "Barbee Lite",
        "net.matthewpalmer.Vanilla": "Vanilla",
        "cn.better365.iBar": "iBar",
        "cn.better365.iBarPro": "iBar Pro"
    ]

    public static func detect(runningBundleIdentifiers: [String]) -> [MenuBarConflictApp] {
        var seen = Set<String>()
        var found: [MenuBarConflictApp] = []
        for bid in runningBundleIdentifiers {
            if let name = knownManagers[bid], seen.insert(bid).inserted {
                found.append(MenuBarConflictApp(bundleIdentifier: bid, displayName: name))
            }
        }
        return found.sorted { $0.displayName < $1.displayName }
    }
}

// MARK: - 菜单栏间距读写（NSGlobalDomain）

public struct MenuBarSpacingState: Equatable, Sendable {
    public let spacing: Int?
    public let selectionPadding: Int?

    public init(spacing: Int?, selectionPadding: Int?) {
        self.spacing = spacing
        self.selectionPadding = selectionPadding
    }

    public var matchedPreset: MenuBarSpacingPreset? {
        if spacing == nil && selectionPadding == nil {
            return .systemDefault
        }
        for preset in MenuBarSpacingPreset.allCases where preset != .systemDefault {
            if preset.spacingValue == spacing && preset.paddingValue == selectionPadding {
                return preset
            }
        }
        return nil
    }
}

public enum MenuBarSpacingService {
    public static let spacingKey = "NSStatusItemSpacing"
    public static let selectionPaddingKey = "NSStatusItemSelectionPadding"

    public static func currentState() -> MenuBarSpacingState {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        let spacing = readInt(spacingKey)
        let padding = readInt(selectionPaddingKey)
        return MenuBarSpacingState(spacing: spacing, selectionPadding: padding)
    }

    public static func apply(preset: MenuBarSpacingPreset) {
        apply(spacing: preset.spacingValue, selectionPadding: preset.paddingValue)
    }

    public static func apply(spacing: Int?, selectionPadding: Int?) {
        let clampedSpacing = spacing.map { min(24, max(2, $0)) }
        let clampedPadding = selectionPadding.map { min(16, max(2, $0)) }
        writeInt(spacingKey, clampedSpacing)
        writeInt(selectionPaddingKey, clampedPadding)
        CFPreferencesSynchronize(
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
    }

    private static func readInt(_ key: String) -> Int? {
        guard let value = CFPreferencesCopyValue(
            key as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) else {
            return nil
        }
        return (value as? NSNumber)?.intValue
    }

    private static func writeInt(_ key: String, _ value: Int?) {
        CFPreferencesSetValue(
            key as CFString,
            value.map { NSNumber(value: $0) },
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
    }
}
