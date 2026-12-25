import AppKit
import SwiftUI
import UniformTypeIdentifiers
import MacAssistantKit

struct RepairView: View {
    @ObservedObject var workspace: WorkspaceStore
    @StateObject private var task = TaskState()

    @State private var selectedApp: URL?
    @State private var diagnosis: AppRepairDiagnosis?
    @State private var diagnosing = false
    @State private var installedApps: [MacAppLibrary.InstalledAppEntry] = []
    @State private var isDropTargeted = false

    @State private var removeSignatureFirst = false
    @State private var confirmValidResign = false
    @State private var showLog = false
    @State private var showAdvancedXattr = false
    @State private var softwareUpdatePolicy = SoftwareUpdatePolicyService.read()
    @State private var includeSecurityDataUpdates: Bool = {
        let policy = SoftwareUpdatePolicyService.read()
        return !policy.configDataInstall || !policy.criticalUpdateInstall
    }()

    private let scenarioColumns = [
        GridItem(.flexible(minimum: 260), spacing: 12),
        GridItem(.flexible(minimum: 260), spacing: 12)
    ]

    var body: some View {
        FeatureScaffold(title: L("repairview.title"),
                        subtitle: L("repairview.subtitle.simple")) {
            PermissionGuideCard(needs: PermissionGuide.repair)
            appDiagnosisHero
            scenarioSection
            interfaceSection
            collapsibleConsole
            footnote
        }
        .onAppear {
            refreshSoftwareUpdatePolicy()
            loadInstalledAppsIfNeeded()
        }
        .onChange(of: selectedApp) { newApp in
            if let newApp {
                runDiagnosis(for: newApp)
            } else {
                diagnosis = nil
                diagnosing = false
            }
        }
        .onChange(of: task.running) { running in
            if running { showLog = true }
        }
        .onChange(of: task.ok) { ok in
            if ok == false { showLog = true }
        }
        .confirmationDialog(
            L("repairview.confirm.title", L("repairview.resign.title")),
            isPresented: $confirmValidResign,
            titleVisibility: .visible
        ) {
            Button(L("repairview.confirm.run"), role: .destructive) {
                runResign()
            }
            Button(L("common.cancel"), role: .cancel) {}
        } message: {
            Text(L("repairview.confirm.message", L("repairview.resign.detail")))
        }
    }

    // MARK: 1. 顶部应用拖入 + 自动体检 + 一键修复

