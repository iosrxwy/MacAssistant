public enum SidebarItem: String, CaseIterable, Identifiable, Hashable, Sendable {
    case dashboard, menuBar, menuBarManager, finderRightClick, repair, cleanup, diskSpace, battery, launchItems, appUninstall, desktopIcons, defaultApps, appClone, memory, aiQuota, network, cheatsheet, recipes
    #if DEV_APP_DECRYPT
    case deb, dylib, appDecrypt, ipa, macApp, binary
    #else
    case deb, dylib, ipa, macApp, binary
    #endif
    case environment, about, opensource

    public var id: String { rawValue }

    public var title: String {
        #if DEV_APP_DECRYPT
        if self == .appDecrypt { return DevDecryptStrings.text("sidebar.appDecrypt") }
        #endif
        return L("sidebar.\(rawValue)")
    }

    public var icon: String {
        switch self {
        case .dashboard: return "gauge.with.dots.needle.67percent"
        case .menuBar: return "wifi"
        case .menuBarManager: return "menubar.rectangle"
        case .finderRightClick: return "cursorarrow.click.2"
        case .repair: return "bandage"
        case .cleanup: return "trash"
        case .diskSpace: return "chart.pie.fill"
        case .battery: return "battery.100.bolt"
        case .launchItems: return "bolt.horizontal.circle"
        case .appUninstall: return "xmark.app"
        case .desktopIcons: return "paintpalette"
        case .defaultApps: return "arrow.up.forward.app"
        case .appClone: return "rectangle.on.rectangle"
        case .memory: return "memorychip"
        case .aiQuota: return "gauge.with.dots.needle.33percent"
        case .network: return "network"
        case .cheatsheet: return "terminal"
        case .recipes: return "switch.2"
        case .deb: return "shippingbox"
        case .dylib: return "link"
        #if DEV_APP_DECRYPT
        case .appDecrypt: return "lock.open"
        #endif
        case .ipa: return "syringe"
        case .macApp: return "macwindow"
        case .binary: return "cpu"
        case .environment: return "checklist"
        case .about: return "info.circle"
        case .opensource: return "scalemass"
        }
    }

    public var destination: AppDestination {
        switch self {
        case .dashboard: return .dashboard
        case .menuBar: return .menuBar
        case .menuBarManager: return .menuBarManager
        case .finderRightClick: return .finderRightClick
        case .repair: return .repair
        case .cleanup: return .cleanup
        case .diskSpace: return .diskSpace
        case .battery: return .battery
        case .launchItems: return .launchItems
        case .appUninstall: return .appUninstall
        case .desktopIcons: return .desktopIcons
        case .defaultApps: return .defaultApps
        case .appClone: return .appClone
        case .memory: return .memory
        case .aiQuota: return .aiQuota
        case .network: return .network
        case .cheatsheet: return .cheatsheet
        case .recipes: return .recipes
        case .deb: return .deb
        case .dylib: return .dylib
        #if DEV_APP_DECRYPT
        case .appDecrypt: return .appDecrypt
        #endif
        case .ipa: return .ipa
        case .macApp: return .macApp
        case .binary: return .binary
        case .environment: return .environment
        case .about: return .about
        case .opensource: return .opensource
        }
    }
}

public enum AppDestination: String, CaseIterable, Hashable, Sendable {
    case dashboard, menuBar, menuBarManager, finderRightClick, repair, cleanup, diskSpace, battery, launchItems, appUninstall, desktopIcons, defaultApps, appClone, memory, aiQuota, network, cheatsheet, recipes
    #if DEV_APP_DECRYPT
    case deb, dylib, appDecrypt, ipa, macApp, binary
    #else
    case deb, dylib, ipa, macApp, binary
    #endif
    case environment, about, opensource

    public var sidebarItem: SidebarItem {
        switch self {
        case .dashboard: return .dashboard
        case .menuBar: return .menuBar
        case .menuBarManager: return .menuBarManager
        case .finderRightClick: return .finderRightClick
        case .repair: return .repair
        case .cleanup: return .cleanup
        case .diskSpace: return .diskSpace
        case .battery: return .battery
        case .launchItems: return .launchItems
        case .appUninstall: return .appUninstall
        case .desktopIcons: return .desktopIcons
        case .defaultApps: return .defaultApps
        case .appClone: return .appClone
        case .memory: return .memory
        case .aiQuota: return .aiQuota
        case .network: return .network
        case .cheatsheet: return .cheatsheet
        case .recipes: return .recipes
        case .deb: return .deb
        case .dylib: return .dylib
        #if DEV_APP_DECRYPT
        case .appDecrypt: return .appDecrypt
        #endif
        case .ipa: return .ipa
        case .macApp: return .macApp
        case .binary: return .binary
        case .environment: return .environment
        case .about: return .about
        case .opensource: return .opensource
        }
    }
}

