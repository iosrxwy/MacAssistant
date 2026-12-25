import AppKit
import MacAssistantKit
import SwiftUI
import UniformTypeIdentifiers

struct BinaryView: View {
    private enum TargetFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case main = "主程序"
        case frameworks = "Framework / dylib"
        case extensions = "扩展 / XPC"
        case helpers = "Helper"
        case restricted = "Watch / App Clip"
        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return L("binaryview.filter.all")
            case .main: return L("binaryview.filter.main")
            case .frameworks: return L("binaryview.filter.frameworks")
            case .extensions: return L("binaryview.filter.extensions")
            case .helpers: return L("binaryview.filter.helpers")
            case .restricted: return L("binaryview.filter.restricted")
            }
        }
    }

    private enum WorkbenchTab: String, CaseIterable, Identifiable {
        case overview
        case security
        case dependencies
        case classes
        case strings
        case tools

        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: return L("binaryview.tab.overview")
            case .security: return L("binaryview.tab.security")
            case .dependencies: return L("binaryview.tab.dependencies")
            case .classes: return L("binaryview.tab.classes")
            case .strings: return L("binaryview.tab.strings")
            case .tools: return L("binaryview.tab.tools")
            }
        }
    }

    @ObservedObject private var workspace: WorkspaceStore
    @State private var sourceURL: URL?
    @State private var session: BinaryAnalysisSession?
    @State private var selectedTargetID: String?
    @State private var richAnalysis: BinaryRichAnalysis?
    @State private var activeTab: WorkbenchTab = .overview
    @State private var inventoryExpanded = true

    @State private var searchText = ""
    @State private var targetFilter: TargetFilter = .all
    @State private var selectedArch = ""
    @State private var exportMode: ClassDumpExportMode = .oneFilePerClass
    @State private var flattenBulkExport = false

    // 交互式逆向探索状态（按目标懒加载）
    @State private var classDumpResult: HeaderDumpResult?
    @State private var loadingClasses = false
    @State private var stringsResult: BinaryStringsResult?
    @State private var loadingStrings = false
    @State private var symbolsResult: BinarySymbolsResult?
    @State private var loadingSymbols = false
    @State private var demangleSwift = true

    // 弹窗 & 历史
    @State private var showingAppPicker = false
    @State private var diffReport: BinaryDiffReport?
    @State private var recentPaths: [String] = []

    // 状态与日志
    @State private var busy = false
    @State private var log = ""
    @State private var ok: Bool?

    private static let recentDefaultsKey = "MacAssistant.BinaryView.RecentPaths"

    init(workspace: WorkspaceStore) {
        self.workspace = workspace
    }

    var body: some View {
        FeatureScaffold(
            title: L("binaryview.title"),
            subtitle: L("binaryview.subtitle")
        ) {
            if let session {
                sessionHeaderCard(session)

                if session.targets.count > 1 {
                    inventoryCard(session)
                }

                if let target = selectedTarget {
                    AdaptiveSegmentedPicker(
                        title: L("binaryview.tabs.label"),
                        selection: $activeTab,
                        minimumSegmentedWidth: 540
                    ) {
                        ForEach(WorkbenchTab.allCases) { tab in
                            Text(tabTitleWithBadge(tab)).tag(tab)
                        }
                    }

                    tabContent(session: session, target: target)
                }
            } else {
                emptyInputCard
            }

            if busy || !log.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(L("binaryview.output")).font(.headline)
                            if busy { ProgressView().controlSize(.small) }
                            Spacer()
                            StatusBadge(ok: ok)
                            if !log.isEmpty && !busy {
                                Button(L("binaryview.clearLog")) {
                                    log = ""
                                    ok = nil
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
                            }
                        }
                        ConsoleView(text: log, minHeight: 80)
                    }
                }
            }
        }
        .onAppear {
            loadRecentPaths()
            if let pending = workspace.consumePendingBinaryInspectURL() {
                openInput(pending)
            }
        }
        .onReceive(workspace.$pendingBinaryInspectURL) { url in
            guard url != nil, let pending = workspace.consumePendingBinaryInspectURL() else { return }
            openInput(pending)
        }
        .onDisappear {
            session = nil
            richAnalysis = nil
            resetInteractiveCaches()
        }
        .sheet(isPresented: $showingAppPicker) {
            BinaryInstalledAppPickerSheet { url in
                openInput(url)
            }
        }
        .sheet(item: Binding(
            get: { diffReport.map(IdentifiableDiff.init) },
            set: { if $0 == nil { diffReport = nil } }
        )) { wrapped in
            BinaryDiffReportSheet(report: wrapped.report)
        }
    }

    // MARK: - Empty Input Card

    private var emptyInputCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                FileDropZone(
                    title: L("binaryview.drop.title"),
                    subtitle: L("binaryview.drop.subtitle"),
                    systemImage: "cpu",
                    minHeight: 150,
                    onTap: pickFileOrPackage,
                    onDropFiles: { urls in
                        if let first = urls.first { openInput(first) }
                    }
                ) {
                    HStack(spacing: 8) {
                        Button {
                            showingAppPicker = true
                        } label: {
                            Label(L("binaryview.chooseInstalledApp"), systemImage: "square.grid.2x2")
                        }
                        .softActionButtonStyle(.prominent)

                        FilePickerButton(
                            title: L("binaryview.chooseMachOOrIPA"),
                            systemImage: "doc.badge.gearshape",
                            types: [.ipaPackage, .debPackage, .unixExecutable, .executable, .dylibFile, .data, .item]
                        ) {
                            openInput($0)
                        }

                        FilePickerButton(
                            title: L("binaryview.chooseAppOrFramework"),
                            systemImage: "app",
                            chooseDirectory: true
                        ) {
                            openInput($0)
                        }
                    }
                    .padding(.top, 4)
                }

                if !recentPaths.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(L("binaryview.recent.title"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(L("binaryview.recent.clear")) {
                                recentPaths = []
                                UserDefaults.standard.removeObject(forKey: Self.recentDefaultsKey)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        FlowChipStack(items: recentPaths) { path in
                            let url = URL(fileURLWithPath: path)
                            Button {
                                openInput(url)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                                        .resizable()
                                        .frame(width: 14, height: 14)
                                    Text(url.lastPathComponent)
                                        .font(.caption)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .insetSurfaceBackground(
                                    Capsule(),
                                    legacyFill: Color.primary.opacity(0.05),
                                    glassFill: AnyShapeStyle(Color.primary.opacity(0.07))
                                )
                            }
                            .buttonStyle(.plain)
                            .help(path)
                        }
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield")
                        .foregroundStyle(.secondary)
                    Text(L("binaryview.safetyNote"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("binary.input")
    }

    // MARK: - Session Header Card

    private func sessionHeaderCard(_ session: BinaryAnalysisSession) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: session.sourceURL.path))
                        .resizable()
                        .frame(width: 40, height: 40)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(session.bundleMetadata?.displayName ?? session.sourceURL.lastPathComponent)
                                .font(.headline)
                            BinaryStatusPill(text: inputKindLabel(session.inputKind), color: .appAccent)
                            if let ver = session.bundleMetadata?.shortVersion {
                                let build = session.bundleMetadata?.buildVersion
                                let text = build.map { "v\(ver) (\($0))" } ?? "v\(ver)"
                                Text(text)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        HStack(spacing: 8) {
                            if let bundleID = session.bundleMetadata?.bundleID ?? selectedTarget?.bundleID {
                                Text(bundleID)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            } else {
                                Text(session.sourceURL.path)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }

                        if let stack = session.bundleMetadata?.techStack, !stack.isEmpty {
                            HStack(spacing: 5) {
                                ForEach(stack, id: \.self) { tag in
                                    BinaryStatusPill(text: tag, color: techTagColor(tag))
                                }
                            }
                            .padding(.top, 2)
                        }
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        Button {
                            chooseDiffCandidate(session: session)
                        } label: {
                            Label(L("binaryview.diff.action"), systemImage: "arrow.left.arrow.right")
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                        .disabled(busy || selectedTarget == nil)

                        Button {
                            revealInFinder(session.sourceURL)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                        .help(L("binaryview.revealInFinder"))

                        Button {
                            openInput(session.sourceURL)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                        .disabled(busy)
                        .help(L("binaryview.reload"))

                        Menu {
                            Button(L("binaryview.chooseInstalledApp")) { showingAppPicker = true }
                            Button(L("binaryview.chooseMachOOrIPA")) { pickFileOrPackage() }
                            Button(L("binaryview.closeSession"), role: .destructive) {
                                closeSession()
                            }
                        } label: {
                            Label(L("binaryview.switchInput"), systemImage: "arrow.triangle.2.circlepath")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
            }
        }
        .fileURLDropTarget(isTargeted: .constant(false)) { url in
            openInput(url)
        }
        .accessibilityIdentifier("binary.input")
    }

    // MARK: - Inventory Card

    private func inventoryCard(_ session: BinaryAnalysisSession) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            inventoryExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: inventoryExpanded ? "chevron.down" : "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(L("binaryview.inventory")).font(.headline)
                            Text(L("binaryview.itemCount", session.targets.count))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    if !inventoryExpanded, let target = selectedTarget {
                        Text(target.relativePath)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                if inventoryExpanded {
                    HStack {
                        SoftSearchField(
                            placeholder: L("binaryview.search"),
                            text: $searchText
                        )
                        Picker(L("binaryview.kind"), selection: $targetFilter) {
                            ForEach(TargetFilter.allCases) { Text($0.title).tag($0) }
                        }
                        .frame(width: 190)
                    }
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(filteredTargets(session.targets)) { target in
                                targetRow(target)
                            }
                        }
                    }
                    .softScrollEdgeEffect()
                    .frame(maxHeight: 200)
                }
            }
        }
        .accessibilityIdentifier("binary.inventory")
    }

    private func targetRow(_ target: BundleMachOTarget) -> some View {
        Button {
            select(target)
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: icon(target.kind))
                    .frame(width: 18)
                    .foregroundStyle(target.id == selectedTargetID ? Color.appAccent : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(target.name).font(.callout.weight(.medium))
                        Text(target.kind.displayName).font(.caption).foregroundStyle(.secondary)
                        if target.isRecommended {
                            BinaryStatusPill(text: L("binaryview.recommended"), color: .green)
                        }
                        if target.cryptid == 1 {
                            BinaryStatusPill(text: L("binaryview.fairplay"), color: .red)
                        }
                    }
                    Text(target.relativePath)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Text(targetMetadata(target))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                if target.id == selectedTargetID {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                }
            }
            .padding(7)
            .insetSurfaceBackground(
                RoundedRectangle(cornerRadius: 7),
                legacyFill: target.id == selectedTargetID ? Color.appAccent.opacity(0.12) : .clear,
                glassFill: AnyShapeStyle(
                    target.id == selectedTargetID ? Color.appAccent.opacity(0.22) : .clear
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("binary.target.\(target.id)")
    }

    // MARK: - Tab Content Router

    @ViewBuilder
    private func tabContent(session: BinaryAnalysisSession, target: BundleMachOTarget) -> some View {
        switch activeTab {
        case .overview:
            overviewTab(session: session, target: target)
        case .security:
            if let richAnalysis {
                BinarySecurityTab(
                    target: target,
                    analysis: richAnalysis,
                    inputKind: session.inputKind,
                    busy: busy,
                    onVerifySign: { verifySign(target) },
                    onAdhocSign: { adhocSign(target) },
                    onLdidSign: { ldidSign(target) },
                    onRemoveSign: { removeSign(target) },
                    onExportEntitlements: { exportEntitlementsXML($0, suggestedName: target.name) },
                    onOpenIpaSigning: { workspace.request(.ipa) },
                    onCopyMessage: { noteLog($0) }
                )
            }
        case .dependencies:
            if let richAnalysis {
                BinaryDependenciesTab(
                    analysis: richAnalysis,
                    onSendToDylib: { sendTargetToDylib(target) },
                    onCopied: { noteLog(L("binaryview.copiedValue", $0)) }
                )
            }
        case .classes:
            BinaryClassesTab(
                target: target,
                dumpResult: classDumpResult,
                loading: loadingClasses,
                exportMode: $exportMode,
                onLoadClasses: { loadObjCClasses(target) },
                onExportHeaders: { chooseHeaderExport(target) },
                onExportTweakDraft: { exportTweakDraft(classNames: $0, suggestedName: target.name) },
                onCopied: { noteLog($0) }
            )
        case .strings:
            BinaryStringsSymbolsTab(
                stringsResult: stringsResult,
                symbolsResult: symbolsResult,
                loadingStrings: loadingStrings,
                loadingSymbols: loadingSymbols,
                demangleSwift: $demangleSwift,
                onScanStrings: { scanStrings(target) },
                onScanSymbols: { scanSymbols(target) },
                onCopied: { noteLog(L("binaryview.copiedValue", $0)) }
            )
        case .tools:
            toolsTab(session: session, target: target)
        }
    }

    // MARK: - Overview Tab

    @ViewBuilder
    private func overviewTab(session: BinaryAnalysisSession, target: BundleMachOTarget) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let analysis = richAnalysis {
                // 1. 安全与运行体检卡
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label(L("binaryview.overview.posture"), systemImage: "shield.lefthalf.filled")
                                .font(.headline)
                            Spacer()
                            if analysis.injectedDependencyCount > 0 {
                                BinaryStatusPill(
                                    text: L("binaryview.overview.injectedAlert", analysis.injectedDependencyCount),
                                    color: .red
                                )
                            }
                            if analysis.missingDependencyCount > 0 {
                                BinaryStatusPill(
                                    text: L("binaryview.overview.missingAlert", analysis.missingDependencyCount),
                                    color: .orange
                                )
                            }
                        }

                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 148), spacing: 8)],
                            spacing: 8
                        ) {
                            postureTile(
                                title: L("binaryview.posture.arch"),
                                value: target.architectures.isEmpty ? "—" : target.architectures.joined(separator: " / "),
                                icon: "cpu",
                                tint: target.architectures == ["x86_64"] ? .orange : .blue
                            )
                            postureTile(
                                title: L("binaryview.posture.encryption"),
                                value: analysis.facts.isEncrypted ? L("binaryview.fairplay") : L("binaryview.posture.decrypted"),
                                icon: analysis.facts.isEncrypted ? "lock.fill" : "lock.open",
                                tint: analysis.facts.isEncrypted ? .red : .green
                            )
                            postureTile(
                                title: L("binaryview.posture.signature"),
                                value: signatureSummaryShort(analysis.signature),
                                icon: "checkmark.seal",
                                tint: analysis.signature.state == .valid ? .green : (analysis.signature.state == .unsigned ? .orange : .red)
                            )
                            postureTile(
                                title: "Sandbox",
                                value: analysis.isSandboxed ? L("binaryview.enabled") : L("binaryview.disabled"),
                                icon: "shippingbox",
                                tint: analysis.isSandboxed ? .blue : .secondary
                            )
                            postureTile(
                                title: L("binaryview.posture.hardening"),
                                value: hardeningSummary(analysis),
                                icon: "checkerboard.shield",
                                tint: analysis.facts.isPIE ? .green : .orange
                            )
                            postureTile(
                                title: L("binaryview.posture.debugInject"),
                                value: debugInjectionSummary(analysis),
                                icon: "ladybug",
                                tint: (analysis.isDebuggable || analysis.isLibraryValidationDisabled) ? .orange : .green
                            )
                        }

                        if analysis.hasQuarantine {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text(L("binaryview.quarantine.detected"))
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                Spacer()
                                Button(L("binaryview.quarantine.remove")) {
                                    removeQuarantine(url: session.bundleRoot ?? target.fileURL)
                                }
                                .softActionButtonStyle(.secondary)
                                .controlSize(.small)
                                .disabled(busy)
                            }
                            .padding(8)
                            .insetSurfaceBackground(
                                RoundedRectangle(cornerRadius: 8),
                                legacyFill: Color.orange.opacity(0.10),
                                glassFill: AnyShapeStyle(Color.orange.opacity(0.14))
                            )
                        }
                    }
                }

                // 2. 目标详细信息 + 跨模块工作流交接
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(L("binaryview.selected")).font(.headline)
                            Spacer()
                            Button {
                                sendTargetToDylib(target)
                            } label: {
                                Label(L("binaryview.action.openInDylib"), systemImage: "link")
                            }
                            .softActionButtonStyle(.secondary)
                            .controlSize(.small)

                            if session.inputKind == .app {
                                Button {
                                    workspace.request(.repair)
                                } label: {
                                    Label(L("binaryview.action.openRepair"), systemImage: "bandage")
                                }
                                .softActionButtonStyle(.secondary)
                                .controlSize(.small)
                            } else if session.inputKind == .ipa {
                                Button {
                                    workspace.request(.ipa)
                                } label: {
                                    Label(L("binaryview.action.openIpa"), systemImage: "syringe")
                                }
                                .softActionButtonStyle(.secondary)
                                .controlSize(.small)
                            }
                        }

                        BinaryKeyValueRow(label: L("binaryview.detail.path"), value: target.relativePath, copyable: true)
                        BinaryKeyValueRow(label: L("binaryview.detail.kind"), value: analysis.fileType)
                        BinaryKeyValueRow(label: L("binaryview.detail.size"), value: FileSystemHelper.humanReadableSize(target.size))
                        if !analysis.sha256.isEmpty {
                            BinaryKeyValueRow(label: "SHA-256", value: analysis.sha256, copyable: true)
                        }
                        if !analysis.uuids.isEmpty {
                            BinaryKeyValueRow(label: "UUID", value: analysis.uuids.joined(separator: ", "), copyable: true)
                        }
                        if !analysis.minimumOSVersions.isEmpty {
                            BinaryKeyValueRow(label: L("binaryview.detail.minOS"), value: analysis.minimumOSVersions.joined(separator: ", "))
                        }
                        if let installName = analysis.installName {
                            BinaryKeyValueRow(label: "Install Name", value: installName, copyable: true)
                        }
                        if let extensionPoint = target.extensionPointIdentifier {
                            BinaryKeyValueRow(label: "Extension Point", value: extensionPoint)
                        }
                        if let restriction = target.restrictionNote {
                            Label(restriction, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }

                // 3. App 元数据 & 描述文件卡
                if let meta = session.bundleMetadata {
                    bundleMetadataCard(meta)
                }

                // 4. Mach-O 段体积分布卡
                if !analysis.segments.isEmpty {
                    segmentsCard(analysis.segments)
                }
            } else {
                Card {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(L("binaryview.analyzingTarget"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func bundleMetadataCard(_ meta: BundleAppMetadata) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label(L("binaryview.bundleMeta.title"), systemImage: "info.circle")
                    .font(.headline)

                if let minOS = meta.minimumSystemVersion {
                    BinaryKeyValueRow(label: L("binaryview.bundleMeta.minSystem"), value: minOS)
                }

                if meta.allowsArbitraryLoads {
                    Label(L("binaryview.bundleMeta.atsWarning"), systemImage: "network.badge.shield.half.filled")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                if !meta.urlSchemes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("URL Schemes (\(meta.urlSchemes.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        FlowChipStack(items: meta.urlSchemes) { scheme in
                            BinaryStatusPill(text: "\(scheme)://", color: .blue)
                        }
                    }
                }

                if !meta.privacyUsages.isEmpty {
                    DisclosureGroup(L("binaryview.bundleMeta.privacyCount", meta.privacyUsages.count)) {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(meta.privacyUsages) { usage in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(usage.label)
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 110, alignment: .leading)
                                    Text(usage.description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                    .font(.callout)
                }

                if let prov = meta.provisioning {
                    Divider()
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Label(L("binaryview.provisioning.title"), systemImage: "person.text.rectangle")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            BinaryStatusPill(
                                text: prov.isExpired ? L("binaryview.provisioning.expired") : L("binaryview.provisioning.active"),
                                color: prov.isExpired ? .red : .green
                            )
                        }
                        if let name = prov.name {
                            BinaryKeyValueRow(label: L("binaryview.provisioning.name"), value: name)
                        }
                        if let team = prov.teamName {
                            BinaryKeyValueRow(
                                label: L("binaryview.provisioning.team"),
                                value: "\(team) (\(prov.teamIdentifiers.joined(separator: ", ")))"
                            )
                        }
                        if let exp = prov.expirationDate {
                            BinaryKeyValueRow(
                                label: L("binaryview.provisioning.expires"),
                                value: DateFormatter.localizedString(from: exp, dateStyle: .medium, timeStyle: .short)
                            )
                        }
                        BinaryKeyValueRow(
                            label: L("binaryview.provisioning.devices"),
                            value: prov.provisionsAllDevices
                                ? L("binaryview.provisioning.allDevices")
                                : L("binaryview.provisioning.deviceCount", prov.provisionedDeviceCount)
                        )
                    }
                }
            }
        }
    }

    private func segmentsCard(_ segments: [BinarySegmentSummary]) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label(L("binaryview.segments.title"), systemImage: "chart.bar.xaxis")
                    .font(.headline)
                ForEach(segments.filter { $0.fileSize > 0 }) { seg in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(seg.sections.prefix(12)) { sect in
                                HStack {
                                    Text(sect.sectionName)
                                        .font(.caption.monospaced())
                                    Spacer()
                                    Text(FileSystemHelper.humanReadableSize(Int64(sect.size)))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.top, 4)
                    } label: {
                        HStack(spacing: 8) {
                            Text(seg.name)
                                .font(.callout.monospaced().weight(.medium))
                                .frame(width: 120, alignment: .leading)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(Color.appAccent.opacity(0.75))
                                        .frame(width: max(4, geo.size.width * seg.shareOfFile))
                                }
                            }
                            .frame(height: 8)
                            Text(FileSystemHelper.humanReadableSize(Int64(seg.fileSize)))
                                .font(.caption.monospacedDigit())
                                .frame(width: 72, alignment: .trailing)
                            Text(String(format: "%.0f%%", seg.shareOfFile * 100))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tools & Raw Headers Tab

    private func toolsTab(session: BinaryAnalysisSession, target: BundleMachOTarget) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Label(L("binaryview.tools.extractAndArch"), systemImage: "wrench.and.screwdriver")
                        .font(.headline)

                    HStack(spacing: 8) {
                        Button(L("binaryview.exportSelected")) { chooseSelectedExport(target) }
                            .softActionButtonStyle(.secondary)
                        Button(L("binaryview.exportAll")) { chooseAllExport() }
                            .softActionButtonStyle(.secondary)
                        Button(L("binaryview.tools.mergeFat")) { chooseCreateFat() }
                            .softActionButtonStyle(.secondary)
                        Spacer()
                    }
                    .disabled(busy)

                    Toggle(L("binaryview.flattenBulk"), isOn: $flattenBulkExport)
                        .font(.caption)

                    if target.architectures.count > 1 {
                        Divider()
                        HStack(spacing: 8) {
                            Picker(L("binaryview.detail.arch"), selection: $selectedArch) {
                                ForEach(target.architectures, id: \.self) { Text($0).tag($0) }
                            }
                            .frame(width: 200)
                            Button(L("binaryview.exportSlice")) { chooseThinExport(target) }
                                .softActionButtonStyle(.secondary)
                                .disabled(selectedArch.isEmpty || busy)
                            Button(L("binaryview.removeSlice")) { chooseRemoveArchExport(target) }
                                .softActionButtonStyle(.secondary)
                                .disabled(selectedArch.isEmpty || busy)
                            Spacer()
                        }
                    }
                }
            }

            if let analysis = richAnalysis {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(L("binaryview.machHeader")).font(.headline)
                            Spacer()
                            CopyButton(text: analysis.machHeader)
                        }
                        ConsoleView(text: analysis.machHeader, minHeight: 130)
                        DisclosureGroup(L("binaryview.linkedLibraries")) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Spacer()
                                    CopyButton(text: analysis.rawLinkedLibraries)
                                }
                                ConsoleView(text: analysis.rawLinkedLibraries, minHeight: 120)
                            }
                            .padding(.top, 4)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers & Actions

    private var selectedTarget: BundleMachOTarget? {
        guard let selectedTargetID else { return nil }
        return session?.targets.first { $0.id == selectedTargetID }
    }

    private func tabTitleWithBadge(_ tab: WorkbenchTab) -> String {
        guard let analysis = richAnalysis else { return tab.title }
        switch tab {
        case .dependencies:
            let warn = analysis.injectedDependencyCount + analysis.missingDependencyCount
            return warn > 0 ? "\(tab.title) (\(warn)!)" : "\(tab.title) (\(analysis.dependencies.count))"
        case .security:
            return analysis.entitlements.isEmpty ? tab.title : "\(tab.title) (\(analysis.entitlements.count))"
        default:
            return tab.title
        }
    }

    private func postureTile(title: String, value: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 8),
            legacyFill: tint.opacity(0.08),
            glassFill: AnyShapeStyle(tint.opacity(0.12))
        )
    }

    private func openInput(_ url: URL) {
        sourceURL = url
        session = nil
        selectedTargetID = nil
        richAnalysis = nil
        resetInteractiveCaches()
        busy = true
        ok = nil
        log = L("binaryview.openingSession")
        Task {
            do {
                let opened = try await Task.detached {
                    try BinaryAnalysisSession.open(url)
                }.value
                guard sourceURL == url else { return }
                session = opened
                selectedTargetID = opened.selectedTargetID
                inventoryExpanded = opened.targets.count > 1 && opened.targets.count <= 12
                recordRecentPath(url.path)
                guard let target = opened.selectedTarget else {
                    throw BinaryWorkflowError.unsupportedInput(url.path)
                }
                try await analyzeAsync(target)
                guard sourceURL == url, selectedTargetID == target.id else { return }
                ok = true
                log = L("binaryview.opened", opened.targets.count, target.relativePath)
            } catch {
                guard sourceURL == url else { return }
                ok = false
                log = "❌ \(operationError(error, paths: [url]))"
            }
            if sourceURL == url {
                busy = false
            }
        }
    }

    private func closeSession() {
        sourceURL = nil
        session = nil
        selectedTargetID = nil
        richAnalysis = nil
        resetInteractiveCaches()
        log = ""
        ok = nil
    }

    private func resetInteractiveCaches() {
        classDumpResult = nil
        stringsResult = nil
        symbolsResult = nil
        loadingClasses = false
        loadingStrings = false
        loadingSymbols = false
    }

    private func select(_ target: BundleMachOTarget) {
        do {
            try session?.select(targetID: target.id)
            selectedTargetID = target.id
            richAnalysis = nil
            resetInteractiveCaches()
            selectedArch = target.architectures.first ?? ""
            analyze(target)
        } catch {
            ok = false
            log = error.localizedDescription
        }
    }

    private func analyze(_ target: BundleMachOTarget) {
        busy = true
        ok = nil
        Task {
            do {
                try await analyzeAsync(target)
                guard selectedTargetID == target.id else { return }
                ok = true
                log = L("binaryview.analyzed", target.relativePath)
            } catch {
                guard selectedTargetID == target.id else { return }
                ok = false
                log = "❌ \(operationError(error, paths: [sourceURL ?? target.fileURL]))"
            }
            if selectedTargetID == target.id {
                busy = false
            }
        }
    }

    @MainActor
    private func analyzeAsync(_ target: BundleMachOTarget) async throws {
        guard let session else { throw BinaryWorkflowError.targetNotFound(target.id) }
        let value = try await Task.detached {
            try session.richAnalysis(targetID: target.id)
        }.value
        guard selectedTargetID == target.id else { return }
        richAnalysis = value
        selectedArch = target.architectures.first ?? ""
    }

    private func loadObjCClasses(_ target: BundleMachOTarget) {
        loadingClasses = true
        let fileURL = target.fileURL
        let arch = selectedArch.isEmpty ? nil : selectedArch
        Task {
            do {
                let dump = try await Task.detached(priority: .userInitiated) {
                    try ClassDumpService.dump(fileAt: fileURL, arch: arch)
                }.value
                guard selectedTargetID == target.id else { return }
                classDumpResult = dump
                ok = true
                log = L("binaryview.classes.loaded", dump.classHeaders.count, dump.capabilityReport.methodCount)
            } catch {
                guard selectedTargetID == target.id else { return }
                ok = false
                log = "❌ \(operationError(error, paths: [sourceURL ?? fileURL]))"
            }
            if selectedTargetID == target.id {
                loadingClasses = false
            }
        }
    }

    private func scanStrings(_ target: BundleMachOTarget) {
        loadingStrings = true
        let fileURL = target.fileURL
        let arch = selectedArch.isEmpty ? nil : selectedArch
        Task {
            do {
                let res = try await Task.detached(priority: .userInitiated) {
                    try BinaryInspectorService.extractStrings(fileAt: fileURL, arch: arch)
                }.value
                guard selectedTargetID == target.id else { return }
                stringsResult = res
                ok = true
                log = L("binaryview.strings.loaded", res.entries.count)
            } catch {
                guard selectedTargetID == target.id else { return }
                ok = false
                log = "❌ \(operationError(error, paths: [sourceURL ?? fileURL]))"
            }
            if selectedTargetID == target.id {
                loadingStrings = false
            }
        }
    }

    private func scanSymbols(_ target: BundleMachOTarget) {
        loadingSymbols = true
        let fileURL = target.fileURL
        let arch = selectedArch.isEmpty ? nil : selectedArch
        let demangle = demangleSwift
        Task {
            let res = await Task.detached(priority: .userInitiated) {
                BinaryInspectorService.extractSymbols(fileAt: fileURL, arch: arch, demangleSwift: demangle)
            }.value
            guard selectedTargetID == target.id else { return }
            symbolsResult = res
            ok = true
            log = L("binaryview.symbols.loaded", res.symbols.count)
            loadingSymbols = false
        }
    }

    private func chooseDiffCandidate(session: BinaryAnalysisSession) {
        guard let target = selectedTarget else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("binaryview.diff.choosePrompt")
        guard panel.runModal() == .OK, let candidate = panel.url else { return }
        busy = true
        ok = nil
        log = L("binaryview.diff.running")
        Task {
            do {
                let report = try await Task.detached(priority: .userInitiated) {
                    try BinaryInspectorService.diff(
                        baseline: session,
                        baselineTarget: target,
                        candidateURL: candidate
                    )
                }.value
                guard selectedTargetID == target.id else { return }
                diffReport = report
                ok = true
                log = L("binaryview.diff.done", report.candidateName)
            } catch {
                guard selectedTargetID == target.id else { return }
                ok = false
                log = "❌ \(operationError(error, paths: [candidate]))"
            }
            if selectedTargetID == target.id {
                busy = false
            }
        }
    }

    private func sendTargetToDylib(_ target: BundleMachOTarget) {
        do {
            _ = try workspace.importForDylib(
                fileURL: target.fileURL,
                origin: WorkspaceOrigin(
                    archiveURL: sourceURL,
                    relativePath: target.relativePath
                )
            )
        } catch {
            ok = false
            log = "❌ \(operationError(error, paths: [target.fileURL]))"
        }
    }

    private func removeQuarantine(url: URL) {
        run(L("binaryview.quarantine.remove"), paths: [url]) {
            let result = try BinaryService.removeQuarantine(at: url)
            guard result.succeeded else { throw IpaError.commandFailed(result.combinedOutput) }
            if let target = await MainActor.run(body: { selectedTarget }) {
                try? await analyzeAsync(target)
            }
            return L("binaryview.quarantine.removed")
        }
    }

    private func exportEntitlementsXML(_ xml: String, suggestedName: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(suggestedName).entitlements"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let output = panel.url else { return }
        run(L("binaryview.entitlements.export"), paths: [output]) {
            try FileSystemHelper.withSecurityScopedAccess(to: [output]) {
                try xml.write(to: output, atomically: true, encoding: .utf8)
            }
            return L("binaryview.result.exportedSlice", output.path)
        }
    }

    private func exportTweakDraft(classNames: [String], suggestedName: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("binaryview.prompt.outputDirectory")
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        run(L("binaryview.classes.exportTweakDraft"), paths: [parent]) {
            let dest = FileSystemHelper.uniqueOutputURL(
                basedOn: parent.appendingPathComponent("\(suggestedName)-TweakDraft", isDirectory: true)
            )
            let result = try FileSystemHelper.withSecurityScopedAccess(to: [parent]) {
                try TweakDraftService.write(classNames: classNames, to: dest)
            }
            await MainActor.run { revealInFinder(result.directory) }
            return L("binaryview.classes.draftExported", result.files.count, result.directory.path)
        }
    }

    private func pickFileOrPackage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.item]
        panel.allowsOtherFileTypes = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openInput(url)
    }

    private func chooseSelectedExport(_ target: BundleMachOTarget) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = target.fileURL.lastPathComponent
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let output = panel.url else { return }
        run(L("binaryview.task.exportSelected"), paths: [sourceURL ?? target.fileURL, output]) {
            guard let session else { throw BinaryWorkflowError.targetNotFound(target.id) }
            let exported = try FileSystemHelper.withSecurityScopedAccess(to: [output]) {
                try session.extractSelected(targetID: target.id, to: output)
            }
            return L("binaryview.result.exported", exported.path)
        }
    }

    private func chooseAllExport() {
        guard let session else { return }
        let flatten = flattenBulkExport
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("binaryview.prompt.outputDirectory")
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        run(L("binaryview.task.exportAll"), paths: [sourceURL ?? directory, directory]) {
            let result = try FileSystemHelper.withSecurityScopedAccess(to: [directory]) {
                try session.extractAll(to: directory, flatten: flatten)
            }
            return L("binaryview.result.exportedAll", result.entries.count, result.manifestURL.path)
        }
    }

    private func chooseThinExport(_ target: BundleMachOTarget) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(target.fileURL.lastPathComponent)-\(selectedArch)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let output = panel.url else { return }
        let arch = selectedArch
        run(L("binaryview.task.exportSlice", arch), paths: [sourceURL ?? target.fileURL, output]) {
            try FileSystemHelper.withSecurityScopedAccess(to: [output]) {
                guard !FileManager.default.fileExists(atPath: output.path) else {
                    throw BinaryWorkflowError.outputExists(output.path)
                }
                let result = try BinaryService.thin(fileAt: target.fileURL, arch: arch, to: output)
                guard result.succeeded else { throw IpaError.commandFailed(result.combinedOutput) }
            }
            return L("binaryview.result.exportedSlice", output.path)
        }
    }

    private func chooseRemoveArchExport(_ target: BundleMachOTarget) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(target.fileURL.lastPathComponent)-no-\(selectedArch)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let output = panel.url else { return }
        let arch = selectedArch
        run(L("binaryview.task.removeSlice", arch), paths: [sourceURL ?? target.fileURL, output]) {
            try FileSystemHelper.withSecurityScopedAccess(to: [output]) {
                guard !FileManager.default.fileExists(atPath: output.path) else {
                    throw BinaryWorkflowError.outputExists(output.path)
                }
                let result = try BinaryService.removeArch(fileAt: target.fileURL, arch: arch, to: output)
                guard result.succeeded else { throw IpaError.commandFailed(result.combinedOutput) }
            }
            return L("binaryview.result.exportedSlice", output.path)
        }
    }

    private func chooseCreateFat() {
        let openPanel = NSOpenPanel()
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = false
        openPanel.allowsMultipleSelection = true
        openPanel.prompt = L("binaryview.tools.mergeFatPick")
        guard openPanel.runModal() == .OK, openPanel.urls.count >= 2 else { return }
        let inputs = openPanel.urls

        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = (inputs.first?.deletingPathExtension().lastPathComponent ?? "Universal") + "-universal"
        savePanel.canCreateDirectories = true
        guard savePanel.runModal() == .OK, let output = savePanel.url else { return }

        run(L("binaryview.tools.mergeFat"), paths: inputs + [output]) {
            try FileSystemHelper.withSecurityScopedAccess(to: inputs + [output]) {
                let result = try BinaryService.createFat(from: inputs, to: output)
                guard result.succeeded else { throw IpaError.commandFailed(result.combinedOutput) }
            }
            return L("binaryview.result.exportedSlice", output.path)
        }
    }

    private func chooseHeaderExport(_ target: BundleMachOTarget) {
        guard target.cryptid == 0 else {
            ok = false
            log = "❌ \(ClassDumpError.encrypted.localizedDescription)"
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("binaryview.prompt.headerDirectory")
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        let mode = exportMode
        let cachedDump = classDumpResult
        run(L("binaryview.task.exportHeaders"), paths: [sourceURL ?? target.fileURL, directory]) {
            let dump = try cachedDump ?? ClassDumpService.dump(fileAt: target.fileURL)
            let summary = try FileSystemHelper.withSecurityScopedAccess(to: [directory]) {
                try ClassDumpService.export(
                    dump,
                    to: directory,
                    baseName: target.name,
                    mode: mode
                )
            }
            await MainActor.run {
                if selectedTargetID == target.id {
                    classDumpResult = dump
                }
                revealInFinder(directory)
            }
            let warnings = summary.warnings.isEmpty
                ? ""
                : "\n" + L("binaryview.result.warnings") + "\n" + summary.warnings.joined(separator: "\n")
            return L("binaryview.result.headers", summary.files.count, summary.classCount) + warnings
        }
    }

    private func verifySign(_ target: BundleMachOTarget) {
        run(L("binaryview.verifySignature"), paths: [sourceURL ?? target.fileURL]) {
            let result = try BinaryService.codesignVerify(fileAt: target.fileURL)
            return (result.succeeded ? L("binaryview.result.signatureValid") : L("binaryview.result.signatureInvalid")) + "\n" + result.combinedOutput
        }
    }

    private func adhocSign(_ target: BundleMachOTarget) {
        run(L("binaryview.task.adhocSign"), paths: [sourceURL ?? target.fileURL]) {
            let result = try BinaryService.adhocSign(fileAt: target.fileURL)
            guard result.succeeded else { throw IpaError.commandFailed(result.combinedOutput) }
            try? await analyzeAsync(target)
            return L("binaryview.result.adhocSigned")
        }
    }

    private func ldidSign(_ target: BundleMachOTarget) {
        run(L("binaryview.task.ldidSign"), paths: [sourceURL ?? target.fileURL]) {
            let result = try BinaryService.ldidSign(fileAt: target.fileURL)
            guard result.succeeded else { throw IpaError.commandFailed(result.combinedOutput) }
            try? await analyzeAsync(target)
            return L("binaryview.result.ldidSigned")
        }
    }

    private func removeSign(_ target: BundleMachOTarget) {
        run(L("binaryview.removeSignature"), paths: [sourceURL ?? target.fileURL]) {
            let result = try BinaryService.removeSignature(fileAt: target.fileURL)
            guard result.succeeded else { throw IpaError.commandFailed(result.combinedOutput) }
            try? await analyzeAsync(target)
            return L("binaryview.result.signatureRemoved")
        }
    }

    private func run(
        _ label: String,
        paths: [URL],
        _ work: @escaping @Sendable () async throws -> String
    ) {
        busy = true
        ok = nil
        log = ""
        Task {
            do {
                let output = try await Task.detached(priority: .userInitiated) {
                    try await work()
                }.value
                ok = true
                log = L("binaryview.log.line", label, output)
            } catch {
                ok = false
                log = "❌ \(operationError(error, paths: paths))"
            }
            busy = false
        }
    }

    private func noteLog(_ message: String) {
        ok = true
        log = message
    }

    // MARK: - Recent History

    private func loadRecentPaths() {
        let saved = UserDefaults.standard.stringArray(forKey: Self.recentDefaultsKey) ?? []
        recentPaths = saved.filter { FileManager.default.fileExists(atPath: $0) }
    }

    private func recordRecentPath(_ path: String) {
        var list = recentPaths.filter { $0 != path }
        list.insert(path, at: 0)
        recentPaths = Array(list.prefix(6))
        UserDefaults.standard.set(recentPaths, forKey: Self.recentDefaultsKey)
    }

    // MARK: - Formatting & Filtering

    private func filteredTargets(_ targets: [BundleMachOTarget]) -> [BundleMachOTarget] {
        targets.filter { target in
            let typeMatches: Bool
            switch targetFilter {
            case .all: typeMatches = true
            case .main: typeMatches = target.kind == .mainExecutable
            case .frameworks: typeMatches = target.kind == .framework || target.kind == .dylib
            case .extensions: typeMatches = target.kind == .appExtension || target.kind == .xpcService
            case .helpers: typeMatches = target.kind == .helper
            case .restricted: typeMatches = target.kind == .watchApp || target.kind == .appClip
            }
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let searchMatches = query.isEmpty
                || target.name.localizedCaseInsensitiveContains(query)
                || target.relativePath.localizedCaseInsensitiveContains(query)
                || target.bundleID?.localizedCaseInsensitiveContains(query) == true
            return typeMatches && searchMatches
        }
    }

    private func targetMetadata(_ target: BundleMachOTarget) -> String {
        let archs = target.architectures.isEmpty ? L("binaryview.unknownArch") : target.architectures.joined(separator: ",")
        return "\(archs) · \(FileSystemHelper.humanReadableSize(target.size))"
    }

    private func signatureSummaryShort(_ sig: BinarySignatureSummary) -> String {
        switch sig.state {
        case .valid:
            if sig.isAdhoc { return "Ad-hoc" }
            if let team = sig.teamIdentifier { return team }
            return L("binaryview.signature.valid")
        case .invalid: return L("binaryview.signature.invalid")
        case .unsigned: return L("binaryview.signature.unsigned")
        case .unavailable: return L("binaryview.signature.unknown")
        }
    }

    private func hardeningSummary(_ analysis: BinaryRichAnalysis) -> String {
        var items: [String] = []
        if analysis.facts.isPIE { items.append("PIE") }
        if analysis.hasARC { items.append("ARC") }
        if analysis.hasStackCanary { items.append("Canary") }
        if analysis.signature.isHardenedRuntime { items.append("HR") }
        return items.isEmpty ? "—" : items.joined(separator: " · ")
    }

    private func debugInjectionSummary(_ analysis: BinaryRichAnalysis) -> String {
        var flags: [String] = []
        if analysis.isDebuggable { flags.append("Debuggable") }
        if analysis.isLibraryValidationDisabled { flags.append("No LibVal") }
        return flags.isEmpty ? L("binaryview.posture.normal") : flags.joined(separator: " / ")
    }

    private func techTagColor(_ tag: String) -> Color {
        switch tag {
        case "Swift": return .orange
        case "Electron", "Flutter", "Unity", "React Native": return .purple
        case "Intel (Rosetta 2)": return .orange
        case "Universal", "Apple Silicon / ARM64": return .blue
        default: return .secondary
        }
    }

    private func inputKindLabel(_ kind: BinaryInputKind) -> String {
        switch kind {
        case .machO: return L("binaryview.input.machO")
        case .app: return L("binaryview.input.app")
        case .ipa: return L("binaryview.input.ipa")
        case .framework: return "Framework"
        case .deb: return "DEB"
        }
    }

    private func icon(_ kind: BundleMachOTargetKind) -> String {
        switch kind {
        case .standalone, .mainExecutable: return "app.fill"
        case .framework: return "shippingbox.fill"
        case .dylib: return "link"
        case .appExtension: return "puzzlepiece.extension.fill"
        case .xpcService: return "gearshape.2.fill"
        case .helper: return "wrench.adjustable.fill"
        case .watchApp: return "applewatch"
        case .appClip: return "bolt.fill"
        }
    }

    private func operationError(_ error: Error, paths: [URL]) -> String {
        FileSystemHelper.isAccessPermissionError(error)
            ? FileSystemHelper.userFacingAccessError(error, paths: paths)
            : error.localizedDescription
    }
}

private struct IdentifiableDiff: Identifiable {
    let id = UUID()
    let report: BinaryDiffReport
}

private struct FlowChipStack<Item: Hashable, Content: View>: View {
    let items: [Item]
    @ViewBuilder let content: (Item) -> Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items, id: \.self) { item in
                    content(item)
                }
            }
        }
    }
}