    private var appDiagnosisHero: some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                if let app = selectedApp {
                    selectedAppHeader(app)
                    Divider().opacity(0.45)
                    diagnosisBody(for: app)
                } else {
                    emptyDropZone
                }
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.appAccent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
        }
        .fileURLDropTarget(isTargeted: $isDropTargeted) { url in
            selectApp(url)
        }
    }

    private var emptyDropZone: some View {
        VStack(spacing: 12) {
            Image(systemName: isDropTargeted ? "arrow.down.app.fill" : "bandage.fill")
                .font(.system(size: 34))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isDropTargeted ? Color.appAccent : .orange)

            VStack(spacing: 4) {
                Text(L("repairview.hero.emptyTitle"))
                    .font(.headline)
                Text(L("repairview.hero.emptySubtitle"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                FilePickerButton(
                    title: L("repairview.chooseApp"),
                    systemImage: "folder.badge.plus",
                    types: [.applicationBundle, .application]
                ) { url in
                    selectApp(url)
                }

                installedAppMenu
            }

            if !installedApps.isEmpty {
                Divider()
                    .opacity(0.35)
                    .padding(.horizontal, 16)
                    .padding(.top, 2)

                VStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.caption2)
                        Text(L("repairview.hero.recentInstalled"))
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(.secondary)

                    CenteredFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(installedApps.prefix(5)) { entry in
                            RecentInstalledAppChip(entry: entry) {
                                selectApp(entry.url)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .padding(.horizontal, 12)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 10, style: .continuous),
            legacyFill: Color.primary.opacity(isDropTargeted ? 0.08 : 0.03),
            stroke: isDropTargeted ? Color.appAccent.opacity(0.6) : Color.primary.opacity(0.10)
        )
    }

    private var installedAppMenu: some View {
        InstalledAppPickerButton(
            apps: installedApps,
            selectedApp: selectedApp
        ) { appURL in
            selectApp(appURL)
        }
    }

    private func selectedAppHeader(_ app: URL) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(diagnosis?.displayName ?? MacAppLibrary.displayName(of: app))
                        .font(.headline)
                    if let version = diagnosis?.bundleVersion, !version.isEmpty {
                        Text("v\(version)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .insetSurfaceBackground(Capsule(), legacyFill: .primary.opacity(0.06))
                    }
                }
                Text(app.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Button {
                    runDiagnosis(for: app)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(diagnosing || task.running)
                .help(L("repairview.hero.rediagnose"))

                installedAppMenu

                Button {
                    selectedApp = nil
                } label: {
                    Text(L("repairview.clear"))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func diagnosisBody(for app: URL) -> some View {
        if diagnosing {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(L("repairview.diagnosis.running"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        } else if let diag = diagnosis {
            VStack(alignment: .leading, spacing: 12) {
                // 3 项直观体检胶囊
                HStack(spacing: 8) {
                    DiagnosisPill(
                        label: L("repairview.check.quarantine"),
                        status: diag.hasIsolationAttributes
                            ? L("repairview.check.quarantine.found")
                            : L("repairview.check.quarantine.clear"),
                        tone: diag.hasIsolationAttributes ? .warning : .good
                    )
                    DiagnosisPill(
                        label: L("repairview.check.signature"),
                        status: signatureStatusText(diag.signatureHealth),
                        tone: signatureTone(diag.signatureHealth)
                    )
                    DiagnosisPill(
                        label: L("repairview.check.gatekeeper"),
                        status: gatekeeperStatusText(diag.gatekeeperHealth),
                        tone: gatekeeperTone(diag.gatekeeperHealth)
                    )
                }

                // 面向小白的推荐行动栏
                recommendationBanner(for: diag, app: app)
            }
        }
    }

    private func recommendationBanner(for diag: AppRepairDiagnosis, app: URL) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: recommendationIcon(diag.recommendation))
                .font(.title2)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(recommendationColor(diag.recommendation))
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(recommendationTitle(diag.recommendation))
                    .font(.callout.weight(.semibold))
                Text(recommendationDetail(diag.recommendation))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            HStack(spacing: 8) {
                switch diag.recommendation {
                case .removeQuarantine, .removeQuarantineAndResign, .resignOnly:
                    Button {
                        runSmartRepair(app: app, diagnosis: diag)
                    } label: {
                        Label(L("repairview.smart.action"), systemImage: "wand.and.stars")
                    }
                    .disabled(task.running)
                    .softActionButtonStyle(.prominent)

                case .openPrivacySettings:
                    Button {
                        openSystemSettings()
                    } label: {
                        Label(L("repairview.openPrivacySettings"), systemImage: "gearshape")
                    }
                    .softActionButtonStyle(.prominent)

                case .healthy:
                    Button {
                        launchApp(app)
                    } label: {
                        Label(L("repairview.smart.launch"), systemImage: "play.fill")
                    }
                    .softActionButtonStyle(.prominent)
                }

                if diag.recommendation != .healthy {
                    Button {
                        launchApp(app)
                    } label: {
                        Label(L("repairview.smart.tryOpen"), systemImage: "arrow.up.forward.app")
                    }
                    .disabled(task.running)
                    .softActionButtonStyle(.secondary)
                }
            }
        }
        .padding(12)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 10, style: .continuous),
            legacyFill: recommendationColor(diag.recommendation).opacity(0.08),
            glassFill: AnyShapeStyle(recommendationColor(diag.recommendation).opacity(0.14)),
            stroke: recommendationColor(diag.recommendation).opacity(0.25)
        )
    }

    // MARK: 2. 按问题选修复（小白场景网格）

    private var scenarioSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(L("repairview.section.scenarios"), L("repairview.section.scenarios.detail"))

            LazyVGrid(columns: scenarioColumns, alignment: .leading, spacing: 12) {
                ScenarioRepairCard(
                    icon: "exclamationmark.shield.fill",
                    tint: .orange,
                    title: L("repairview.scenario.damaged.title"),
                    detail: L("repairview.scenario.damaged.detail"),
                    risk: .caution,
                    actionTitle: L("repairview.dequarantine.action"),
                    actionIcon: "checkmark.shield",
                    command: RepairService.dequarantineCommand(
                        appPath: selectedApp?.path ?? L("repairview.samplePath"),
                        fullReset: false
                    ),
                    disabled: selectedApp == nil || task.running
                ) {
                    runRemoveQuarantine(fullReset: false)
                }

                ScenarioRepairCard(
                    icon: "signature",
                    tint: .blue,
                    title: L("repairview.scenario.crash.title"),
                    detail: L("repairview.scenario.crash.detail"),
                    risk: .caution,
                    actionTitle: L("repairview.resign.action"),
                    actionIcon: "signature",
                    command: RepairService.resignCommandPreview(
                        appPath: selectedApp?.path ?? L("repairview.samplePath"),
                        removeSignatureFirst: removeSignatureFirst
                    ),
                    disabled: selectedApp == nil || diagnosing || task.running,
                    extraOption: {
                        Toggle(L("repairview.removeSignatureFirst"), isOn: $removeSignatureFirst)
                            .font(.caption)
                    }
                ) {
                    if diagnosis?.signatureHealth == .valid {
                        confirmValidResign = true
                    } else {
                        runResign()
                    }
                }

                let gatekeeperPlan = RepairService.gatekeeperPlan(
                    appPath: selectedApp?.path ?? L("repairview.samplePath")
                )
                ScenarioRepairCard(
                    icon: "lock.open.fill",
                    tint: .green,
                    title: L("repairview.scenario.unverified.title"),
                    detail: gatekeeperPlan.guidance,
                    risk: .safe,
                    actionTitle: L("repairview.openPrivacySettings"),
                    actionIcon: "gearshape",
                    command: gatekeeperPlan.commandPreview,
                    disabled: false
                ) {
                    openSystemSettings()
                }

                ScenarioRepairCard(
                    icon: "sparkles",
                    tint: .purple,
                    title: L("repairview.scenario.deepClean.title"),
                    detail: L("repairview.clearXattr.detail"),
                    risk: .caution,
                    actionTitle: L("repairview.clearXattr.action"),
                    actionIcon: "eraser",
                    command: RepairService.dequarantineCommand(
                        appPath: selectedApp?.path ?? L("repairview.samplePath"),
                        fullReset: true
                    ),
                    disabled: selectedApp == nil || task.running
                ) {
                    runRemoveQuarantine(fullReset: true)
                }
            }
        }
    }

    // MARK: 3. 界面与系统

    private var interfaceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(
                L("repairview.section.interface"),
                HostArchitecture.isAppleSiliconHardware
                    ? L("repairview.section.interface.detail.arm")
                    : L("repairview.section.interface.detail")
            )

            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(L("repairview.restart.title"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.callout.weight(.semibold))
                        RiskBadge(risk: .safe)
                    }
                    Text(L("repairview.restart.detail"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button { performResult { try RepairService.restart("Finder") } } label: {
                            Label(L("repairview.restart.finder"), systemImage: "folder")
                        }
                        .disabled(task.running)

                        Button { performResult { try RepairService.restart("Dock") } } label: {
                            Label(L("repairview.restart.dock"), systemImage: "dock.rectangle")
                        }
                        .disabled(task.running)

                        Button { performResult { try RepairService.restart("SystemUIServer") } } label: {
                            Label(L("repairview.restart.menubar"), systemImage: "menubar.rectangle")
                        }
                        .disabled(task.running)
                    }
                }
            }

            softwareUpdateCard

            if HostArchitecture.isAppleSiliconHardware {
                ScenarioRepairCard(
                    icon: "cpu",
                    tint: .teal,
                    title: L("repairview.rosetta.title"),
                    detail: RepairService.rosettaRuntimePresent
                        ? L("repairview.rosetta.detail.present")
                        : L("repairview.rosetta.detail"),
                    risk: RepairService.rosettaRuntimePresent ? .safe : .caution,
                    actionTitle: RepairService.rosettaRuntimePresent
                        ? L("repairview.rosetta.reinstall")
                        : L("repairview.rosetta.action"),
                    actionIcon: "arrow.down.circle",
                    command: RepairService.rosettaCommand,
                    disabled: task.running
                ) {
                    performResult { try RepairService.installRosetta() }
                }
            }
        }
    }

    private var softwareUpdateCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(L("repairview.softwareUpdate.title"), systemImage: "arrow.down.app")
                        .font(.callout.weight(.semibold))
                    RiskBadge(risk: .caution)
                    Spacer()
                    Toggle(isOn: disableAutomaticUpdatesBinding) {
                        Text(L("repairview.softwareUpdate.toggle"))
                    }
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(task.running)
                    .accessibilityLabel(L("repairview.softwareUpdate.toggle"))
                    .accessibilityIdentifier("repair.softwareUpdate.toggle")
                }
                Text(softwareUpdateStatusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(L("repairview.softwareUpdate.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: $includeSecurityDataUpdates) {
                    Text(L("repairview.softwareUpdate.includeSecurity"))
                        .font(.caption)
                }
                .disabled(task.running)

                HStack {
                    Button { openSoftwareUpdateSettings() } label: {
                        Label(L("repairview.softwareUpdate.openSettings"), systemImage: "gearshape")
                    }
                    Button { refreshSoftwareUpdatePolicy() } label: {
                        Label(L("repairview.softwareUpdate.refresh"), systemImage: "arrow.clockwise")
                    }
                    .disabled(task.running)
                    Spacer()
                }

                CommandDisclosure(command: SoftwareUpdatePolicyService.commandPreview(softwareUpdatePreviewPolicy))
            }
        }
    }

    // MARK: 4. 折叠式执行日志

    private var collapsibleConsole: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showLog.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: showLog ? "chevron.down" : "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 12)
                            Label(L("repairview.console"), systemImage: "terminal")
                                .font(.callout.weight(.semibold))
                        }
                    }
                    .buttonStyle(.plain)

                    if task.running { ProgressView().controlSize(.small) }
                    Spacer()
                    StatusBadge(ok: task.ok)
                    if !task.log.isEmpty {
                        Button { task.reset() } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                    }
                }
                if showLog {
                    ConsoleView(text: task.log, minHeight: 88)
                }
            }
        }
    }

    private var footnote: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(L("repairview.footnote.password"), systemImage: "lock.shield")
            Label(L("repairview.footnote.danger"), systemImage: "exclamationmark.triangle")
            Label(L("repairview.footnote.paste"), systemImage: "info.circle")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.top, 4)
    }

    // MARK: 辅助展示文案

    private func signatureStatusText(_ health: AppSignatureHealth) -> String {
        switch health {
        case .valid: return L("repairview.check.signature.valid")
        case .adhoc: return L("repairview.check.signature.adhoc")
        case .broken: return L("repairview.check.signature.broken")
        case .unknown: return L("repairview.check.unknown")
        }
    }

    private func signatureTone(_ health: AppSignatureHealth) -> DiagnosisPill.Tone {
        switch health {
        case .valid: return .good
        case .adhoc: return .info
        case .broken: return .danger
        case .unknown: return .neutral
        }
    }

    private func gatekeeperStatusText(_ health: AppGatekeeperHealth) -> String {
        switch health {
        case .allowed: return L("repairview.check.gatekeeper.allowed")
        case .blocked: return L("repairview.check.gatekeeper.blocked")
        case .unknown: return L("repairview.check.unknown")
        }
    }

    private func gatekeeperTone(_ health: AppGatekeeperHealth) -> DiagnosisPill.Tone {
        switch health {
        case .allowed: return .good
        case .blocked: return .warning
        case .unknown: return .neutral
        }
    }

    private func recommendationIcon(_ rec: AppRepairRecommendation) -> String {
        switch rec {
        case .healthy: return "checkmark.seal.fill"
        case .removeQuarantine: return "exclamationmark.shield.fill"
        case .removeQuarantineAndResign, .resignOnly: return "wrench.and.screwdriver.fill"
        case .openPrivacySettings: return "hand.raised.fill"
        }
    }

    private func recommendationColor(_ rec: AppRepairRecommendation) -> Color {
        switch rec {
        case .healthy: return .green
        case .removeQuarantine, .openPrivacySettings: return .orange
        case .removeQuarantineAndResign, .resignOnly: return .blue
        }
    }

    private func recommendationTitle(_ rec: AppRepairRecommendation) -> String {
        switch rec {
        case .healthy: return L("repairview.rec.healthy.title")
        case .removeQuarantine: return L("repairview.rec.quarantine.title")
        case .removeQuarantineAndResign: return L("repairview.rec.both.title")
        case .resignOnly: return L("repairview.rec.resign.title")
        case .openPrivacySettings: return L("repairview.rec.privacy.title")
        }
    }

    private func recommendationDetail(_ rec: AppRepairRecommendation) -> String {
        switch rec {
        case .healthy: return L("repairview.rec.healthy.detail")
        case .removeQuarantine: return L("repairview.rec.quarantine.detail")
        case .removeQuarantineAndResign: return L("repairview.rec.both.detail")
        case .resignOnly: return L("repairview.rec.resign.detail")
        case .openPrivacySettings: return L("repairview.rec.privacy.detail")
        }
    }

    private var disableAutomaticUpdatesBinding: Binding<Bool> {
        Binding(
            get: { softwareUpdatePolicy.suppressesAutomaticMacOSUpdates },
            set: { applySoftwareUpdateDisable($0) }
        )
    }

    private var softwareUpdateStatusText: String {
        if softwareUpdatePolicy.suppressesAutomaticMacOSUpdates {
            return L("repairview.softwareUpdate.status.on")
        }
        if softwareUpdatePolicy.isPartial {
            return L("repairview.softwareUpdate.status.partial")
        }
        return L("repairview.softwareUpdate.status.off")
    }

    private var softwareUpdatePreviewPolicy: SoftwareUpdatePolicy {
        softwareUpdatePolicy.suppressesAutomaticMacOSUpdates
            ? .reenabled(from: softwareUpdatePolicy, includingSecurityData: includeSecurityDataUpdates)
            : .suppressed(includingSecurityData: includeSecurityDataUpdates)
    }

    private func sectionTitle(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title3.bold())
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    // MARK: 动作

    private func selectApp(_ url: URL) {
        let resolved = url.standardizedFileURL
        selectedApp = resolved
    }

    private func loadInstalledAppsIfNeeded() {
        guard installedApps.isEmpty else { return }
        Task.detached(priority: .utility) {
            let apps = MacAppLibrary.discoverRecentEntries()
            await MainActor.run {
                installedApps = apps
            }
        }
    }

    private func runDiagnosis(for app: URL) {
        diagnosing = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                RepairService.diagnose(app: app)
            }.value
            if selectedApp == app {
                diagnosis = result
                diagnosing = false
            }
        }
    }

    private func runSmartRepair(app: URL, diagnosis current: AppRepairDiagnosis) {
        guard !task.running else { return }
        task.running = true
        task.ok = nil
        Task {
            do {
                let outcome = try await Task.detached(priority: .userInitiated) {
                    try RepairService.smartRepair(app: app, diagnosis: current)
                }.value
                task.log = outcome.log.isEmpty ? L("repairview.doneNoOutput") : outcome.log
                task.ok = true
                if selectedApp == app {
                    diagnosis = outcome.updatedDiagnosis
                }
            } catch {
                task.log = error.localizedDescription
                task.ok = false
            }
            task.running = false
        }
    }

    private func launchApp(_ app: URL) {
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    private func performResult(_ work: @escaping @Sendable () throws -> CommandResult, refreshAfter: Bool = false) {
        guard !task.running else { return }
        let appToRefresh = refreshAfter ? selectedApp : nil
        task.running = true
        task.ok = nil
        Task {
            do {
                let text = try await Task.detached(priority: .userInitiated) {
                    let r = try work()
                    var out = r.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                    if out.isEmpty {
                        out = r.succeeded ? L("repairview.doneNoOutput") : L("repairview.exitCode", Int(r.exitCode))
                    }
                    if !r.succeeded {
                        throw NSError(domain: "Repair", code: Int(r.exitCode),
                                      userInfo: [NSLocalizedDescriptionKey: out])
                    }
                    return out
                }.value
                task.log = text
                task.ok = true
                if let appToRefresh {
                    runDiagnosis(for: appToRefresh)
                }
            } catch {
                task.log = error.localizedDescription
                task.ok = false
            }
            task.running = false
        }
    }

    private func runRemoveQuarantine(fullReset: Bool) {
        guard let app = selectedApp else { return }
        performResult({ try RepairService.removeQuarantine(app: app, fullReset: fullReset) }, refreshAfter: true)
    }

    private func runResign() {
        guard let app = selectedApp else { return }
        let removeFirst = removeSignatureFirst
        guard !task.running else { return }
        task.running = true
        task.ok = nil
        Task {
            do {
                let text = try await Task.detached(priority: .userInitiated) {
                    let (r, _) = try RepairService.adhocResign(app: app, removeSignatureFirst: removeFirst)
                    let head = L("repairview.resign.head") + "\n"
                    let body = r.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                    let joined = head + (body.isEmpty ? "" : body)
                    if !r.succeeded {
                        throw NSError(domain: "Repair", code: Int(r.exitCode),
                                      userInfo: [NSLocalizedDescriptionKey: joined + "\n" + L("repairview.resign.failed")])
                    }
                    return joined + "\n" + L("repairview.resign.done")
                }.value
                task.log = text
                task.ok = true
                runDiagnosis(for: app)
            } catch {
                task.log = error.localizedDescription
                task.ok = false
            }
            task.running = false
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: RepairService.privacySecurityURL) {
            NSWorkspace.shared.open(url)
        }
    }

    private func openSoftwareUpdateSettings() {
        for raw in SoftwareUpdatePolicyService.settingsURLs {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    private func refreshSoftwareUpdatePolicy() {
        let policy = SoftwareUpdatePolicyService.read()
        softwareUpdatePolicy = policy
        includeSecurityDataUpdates = !policy.configDataInstall || !policy.criticalUpdateInstall
    }

    private func applySoftwareUpdateDisable(_ disable: Bool) {
        guard !task.running else { return }
        let policy: SoftwareUpdatePolicy = disable
            ? .suppressed(includingSecurityData: includeSecurityDataUpdates)
            : .reenabled(from: softwareUpdatePolicy, includingSecurityData: includeSecurityDataUpdates)
        task.running = true
        task.ok = nil
        Task {
            do {
                let text = try await Task.detached(priority: .userInitiated) {
                    let result = try SoftwareUpdatePolicyService.apply(policy)
                    if AdminRunner.isCancelled(result) {
                        throw NSError(
                            domain: "Repair",
                            code: 128,
                            userInfo: [NSLocalizedDescriptionKey: L("repairview.softwareUpdate.cancelled")]
                        )
                    }
                    if !result.succeeded {
                        let output = result.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                        throw NSError(
                            domain: "Repair",
                            code: Int(result.exitCode),
                            userInfo: [
                                NSLocalizedDescriptionKey: output.isEmpty
                                    ? L("repairview.exitCode", Int(result.exitCode))
                                    : output
                            ]
                        )
                    }
                    let output = result.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                    return output.isEmpty ? L("repairview.doneNoOutput") : output
                }.value
                task.log = text
                task.ok = true
            } catch {
                task.log = error.localizedDescription
                task.ok = false
            }
            refreshSoftwareUpdatePolicy()
            task.running = false
        }
    }
}

// MARK: - 子组件

private struct DiagnosisPill: View {
    enum Tone {
        case good, warning, danger, info, neutral

        var color: Color {
            switch self {
            case .good: return .green
            case .warning: return .orange
            case .danger: return .red
            case .info: return .blue
            case .neutral: return .secondary
            }
        }
    }

    let label: String
    let status: String
    let tone: Tone

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tone.color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(status)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tone == .neutral ? Color.secondary : tone.color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .insetSurfaceBackground(
            Capsule(),
            legacyFill: tone.color.opacity(0.10),
            glassFill: AnyShapeStyle(tone.color.opacity(0.16)),
            stroke: tone.color.opacity(0.28)
        )
    }
}

private struct CommandDisclosure: View {
    let command: String
    @State private var expanded = false

    var body: some View {
        if !command.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        expanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.caption2)
                        Text(expanded ? L("repairview.hideCommand") : L("repairview.showCommand"))
                            .font(.caption2)
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                if expanded {
                    HStack(alignment: .top) {
                        Text(command)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        CopyButton(text: command)
                    }
                    .padding(8)
                    .insetSurfaceBackground(RoundedRectangle(cornerRadius: 8), legacyFill: .black.opacity(0.05))
                }
            }
        }
    }
}

