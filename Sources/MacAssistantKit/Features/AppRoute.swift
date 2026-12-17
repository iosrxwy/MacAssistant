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
