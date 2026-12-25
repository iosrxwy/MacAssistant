import SwiftUI
import AppKit
import MacAssistantKit

struct MemoryView: View {
    @StateObject private var iconProvider = ProcessIconProvider()
    @State private var snapshot: MemorySnapshot?
    @State private var processes: [ProcessMemoryInfo] = []
    @State private var processByPID: [Int32: ProcessMemoryInfo] = [:]
    @State private var mainProcessByBundle: [String: ProcessMemoryInfo] = [:]
    @State private var selectedID: String?
    @State private var query = ""
    @State private var sort: ProcessListSort = .memory
    @State private var grouped = true
    @State private var expandedGroups: Set<String> = []
    @State private var cpuHistory: [Int32: ProcessCPUSample] = [:]
    @State private var seenPIDs: Set<Int32>?
    @State private var freshUntil: [Int32: Date] = [:]
    @State private var inspection: ProcessInspection?
    @State private var detailLoading = false
    @State private var sampleSheet: SampleSheet?
    @State private var sampling = false
    @State private var busy = false
    @State private var live = true
    @State private var statusText = ""
    @State private var showingTopProcessHint = false
    @State private var pendingSignal: PendingSignal?
    @State private var showPurgeConfirmation = false
    @State private var developerOperationsExpanded = false
    @State private var loadGeneration = 0
    @State private var isLoading = false
    @State private var terminateRefreshTask: Task<Void, Never>?
    @State private var detailTask: Task<Void, Never>?
    @State private var detailRequestID = 0
    @State private var sampleTask: Task<Void, Never>?
    @State private var sampleRequestID = 0
    @State private var dataVersion = 0
    @State private var derivedCache = MemoryListDerivedCache()

    private var filteredProcesses: [ProcessMemoryInfo] { derived().filteredProcesses }

    private var selectedProcess: ProcessMemoryInfo? { derived().selectedProcess }

    private var searching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var totalMemory: UInt64 { derived().totalMemory }

    /// 过滤、分组、选中项只在数据或交互状态变化时算一次；
    /// SwiftUI 单次 body 求值会多次读取这些值，避免重复分组和重复追溯父链。
    private func derived() -> MemoryListDerived {
        if let cached = derivedCache.value(
            version: dataVersion,
            query: query,
            sort: sort,
            grouped: grouped,
            expandedGroups: expandedGroups,
            selectedID: selectedID
        ) {
            return cached
        }
        let filtered = computeFilteredProcesses()
        let entries = computeListEntries(filtered)
        let value = MemoryListDerived(
            filteredProcesses: filtered,
            totalMemory: filtered.reduce(0) { $0 + $1.memoryBytes },
            entries: entries,
            selectedProcess: process(for: selectedID, among: processes)
        )
        derivedCache.store(
            value,
            version: dataVersion,
            query: query,
            sort: sort,
            grouped: grouped,
            expandedGroups: expandedGroups,
            selectedID: selectedID
        )
        return value
    }