private struct ScenarioRepairCard<ExtraOption: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String
    let risk: RiskLevel
    let actionTitle: String
    let actionIcon: String
    let command: String
    var disabled: Bool = false
    @ViewBuilder var extraOption: () -> ExtraOption
    let run: () -> Void

    @State private var confirming = false

    init(
        icon: String,
        tint: Color,
        title: String,
        detail: String,
        risk: RiskLevel,
        actionTitle: String,
        actionIcon: String,
        command: String,
        disabled: Bool = false,
        @ViewBuilder extraOption: @escaping () -> ExtraOption = { EmptyView() },
        run: @escaping () -> Void
    ) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.detail = detail
        self.risk = risk
        self.actionTitle = actionTitle
        self.actionIcon = actionIcon
        self.command = command
        self.disabled = disabled
        self.extraOption = extraOption
        self.run = run
    }

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon)
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(tint)
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(title)
                                .font(.callout.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            RiskBadge(risk: risk, compact: true)
                        }
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                extraOption()

                Spacer(minLength: 0)

                HStack {
                    CommandDisclosure(command: command)
                    Spacer(minLength: 8)
                    Button(role: risk == .danger ? .destructive : nil) {
                        if risk == .danger { confirming = true } else { run() }
                    } label: {
                        Label(actionTitle, systemImage: actionIcon)
                    }
                    .disabled(disabled)
                    .confirmationDialog(
                        L("repairview.confirm.title", title),
                        isPresented: $confirming,
                        titleVisibility: .visible
                    ) {
                        Button(L("repairview.confirm.run"), role: .destructive) { run() }
                        Button(L("common.cancel"), role: .cancel) {}
                    } message: {
                        Text(L("repairview.confirm.message", detail))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private enum RecentInstallDateFormatter {
    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.dateTimeStyle = .named
        return formatter
    }()

    static func string(for date: Date) -> String {
        guard date > .distantPast else { return "" }
        return relative.localizedString(for: date, relativeTo: Date())
    }
}

private struct RecentInstalledAppChip: View {
    let entry: MacAppLibrary.InstalledAppEntry
    let onSelect: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)

                Text(MacAppLibrary.displayName(of: entry.url))
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(maxWidth: 168)
            .insetSurfaceBackground(
                Capsule(),
                legacyFill: Color.primary.opacity(isHovering ? 0.09 : 0.045),
                stroke: isHovering ? Color.appAccent.opacity(0.45) : Color.primary.opacity(0.10)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
        .help(chipHelpText)
    }

    private var chipHelpText: String {
        let name = MacAppLibrary.displayName(of: entry.url)
        let when = RecentInstallDateFormatter.string(for: entry.installDate)
        return when.isEmpty ? name : "\(name) · \(when)"
    }
}

