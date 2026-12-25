import SwiftUI
import AppKit
import MacAssistantKit

@main
struct MacAssistantApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(LocalizationSettings.defaultsKey) private var language = AppLanguage.system.rawValue
    @AppStorage(SceneBackdropSettings.defaultsKey) private var sceneRaw = SceneBackdropID.system.rawValue

    var body: some Scene {
        WindowGroup(id: "main") {
            RootView(initialSelection: initialRoute)
                .frame(minWidth: 940, minHeight: 620)
                .tint(.appAccent)
        }
        .handlesExternalEvents(matching: [])
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(before: .toolbar) {
                Button(L("root.sidebar.toggle")) {
                    NotificationCenter.default.post(name: .toggleMainSidebar, object: nil)
                }
                .keyboardShortcut("s", modifiers: [.command, .control])
                Button(L("palette.menuTitle")) {
                    NotificationCenter.default.post(name: .openCommandPalette, object: nil)
                }
                .keyboardShortcut("k", modifiers: [.command])
                Divider()
                Picker(L("about.scene.title"), selection: sceneBinding) {
                    ForEach(SceneBackdropID.allCases) { scene in
                        Text(scene.title).tag(scene.rawValue)
                    }
                }
                .pickerStyle(.inline)
            }
        }
    }

    private var sceneBinding: Binding<String> {
        Binding(
            get: { SceneBackdropID.resolved(sceneRaw).rawValue },
            set: { sceneRaw = $0 }
        )
    }

    private var initialRoute: SidebarItem {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "--route"),
              arguments.indices.contains(flag + 1),
              let route = SidebarItem(rawValue: arguments[flag + 1])
        else {
            return .dashboard
        }
        return route
    }
}

/// 设置为常规 App(出现在 Dock),并在启动后激活窗口。
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        AppIconManager.shared.installOnLaunch()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)

        if ProcessInfo.processInfo.environment["MACASSISTANT_ICON_PROBE"] == "1" {
            let size = NSApplication.shared.applicationIconImage.size
            print("MACASSISTANT_ICON_READY \(Int(size.width))x\(Int(size.height))")
            NSApplication.shared.terminate(nil)
            return
        }

        DuoStatusBarController.shared.install()
        MenuBarManagerController.shared.install()
        FinderRightClickController.shared.install()
        AIQuotaCenter.shared.install()
        BatteryChargeController.shared.install()

        Task.detached(priority: .utility) {
            _ = AppleIDSigningService.renewDueJobs()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MemoryService.resumeAllFrozen()
        BatteryChargeController.shared.prepareForTermination()
        DuoStatusBarController.shared.prepareForTermination()
        MenuBarManagerController.shared.prepareForTermination()
        FinderRightClickController.shared.prepareForTermination()
        AIQuotaCenter.shared.prepareForTermination()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            _ = FinderRightClickController.shared.handleIncomingURL(url)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !DuoStatusBarController.shared.isEnabled
            && !MenuBarManagerController.shared.isEnabled
            && !BatteryChargeController.shared.settings.limitEnabled
            && !FinderRightClickController.shared.shouldKeepAliveInBackground
            && !AIQuotaCenter.shared.menuBarEnabled
            && !AIQuotaCenter.shared.dockHoverEnabled
            && !AIQuotaCenter.shared.dockAlwaysEnabled
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            DuoStatusBarController.shared.showMainWindow()
        }
        return true
    }
}
