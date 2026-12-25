import AppKit
import SwiftUI
import MacAssistantKit

extension Notification.Name {
    static let openCommandPalette = Notification.Name("MacAssistant.openCommandPalette")
}

struct PaletteEntry: Identifiable, Equatable {
    enum Kind: Equatable {
        case destination(SidebarItem)
        case restartProcess(String)
        case flushDNS
        case openPrivacySettings
        case scanHomeDisk
        case copyCommand(String)
        case toolHit(ToolFindHit)
    }

    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let badge: String
    let keywords: [String]
    let kind: Kind

    static func == (lhs: PaletteEntry, rhs: PaletteEntry) -> Bool {
        lhs.id == rhs.id
    }
}

struct CommandPaletteView: View {
    @Binding var isPresented: Bool
    @ObservedObject var workspace: WorkspaceStore
    let onSelectDestination: (SidebarItem) -> Void
    let onFeedback: (String) -> Void

    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var fieldFocused: Bool

    private var entries: [PaletteEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return defaultEntries
        }

        var results: [PaletteEntry] = []
        var seenIDs: Set<String> = []

        for item in allPageEntries where matches(item, query: trimmed) {
            if seenIDs.insert(item.id).inserted {
                results.append(item)
            }
        }
        for action in quickActionEntries where matches(action, query: trimmed) {
            if seenIDs.insert(action.id).inserted {
                results.append(action)
            }
        }
        for hit in ToolFinder.search(trimmed, limit: 8) {
            let entry = PaletteEntry(
                id: "hit.\(hit.id)",
                title: hit.title,
                subtitle: hit.detail,
                icon: hit.kind == .command ? "terminal" : (hit.kind == .recipe ? "switch.2" : hit.destination.sidebarItem.icon),
                tint: hit.kind == .command ? .secondary : (hit.kind == .recipe ? .mint : hit.destination.sidebarItem.iconColor),
                badge: hit.kindLabel,
                keywords: [],
                kind: .toolHit(hit)
            )
            if hit.kind == .feature, seenIDs.contains("page.\(hit.destination.sidebarItem.rawValue)") {
                continue
            }
            if seenIDs.insert(entry.id).inserted {
                results.append(entry)
            }
        }