private struct InstalledAppPickerButton: View {
    let apps: [MacAppLibrary.InstalledAppEntry]
    let selectedApp: URL?
    let onSelect: (URL) -> Void

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.grid.2x2")
                Text(L("repairview.hero.pickInstalled"))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize()
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            InstalledAppPickerPopover(
                apps: apps,
                selectedApp: selectedApp
            ) { url in
                isPresented = false
                onSelect(url)
            }
        }
    }
}

private struct InstalledAppPickerPopover: View {
    private static let defaultLimit = 5

    let apps: [MacAppLibrary.InstalledAppEntry]
    let selectedApp: URL?
    let onSelect: (URL) -> Void

    @State private var searchText = ""
    @State private var showAll = false

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var displayedApps: [MacAppLibrary.InstalledAppEntry] {
        if !trimmedSearch.isEmpty {
            return apps.filter { MacAppLibrary.matches($0.url, search: trimmedSearch) }
        }
        if showAll {
            return apps
        }
        return Array(apps.prefix(Self.defaultLimit))
    }

    private var needsScroll: Bool {
        showAll || !trimmedSearch.isEmpty || displayedApps.count > Self.defaultLimit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SoftSearchField(
                placeholder: L("repairview.hero.searchApps"),
                text: $searchText
            )

            if apps.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("repairview.hero.loadingApps"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 16)
            } else if displayedApps.isEmpty {
                Text(L("repairview.hero.noMatchingApps"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            } else {
                if trimmedSearch.isEmpty {
                    HStack {
                        Text(showAll ? L("repairview.hero.allInstalled") : L("repairview.hero.recentInstalled"))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(L("repairview.hero.sortedByRecent"))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 4)
                }

                if needsScroll {
                    ScrollView {
                        appRows
                    }
                    .frame(maxHeight: 300)
                } else {
                    appRows
                }

                if trimmedSearch.isEmpty && apps.count > Self.defaultLimit {
                    Divider().opacity(0.4)
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showAll.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Spacer()
                            Text(
                                showAll
                                    ? L("repairview.hero.showRecentOnly")
                                    : L("repairview.hero.showAllApps", apps.count)
                            )
                            .font(.caption.weight(.medium))
                            Image(systemName: showAll ? "chevron.up" : "chevron.down")
                                .font(.caption2)
                            Spacer()
                        }
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .frame(width: 310)
        .onDisappear {
            searchText = ""
            showAll = false
        }
    }

    private var appRows: some View {
        LazyVStack(spacing: 2) {
            ForEach(displayedApps) { entry in
                InstalledAppPickerRow(
                    entry: entry,
                    isSelected: entry.url.standardizedFileURL == selectedApp?.standardizedFileURL
                ) {
                    onSelect(entry.url)
                }
            }
        }
    }
}

private struct InstalledAppPickerRow: View {
    let entry: MacAppLibrary.InstalledAppEntry
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 9) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 24, height: 24)