/// 侧栏功能分组，供完整侧栏与收起态左侧快速切换条共享同一顺序来源。
public enum SidebarSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case system
    case apps
    case daily
    case developer
    case support

    public var id: String { rawValue }

    public var items: [SidebarItem] {
        switch self {
        case .system:
            return [.dashboard, .cleanup, .diskSpace, .memory, .battery, .launchItems, .network]
        case .apps:
            return [.repair, .appUninstall, .appClone, .defaultApps]
        case .daily:
            return [.menuBar, .menuBarManager, .finderRightClick, .desktopIcons, .aiQuota, .cheatsheet, .recipes]
        case .developer:
            #if DEV_APP_DECRYPT
            return [.deb, .dylib, .appDecrypt, .ipa, .macApp, .binary]
            #else
            return [.deb, .dylib, .ipa, .macApp, .binary]
            #endif
        case .support:
            return [.environment, .about, .opensource]
        }
    }

    public static var orderedItems: [SidebarItem] {
        allCases.flatMap(\.items)
    }

    public static func section(containing item: SidebarItem) -> SidebarSection? {
        allCases.first { $0.items.contains(item) }
    }

    public static func adjacentItem(from current: SidebarItem, step: Int) -> SidebarItem? {
        let items = orderedItems
        guard !items.isEmpty, step != 0 else { return nil }
        guard let index = items.firstIndex(of: current) else { return items.first }
        let target = index + step
        guard items.indices.contains(target) else { return nil }
        return items[target]
    }
}

/// 收起态左侧快速切换条里单根灰条的视觉尺寸。
public struct CollapsedRailTickStyle: Equatable, Sendable {
    public let width: Double
    public let height: Double
    public let opacity: Double

    public init(width: Double, height: Double, opacity: Double) {
        self.width = width
        self.height = height
        self.opacity = opacity
    }
}

/// 收起态左侧切换条的纯几何与波浪放大计算（与 UI 解耦，便于单测）。
public enum CollapsedRailLayout {
    public static let rowPitch: Double = 9.5
    public static let sectionGap: Double = 6.0
    public static let verticalInset: Double = 8.0

    public static let idleWidth: Double = 6.5
    public static let selectedIdleWidth: Double = 13.0
    public static let hoveredPeakWidth: Double = 22.0

    /// 返回每一项在轨道局部坐标系里的垂直中心点 Y。
    public static func rowCenters(
        sectionCounts: [Int],
        rowPitch: Double = rowPitch,
        sectionGap: Double = sectionGap,
        verticalInset: Double = verticalInset
    ) -> [Double] {
        var centers: [Double] = []
        var cursor = verticalInset
        var emittedSection = false
        for count in sectionCounts where count > 0 {
            if emittedSection {
                cursor += sectionGap
            }
            for _ in 0..<count {
                centers.append(cursor + rowPitch * 0.5)
                cursor += rowPitch
            }
            emittedSection = true
        }
        return centers
    }

    /// 轨道总高度（与 `rowCenters` 对齐）。
    public static func totalHeight(
        sectionCounts: [Int],
        rowPitch: Double = rowPitch,
        sectionGap: Double = sectionGap,
        verticalInset: Double = verticalInset
    ) -> Double {
        let nonEmpty = sectionCounts.filter { $0 > 0 }
        guard !nonEmpty.isEmpty else { return verticalInset * 2 }
        let rows = Double(nonEmpty.reduce(0, +)) * rowPitch
        let gaps = Double(nonEmpty.count - 1) * sectionGap
        return verticalInset * 2 + rows + gaps
    }

    /// 按指针 Y 坐标匹配最近的分区索引，跨越分组空隙时不产生悬停断层。
    public static func nearestIndex(forY y: Double, centers: [Double]) -> Int? {
        guard !centers.isEmpty else { return nil }
        var bestIndex = 0
        var bestDistance = abs(centers[0] - y)
        for index in 1..<centers.count {
            let distance = abs(centers[index] - y)
            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        return bestIndex
    }

    /// 计算第 `index` 条灰条的宽、高与透明度；悬停时以 `hoveredIndex` 为中心呈 Codex 风格波浪展开。
    public static func tickStyle(
        index: Int,
        hoveredIndex: Int?,
        selectedIndex: Int?,
        reduceMotion: Bool
    ) -> CollapsedRailTickStyle {
        let isSelected = (index == selectedIndex)

        guard let hoveredIndex else {
            if isSelected {
                return CollapsedRailTickStyle(width: selectedIdleWidth, height: 2.4, opacity: 0.90)
            }
            return CollapsedRailTickStyle(width: idleWidth, height: 2.0, opacity: 0.24)
        }

        let distance = abs(index - hoveredIndex)

        if reduceMotion {
            if distance == 0 {
                return CollapsedRailTickStyle(width: 18.0, height: 2.4, opacity: 0.94)
            }
            if isSelected {
                return CollapsedRailTickStyle(width: selectedIdleWidth, height: 2.4, opacity: 0.90)
            }
            return CollapsedRailTickStyle(width: idleWidth, height: 2.0, opacity: 0.24)
        }

        var width: Double
        var height: Double
        var opacity: Double

        switch distance {
        case 0:
            width = hoveredPeakWidth
            height = 2.6
            opacity = 0.94
        case 1:
            width = 15.5
            height = 2.1
            opacity = 0.54
        case 2:
            width = 11.0
            height = 2.0
            opacity = 0.38
        case 3:
            width = 8.2
            height = 2.0
            opacity = 0.28
        default:
            width = idleWidth
            height = 2.0
            opacity = 0.22
        }

        if isSelected && distance > 0 {
            width = max(width, 12.0)
            height = max(height, 2.3)
            opacity = max(opacity, 0.85)
        }

        return CollapsedRailTickStyle(width: width, height: height, opacity: opacity)
    }
}