    private func computeFilteredProcesses() -> [ProcessMemoryInfo] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return processes }
        return processes.filter { process in
            if process.matches(needle) { return true }
            // 搜 App 名时，把该 App 启动的 node / grok 等命令行子进程也一并筛出来。
            guard let app = ProcessLineage.owningApplication(
                for: process,
                byPID: processByPID,
                mainByBundle: mainProcessByBundle
            ) else { return false }
            return app.displayName.localizedCaseInsensitiveContains(needle)
        }
    }

    var body: some View {
        FeatureScaffold(title: L("memoryview.title"), subtitle: L("memoryview.subtitle")) {
            pressureSection
            processSection
            if !statusText.isEmpty {
                NoticeBanner(text: statusText, icon: "info.circle.fill", tint: .appAccent) {
                    statusText = ""
                }
                .accessibilityIdentifier("memory.status")
            }
        } trailing: {
            HStack(spacing: 10) {
                Toggle(isOn: $live) {
                    Label(L("dashboard.live"), systemImage: "dot.radiowaves.left.and.right")
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(L("memoryview.live.help"))
                .accessibilityIdentifier("memory.live")

                Button {
                    Task { await refresh(markBusy: true, force: true) }
                } label: {
                    Label(L("memoryview.refresh"), systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(busy)
                .softActionButtonStyle(.secondary)
                .accessibilityIdentifier("memory.refresh")
            }
        }
        .task(id: live) {
            if !live {
                terminateRefreshTask?.cancel()
                terminateRefreshTask = nil
            }
            await refresh(markBusy: snapshot == nil)
            guard live else { return }
            while live, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard live, !Task.isCancelled else { break }
                if busy { continue }
                await refresh()
            }
        }
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(
                for: NSWorkspace.didTerminateApplicationNotification
            )
        ) { _ in
            guard live, !busy else { return }
            terminateRefreshTask?.cancel()
            terminateRefreshTask = Task {
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled else { return }
                await refresh(force: true)
            }
        }
        .onDisappear {
            terminateRefreshTask?.cancel()
            terminateRefreshTask = nil
            detailTask?.cancel()
            detailTask = nil
            detailRequestID &+= 1
            detailLoading = false
            sampleTask?.cancel()
            sampleTask = nil
            sampleRequestID &+= 1
            sampling = false
        }
        .alert(item: $pendingSignal) { pending in
            confirmation(for: pending)
        }
        .sheet(item: $inspection) { inspection in
            ProcessDetailSheet(inspection: inspection)
        }
        .sheet(item: $sampleSheet) { sheet in
            ProcessSampleSheet(name: sheet.name, result: sheet.result)
        }
        .alert(L("memoryview.purge.confirmTitle"), isPresented: $showPurgeConfirmation) {
            if MemoryService.purgeAvailable {
                Button(L("memoryview.purge.confirm"), role: .destructive) {
                    purge()
                }
            }
            Button(L("common.cancel"), role: .cancel) {}
        } message: {
            Text(
                MemoryService.purgeOperation.explanation
                + "\n\n"
                + L("memoryview.purge.confirmDetail")
            )
        }
    }

    private var pressureSection: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(L("memoryview.pressure"), systemImage: "memorychip")
                        .font(.headline)
                    Spacer()
                    if let snapshot {
                        Label(snapshot.pressureLevel.label, systemImage: pressureIcon(snapshot.pressureLevel))
                            .foregroundStyle(pressureColor(snapshot.pressureLevel))
                            .accessibilityIdentifier("memory.pressure")
                    } else if busy {
                        ProgressView().controlSize(.small)
                    }
                }

                if let snapshot {
                    HStack(spacing: 20) {
                        metric(L("memoryview.metric.physical"), snapshot.physical)
                        metric(L("memoryview.metric.used"), snapshot.used)
                        metric(L("memoryview.metric.cached"), snapshot.cached)
                        metric(L("memoryview.metric.compressed"), snapshot.compressed)
                        metric(L("memoryview.metric.swap"), snapshot.swapUsed)
                    }
                    .accessibilityElement(children: .contain)

                    if snapshot.physical > 0 {
                        ProgressView(value: snapshot.usedFraction, total: 1)
                            .tint(pressureColor(snapshot.pressureLevel))
                            .accessibilityLabel(L("memoryview.pressure.accessibility"))
                            .accessibilityValue(
                                L(
                                    "memoryview.pressure.value",
                                    snapshot.pressureLevel.label,
                                    snapshot.usedPercent
                                )
                            )
                    }
                }

                HStack {
                    Button {
                        showingTopProcessHint = true
                        applyTopProcessHint()
                    } label: {
                        Label(L("memoryview.showTopProcess"), systemImage: "list.number")
                    }
                    .softActionButtonStyle(.secondary)
                    .controlSize(.small)
                    .disabled(busy || processes.isEmpty)
                    .accessibilityHint(L("memoryview.showTopProcess.hint"))
                    .accessibilityIdentifier("memory.quickRelease")
                    Spacer()
                }

                DisclosureGroup(L("memoryview.developer"), isExpanded: $developerOperationsExpanded) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(MemoryService.purgeOperation.explanation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button(role: .destructive) {
                            showPurgeConfirmation = true
                        } label: {
                            Label(L("memoryview.runPurge"), systemImage: "externaldrive.badge.xmark")
                        }
                        .softActionButtonStyle(.destructive)
                        .controlSize(.small)
                        .disabled(busy || !MemoryService.purgeAvailable)
                        .accessibilityIdentifier("memory.developerPurge")
                    }
                    .padding(.top, 6)
                }
                .font(.callout)
            }
        }
    }

    private var processSection: some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text(L("memoryview.processes"))
                        .font(.headline)
                        .fixedSize()
                    Text("\(filteredProcesses.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(L("memoryview.processes.total", MemoryService.formatBytes(totalMemory)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    SoftSearchField(
                        placeholder: L("memoryview.search"),
                        text: $query
                    )
                    .frame(width: 240)
                    .accessibilityLabel(L("memoryview.search.accessibility"))
                    .accessibilityIdentifier("memory.search")
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 8)

                HStack(spacing: 8) {
                    Toggle(isOn: $grouped) {
                        Label(L("memoryview.group"), systemImage: "square.stack.3d.up")
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .help(L("memoryview.group.help"))
                    .accessibilityIdentifier("memory.group")
                    Spacer()
                    processActions
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)

                Divider()

                processColumns
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)

                List(selection: $selectedID) {
                    ForEach(derived().entries) { entry in
                        listRow(entry)
                            .tag(entry.id)
                            .sceneListRowFill()
                    }
                }
                .listStyle(.inset)
                .sceneListChrome()
                .frame(minHeight: 270, idealHeight: 360)
                .accessibilityIdentifier("memory.processList")
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var processActions: some View {
        HStack(spacing: 6) {
            Button {
                openDetail()
            } label: {
                Label(L("memoryview.detail"), systemImage: "info.circle")
            }
            .softActionButtonStyle(.secondary)
            .disabled(selectedProcess == nil || detailLoading || busy)
            .help(L("memoryview.detail.help"))
            .accessibilityIdentifier("memory.detail")
            Button {
                bringSelectionToFront()
            } label: {
                Label(L("memoryview.front"), systemImage: "macwindow.on.rectangle")
            }
            .softActionButtonStyle(.secondary)
            .disabled(selectedProcess == nil || busy)
            .help(L("memoryview.front.help"))
            .accessibilityIdentifier("memory.front")
            Button {
                sampleSelection()
            } label: {
                Label(L("memoryview.sample"), systemImage: "waveform.path.ecg")
            }
            .softActionButtonStyle(.secondary)
            .disabled(selectedProcess == nil || sampling || busy)
            .help(L("memoryview.sample.help"))
            .accessibilityIdentifier("memory.sample")
            Button(selectedProcess?.isStopped == true ? L("memoryview.resume") : L("memoryview.freeze")) {
                guard let selectedProcess else { return }
                let signal: ProcessSignal = selectedProcess.isStopped ? .resume : .suspend
                do {
                    let targets = try MemoryService.suspensionTargets(
                        for: selectedProcess,
                        among: processes,
                        action: signal
                    )
                    pendingSignal = PendingSignal(
                        process: selectedProcess,
                        signal: signal,
                        targets: targets
                    )
                } catch {
                    showingTopProcessHint = false
                    statusText = error.localizedDescription
                }
            }
            .softActionButtonStyle(.secondary)
            .disabled(selectedProcess == nil || busy)
            .help(selectedProcess?.isStopped == true ? L("memoryview.resume.hint") : L("memoryview.freeze.hint"))
            .accessibilityHint(selectedProcess?.isStopped == true ? L("memoryview.resume.hint") : L("memoryview.freeze.hint"))
            .accessibilityIdentifier(selectedProcess?.isStopped == true ? "memory.resume" : "memory.freeze")
            Button(L("memoryview.quit"), role: .destructive) {
                if let selectedProcess {
                    pendingSignal = PendingSignal(process: selectedProcess, signal: .terminate)
                }
            }
            .softActionButtonStyle(.secondary)
            .disabled(selectedProcess == nil || busy)
            .accessibilityHint(L("memoryview.quit.hint"))
            Button(L("memoryview.forceQuit"), role: .destructive) {
                if let selectedProcess {
                    pendingSignal = PendingSignal(process: selectedProcess, signal: .kill)
                }
            }
            .softActionButtonStyle(.destructive)
            .disabled(selectedProcess == nil || busy)
            .accessibilityHint(L("memoryview.forceQuit.hint"))
        }
        .controlSize(.small)
    }

    private var processColumns: some View {
        HStack(spacing: 10) {
            sortButton(.name, L("memoryview.column.name"), help: nil)
            Spacer()
            sortButton(.cpu, L("memoryview.column.cpu"), help: L("memoryview.column.cpu.help"))
                .frame(width: 72, alignment: .trailing)
            sortButton(.memory, L("memoryview.column.memory"), help: nil)
                .frame(width: 148, alignment: .trailing)
        }
    }

    private func sortButton(_ kind: ProcessListSort, _ title: String, help: String?) -> some View {
        Button {
            sort = kind
        } label: {
            Text(title)
                .font(.caption.weight(sort == kind ? .semibold : .regular))
                .foregroundStyle(sort == kind ? Color.appAccent : Color.secondary)
        }
        .buttonStyle(.borderless)
        .help(help ?? title)
        .accessibilityIdentifier(sortIdentifier(kind))
        .accessibilityAddTraits(sort == kind ? .isSelected : [])
    }

    private func rowIcon(_ entry: ProcessListEntry) -> NSImage {
        if let process = entry.iconProcess {
            if process.applicationBundlePath == nil, process.attribution?.kind == .systemService {
                return iconProvider.systemServiceIcon(for: process)
            }
            return iconProvider.icon(for: process)
        }
        return NSImage(systemSymbolName: "app", accessibilityDescription: L("memoryview.icon.app"))
            ?? NSImage(size: NSSize(width: 24, height: 24))
    }

    private func listRow(_ entry: ProcessListEntry) -> some View {
        HStack(spacing: 8) {
            if let group = entry.group {
                Button {
                    toggle(group)
                } label: {
                    Image(systemName: isExpanded(group) ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .frame(width: 14)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L("memoryview.group"))
            } else if entry.depth > 0 {
                Color.clear.frame(width: 14)
            }
            ProcessMemoryRow(
                title: entry.title,
                subtitle: entry.subtitle,
                stopped: entry.stopped,
                fresh: entry.fresh,
                cpuPercent: entry.cpuPercent,
                memoryBytes: entry.memoryBytes,
                physicalMemory: snapshot?.physical ?? 0,
                icon: rowIcon(entry),
                ownerBadge: entry.ownerBadge
            )
        }
        .padding(.vertical, 3)
    }

    private func metric(_ title: String, _ bytes: UInt64) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(MemoryService.formatBytes(bytes))
                .font(.callout.monospacedDigit().weight(.medium))
        }
    }

    private func refresh(markBusy: Bool = false, force: Bool = false) async {
        if isLoading && !force && !markBusy { return }
        if markBusy {
            busy = true
        }
        isLoading = true
        loadGeneration += 1
        let generation = loadGeneration
        defer {
            if generation == loadGeneration {
                isLoading = false
            }
            if markBusy { busy = false }
        }
        do {
            let result = try await Task.detached(priority: .utility) {
                (try MemoryService.snapshot(), try MemoryService.processes())
            }.value
            guard generation == loadGeneration else { return }
            let stamped = ProcessCPUAccounting.annotate(result.1, history: cpuHistory, now: Date())
            cpuHistory = stamped.history
            apply(snapshot: result.0, processes: stamped.processes)
        } catch {
            guard generation == loadGeneration, markBusy else { return }
            statusText = error.localizedDescription
        }
    }

    private func apply(snapshot newSnapshot: MemorySnapshot, processes newProcesses: [ProcessMemoryInfo]) {
        if snapshot != newSnapshot {
            snapshot = newSnapshot
        }
        noteArrivals(newProcesses)
        if processes.map(\.pid) != newProcesses.map(\.pid) {
            iconProvider.retain(processes: newProcesses)
        }
        if processes != newProcesses {
            processes = newProcesses
            processByPID = Dictionary(
                newProcesses.map { ($0.pid, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            mainProcessByBundle = ProcessLineage.mainProcessesByBundle(newProcesses)
            dataVersion &+= 1
        }
        if process(for: selectedID, among: processes) == nil {
            selectedID = nil
        }
        applyTopProcessHint()
    }

    private func applyTopProcessHint() {
        guard showingTopProcessHint else { return }
        if let process = processes.first {
            selectedID = "p:\(process.pid)"
            statusText = L(
                "memoryview.topProcess",
                process.displayName,
                MemoryService.formatBytes(process.memoryBytes)
            )
        } else if !statusText.isEmpty {
            statusText = ""
        }
    }

    private func confirmation(for pending: PendingSignal) -> Alert {
        switch pending.signal {
        case .suspend:
            return Alert(
                title: Text(L("memoryview.alert.freeze")),
                message: Text(L(
                    "memoryview.alert.freeze.detail",
                    pending.process.displayName,
                    pending.targets.count
                )),
                primaryButton: .default(Text(L("memoryview.freeze"))) {
                    send(pending.signal, to: pending.process, targets: pending.targets)
                },
                secondaryButton: .cancel()
            )
        case .resume:
            return Alert(
                title: Text(L("memoryview.alert.resume")),
                message: Text(L(
                    "memoryview.alert.resume.detail",
                    pending.process.displayName,
                    pending.targets.count
                )),
                primaryButton: .default(Text(L("memoryview.resume"))) {
                    send(pending.signal, to: pending.process, targets: pending.targets)
                },
                secondaryButton: .cancel()
            )
        case .terminate, .kill:
            let force = pending.signal == .kill
            return Alert(
                title: Text(force ? L("memoryview.alert.forceQuit") : L("memoryview.alert.quit")),
                message: Text(
                    L("memoryview.alert.process", pending.process.displayName, Int(pending.process.pid))
                    + "\n"
                    + (force
                       ? L("memoryview.alert.kill.detail")
                       : L("memoryview.alert.terminate.detail"))
                ),
                primaryButton: .destructive(
                    Text(force ? L("memoryview.forceQuit") : L("memoryview.quit"))
                ) {
                    send(pending.signal, to: pending.process)
                },
                secondaryButton: .cancel()
            )
        }
    }

    private func send(
        _ signal: ProcessSignal,
        to process: ProcessMemoryInfo,
        targets: [ProcessMemoryInfo]? = nil
    ) {
        showingTopProcessHint = false
        busy = true
        let batch = targets ?? [process]
        Task {
            do {
                if signal == .suspend || signal == .resume {
                    let result = await Task.detached {
                        MemoryService.send(signal, to: batch)
                    }.value
                    if result.sent == 0 {
                        statusText = result.failure ?? L("memoryview.signal.failed")
                    } else if let failure = result.failure {
                        statusText = L("memoryview.signal.partial", result.sent, failure)
                    } else {
                        statusText = L(
                            signal == .suspend ? "memoryview.frozen.result" : "memoryview.resumed.result",
                            process.displayName,
                            result.sent
                        )
                    }
                } else {
                    try await Task.detached {
                        try MemoryService.send(signal, to: process)
                    }.value
                    statusText = L(
                        "memoryview.signalSent",
                        process.displayName,
                        Int(process.pid),
                        signal == .terminate ? "SIGTERM" : "SIGKILL"
                    )
                }
                try? await Task.sleep(nanoseconds: 600_000_000)
                await refresh(force: true)
            } catch {
                statusText = error.localizedDescription
            }
            busy = false
        }
    }

    private func purge() {
        busy = true
        let before = snapshot
        statusText = L("memoryview.waitingAuthorization")
        Task {
            do {
                _ = try await Task.detached {
                    try MemoryService.purgeFileCache()
                }.value
                try? await Task.sleep(nanoseconds: 800_000_000)
                let after = try await Task.detached { try MemoryService.snapshot() }.value
                snapshot = after
                let unknown = L("memoryview.unknown")
                let beforeUsed = before.map { MemoryService.formatBytes($0.used) } ?? unknown
                statusText = L(
                    "memoryview.purge.result",
                    beforeUsed,
                    MemoryService.formatBytes(after.used),
                    before?.pressureLevel.label ?? unknown,
                    after.pressureLevel.label
                )
            } catch {
                statusText = error.localizedDescription
            }
            busy = false
        }
    }

    private func computeListEntries(_ filtered: [ProcessMemoryInfo]) -> [ProcessListEntry] {
        if grouped {
            return ProcessListOrganizer.groups(from: filtered, sort: sort).flatMap { group in
                var rows = [groupEntry(group)]
                if group.processes.count > 1, isExpanded(group) {
                    rows.append(contentsOf: group.processes.map { processEntry($0, depth: 1) })
                }
                return rows
            }
        }
        return ProcessListOrganizer.sorted(filtered, by: sort).map { processEntry($0, depth: 0) }
    }

    private func groupEntry(_ group: ProcessAppGroup) -> ProcessListEntry {
        if group.processes.count == 1, let process = group.processes.first {
            return processEntry(process, depth: 0)
        }
        let iconProcess = group.primaryProcess ?? group.processes.first
        return ProcessListEntry(
            id: "g:\(group.id)",
            title: group.displayName,
            subtitle: L("memoryview.group.count", group.processes.count),
            stopped: group.isStopped,
            fresh: false,
            cpuPercent: group.cpuPercent,
            memoryBytes: group.memoryBytes,
            iconProcess: iconProcess,
            group: group,
            depth: 0,
            ownerBadge: nil
        )
    }

    private func processEntry(_ process: ProcessMemoryInfo, depth: Int) -> ProcessListEntry {
        let owningApp = ProcessLineage.owningApplication(
            for: process,
            byPID: processByPID,
            mainByBundle: mainProcessByBundle
        )
        // 不在应用组里的命令行子进程，用带 App 图标的小徽标明确标出「由哪个 App 启动」；
        // 没有启动者但有归属 App（如 agy → Antigravity）时，用归属 App 的图标和名称作徽标。
        let badge: ProcessOwnerBadge?
        if depth == 0, let app = owningApp, app.pid != process.pid {
            badge = ProcessOwnerBadge(name: app.displayName, icon: iconProvider.icon(for: app))
        } else if depth == 0,
                  let attribution = process.attribution,
                  attribution.kind == .cli,
                  let bundle = attribution.appBundlePath,
                  bundle != process.applicationBundlePath {
            badge = ProcessOwnerBadge(name: attribution.owner, icon: iconProvider.bundleIcon(for: bundle))
        } else {
            badge = nil
        }
        return ProcessListEntry(
            id: "p:\(process.pid)",
            title: process.displayName,
            subtitle: processSubtitle(process, badgeName: badge?.name, owningApp: owningApp),
            stopped: process.isStopped,
            fresh: isFresh(process.pid),
            cpuPercent: process.cpuPercent,
            memoryBytes: process.memoryBytes,
            iconProcess: process,
            group: nil,
            depth: depth,
            ownerBadge: badge
        )
    }

    private func processSubtitle(
        _ process: ProcessMemoryInfo,
        badgeName: String? = nil,
        owningApp: ProcessMemoryInfo?
    ) -> String {
        let pid = "PID \(process.pid)"
        var parts: [String] = []
        // 归属软件：node → rea-agents / Claude Code 等；来源 App 由标题行徽标或分组头表达。
        if let attribution = process.attribution {
            // 徽标已经显示同一个 App 名称时不再重复。
            if attribution.owner.caseInsensitiveCompare(badgeName ?? "") != .orderedSame {
                parts.append(attribution.owner)
            }
        } else if owningApp == nil,
                  let launcher = ProcessLineage.launcher(for: process, byPID: processByPID) {
            let launcherName = launcher.attribution?.owner ?? launcher.displayName
            if launcherName != process.displayName {
                parts.append(L("memoryview.attribution.launchedBy", launcherName))
            }
        }
        if let remark = process.remark, !remark.isEmpty {
            parts.append(remark)
        } else if parts.isEmpty,
                  process.displayName.compare(process.name, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame {
            parts.append(process.name)
        } else if parts.isEmpty,
                  process.applicationBundlePath != nil,
                  MemoryService.isApplicationMainProcess(process) {
            parts.append(L("memoryview.icon.app"))
        }
        parts.append(pid)
        return parts.joined(separator: " · ")
    }

    private func isExpanded(_ group: ProcessAppGroup) -> Bool {
        searching || expandedGroups.contains(group.id)
    }

    private func toggle(_ group: ProcessAppGroup) {
        if expandedGroups.contains(group.id) {
            expandedGroups.remove(group.id)
        } else {
            expandedGroups.insert(group.id)
        }
    }

    private func process(for selection: String?, among processes: [ProcessMemoryInfo]) -> ProcessMemoryInfo? {
        guard let selection else { return nil }
        if selection.hasPrefix("p:"), let pid = Int32(selection.dropFirst(2)) {
            return processByPID[pid] ?? processes.first { $0.pid == pid }
        }
        guard selection.hasPrefix("g:") else { return nil }
        let groupID = String(selection.dropFirst(2))
        if let main = mainProcessByBundle[groupID] {
            return main
        }
        let members = processes.filter {
            ProcessListOrganizer.groupKey(for: $0, byPID: processByPID, mainByBundle: mainProcessByBundle) == groupID
        }
        if let app = members.first(where: {
            $0.applicationBundlePath == groupID && MemoryService.isApplicationMainProcess($0)
        }) {
            return app
        }
        return members.first(where: MemoryService.isApplicationMainProcess) ?? members.first
    }

    private func noteArrivals(_ processes: [ProcessMemoryInfo], now: Date = Date()) {
        let fresh = ProcessArrival.freshPIDs(previous: seenPIDs, current: processes.map(\.pid))
        seenPIDs = Set(processes.map(\.pid))
        let expiry = now.addingTimeInterval(4)
        for pid in fresh {
            freshUntil[pid] = expiry
        }
        freshUntil = freshUntil.filter { seenPIDs?.contains($0.key) == true && $0.value > now }
    }

    private func isFresh(_ pid: Int32) -> Bool {
        guard let until = freshUntil[pid] else { return false }
        return until > Date()
    }

    private func sortIdentifier(_ kind: ProcessListSort) -> String {
        switch kind {
        case .name: return "memory.sort.name"
        case .cpu: return "memory.sort.cpu"
        case .memory: return "memory.sort.memory"
        }
    }

    private func openDetail() {
        guard let selectedProcess else { return }
        detailTask?.cancel()
        detailRequestID &+= 1
        let requestID = detailRequestID
        detailLoading = true
        let peers = processes
        detailTask = Task {
            let result = await Task.detached(priority: .userInitiated) {
                ProcessInspectionService.inspect(selectedProcess, among: peers)
            }.value
            guard !Task.isCancelled, requestID == detailRequestID else { return }
            inspection = result
            detailLoading = false
            detailTask = nil
        }
    }

    private func bringSelectionToFront() {
        guard let selectedProcess else { return }
        showingTopProcessHint = false
        if bringToFront(selectedProcess) {
            statusText = ""
        } else {
            statusText = L("memoryview.front.failed")
        }
    }

    private func bringToFront(_ process: ProcessMemoryInfo) -> Bool {
        if let direct = NSRunningApplication(processIdentifier: process.pid),
           direct.activationPolicy == .regular {
            return direct.activate(options: [.activateAllWindows])
        }
        guard let bundle = process.applicationBundlePath else { return false }
        guard let app = NSWorkspace.shared.runningApplications.first(where: { running in
            running.bundleURL?.standardizedFileURL.path == bundle && running.activationPolicy == .regular
        }) else { return false }
        return app.activate(options: [.activateAllWindows])
    }

    private func sampleSelection() {
        guard let selectedProcess else { return }
        sampleTask?.cancel()
        sampleRequestID &+= 1
        let requestID = sampleRequestID
        sampling = true
        showingTopProcessHint = false
        statusText = L("memoryview.sample.running")
        let targetPID = selectedProcess.pid
        let targetName = selectedProcess.name
        let displayName = selectedProcess.displayName
        sampleTask = Task {
            do {
                let result = try await MemoryService.sampleAsync(
                    pid: targetPID,
                    processName: targetName
                )
                guard !Task.isCancelled, requestID == sampleRequestID else { return }
                sampleSheet = SampleSheet(name: displayName, result: result)
                statusText = ""
            } catch is CancellationError {
                guard requestID == sampleRequestID else { return }
                if statusText == L("memoryview.sample.running") {
                    statusText = ""
                }
            } catch {
                guard !Task.isCancelled, requestID == sampleRequestID else { return }
                statusText = error.localizedDescription
            }
            if requestID == sampleRequestID {
                sampling = false
                sampleTask = nil
            }
        }
    }

    private func pressureColor(_ level: MemoryPressureLevel) -> Color {
        switch level {
        case .healthy: return .green
        case .warning: return .orange
        case .critical: return .red
        case .unknown: return .secondary
        }
    }

    private func pressureIcon(_ level: MemoryPressureLevel) -> String {
        switch level {
        case .healthy: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        case .unknown: return "questionmark.circle"
        }
    }
}

private struct ProcessOwnerBadge {
    let name: String
    let icon: NSImage
}

private struct MemoryListDerived {
    let filteredProcesses: [ProcessMemoryInfo]
    let totalMemory: UInt64
    let entries: [ProcessListEntry]
    let selectedProcess: ProcessMemoryInfo?
}

/// 缓存列表派生结果。命中判断只比较版本号与少量交互状态，O(1)。
private final class MemoryListDerivedCache {
    private var version = -1
    private var query = ""
    private var sort: ProcessListSort = .memory
    private var grouped = true
    private var expandedGroups: Set<String> = []
    private var selectedID: String?
    private var stored: MemoryListDerived?

    func value(
        version: Int,
        query: String,
        sort: ProcessListSort,
        grouped: Bool,
        expandedGroups: Set<String>,
        selectedID: String?
    ) -> MemoryListDerived? {
        guard version == self.version,
              query == self.query,
              sort == self.sort,
              grouped == self.grouped,
              expandedGroups == self.expandedGroups,
              selectedID == self.selectedID else { return nil }
        return stored
    }

    func store(
        _ value: MemoryListDerived,
        version: Int,
        query: String,
        sort: ProcessListSort,
        grouped: Bool,
        expandedGroups: Set<String>,
        selectedID: String?
    ) {
        self.version = version
        self.query = query
        self.sort = sort
        self.grouped = grouped
        self.expandedGroups = expandedGroups
        self.selectedID = selectedID
        stored = value
    }
}

private struct ProcessListEntry: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let stopped: Bool
    let fresh: Bool
    let cpuPercent: Double?
    let memoryBytes: UInt64
    let iconProcess: ProcessMemoryInfo?
    let group: ProcessAppGroup?
    let depth: Int
    /// 未归组时展示「由哪个 App 启动」的小徽标（App 图标 + 名称）。
    let ownerBadge: ProcessOwnerBadge?
}

private struct ProcessMemoryRow: View {
    let title: String
    let subtitle: String
    let stopped: Bool
    let fresh: Bool
    let cpuPercent: Double?
    let memoryBytes: UInt64
    let physicalMemory: UInt64
    let icon: NSImage
    let ownerBadge: ProcessOwnerBadge?

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(title)
                        .lineLimit(1)
                    if let ownerBadge {
                        ownerBadgeView(ownerBadge)
                    }
                    if stopped {
                        badge(L("memoryview.frozen"), color: .orange)
                    }
                    if fresh {
                        badge(L("memoryview.new"), color: .blue)
                    }
                }
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Text(cpuText)
                .font(.callout.monospacedDigit())
                .foregroundStyle(cpuPercent == nil ? Color.secondary : Color.primary)
                .frame(width: 72, alignment: .trailing)
            Text(MemoryService.formatBytes(memoryBytes))
                .font(.callout.monospacedDigit())
                .frame(width: 88, alignment: .trailing)
            Text(memoryShare)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
        .opacity(stopped ? 0.72 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var cpuText: String {
        guard let cpuPercent else { return "" }
        return ProcessCPUAccounting.format(cpuPercent)
    }

    private var memoryShare: String {
        guard physicalMemory > 0 else { return "" }
        return String(format: "%.1f%%", Double(memoryBytes) / Double(physicalMemory) * 100)
    }

    private var accessibilityText: String {
        var spoken = subtitle.isEmpty ? title : "\(title)，\(subtitle)"
        if let ownerBadge {
            spoken += "，\(L("memoryview.attribution.launchedBy", ownerBadge.name))"
        }
        if stopped {
            spoken += "，\(L("memoryview.frozen"))"
        }
        if fresh {
            spoken += "，\(L("memoryview.new"))"
        }
        if let cpuPercent {
            return L(
                "memoryview.row.accessibility.cpu",
                spoken,
                ProcessCPUAccounting.format(cpuPercent),
                MemoryService.formatBytes(memoryBytes)
            )
        }
        return L(
            "memoryview.row.accessibility",
            spoken,
            MemoryService.formatBytes(memoryBytes)
        )
    }

    private func ownerBadgeView(_ badge: ProcessOwnerBadge) -> some View {
        HStack(spacing: 3) {
            Image(nsImage: badge.icon)
                .resizable()
                .frame(width: 14, height: 14)
            Text(badge.name)
                .lineLimit(1)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .insetSurfaceBackground(
            Capsule(),
            legacyFill: Color.secondary.opacity(0.14),
            glassFill: AnyShapeStyle(Color.secondary.opacity(0.18)),
            stroke: Color.secondary.opacity(0.26)
        )
        .accessibilityLabel(L("memoryview.attribution.launchedBy", badge.name))
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .insetSurfaceBackground(
                Capsule(),
                legacyFill: color.opacity(0.15),
                glassFill: AnyShapeStyle(color.opacity(0.22)),
                stroke: color.opacity(0.30)
            )
    }
}

private struct SampleSheet: Identifiable {
    let id = UUID()
    let name: String
    let result: ProcessSampleResult
}

private struct ProcessDetailSheet: View {
    let inspection: ProcessInspection
    @SwiftUI.Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(inspection.displayName)
                    .font(.title3.weight(.semibold))
                Text("PID \(inspection.pid)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("common.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    detailGrid
                    commandSection
                    signatureSection
                    portSection
                    fileSection
                }
            }
        }
        .padding(20)
        .frame(width: 640, height: 560)
    }

    private var detailGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            gridRow(L("memoryview.detail.user"), inspection.userName)
            gridRow(L("memoryview.detail.owningApp"), owningAppText)
            gridRow(L("memoryview.detail.attribution"), attributionText)
            gridRow(L("memoryview.detail.parent"), parentText)
            gridRow(L("memoryview.detail.started"), startText)
            gridRow(L("memoryview.detail.path"), inspection.executablePath)
        }
    }

    private var owningAppText: String {
        guard let name = inspection.owningAppName, !name.isEmpty else { return L("memoryview.detail.none") }
        if let pid = inspection.owningAppPID { return "\(name) · PID \(pid)" }
        return name
    }

    private var attributionText: String {
        guard let attribution = inspection.attribution else { return L("memoryview.detail.none") }
        guard let detail = attribution.detail, !detail.isEmpty else { return attribution.owner }
        return "\(attribution.owner) · \(detail)"
    }

    private var commandSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(L("memoryview.detail.command"))
            Text(inspection.commandLine.isEmpty ? L("memoryview.detail.none") : inspection.commandLine)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                CopyButton(text: inspection.commandLine)
                Button(L("memoryview.detail.reveal")) {
                    reveal(inspection.executablePath)
                }
                .disabled(!FileManager.default.fileExists(atPath: inspection.executablePath))
            }
        }
    }

    private var signatureSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(L("memoryview.detail.signature"))
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                gridRow(L("memoryview.detail.signature"), signatureKind)
                gridRow(L("memoryview.detail.authority"), inspection.signature.authority ?? L("memoryview.detail.none"))
                gridRow(L("memoryview.detail.team"), inspection.signature.teamID ?? L("memoryview.detail.none"))
                gridRow(L("memoryview.detail.sandbox"), yesNo(inspection.signature.isSandboxed))
                gridRow(L("memoryview.detail.notarized"), yesNo(inspection.signature.hasNotarizationTicket))
            }
        }
    }

    private var portSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(L("memoryview.detail.ports"))
            if inspection.listeningPorts.isEmpty {
                Text(L("memoryview.detail.none")).foregroundStyle(.secondary)
            } else {
                ForEach(inspection.listeningPorts) { port in
                    Text(port.display).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
        }
    }

    private var fileSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(L("memoryview.detail.files"))
            if inspection.openFiles.isEmpty {
                Text(L("memoryview.detail.none")).foregroundStyle(.secondary)
            } else {
                ForEach(inspection.openFiles) { file in
                    Text(file.path)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)
                }
                if inspection.omittedFileCount > 0 {
                    Text(L("memoryview.detail.files.more", inspection.omittedFileCount))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var parentText: String {
        if !inspection.ancestors.isEmpty {
            return inspection.ancestors
                .map { "\($0.name) · PID \($0.pid)" }
                .joined(separator: " ← ")
        }
        guard inspection.parentPID > 1 else { return L("memoryview.detail.none") }
        if let parentName = inspection.parentName, !parentName.isEmpty {
            return "\(parentName) · PID \(inspection.parentPID)"
        }
        return "PID \(inspection.parentPID)"
    }

    private var startText: String {
        guard let startTime = inspection.startTime else { return L("memoryview.detail.none") }
        return Self.startFormatter.string(from: startTime)
    }

    private var signatureKind: String {
        switch inspection.signature.kind {
        case .apple: return L("memoryview.signature.apple")
        case .developerID: return L("memoryview.signature.developerID")
        case .adHoc: return L("memoryview.signature.adHoc")
        case .other: return L("memoryview.signature.other")
        case .unsigned: return L("memoryview.signature.unsigned")
        case .unavailable: return L("memoryview.signature.unavailable")
        }
    }

    private func yesNo(_ value: Bool?) -> String {
        guard let value else { return L("memoryview.detail.none") }
        return value ? L("memoryview.yes") : L("memoryview.no")
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.headline)
    }

    private func gridRow(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
        }
        .font(.callout)
    }

    private func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private static let startFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}