                Text(MacAppLibrary.displayName(of: entry.url))
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 6)

                let relativeTime = RecentInstallDateFormatter.string(for: entry.installDate)
                if !relativeTime.isEmpty {
                    Text(relativeTime)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.appAccent)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(rowFill)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
    }

    private var rowFill: Color {
        if isSelected {
            return Color.appAccent.opacity(isHovering ? 0.18 : 0.12)
        }
        return isHovering ? Color.primary.opacity(0.07) : .clear
    }
}

private struct CenteredFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        let rows = makeRows(maxWidth: maxWidth, subviews: subviews)
        let height = rows.reduce(CGFloat(0)) { partial, row in
            partial + row.height
        } + CGFloat(max(rows.count - 1, 0)) * verticalSpacing
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: min(width, maxWidth), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = makeRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX + max((bounds.width - row.width) / 2, 0)
            for item in row.items {
                item.subview.place(
                    at: CGPoint(x: x, y: y + (row.height - item.size.height) / 2),
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + horizontalSpacing
            }
            y += row.height + verticalSpacing
        }
    }

    private struct RowItem {
        let subview: LayoutSubview
        let size: CGSize
    }

    private struct Row {
        var items: [RowItem] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func makeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let addedWidth = current.items.isEmpty ? size.width : current.width + horizontalSpacing + size.width
            if !current.items.isEmpty && addedWidth > maxWidth {
                rows.append(current)
                current = Row()
            }
            current.width = current.items.isEmpty ? size.width : current.width + horizontalSpacing + size.width
            current.height = max(current.height, size.height)
            current.items.append(RowItem(subview: subview, size: size))
        }
        if !current.items.isEmpty {
            rows.append(current)
        }
        return rows
    }
}
