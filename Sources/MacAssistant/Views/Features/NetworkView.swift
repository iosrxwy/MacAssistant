import SwiftUI
import MacAssistantKit

struct NetworkView: View {
    @State private var interfaces = NetworkService.localInterfaces()
    @State private var proxySnapshot = SystemProxySnapshot.readCurrent()
    @State private var ports: [ListeningPort] = []
    @State private var portFilter = ""
    @State private var lookedUp: [PortProcess] = []
    @State private var lookingUp = false
    @State private var publicIP = L("networkview.tapToFetch")
    @State private var loadingPublic = false
    @State private var pingHost = "apple.com"
    @State private var pingOutput = ""
    @State private var pinging = false
    @StateObject private var portTask = TaskState()
    @StateObject private var task = TaskState()
    @State private var rateTracker = NetworkRateTracker()
    @State private var rate = NetworkRateSnapshot.empty
    @State private var portRefreshGeneration = 0
    @State private var lookupGeneration = 0
    @State private var pendingForceKill: (command: String, pid: String)?

    var body: some View {
        FeatureScaffold(title: L("networkview.title"), subtitle: L("networkview.subtitle")) {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("networkview.liveRates")).font(.headline)
                    HStack(spacing: 16) {
                        rateColumn(L("networkview.down"), NetworkService.formatBytesPerSecond(rate.bytesInPerSecond))
                        rateColumn(L("networkview.up"), NetworkService.formatBytesPerSecond(rate.bytesOutPerSecond))
                    }
                    Text(
                        L(
                            "networkview.session",
                            FileSystemHelper.humanReadableSize(Int64(clamping: rate.sessionBytesIn)),
                            FileSystemHelper.humanReadableSize(Int64(clamping: rate.sessionBytesOut))
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if !rate.interfaces.isEmpty {
                        ForEach(rate.interfaces) { iface in
                            HStack {
                                Text(iface.name).frame(width: 72, alignment: .leading)
                                Text(NetworkService.formatBytesPerSecond(iface.bytesInPerSecond))
                                    .font(.caption.monospacedDigit())
                                Text("↓")
                                Text(NetworkService.formatBytesPerSecond(iface.bytesOutPerSecond))
                                    .font(.caption.monospacedDigit())
                                Text("↑")
                                Spacer()
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("networkview.localIP")).font(.headline)
                    if interfaces.isEmpty {
                        Text(L("networkview.noInterfaces")).foregroundStyle(.secondary)
                    }
                    ForEach(interfaces) { iface in
                        HStack {
                            Label(iface.name, systemImage: "cable.connector").frame(width: 120, alignment: .leading)
                            Text(iface.ipv4).font(.callout.monospaced()).textSelection(.enabled)
                            Spacer()
                            CopyButton(text: iface.ipv4)
                        }
                    }
                    Divider()
                    HStack {
                        Label(L("networkview.publicIP"), systemImage: "globe").frame(width: 130, alignment: .leading)
                        Text(publicIP).font(.callout.monospaced()).textSelection(.enabled)
                        Spacer()
                        Button {
                            loadingPublic = true
                            DispatchQueue.global().async {
                                let ip = NetworkService.publicIP() ?? L("networkview.fetchFailed")
                                DispatchQueue.main.async { publicIP = ip; loadingPublic = false }
                            }
                        } label: {
                            Label(loadingPublic ? L("networkview.fetching") : L("networkview.fetch"), systemImage: "arrow.down.circle")
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                        .disabled(loadingPublic)
                    }
                }
            }

            SystemProxyCard(proxy: proxySnapshot) {
                proxySnapshot = SystemProxySnapshot.readCurrent()
            }

            HostsManagerCard()

            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(L("networkview.listeningPorts")).font(.headline)
                        Spacer()
                        Button {
                            refreshPorts()
                        } label: { Label(L("networkview.refresh"), systemImage: "arrow.clockwise") }
                            .softActionButtonStyle(.secondary)
                            .controlSize(.small)
                    }
                    Text(L("networkview.ports.detail"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        SoftSearchField(
                            placeholder: L("networkview.port.placeholder"),
                            text: $portFilter
                        )
                        .frame(maxWidth: 220)
                        Button { lookupPort() } label: {
                            Label(
                                lookingUp ? L("networkview.port.querying") : L("networkview.port.query"),
                                systemImage: "magnifyingglass"
                            )
                        }
                        .softActionButtonStyle(.secondary)
                        .disabled(lookingUp || parsedPort == nil)
                    }
                    if portTask.running || !portTask.log.isEmpty {
                        let tint: Color = portTask.ok == false ? .red : (portTask.ok == true ? .green : .appAccent)
                        let icon = portTask.ok == false ? "exclamationmark.triangle.fill" : (portTask.ok == true ? "checkmark.circle.fill" : "info.circle.fill")
                        NoticeBanner(text: portTask.log.isEmpty ? "…" : portTask.log, icon: icon, tint: tint) {
                            portTask.reset()
                        } accessory: {
                            if portTask.running { ProgressView().controlSize(.small) }
                        }
                    }
                    if displayedPorts.isEmpty && extraLookup.isEmpty {
                        Text(portsEmptyText).foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(displayedPorts) { port in
                                    portRow(
                                        command: port.command,
                                        pid: port.pid,
                                        detail: "\(port.node)  \(port.name)"
                                    )
                                }
                                ForEach(extraLookup) { proc in
                                    portRow(
                                        command: proc.command,
                                        pid: proc.pid,
                                        detail: L("networkview.port.notListening")
                                    )
                                }
                            }
                        }
                        .frame(maxHeight: 280)
                        .softScrollEdgeEffect()
                    }
                }
            }

            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("networkview.ping")).font(.headline)
                    HStack {
                        TextField(L("networkview.ping.placeholder"), text: $pingHost).textFieldStyle(.soft)
                        Button {
                            pinging = true
                            pingOutput = ""
                            let host = pingHost
                            DispatchQueue.global().async {
                                let out = (try? NetworkService.ping(host: host))?.combinedOutput ?? L("networkview.pingFailed")
                                DispatchQueue.main.async { pingOutput = out; pinging = false }
                            }
                        } label: { Label(pinging ? L("networkview.pinging") : L("networkview.start"), systemImage: "dot.radiowaves.left.and.right") }
                            .softActionButtonStyle(.prominent)
                            .disabled(pinging || pingHost.isEmpty)
                    }
                    if !pingOutput.isEmpty { ConsoleView(text: pingOutput, minHeight: 120) }
                }
            }

            Card {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L("networkview.flushDNS")).font(.headline)
                        Spacer()
                        Button {
                            flushDNS()
                        } label: {
                            Label(L("networkview.flushDNS.action"), systemImage: "arrow.clockwise")
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                        .disabled(task.running)
                    }
                    Text(L("networkview.flushDNS.detail")).font(.footnote).foregroundStyle(.secondary)
                    HStack {
                        Text(NetworkService.flushDNSCommand)
                            .font(.footnote.monospaced()).textSelection(.enabled)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .insetSurfaceBackground(RoundedRectangle(cornerRadius: 8, style: .continuous), legacyFill: .primary.opacity(0.05))
                        CopyButton(text: NetworkService.flushDNSCommand)
                    }
                    if task.running || !task.log.isEmpty {
                        let tint: Color = task.ok == false ? .red : (task.ok == true ? .green : .appAccent)
                        let icon = task.ok == false ? "exclamationmark.triangle.fill" : (task.ok == true ? "checkmark.circle.fill" : "info.circle.fill")
                        NoticeBanner(text: task.log.isEmpty ? "…" : task.log, icon: icon, tint: tint) {
                            task.reset()
                        } accessory: {
                            if task.running { ProgressView().controlSize(.small) }
                        }
                    }
                }
            }
        } trailing: {
            Button {
                interfaces = NetworkService.localInterfaces()
                proxySnapshot = SystemProxySnapshot.readCurrent()
                refreshPorts()
                tickRates()
            } label: { Label(L("networkview.refresh"), systemImage: "arrow.clockwise") }
                .softActionButtonStyle(.secondary)
        }
        .task {
            refreshPorts()
            tickRates()
            try? await Task.sleep(nanoseconds: 200_000_000)
            tickRates()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { break }
                tickRates()
            }
        }
        .onChange(of: portFilter) { _ in
            lookupGeneration &+= 1
            lookedUp = []
            lookingUp = false
        }
        .confirmationDialog(
            L("memoryview.alert.forceQuit"),
            isPresented: Binding(
                get: { pendingForceKill != nil },
                set: { if !$0 { pendingForceKill = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = pendingForceKill {
                Button(L("memoryview.forceQuit"), role: .destructive) {
                    pendingForceKill = nil
                    killPids([target.pid], force: true)
                }
            }
            Button(L("common.cancel"), role: .cancel) {
                pendingForceKill = nil
            }
        } message: {
            if let target = pendingForceKill {
                let header = Int(target.pid).map { L("memoryview.alert.process", target.command, $0) }
                    ?? "\(target.command) (PID \(target.pid))"
                Text("\(header)\n\(L("memoryview.alert.kill.detail"))")
            }
        }
    }

    private func rateColumn(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.monospacedDigit().weight(.semibold))
                .textSelection(.enabled)
        }
    }

    private var parsedPort: Int? {
        guard let port = Int(portFilter.trimmingCharacters(in: .whitespaces)), (1...65535).contains(port) else {
            return nil
        }
        return port
    }

    private var displayedPorts: [ListeningPort] {
        guard let port = parsedPort else { return ports }
        return ports.filter { $0.refers(to: port) }
    }

    private var extraLookup: [PortProcess] {
        let listening = Set(displayedPorts.map(\.pid))
        return lookedUp.filter { !listening.contains($0.pid) }
    }

    private var portsEmptyText: String {
        if lookingUp { return L("networkview.port.querying") }
        if parsedPort != nil { return L("networkview.port.empty") }
        return L("networkview.portsEmpty")
    }

    private func portRow(command: String, pid: String, detail: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(command).lineLimit(1)
                Text("PID \(pid)  \(detail)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
            Button(L("networkview.kill")) { killPids([pid], force: false) }
                .softActionButtonStyle(.secondary)
                .controlSize(.small)
                .disabled(portTask.running)
            Button(role: .destructive) { pendingForceKill = (command, pid) } label: {
                Text(L("networkview.forceKill"))
            }
            .softActionButtonStyle(.destructive)
            .controlSize(.small)
            .disabled(portTask.running)
        }
        .font(.callout)
        .padding(8)
        .insetSurfaceBackground(RoundedRectangle(cornerRadius: 8, style: .continuous), legacyFill: .primary.opacity(0.04))
    }

    private func tickRates() {
        var next = rateTracker
        rate = next.tick()
        rateTracker = next
    }

    private func refreshPorts() {
        let portToLookup = parsedPort
        portRefreshGeneration &+= 1
        let refreshGen = portRefreshGeneration
        lookupGeneration &+= 1
        let lookupGen = lookupGeneration

        if portToLookup != nil {
            lookingUp = true
        } else {
            lookedUp = []
            lookingUp = false
        }

        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { () -> ([ListeningPort], [PortProcess]) in
                let listening = NetworkService.listeningPorts()
                let found = portToLookup.map { NetworkService.processes(onPort: $0) } ?? []
                return (listening, found)
            }.value
            guard refreshGen == portRefreshGeneration else { return }
            ports = result.0
            if let portToLookup, lookupGen == lookupGeneration, parsedPort == portToLookup {
                lookedUp = result.1
                lookingUp = false
            } else if parsedPort == nil {
                lookedUp = []
                lookingUp = false
            }
        }
    }

    private func lookupPort() {
        guard let port = parsedPort else {
            lookupGeneration &+= 1
            lookedUp = []
            lookingUp = false
            return
        }
        lookupGeneration &+= 1
        let generation = lookupGeneration
        lookingUp = true
        Task { @MainActor in
            let found = await Task.detached(priority: .userInitiated) {
                NetworkService.processes(onPort: port)
            }.value
            guard generation == lookupGeneration, parsedPort == port else { return }
            lookedUp = found
            lookingUp = false
        }
    }

    private func killPids(_ pids: [String], force: Bool) {
        guard !pids.isEmpty else { return }
        let copy = pids
        performNetwork(on: portTask, onComplete: { refreshPorts() }) {
            try NetworkService.kill(pids: copy, force: force)
        }
    }

    private func flushDNS() {
        performNetwork(on: task) { try NetworkService.flushDNS() }
    }

    private func performNetwork(
        on target: TaskState,
        onComplete: (@MainActor () -> Void)? = nil,
        _ work: @escaping @Sendable () throws -> CommandResult
    ) {
        guard !target.running else { return }
        target.running = true
        target.ok = nil
        Task { @MainActor in
            defer {
                target.running = false
                onComplete?()
            }
            do {
                let r = try await Task.detached(priority: .userInitiated) {
                    try work()
                }.value
                var text = r.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty {
                    text = r.succeeded ? L("repairview.doneNoOutput") : L("repairview.exitCode", Int(r.exitCode))
                }
                if !r.succeeded {
                    throw NSError(
                        domain: "Network",
                        code: Int(r.exitCode),
                        userInfo: [NSLocalizedDescriptionKey: text]
                    )
                }
                target.log = text
                target.ok = true
            } catch {
                target.log = error.localizedDescription
                target.ok = false
            }
        }
    }
}