private struct ProcessSampleSheet: View {
    let name: String
    let result: ProcessSampleResult
    @SwiftUI.Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("memoryview.sample.title"))
                    .font(.title3.weight(.semibold))
                Text(name)
                    .foregroundStyle(.secondary)
                Spacer()
                CopyButton(text: result.text)
                Button(L("common.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            if result.truncated {
                Text(L("memoryview.sample.truncated"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ConsoleView(text: result.text, minHeight: 420)
        }
        .padding(20)
        .frame(width: 760, height: 560)
    }
}

private struct PendingSignal: Identifiable {
    let process: ProcessMemoryInfo
    let signal: ProcessSignal
    var targets: [ProcessMemoryInfo] = []
    var id: String {
        let action: String
        switch signal {
        case .terminate: action = "term"
        case .kill: action = "kill"
        case .suspend: action = "stop"
        case .resume: action = "cont"
        }
        return "\(process.pid)-\(action)"
    }
}

/// AppKit 适配层：NSImage 不进入 Sendable core model，滚动时只读取内存缓存。
@MainActor
private final class ProcessIconProvider: ObservableObject {
    private var cache: [ProcessIconCacheKey: NSImage] = [:]
    private var iconByPID: [Int32: NSImage] = [:]
    private var bundleIconCache: [String: NSImage] = [:]
    private var serviceIconCache: [String: NSImage] = [:]
    private let maximumCachedIcons = 96
    private let iconSize = NSSize(width: 32, height: 32)
    private lazy var appFallbackIcon: NSImage = semanticFallback(hasApplicationBundle: true)
    private lazy var processFallbackIcon: NSImage = semanticFallback(hasApplicationBundle: false)

    func bundleIcon(for bundlePath: String) -> NSImage {
        if let cached = bundleIconCache[bundlePath] {
            return cached
        }
        let image = downsizedIcon(NSWorkspace.shared.icon(forFile: bundlePath))
        if bundleIconCache.count >= 64 {
            bundleIconCache.removeAll(keepingCapacity: true)
        }
        bundleIconCache[bundlePath] = image
        return image
    }

    /// 系统服务不再用统一的黑色齿轮：按服务类型选语义符号，画成带柔和渐变底色的圆角图标。
    func systemServiceIcon(for process: ProcessMemoryInfo) -> NSImage {
        let raw = (process.attribution?.detail ?? process.name).lowercased()
        let styleKey = Self.serviceStyles[raw] != nil ? raw : "generic"
        if let cached = serviceIconCache[styleKey] {
            return cached
        }
        let style = Self.serviceStyles[styleKey] ?? Self.genericServiceStyle
        let image = makeServiceIcon(
            style: style,
            description: process.attribution?.owner ?? process.name
        )
        serviceIconCache[styleKey] = image
        return image
    }

    private struct ServiceIconStyle {
        let symbol: String
        let top: NSColor
        let bottom: NSColor
    }

    private static let genericServiceStyle = ServiceIconStyle(
        symbol: "wrench.and.screwdriver.fill",
        top: NSColor(srgbRed: 0.66, green: 0.71, blue: 0.79, alpha: 1),
        bottom: NSColor(srgbRed: 0.45, green: 0.51, blue: 0.60, alpha: 1)
    )

    private static let serviceStyles: [String: ServiceIconStyle] = {
        let purple = ServiceIconStyle(
            symbol: "sparkles",
            top: NSColor(srgbRed: 0.66, green: 0.55, blue: 0.99, alpha: 1),
            bottom: NSColor(srgbRed: 0.45, green: 0.32, blue: 0.88, alpha: 1)
        )
        let indigo = ServiceIconStyle(
            symbol: "magnifyingglass",
            top: NSColor(srgbRed: 0.50, green: 0.60, blue: 0.99, alpha: 1),
            bottom: NSColor(srgbRed: 0.30, green: 0.38, blue: 0.88, alpha: 1)
        )
        let blue = ServiceIconStyle(
            symbol: "globe",
            top: NSColor(srgbRed: 0.38, green: 0.68, blue: 1.0, alpha: 1),
            bottom: NSColor(srgbRed: 0.14, green: 0.46, blue: 0.92, alpha: 1)
        )
        let teal = ServiceIconStyle(
            symbol: "network",
            top: NSColor(srgbRed: 0.24, green: 0.79, blue: 0.78, alpha: 1),
            bottom: NSColor(srgbRed: 0.06, green: 0.58, blue: 0.64, alpha: 1)
        )
        let green = ServiceIconStyle(
            symbol: "key.fill",
            top: NSColor(srgbRed: 0.34, green: 0.80, blue: 0.50, alpha: 1),
            bottom: NSColor(srgbRed: 0.10, green: 0.60, blue: 0.32, alpha: 1)
        )
        let orange = ServiceIconStyle(
            symbol: "slider.horizontal.3",
            top: NSColor(srgbRed: 1.0, green: 0.71, blue: 0.32, alpha: 1),
            bottom: NSColor(srgbRed: 0.94, green: 0.48, blue: 0.12, alpha: 1)
        )
        let pink = ServiceIconStyle(
            symbol: "film.fill",
            top: NSColor(srgbRed: 0.98, green: 0.54, blue: 0.68, alpha: 1),
            bottom: NSColor(srgbRed: 0.85, green: 0.28, blue: 0.48, alpha: 1)
        )
        let slate = ServiceIconStyle(
            symbol: "building.2.fill",
            top: NSColor(srgbRed: 0.62, green: 0.69, blue: 0.78, alpha: 1),
            bottom: NSColor(srgbRed: 0.40, green: 0.47, blue: 0.58, alpha: 1)
        )
        func variant(_ base: ServiceIconStyle, symbol: String) -> ServiceIconStyle {
            ServiceIconStyle(symbol: symbol, top: base.top, bottom: base.bottom)
        }
        let text = ServiceIconStyle(
            symbol: "textformat",
            top: NSColor(srgbRed: 0.46, green: 0.62, blue: 0.98, alpha: 1),
            bottom: NSColor(srgbRed: 0.26, green: 0.40, blue: 0.86, alpha: 1)
        )
        let iCloud = variant(blue, symbol: "icloud.fill")
        let folder = variant(blue, symbol: "folder.fill")
        let question = variant(blue, symbol: "questionmark.circle.fill")
        let safari = variant(blue, symbol: "safari.fill")
        let upload = variant(blue, symbol: "square.and.arrow.up.fill")
        let arrows = variant(blue, symbol: "arrow.up.arrow.down.circle.fill")
        let checklist = variant(orange, symbol: "checklist")
        let privacy = variant(slate, symbol: "hand.raised.fill")
        let biome = variant(teal, symbol: "arrow.triangle.2.circlepath")
        let gpu = variant(purple, symbol: "square.stack.3d.up.fill")
        return [
            "mtlcompilerservice": purple,
            "nsattributedstringagent": text,
            "mdworker_shared": indigo,
            "mdworker": indigo,
            "mds": indigo,
            "mds_stores": indigo,
            "mdimport": indigo,
            "credentialproviderextensionhelper": green,
            "com.apple.webkit.webcontent": blue,
            "com.apple.webkit.networking": teal,
            "com.apple.webkit.gpu": gpu,
            "com.apple.appkit.xpc.openandsavepanelservice": folder,
            "themewidgetcontrolviewservice": orange,
            "vtdecoderxpcservice": pink,
            "com.apple.icloudhelper": iCloud,
            "cloudd": iCloud,
            "helpd": question,
            "remindd": checklist,
            "biomesyncd": biome,
            "mdmclient": slate,
            "nsurlsessiond": arrows,
            "sharingd": upload,
            "tccd": privacy,
            "com.apple.safariplatformsupport.helper": safari
        ]
    }()

    private func makeServiceIcon(style: ServiceIconStyle, description: String) -> NSImage {
        let side: CGFloat = 32
        let scale: CGFloat = 2
        let pixels = Int(side * scale)
        let size = NSSize(width: side, height: side)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(systemSymbolName: style.symbol, accessibilityDescription: description)
                ?? NSImage(size: size)
        }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            // 系统 App 图标在画布内四周约留 8% 透明边距，这里用相同内缩让两者视觉尺寸一致。
            let inset = NSRect(origin: .zero, size: size).insetBy(dx: 2.5, dy: 2.5)
            let radius = inset.width * 0.24
            let shape = NSBezierPath(roundedRect: inset, xRadius: radius, yRadius: radius)
            NSGradient(starting: style.top, ending: style.bottom)?.draw(in: shape, angle: -90)
            NSColor.white.withAlphaComponent(0.22).setStroke()
            let highlight = NSBezierPath(
                roundedRect: inset.insetBy(dx: 0.5, dy: 0.5),
                xRadius: radius - 0.5,
                yRadius: radius - 0.5
            )
            highlight.lineWidth = 0.9
            highlight.stroke()
            if let base = NSImage(systemSymbolName: style.symbol, accessibilityDescription: description) {
                let configuration = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [.white, style.bottom]))
                let glyph = base.withSymbolConfiguration(configuration) ?? base
                let glyphSize = glyph.size
                let target = NSRect(
                    x: (side - glyphSize.width) / 2,
                    y: (side - glyphSize.height) / 2,
                    width: glyphSize.width,
                    height: glyphSize.height
                )
                glyph.draw(in: target, from: .zero, operation: .sourceOver, fraction: 0.96)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = false
        return image
    }

    func icon(for process: ProcessMemoryInfo) -> NSImage {
        // 列表每次刷新都会重画所有行，按 PID 直接命中，避免重复解析运行中 App 与 bundle 路径。
        if let cached = iconByPID[process.pid] {
            return cached
        }
        let resolution = resolutionContext(for: process)
        if let cached = cache[resolution.key] {
            iconByPID[process.pid] = cached
            return cached
        }

        let source: NSImage
        if resolution.prefersHostBundleIcon,
           let bundlePath = resolution.key.bundlePath,
           FileManager.default.fileExists(atPath: bundlePath) {
            source = NSWorkspace.shared.icon(forFile: bundlePath)
        } else if let runningIcon = resolution.runningApplication?.icon {
            source = runningIcon
        } else if let bundlePath = resolution.key.bundlePath,
                  FileManager.default.fileExists(atPath: bundlePath) {
            source = NSWorkspace.shared.icon(forFile: bundlePath)
        } else {
            // 通用符号无需按数百个 PID 缓存。
            return resolution.key.bundlePath != nil ? appFallbackIcon : processFallbackIcon
        }

        let image = downsizedIcon(source)
        if cache.count >= maximumCachedIcons, let oldest = cache.keys.first {
            cache.removeValue(forKey: oldest)
        }
        cache[resolution.key] = image
        iconByPID[process.pid] = image
        return image
    }

    func retain(processes: [ProcessMemoryInfo]) {
        // 只清理已退出 PID 的缓存；不再为每个进程重新解析一次图标上下文。
        let pids = Set(processes.map(\.pid))
        iconByPID = iconByPID.filter { pids.contains($0.key) }
    }

    private func resolutionContext(
        for process: ProcessMemoryInfo
    ) -> (
        key: ProcessIconCacheKey,
        runningApplication: NSRunningApplication?,
        prefersHostBundleIcon: Bool
    ) {
        let runningApplication = NSRunningApplication(processIdentifier: process.pid)
        let executableBundles = ProcessApplicationResolver.applicationBundlePaths(
            forExecutablePath: process.executablePath
        )
        let runningBundlePath = runningApplication?.bundleURL?.standardizedFileURL.path
        let runningHostPath = runningBundlePath.flatMap {
            ProcessApplicationResolver.applicationBundlePath(forExecutablePath: $0)
        }
        let bundlePath = executableBundles.first
            ?? runningHostPath
            ?? runningBundlePath
            ?? process.attribution?.appBundlePath
        let nestedExecutable = executableBundles.count > 1
        let nestedRunningBundle = runningBundlePath != nil && runningBundlePath != bundlePath
        return (
            ProcessIconCacheKey(pid: process.pid, bundlePath: bundlePath),
            runningApplication,
            nestedExecutable || nestedRunningBundle
        )
    }

    private func semanticFallback(hasApplicationBundle: Bool) -> NSImage {
        let symbol = hasApplicationBundle ? "app" : "terminal"
        return NSImage(
            systemSymbolName: symbol,
            accessibilityDescription: hasApplicationBundle
                ? L("memoryview.icon.app")
                : L("memoryview.icon.process")
        ) ?? NSImage(size: NSSize(width: 24, height: 24))
    }

    /// NSWorkspace / NSRunningApplication 可能返回含 1024px 表示的 App 图标。
    /// 列表只显示 24pt，因此缓存前栅格化为 32px，避免数百个进程占用数百 MB。
    private func downsizedIcon(_ source: NSImage) -> NSImage {
        let result = NSImage(size: iconSize)
        result.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(
            in: NSRect(origin: .zero, size: iconSize),
            from: NSRect(origin: .zero, size: source.size),
            operation: .copy,
            fraction: 1
        )
        result.unlockFocus()
        result.isTemplate = source.isTemplate
        return result
    }
}