        return Array(results.prefix(16))
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture {
                    dismiss()
                }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    TextField(L("palette.placeholder"), text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($fieldFocused)
                        .onSubmit {
                            executeSelected()
                        }
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    Text("ESC")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .insetSurfaceBackground(RoundedRectangle(cornerRadius: 4), legacyFill: .primary.opacity(0.08))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

                Divider().opacity(0.5)

                let list = entries
                if list.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text(L("palette.empty"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 3) {
                                ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                                    paletteRow(entry, selected: index == clampedIndex(in: list))
                                        .id(entry.id)
                                        .onTapGesture {
                                            execute(entry)
                                        }
                                }
                            }
                            .padding(8)
                        }
                        .frame(maxHeight: 360)
                        .onChange(of: selectedIndex) { _ in
                            let idx = clampedIndex(in: list)
                            if list.indices.contains(idx) {
                                proxy.scrollTo(list[idx].id, anchor: .center)
                            }
                        }
                    }
                }

                Divider().opacity(0.45)

                HStack(spacing: 14) {
                    Label(L("palette.hint.move"), systemImage: "arrow.up.arrow.down")
                    Label(L("palette.hint.run"), systemImage: "return")
                    Spacer()
                    Text(L("palette.hint.total", list.count))
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .frame(width: 560)
            .contentSurfaceBackground(
                RoundedRectangle(cornerRadius: 14, style: .continuous),
                fill: Color(nsColor: .windowBackgroundColor)
            )
            .shadow(color: .black.opacity(0.24), radius: 24, y: 12)
            .padding(.top, 56)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            selectedIndex = 0
            DispatchQueue.main.async {
                fieldFocused = true
            }
        }
        .onChange(of: query) { _ in
            selectedIndex = 0
        }
        .onExitCommand {
            dismiss()
        }
        .onMoveCommand { direction in
            let count = entries.count
            guard count > 0 else { return }
            switch direction {
            case .down:
                selectedIndex = (clampedIndex(in: entries) + 1) % count
            case .up:
                selectedIndex = (clampedIndex(in: entries) - 1 + count) % count
            default:
                break
            }
        }
    }

    private func clampedIndex(in list: [PaletteEntry]) -> Int {
        guard !list.isEmpty else { return 0 }
        return min(max(0, selectedIndex), list.count - 1)
    }

    private func paletteRow(_ entry: PaletteEntry, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: entry.icon)
                .font(.callout)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(entry.tint)
                .frame(width: 22, alignment: .center)

            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !entry.subtitle.isEmpty {
                    Text(entry.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 8)

            Text(entry.badge)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .insetSurfaceBackground(Capsule(), legacyFill: .primary.opacity(0.06))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.appAccent.opacity(0.16))
            }
        }
    }

    private func executeSelected() {
        let list = entries
        let idx = clampedIndex(in: list)
        guard list.indices.contains(idx) else { return }
        execute(list[idx])
    }

    private func execute(_ entry: PaletteEntry) {
        dismiss()
        switch entry.kind {
        case .destination(let item):
            onSelectDestination(item)
        case .restartProcess(let name):
            Task.detached(priority: .userInitiated) {
                do {
                    let result = try RepairService.restart(name)
                    guard result.succeeded else { return }
                    await MainActor.run {
                        onFeedback(L("palette.feedback.restarted", name))
                    }
                } catch {
                    // 执行失败或取消时不展示绿色成功提示。
                }
            }
        case .flushDNS:
            Task.detached(priority: .userInitiated) {
                do {
                    let result = try NetworkService.flushDNS()
                    guard result.succeeded else { return }
                    await MainActor.run {
                        onFeedback(L("palette.feedback.dnsFlushed"))
                    }
                } catch {
                    // 管理员授权取消或执行失败时不展示绿色成功提示。
                }
            }
        case .openPrivacySettings:
            if let url = URL(string: RepairService.privacySecurityURL) {
                NSWorkspace.shared.open(url)
            }
        case .scanHomeDisk:
            onSelectDestination(.diskSpace)
            DiskSpaceViewModel.shared.selectPreset(.home)
        case .copyCommand(let cmd):
            copyToClipboard(cmd)
            onFeedback(L("palette.feedback.copied"))
        case .toolHit(let hit):
            if hit.kind == .command {
                copyToClipboard(hit.copyText)
                onFeedback(L("palette.feedback.copied"))
            }
            workspace.request(hit.destination, searchQuery: hit.searchQuery)
        }
    }

    private func dismiss() {
        isPresented = false
    }

    private func matches(_ entry: PaletteEntry, query: String) -> Bool {
        if TextSearch.matches(entry.title, needle: query) { return true }
        if TextSearch.matches(entry.subtitle, needle: query) { return true }
        return entry.keywords.contains { TextSearch.matches($0, needle: query) }
    }

    private var defaultEntries: [PaletteEntry] {
        let pinnedPages: [SidebarItem] = [
            .cheatsheet, .appClone, .diskSpace, .cleanup, .repair, .appUninstall,
            .memory, .battery, .launchItems, .network, .aiQuota, .recipes
        ]
        let pageItems = pinnedPages.map(pageEntry(for:))
        return pageItems + Array(quickActionEntries.prefix(4))
    }

    private var allPageEntries: [PaletteEntry] {
        SidebarItem.allCases.map(pageEntry(for:))
    }

    private func pageEntry(for item: SidebarItem) -> PaletteEntry {
        PaletteEntry(
            id: "page.\(item.rawValue)",
            title: item.title,
            subtitle: pageSubtitle(for: item),
            icon: item.icon,
            tint: item.iconColor,
            badge: L("palette.badge.page"),
            keywords: pageKeywords(for: item),
            kind: .destination(item)
        )
    }

    private var quickActionEntries: [PaletteEntry] {
        [
            PaletteEntry(
                id: "action.scanHomeDisk",
                title: L("palette.action.scanDisk.title"),
                subtitle: L("palette.action.scanDisk.detail"),
                icon: "chart.pie.fill",
                tint: .purple,
                badge: L("palette.badge.action"),
                keywords: ["磁盘", "空间", "扫描", "大文件", "disk", "scan", "storage"],
                kind: .scanHomeDisk
            ),
            PaletteEntry(
                id: "action.restartFinder",
                title: L("repairview.restart.finder"),
                subtitle: "killall Finder",
                icon: "folder",
                tint: .blue,
                badge: L("palette.badge.action"),
                keywords: ["finder", "访达", "重启", "卡死", "桌面"],
                kind: .restartProcess("Finder")
            ),
            PaletteEntry(
                id: "action.restartDock",
                title: L("repairview.restart.dock"),
                subtitle: "killall Dock",
                icon: "dock.rectangle",
                tint: .indigo,
                badge: L("palette.badge.action"),
                keywords: ["dock", "程序坞", "重启", "图标"],
                kind: .restartProcess("Dock")
            ),
            PaletteEntry(
                id: "action.restartMenuBar",
                title: L("repairview.restart.menubar"),
                subtitle: "killall SystemUIServer",
                icon: "menubar.rectangle",
                tint: .teal,
                badge: L("palette.badge.action"),
                keywords: ["menubar", "菜单栏", "重启", "systemuiserver"],
                kind: .restartProcess("SystemUIServer")
            ),
            PaletteEntry(
                id: "action.flushDNS",
                title: L("palette.action.flushDNS.title"),
                subtitle: NetworkService.flushDNSCommand,
                icon: "network",
                tint: .cyan,
                badge: L("palette.badge.action"),
                keywords: ["dns", "flush", "刷新", "缓存", "网络"],
                kind: .flushDNS
            ),
            PaletteEntry(
                id: "action.openPrivacy",
                title: L("repairview.openPrivacySettings"),
                subtitle: L("palette.action.privacy.detail"),
                icon: "lock.shield",
                tint: .green,
                badge: L("palette.badge.action"),
                keywords: ["privacy", "security", "gatekeeper", "隐私", "安全性", "仍要打开"],
                kind: .openPrivacySettings
            )
        ]
    }

    private func pageSubtitle(for item: SidebarItem) -> String {
        switch item {
        case .dashboard: return L("dashboard.subtitle")
        case .menuBar: return L("palette.page.menuBar")
        case .menuBarManager: return L("menubar.subtitle")
        case .finderRightClick: return L("rightclick.subtitle")
        case .repair: return L("repairview.subtitle.simple")
        case .cleanup: return L("cleanupview.subtitle")
        case .diskSpace: return L("diskspace.subtitle")
        case .battery: return L("battery.subtitle")
        case .launchItems: return L("launchitems.subtitle")
        case .appUninstall: return L("palette.page.appUninstall")
        case .desktopIcons: return L("palette.page.desktopIcons")
        case .defaultApps: return L("palette.page.defaultApps")
        case .appClone: return L("palette.page.appClone")
        case .memory: return L("palette.page.memory")
        case .aiQuota: return L("aiquota.subtitle")
        case .network: return L("palette.page.network")
        case .cheatsheet: return L("palette.page.cheatsheet")
        case .recipes: return L("palette.page.recipes")
        case .deb: return "Theos · DEB"
        case .dylib: return "Mach-O · RPath · Load Commands"
        #if DEV_APP_DECRYPT
        case .appDecrypt: return DevDecryptStrings.text("palette.page.appDecrypt")
        #endif
        case .ipa: return "IPA · zsign · Tweak"
        case .macApp: return "Mac App · Dylib"
        case .binary: return "Mach-O · Class Dump"
        case .environment: return "Xcode · Homebrew · Theos"
        case .about: return L("about.tagline")
        case .opensource: return L("opensource.subtitle")
        }
    }

    private func pageKeywords(for item: SidebarItem) -> [String] {
        switch item {
        case .dashboard: return ["overview", "概览", "首页", "cpu", "电池", "状态"]
        case .menuBar: return ["menubar", "菜单栏", "蓝牙", "亮屏", "防休眠", "屏幕清洁", "电量"]
        case .menuBarManager: return ["menubar", "菜单栏管理", "隐藏图标", "刘海", "ice", "bartender"]
        case .finderRightClick: return ["rightclick", "finder", "超级右键", "右键增强", "返回上一级", "新建文件", "打开终端", "复制路径", "irightmouse", "rclick"]
        case .repair: return ["repair", "修复", "损坏", "打不开", "quarantine", "隔离", "签名", "rosetta", "更新"]
        case .cleanup: return ["cleanup", "清理", "垃圾", "缓存", "docker", "xcode", "deriveddata", "快照"]
        case .diskSpace: return ["disk", "space", "storage", "磁盘", "空间", "透视", "大文件", "占用", "分析"]
        case .battery: return ["battery", "charge", "limit", "aldente", "batt", "smc", "电池", "充电", "上限", "健康度", "循环", "航行模式", "高温保护"]
        case .launchItems: return ["launch", "startup", "daemon", "agent", "开机自启", "自启", "启动项", "开机", "后台", "守护进程", "残留", "孤儿", "plist"]
        case .appUninstall: return ["uninstall", "卸载", "删除应用", "残留", "废纸篓"]
        case .desktopIcons: return ["icon", "图标", "文件夹", "桌面", "美化", "贴纸"]
        case .defaultApps: return ["default", "默认", "打开方式", "扩展名", "文件关联"]
        case .appClone: return ["clone", "分身", "双开", "多开", "微信", "代理"]
        case .memory: return ["memory", "内存", "进程", "cpu", "冻结", "强制退出", "调用栈"]
        case .aiQuota: return ["quota", "ai", "额度", "cursor", "claude", "codex", "gemini", "grok"]
        case .network: return ["network", "网络", "ip", "端口", "port", "ping", "dns", "速率", "代理", "proxy", "hosts"]
        case .cheatsheet: return ["command", "命令", "速查", "终端", "shell", "terminal"]
        case .recipes: return ["recipe", "配方", "开关", "隐藏文件", "截屏"]
        case .deb: return ["deb", "theos", "roothide", "rootless", "插件", "打包"]
        case .dylib: return ["dylib", "动态库", "rpath", "依赖"]
        #if DEV_APP_DECRYPT
        case .appDecrypt: return ["脱壳", "解密", "fairplay", "unfairplay", "cryptid", "砸壳", "decrypt"]
        #endif
        case .ipa: return ["ipa", "注入", "签名", "zsign", "瘦身", "头文件", "ios"]
        case .macApp: return ["macapp", "本机应用", "注入", "卸除插件"]
        case .binary: return ["binary", "macho", "二进制", "class-dump", "头文件"]
        case .environment: return ["env", "环境", "检测", "依赖", "工具"]
        case .about: return ["about", "关于", "更新", "外观", "背景", "语言", "主题", "颜色"]
        case .opensource: return ["opensource", "开源", "致谢", "license"]
        }
    }
}
