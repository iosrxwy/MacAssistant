import AppKit
import MacAssistantKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. Security & Entitlements Tab

struct BinarySecurityTab: View {
    let target: BundleMachOTarget
    let analysis: BinaryRichAnalysis
    let inputKind: BinaryInputKind
    let busy: Bool
    let onVerifySign: () -> Void
    let onAdhocSign: () -> Void
    let onLdidSign: () -> Void
    let onRemoveSign: () -> Void
    let onExportEntitlements: (String) -> Void
    let onOpenIpaSigning: () -> Void
    let onCopyMessage: (String) -> Void

    @State private var entitlementSearch = ""
    @State private var showRawXML = false

    private var filteredEntitlements: [BinaryEntitlementEntry] {
        let q = entitlementSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return analysis.entitlements }
        return analysis.entitlements.filter {
            $0.key.localizedCaseInsensitiveContains(q)
                || $0.valueSummary.localizedCaseInsensitiveContains(q)
                || ($0.note?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            signatureCard
            entitlementsCard
            signingActionsCard
        }
    }

    private var signatureCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(L("binaryview.tab.security.signatureDetails"), systemImage: "checkmark.seal")
                        .font(.headline)
                    Spacer()
                    BinaryStatusPill(
                        text: signatureStateText(analysis.signature.state),
                        color: signatureStateColor(analysis.signature.state)
                    )
                    if analysis.signature.isHardenedRuntime {
                        BinaryStatusPill(text: "Hardened Runtime", color: .blue)
                    }
                    if analysis.signature.isAdhoc {
                        BinaryStatusPill(text: "Ad-hoc", color: .orange)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    if let id = analysis.signature.identifier {
                        BinaryKeyValueRow(label: "Identifier", value: id)
                    }
                    if let team = analysis.signature.teamIdentifier {
                        BinaryKeyValueRow(label: "Team ID", value: team)
                    }
                    if !analysis.signature.authorities.isEmpty {
                        BinaryKeyValueRow(
                            label: L("binaryview.security.authority"),
                            value: analysis.signature.authorities.joined(separator: " → ")
                        )
                    }
                    if let format = analysis.signature.format {
                        BinaryKeyValueRow(label: L("binaryview.security.format"), value: format)
                    }
                    if let cdhash = analysis.signature.cdHash {
                        BinaryKeyValueRow(label: "CDHash", value: cdhash)
                    }
                    if !analysis.signature.flags.isEmpty {
                        BinaryKeyValueRow(label: "Flags", value: analysis.signature.flags.joined(separator: ", "))
                    }
                    if let gk = analysis.signature.gatekeeperAccepted {
                        HStack(alignment: .top, spacing: 8) {
                            Text("Gatekeeper")
                                .font(.callout.weight(.semibold))
                                .frame(width: 96, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(gk ? L("binaryview.security.gkAccepted") : L("binaryview.security.gkRejected"))
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(gk ? .green : .orange)
                                if let detail = analysis.signature.gatekeeperDetail, !detail.isEmpty {
                                    Text(detail)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                }

                if !analysis.signature.rawOutput.isEmpty {
                    DisclosureGroup(L("binaryview.security.rawCodesign")) {
                        ConsoleView(text: analysis.signature.rawOutput, minHeight: 110)
                            .padding(.top, 4)
                    }
                    .font(.caption)
                }
            }
        }
    }

    private var entitlementsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(
                        L("binaryview.entitlements.title", analysis.entitlements.count),
                        systemImage: "key.horizontal"
                    )
                    .font(.headline)
                    Spacer()
                    if let xml = analysis.entitlementsXML {
                        Toggle(L("binaryview.entitlements.rawXML"), isOn: $showRawXML)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        CopyButton(text: xml)
                        Button(L("binaryview.entitlements.export")) {
                            onExportEntitlements(xml)
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                    }
                }

                if analysis.entitlements.isEmpty && analysis.entitlementsXML == nil {
                    Text(L("binaryview.entitlements.empty"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else if showRawXML, let xml = analysis.entitlementsXML {
                    ConsoleView(text: xml, minHeight: 180)
                } else {
                    if analysis.entitlements.count > 4 {
                        SoftSearchField(
                            placeholder: L("binaryview.entitlements.search"),
                            text: $entitlementSearch
                        )
                    }
                    VStack(spacing: 6) {
                        ForEach(filteredEntitlements) { item in
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(item.key)
                                            .font(.callout.monospaced())
                                            .textSelection(.enabled)
                                        if item.isNotable {
                                            BinaryStatusPill(
                                                text: categoryLabel(item.category),
                                                color: categoryColor(item.category)
                                            )
                                        }
                                    }
                                    if let note = item.note {
                                        Text(note)
                                            .font(.caption)
                                            .foregroundStyle(categoryColor(item.category))
                                    }
                                }
                                Spacer(minLength: 8)
                                Text(item.valueSummary)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.trailing)
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 5)
                            .padding(.horizontal, 8)
                            .insetSurfaceBackground(
                                RoundedRectangle(cornerRadius: 7),
                                legacyFill: item.isNotable ? categoryColor(item.category).opacity(0.08) : Color.primary.opacity(0.03),
                                glassFill: AnyShapeStyle(item.isNotable ? categoryColor(item.category).opacity(0.12) : Color.primary.opacity(0.04))
                            )
                        }
                    }
                }
            }
        }
    }

    private var signingActionsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("binaryview.signing")).font(.headline)
                HStack(spacing: 8) {
                    Button(L("binaryview.verifySignature")) { onVerifySign() }
                        .softActionButtonStyle(.secondary)
                    Button(L("binaryview.adhocSign")) { onAdhocSign() }
                        .softActionButtonStyle(.secondary)
                    if ExternalTool.ldid.isAvailable {
                        Button(L("binaryview.ldidSign")) { onLdidSign() }
                            .softActionButtonStyle(.secondary)
                    }
                    Button(L("binaryview.removeSignature"), role: .destructive) { onRemoveSign() }
                        .softActionButtonStyle(.secondary)
                    Spacer()
                    if inputKind == .ipa || inputKind == .app {
                        Button(L("binaryview.openIpaSigning")) { onOpenIpaSigning() }
                            .softActionButtonStyle(.prominent)
                            .controlSize(.small)
                    }
                }
                .disabled(busy)
                if inputKind != .machO {
                    Text(L("binaryview.signing.note"))
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func categoryLabel(_ category: BinaryEntitlementCategory) -> String {
        switch category {
        case .sandbox: return "Sandbox"
        case .hardenedRuntime: return "Hardened"
        case .debug: return "Debug"
        case .libraryValidation: return "LibVal"
        case .privacy: return L("binaryview.ent.cat.privacy")
        case .network: return L("binaryview.ent.cat.network")
        case .applePrivate: return "Private"
        case .other: return L("binaryview.ent.cat.other")
        }
    }

    private func categoryColor(_ category: BinaryEntitlementCategory) -> Color {
        switch category {
        case .sandbox: return .blue
        case .hardenedRuntime: return .orange
        case .debug: return .red
        case .libraryValidation: return .red
        case .privacy: return .purple
        case .network: return .teal
        case .applePrivate: return .orange
        case .other: return .secondary
        }
    }

    private func signatureStateText(_ state: DylibSignatureState) -> String {
        switch state {
        case .valid: return L("binaryview.signature.valid")
        case .invalid: return L("binaryview.signature.invalid")
        case .unsigned: return L("binaryview.signature.unsigned")
        case .unavailable: return L("binaryview.signature.unknown")
        }
    }

    private func signatureStateColor(_ state: DylibSignatureState) -> Color {
        switch state {
        case .valid: return .green
        case .invalid: return .red
        case .unsigned: return .orange
        case .unavailable: return .secondary
        }
    }
}

// MARK: - 2. Dependencies & RPath Tab

struct BinaryDependenciesTab: View {
    let analysis: BinaryRichAnalysis
    let onSendToDylib: () -> Void
    let onCopied: (String) -> Void

    @State private var searchText = ""
    @State private var selectedCategory: BinaryDependencyCategory?

    private var filtered: [BinaryDependencyItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return analysis.dependencies.filter { dep in
            if let selectedCategory, dep.category != selectedCategory { return false }
            if q.isEmpty { return true }
            return dep.path.localizedCaseInsensitiveContains(q)
                || (dep.note?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(
                            L("binaryview.deps.title", analysis.dependencies.count),
                            systemImage: "link"
                        )
                        .font(.headline)
                        Spacer()
                        Button {
                            onSendToDylib()
                        } label: {
                            Label(L("binaryview.action.openInDylib"), systemImage: "arrow.up.right.square")
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                    }

                    // 分类统计过滤胶囊
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            filterChip(
                                title: L("binaryview.filter.all"),
                                count: analysis.dependencies.count,
                                active: selectedCategory == nil,
                                color: .appAccent
                            ) { selectedCategory = nil }

                            ForEach(BinaryDependencyCategory.allCases, id: \.self) { cat in
                                let count = analysis.dependencies.filter { $0.category == cat }.count
                                if count > 0 {
                                    filterChip(
                                        title: depCategoryLabel(cat),
                                        count: count,
                                        active: selectedCategory == cat,
                                        color: depCategoryColor(cat)
                                    ) {
                                        selectedCategory = (selectedCategory == cat) ? nil : cat
                                    }
                                }
                            }
                        }
                    }

                    SoftSearchField(
                        placeholder: L("binaryview.deps.search"),
                        text: $searchText
                    )

                    if filtered.isEmpty {
                        Text(L("binaryview.deps.empty"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 5) {
                                ForEach(filtered) { dep in
                                    HStack(alignment: .center, spacing: 8) {
                                        BinaryStatusPill(
                                            text: depCategoryLabel(dep.category),
                                            color: depCategoryColor(dep.category)
                                        )
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(dep.path)
                                                .font(.caption.monospaced())
                                                .textSelection(.enabled)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            if let note = dep.note {
                                                Text(note)
                                                    .font(.caption2)
                                                    .foregroundStyle(depCategoryColor(dep.category))
                                            }
                                        }
                                        Spacer(minLength: 6)
                                        if let ver = dep.currentVersion {
                                            Text("v\(ver)")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                        Button {
                                            copyToClipboard(dep.path)
                                            onCopied(dep.path)
                                        } label: {
                                            Image(systemName: "doc.on.doc")
                                                .font(.caption)
                                        }
                                        .buttonStyle(.borderless)
                                        .help(L("binaryview.copy"))
                                    }
                                    .padding(.vertical, 5)
                                    .padding(.horizontal, 8)
                                    .insetSurfaceBackground(
                                        RoundedRectangle(cornerRadius: 7),
                                        legacyFill: depRowFill(dep.category),
                                        glassFill: AnyShapeStyle(depRowFill(dep.category))
                                    )
                                }
                            }
                        }
                        .frame(maxHeight: 360)
                    }
                }
            }

            if !analysis.rpaths.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("LC_RPATH (\(analysis.rpaths.count))")
                            .font(.headline)
                        ForEach(analysis.rpaths, id: \.self) { path in
                            HStack {
                                Text(path)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                Spacer()
                                CopyButton(text: path)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }
        }
    }

    private func filterChip(
        title: String,
        count: Int,
        active: Bool,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                Text("\(count)")
                    .font(.caption2.monospacedDigit())
                    .opacity(0.85)
            }
            .font(.caption.weight(active ? .semibold : .regular))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .foregroundStyle(active ? .white : color)
            .background(
                Capsule().fill(active ? color : color.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
    }

    private func depCategoryLabel(_ category: BinaryDependencyCategory) -> String {
        switch category {
        case .injectedSuspect: return L("binaryview.deps.cat.injected")
        case .missing: return L("binaryview.deps.cat.missing")
        case .bundled: return L("binaryview.deps.cat.bundled")
        case .external: return L("binaryview.deps.cat.external")
        case .system: return L("binaryview.deps.cat.system")
        }
    }

    private func depCategoryColor(_ category: BinaryDependencyCategory) -> Color {
        switch category {
        case .injectedSuspect: return .red
        case .missing: return .orange
        case .bundled: return .blue
        case .external: return .purple
        case .system: return .secondary
        }
    }

    private func depRowFill(_ category: BinaryDependencyCategory) -> Color {
        switch category {
        case .injectedSuspect: return Color.red.opacity(0.08)
        case .missing: return Color.orange.opacity(0.08)
        default: return Color.primary.opacity(0.025)
        }
    }
}

// MARK: - 3. Interactive ObjC Classes & Hook Generator Tab

struct BinaryClassesTab: View {
    let target: BundleMachOTarget
    let dumpResult: HeaderDumpResult?
    let loading: Bool
    @Binding var exportMode: ClassDumpExportMode
    let onLoadClasses: () -> Void
    let onExportHeaders: () -> Void
    let onExportTweakDraft: ([String]) -> Void
    let onCopied: (String) -> Void

    @State private var searchText = ""
    @State private var selectedClassName: String?

    private var classes: [ClassHeader] {
        dumpResult?.classHeaders ?? []
    }

    private var filteredClasses: [ClassHeader] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return classes }
        return classes.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.contents.localizedCaseInsensitiveContains(q)
        }
    }

    private var selectedHeader: ClassHeader? {
        if let selectedClassName,
           let match = filteredClasses.first(where: { $0.name == selectedClassName }) {
            return match
        }
        return filteredClasses.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(L("binaryview.classes.title"), systemImage: "curlybraces.square")
                            .font(.headline)
                        Spacer()
                        if loading {
                            ProgressView().controlSize(.small)
                        }
                        Button(dumpResult == nil ? L("binaryview.classes.scan") : L("binaryview.classes.rescan")) {
                            onLoadClasses()
                        }
                        .softActionButtonStyle(.prominent)
                        .disabled(loading || target.cryptid != 0)
                    }

                    if target.cryptid != 0 {
                        Label(L("binaryview.classes.encryptedHint"), systemImage: "lock.fill")
                            .font(.callout)
                            .foregroundStyle(.red)
                    } else if let dumpResult {
                        let cap = dumpResult.capabilityReport
                        HStack(spacing: 14) {
                            BinaryMetricPill(label: L("binaryview.classes.stat.classes"), value: "\(cap.exportedClassCount)")
                            BinaryMetricPill(label: L("binaryview.classes.stat.methods"), value: "\(cap.methodCount)")
                            BinaryMetricPill(label: L("binaryview.classes.stat.properties"), value: "\(cap.propertyCount)")
                            BinaryMetricPill(label: L("binaryview.classes.stat.protocols"), value: "\(cap.protocolCount)")
                            BinaryMetricPill(label: L("binaryview.classes.stat.completeness"), value: cap.completeness.rawValue)
                            Spacer()
                        }
                        if !cap.skipReasons.isEmpty {
                            ForEach(cap.skipReasons, id: \.self) { reason in
                                Text("• \(reason)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Text(L("binaryview.classes.intro"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let dumpResult, !classes.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            SoftSearchField(
                                placeholder: L("binaryview.classes.search"),
                                text: $searchText
                            )
                            Text(L("binaryview.itemCount", filteredClasses.count))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack(alignment: .top, spacing: 12) {
                            // 左侧类名列表
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 3) {
                                    ForEach(filteredClasses.prefix(800), id: \.name) { item in
                                        let active = selectedHeader?.name == item.name
                                        Button {
                                            selectedClassName = item.name
                                        } label: {
                                            Text(item.name)
                                                .font(.caption.monospaced())
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 5)
                                                .insetSurfaceBackground(
                                                    RoundedRectangle(cornerRadius: 6),
                                                    legacyFill: active ? Color.appAccent.opacity(0.16) : .clear,
                                                    glassFill: AnyShapeStyle(active ? Color.appAccent.opacity(0.24) : .clear)
                                                )
                                                .foregroundStyle(active ? Color.appAccent : Color.primary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .frame(width: 220, height: 340)

                            Divider()

                            // 右侧头文件预览 + 一键 Hook 片段
                            if let header = selectedHeader {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 6) {
                                        Text(header.name)
                                            .font(.callout.weight(.semibold).monospaced())
                                            .lineLimit(1)
                                        Spacer()
                                        Button {
                                            let script = BinaryInspectorService.fridaSnippet(for: header)
                                            copyToClipboard(script)
                                            onCopied(L("binaryview.classes.copiedFrida", header.name))
                                        } label: {
                                            Label("Frida Hook", systemImage: "bolt")
                                        }
                                        .softActionButtonStyle(.secondary)
                                        .controlSize(.small)

                                        Button {
                                            let tweak = BinaryInspectorService.logosSnippet(for: header)
                                            copyToClipboard(tweak)
                                            onCopied(L("binaryview.classes.copiedLogos", header.name))
                                        } label: {
                                            Label("Logos %hook", systemImage: "hammer")
                                        }
                                        .softActionButtonStyle(.secondary)
                                        .controlSize(.small)

                                        CopyButton(text: header.contents)
                                    }
                                    ConsoleView(text: header.contents, minHeight: 300)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }

                        Divider()

                        // 导出工具条
                        HStack(spacing: 8) {
                            Picker(L("binaryview.output"), selection: $exportMode) {
                                Text(L("binaryview.mode.aggregate")).tag(ClassDumpExportMode.aggregate)
                                Text(L("binaryview.mode.perClass")).tag(ClassDumpExportMode.oneFilePerClass)
                            }
                            .frame(width: 200)
                            Button(L("binaryview.exportHeaders")) {
                                onExportHeaders()
                            }
                            .softActionButtonStyle(.secondary)
                            Button(L("binaryview.classes.exportTweakDraft")) {
                                onExportTweakDraft(dumpResult.classNames)
                            }
                            .softActionButtonStyle(.secondary)
                            Spacer()
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 4. Strings & Symbols Tab

struct BinaryStringsSymbolsTab: View {
    enum SubMode: String, CaseIterable, Identifiable {
        case strings
        case symbols
        var id: String { rawValue }
    }

    let stringsResult: BinaryStringsResult?
    let symbolsResult: BinarySymbolsResult?
    let loadingStrings: Bool
    let loadingSymbols: Bool
    @Binding var demangleSwift: Bool
    let onScanStrings: () -> Void
    let onScanSymbols: () -> Void
    let onCopied: (String) -> Void

    @State private var mode: SubMode = .strings
    @State private var stringQuery = ""
    @State private var stringCategory: BinaryStringCategory?
    @State private var symbolQuery = ""
    @State private var symbolScope: BinarySymbolScope?

    private var filteredStrings: [BinaryStringEntry] {
        guard let entries = stringsResult?.entries else { return [] }
        let q = stringQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter { item in
            if let stringCategory, item.category != stringCategory { return false }
            if q.isEmpty { return true }
            return item.value.localizedCaseInsensitiveContains(q)
                || item.section.localizedCaseInsensitiveContains(q)
        }
    }

    private var filteredSymbols: [BinarySymbolEntry] {
        guard let symbols = symbolsResult?.symbols else { return [] }
        let q = symbolQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return symbols.filter { item in
            if let symbolScope, item.scope != symbolScope { return false }
            if q.isEmpty { return true }
            return item.displayName.localizedCaseInsensitiveContains(q)
                || item.name.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CapsuleModePicker(
                options: SubMode.allCases,
                selection: $mode,
                title: { $0 == .strings ? L("binaryview.strings.mode") : L("binaryview.symbols.mode") },
                systemImage: { $0 == .strings ? "text.magnifyingglass" : "function" }
            )

            if mode == .strings {
                stringsCard
            } else {
                symbolsCard
            }
        }
    }

    private var stringsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(L("binaryview.strings.title"), systemImage: "text.magnifyingglass")
                        .font(.headline)
                    if let res = stringsResult {
                        Text(L("binaryview.itemCount", res.entries.count))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if loadingStrings { ProgressView().controlSize(.small) }
                    if !filteredStrings.isEmpty {
                        Button(L("binaryview.strings.copyFiltered")) {
                            let text = filteredStrings.prefix(1000).map(\.value).joined(separator: "\n")
                            copyToClipboard(text)
                            onCopied(L("binaryview.strings.copiedCount", min(filteredStrings.count, 1000)))
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                    }
                    Button(stringsResult == nil ? L("binaryview.strings.scan") : L("binaryview.strings.rescan")) {
                        onScanStrings()
                    }
                    .softActionButtonStyle(.prominent)
                    .disabled(loadingStrings)
                }

                if let res = stringsResult {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            categoryPill(
                                label: L("binaryview.filter.all"),
                                count: res.entries.count,
                                active: stringCategory == nil,
                                color: .appAccent
                            ) { stringCategory = nil }

                            ForEach([BinaryStringCategory.clue, .url, .endpoint, .path, .general], id: \.self) { cat in
                                let count = res.entries.filter { $0.category == cat }.count
                                if count > 0 {
                                    categoryPill(
                                        label: stringCategoryLabel(cat),
                                        count: count,
                                        active: stringCategory == cat,
                                        color: stringCategoryColor(cat)
                                    ) {
                                        stringCategory = (stringCategory == cat) ? nil : cat
                                    }
                                }
                            }
                        }
                    }

                    SoftSearchField(placeholder: L("binaryview.strings.search"), text: $stringQuery)

                    if res.truncated {
                        Text(L("binaryview.strings.truncatedNote"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(filteredStrings.prefix(600)) { entry in
                                HStack(alignment: .top, spacing: 8) {
                                    BinaryStatusPill(
                                        text: stringCategoryLabel(entry.category),
                                        color: stringCategoryColor(entry.category)
                                    )
                                    Text(entry.value)
                                        .font(.caption.monospaced())
                                        .textSelection(.enabled)
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Button {
                                        copyToClipboard(entry.value)
                                        onCopied(entry.value)
                                    } label: {
                                        Image(systemName: "doc.on.doc").font(.caption2)
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.vertical, 4)
                                .padding(.horizontal, 8)
                                .insetSurfaceBackground(
                                    RoundedRectangle(cornerRadius: 6),
                                    legacyFill: Color.primary.opacity(0.025),
                                    glassFill: AnyShapeStyle(Color.primary.opacity(0.035))
                                )
                            }
                        }
                    }
                    .frame(maxHeight: 360)
                } else {
                    Text(L("binaryview.strings.intro"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var symbolsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(L("binaryview.symbols.title"), systemImage: "function")
                        .font(.headline)
                    if let res = symbolsResult {
                        Text(L("binaryview.itemCount", res.symbols.count))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(L("binaryview.symbols.demangle"), isOn: $demangleSwift)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                    if loadingSymbols { ProgressView().controlSize(.small) }
                    Button(symbolsResult == nil ? L("binaryview.symbols.scan") : L("binaryview.symbols.rescan")) {
                        onScanSymbols()
                    }
                    .softActionButtonStyle(.prominent)
                    .disabled(loadingSymbols)
                }

                if let res = symbolsResult {
                    HStack(spacing: 6) {
                        categoryPill(
                            label: L("binaryview.filter.all"),
                            count: res.symbols.count,
                            active: symbolScope == nil,
                            color: .appAccent
                        ) { symbolScope = nil }
                        categoryPill(
                            label: L("binaryview.symbols.exported"),
                            count: res.symbols.filter { $0.scope == .exported }.count,
                            active: symbolScope == .exported,
                            color: .green
                        ) { symbolScope = (symbolScope == .exported) ? nil : .exported }
                        categoryPill(
                            label: L("binaryview.symbols.imported"),
                            count: res.symbols.filter { $0.scope == .imported }.count,
                            active: symbolScope == .imported,
                            color: .blue
                        ) { symbolScope = (symbolScope == .imported) ? nil : .imported }
                    }

                    SoftSearchField(placeholder: L("binaryview.symbols.search"), text: $symbolQuery)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(filteredSymbols.prefix(600)) { sym in
                                HStack(spacing: 8) {
                                    BinaryStatusPill(
                                        text: sym.scope == .exported ? "EXP \(sym.kindCode)" : "IMP",
                                        color: sym.scope == .exported ? .green : .blue
                                    )
                                    Text(sym.displayName)
                                        .font(.caption.monospaced())
                                        .textSelection(.enabled)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Button {
                                        copyToClipboard(sym.displayName)
                                        onCopied(sym.displayName)
                                    } label: {
                                        Image(systemName: "doc.on.doc").font(.caption2)
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.vertical, 4)
                                .padding(.horizontal, 8)
                                .insetSurfaceBackground(
                                    RoundedRectangle(cornerRadius: 6),
                                    legacyFill: Color.primary.opacity(0.025),
                                    glassFill: AnyShapeStyle(Color.primary.opacity(0.035))
                                )
                            }
                        }
                    }
                    .frame(maxHeight: 360)
                } else {
                    Text(L("binaryview.symbols.intro"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func categoryPill(
        label: String,
        count: Int,
        active: Bool,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(label)
                Text("\(count)").font(.caption2.monospacedDigit()).opacity(0.85)
            }
            .font(.caption.weight(active ? .semibold : .regular))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .foregroundStyle(active ? .white : color)
            .background(Capsule().fill(active ? color : color.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }

    private func stringCategoryLabel(_ category: BinaryStringCategory) -> String {
        switch category {
        case .clue: return L("binaryview.strings.cat.clue")
        case .url: return "URL"
        case .endpoint: return L("binaryview.strings.cat.endpoint")
        case .path: return L("binaryview.strings.cat.path")
        case .general: return L("binaryview.strings.cat.general")
        }
    }

    private func stringCategoryColor(_ category: BinaryStringCategory) -> Color {
        switch category {
        case .clue: return .red
        case .url: return .blue
        case .endpoint: return .purple
        case .path: return .teal
        case .general: return .secondary
        }
    }
}

// MARK: - 5. Installed App Picker Sheet

struct BinaryInstalledAppPickerSheet: View {
    let onSelect: (URL) -> Void
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @State private var apps: [MacAppLibrary.InstalledAppEntry] = []
    @State private var searchText = ""
    @State private var loading = true

    private var filtered: [MacAppLibrary.InstalledAppEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return apps }
        return apps.filter {
            MacAppLibrary.displayName(of: $0.url).localizedCaseInsensitiveContains(q)
                || $0.url.lastPathComponent.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(L("binaryview.appPicker.title"), systemImage: "square.grid.2x2")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button(L("binaryview.close")) { dismiss() }
                    .softActionButtonStyle(.secondary)
                    .controlSize(.small)
            }

            SoftSearchField(placeholder: L("binaryview.appPicker.search"), text: $searchText)

            if loading {
                HStack {
                    Spacer()
                    ProgressView(L("binaryview.appPicker.loading"))
                    Spacer()
                }
                .frame(height: 300)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filtered) { entry in
                            Button {
                                onSelect(entry.url)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path))
                                        .resizable()
                                        .frame(width: 28, height: 28)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(MacAppLibrary.displayName(of: entry.url))
                                            .font(.callout.weight(.medium))
                                            .foregroundStyle(.primary)
                                        Text(entry.url.path)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .insetSurfaceBackground(
                                    RoundedRectangle(cornerRadius: 8),
                                    legacyFill: Color.primary.opacity(0.03),
                                    glassFill: AnyShapeStyle(Color.primary.opacity(0.04))
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 360)
            }
        }
        .padding(20)
        .frame(width: 520)
        .task {
            let discovered = await Task.detached {
                MacAppLibrary.discoverRecentEntries()
            }.value
            apps = discovered
            loading = false
        }
    }
}

// MARK: - 6. Diff Result Sheet

struct BinaryDiffReportSheet: View {
    let report: BinaryDiffReport
    @SwiftUI.Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(L("binaryview.diff.title"), systemImage: "arrow.left.arrow.right.square")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button(L("binaryview.close")) { dismiss() }
                    .softActionButtonStyle(.secondary)
                    .controlSize(.small)
            }

            HStack(spacing: 12) {
                BinaryMetricPill(
                    label: L("binaryview.diff.baseline"),
                    value: "\(report.baselineName) (\(FileSystemHelper.humanReadableSize(report.baselineSize)))"
                )
                BinaryMetricPill(
                    label: L("binaryview.diff.candidate"),
                    value: "\(report.candidateName) (\(FileSystemHelper.humanReadableSize(report.candidateSize)))"
                )
                let deltaSign = report.sizeDelta >= 0 ? "+" : "-"
                BinaryMetricPill(
                    label: L("binaryview.diff.sizeDelta"),
                    value: "\(deltaSign)\(FileSystemHelper.humanReadableSize(abs(report.sizeDelta)))"
                )
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    diffSection(
                        title: L("binaryview.diff.targets"),
                        added: report.addedTargets,
                        removed: report.removedTargets
                    )
                    diffSection(
                        title: L("binaryview.diff.dependencies"),
                        added: report.addedDependencies,
                        removed: report.removedDependencies
                    )
                    diffSection(
                        title: L("binaryview.diff.entitlements"),
                        added: report.addedEntitlements,
                        removed: report.removedEntitlements
                    )
                    if let skip = report.classDiffSkippedReason {
                        Text(skip).font(.caption).foregroundStyle(.secondary)
                    } else {
                        diffSection(
                            title: L("binaryview.diff.classes"),
                            added: report.addedClasses,
                            removed: report.removedClasses
                        )
                    }
                }
            }
            .frame(height: 380)
        }
        .padding(20)
        .frame(width: 640)
    }

    @ViewBuilder
    private func diffSection(title: String, added: [String], removed: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text("+\(added.count) / -\(removed.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if added.isEmpty && removed.isEmpty {
                Text(L("binaryview.diff.noChanges"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(added.prefix(80), id: \.self) { item in
                    Text("+ \(item)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.green)
                        .textSelection(.enabled)
                }
                ForEach(removed.prefix(80), id: \.self) { item in
                    Text("- \(item)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 8),
            legacyFill: Color.primary.opacity(0.03),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.04))
        )
    }
}

// MARK: - Shared Mini UI Components

struct BinaryStatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

struct BinaryMetricPill: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 8),
            legacyFill: Color.primary.opacity(0.035),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.045))
        )
    }
}

struct BinaryKeyValueRow: View {
    let label: String
    let value: String
    var copyable: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if copyable && !value.isEmpty {
                CopyButton(text: value)
            }
        }
    }
}
