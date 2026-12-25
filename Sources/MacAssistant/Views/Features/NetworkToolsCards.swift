import SwiftUI
import MacAssistantKit

// MARK: - 代理状态与终端环境变量卡片

struct SystemProxyCard: View {
    let proxy: SystemProxySnapshot
    let onRefresh: () -> Void
    @State private var copiedHint: String?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(L("networkview.proxy.title"), systemImage: "arrow.triangle.branch")
                        .font(.headline)
                    Spacer()
                    if let hint = copiedHint {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    Button {
                        onRefresh()
                    } label: {
                        Label(L("networkview.refresh"), systemImage: "arrow.clockwise")
                    }
                    .softActionButtonStyle(.secondary)
                    .controlSize(.small)
                }

                // 状态胶囊
                HStack(spacing: 8) {
                    proxyPill(label: "HTTP", value: proxy.http?.address)
                    proxyPill(label: "HTTPS", value: proxy.https?.address)
                    proxyPill(label: "SOCKS", value: proxy.socks?.address)
                    if let pac = proxy.pacURL {
                        proxyPill(label: "PAC", value: pac)
                    }
                }

                if let snippet = proxy.shellExportSnippet {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(L("networkview.proxy.shellHint"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                copyToClipboard(snippet)
                                flashHint(L("networkview.proxy.copiedExport"))
                            } label: {
                                Label(L("networkview.proxy.copyExport"), systemImage: "doc.on.doc")
                            }
                            .softActionButtonStyle(.secondary)
                            .controlSize(.small)

                            Button {
                                copyToClipboard(SystemProxySnapshot.shellUnsetSnippet)
                                flashHint(L("networkview.proxy.copiedUnset"))
                            } label: {
                                Text(L("networkview.proxy.copyUnset"))
                            }
                            .softActionButtonStyle(.secondary)
                            .controlSize(.small)
                        }

                        Text(snippet)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .insetSurfaceBackground(RoundedRectangle(cornerRadius: 8, style: .continuous), legacyFill: .primary.opacity(0.05))
                    }
                } else if !proxy.hasAnyActiveProxy {
                    Text(L("networkview.proxy.none"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !proxy.exceptions.isEmpty {
                    Text(L("networkview.proxy.bypass", proxy.exceptions.prefix(6).joined(separator: ", ")))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }

    private func proxyPill(label: String, value: String?) -> some View {
        let active = value != nil
        return HStack(spacing: 5) {
            Circle()
                .fill(active ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 7, height: 7)
            Text(label)
                .font(.caption2.weight(.semibold))
            Text(value ?? L("networkview.proxy.off"))
                .font(.caption2.monospaced())
                .foregroundStyle(active ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .insetSurfaceBackground(
            Capsule(),
            legacyFill: active ? Color.green.opacity(0.10) : Color.primary.opacity(0.05),
            glassFill: AnyShapeStyle(active ? Color.green.opacity(0.18) : Color.primary.opacity(0.06)),
            stroke: active ? Color.green.opacity(0.32) : nil
        )
    }

    private func flashHint(_ text: String) {
        copiedHint = text
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if copiedHint == text { copiedHint = nil }
        }
    }
}

// MARK: - Hosts 方案管理卡片

struct HostsManagerCard: View {
    @State private var storeState = HostsProfileService.loadState()
    @State private var currentHosts = HostsProfileService.readSystemHosts()
    @State private var showCurrentHosts = false
    @State private var editingProfile: HostsProfile?
    @State private var isCreatingNew = false
    @State private var applying = false
    @State private var feedbackText: String?
    @State private var feedbackOK: Bool?
    @State private var pendingUnsafeProfile: HostsProfile?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Label(L("networkview.hosts.title"), systemImage: "doc.text.fill")
                                .font(.headline)
                            RiskBadge(risk: .caution, compact: true)
                        }
                        Text(L("networkview.hosts.subtitle", HostsProfileService.activeRuleCount(in: currentHosts)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if storeState.originalBackup != nil {
                        Button {
                            restoreBackup()
                        } label: {
                            Label(L("networkview.hosts.restoreBackup"), systemImage: "arrow.uturn.backward")
                        }
                        .softActionButtonStyle(.secondary)
                        .controlSize(.small)
                        .disabled(applying)
                    }

                    Button {
                        isCreatingNew = true
                        editingProfile = HostsProfile(
                            name: L("networkview.hosts.newDefaultName"),
                            content: currentHosts.isEmpty
                                ? "127.0.0.1\tlocalhost\n::1\tlocalhost\n"
                                : currentHosts
                        )
                    } label: {
                        Label(L("networkview.hosts.add"), systemImage: "plus")
                    }
                    .softActionButtonStyle(.prominent)
                    .controlSize(.small)
                    .disabled(applying)
                }

                if let feedbackText {
                    NoticeBanner(
                        text: feedbackText,
                        icon: feedbackOK == false ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                        tint: feedbackOK == false ? .red : .green
                    ) {
                        self.feedbackText = nil
                        self.feedbackOK = nil
                    }
                }

                if storeState.profiles.isEmpty {
                    Text(L("networkview.hosts.emptyProfiles"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    VStack(spacing: 6) {
                        ForEach(storeState.profiles) { profile in
                            profileRow(profile)
                        }
                    }
                }

                // 折叠查看当前 /etc/hosts
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                showCurrentHosts.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: showCurrentHosts ? "chevron.down" : "chevron.right")
                                    .font(.caption2)
                                Text(showCurrentHosts ? L("networkview.hosts.hideCurrent") : L("networkview.hosts.showCurrent"))
                                    .font(.caption)
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button {
                            currentHosts = HostsProfileService.readSystemHosts()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                    }

                    if showCurrentHosts {
                        ConsoleView(text: currentHosts, minHeight: 120)
                    }
                }
            }
        }
        .sheet(item: $editingProfile) { draft in
            HostsProfileEditorSheet(
                initial: draft,
                isNew: isCreatingNew,
                onSave: { updated in
                    saveProfile(updated)
                    editingProfile = nil
                },
                onCancel: {
                    editingProfile = nil
                }
            )
        }
        .confirmationDialog(
            L("networkview.hosts.title"),
            isPresented: Binding(
                get: { pendingUnsafeProfile != nil },
                set: { if !$0 { pendingUnsafeProfile = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let profile = pendingUnsafeProfile {
                Button(L("networkview.hosts.apply"), role: .destructive) {
                    pendingUnsafeProfile = nil
                    apply(profile: profile)
                }
            }
            Button(L("common.cancel"), role: .cancel) {
                pendingUnsafeProfile = nil
            }
        } message: {
            Text(L("networkview.hosts.editor.localhostWarning"))
        }
    }

    private func profileRow(_ profile: HostsProfile) -> some View {
        let isApplied = storeState.lastAppliedProfileID == profile.id
            && HostsProfileService.normalizeHostsContent(currentHosts).trimmingCharacters(in: .whitespacesAndNewlines)
                == HostsProfileService.normalizeHostsContent(profile.content).trimmingCharacters(in: .whitespacesAndNewlines)

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(profile.name)
                        .font(.callout.weight(.medium))
                    if isApplied {
                        Text(L("networkview.hosts.active"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .insetSurfaceBackground(
                                Capsule(),
                                legacyFill: Color.green.opacity(0.14),
                                glassFill: AnyShapeStyle(Color.green.opacity(0.22)),
                                stroke: Color.green.opacity(0.32)
                            )
                    }
                }
                Text(L("networkview.hosts.ruleCount", HostsProfileService.activeRuleCount(in: profile.content)))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(L("networkview.hosts.edit")) {
                isCreatingNew = false
                editingProfile = profile
            }
            .softActionButtonStyle(.secondary)
            .controlSize(.small)
            .disabled(applying)

            Button {
                requestApply(profile: profile)
            } label: {
                Label(L("networkview.hosts.apply"), systemImage: "checkmark.circle")
            }
            .softActionButtonStyle(.secondary)
            .controlSize(.small)
            .disabled(applying)

            Button(role: .destructive) {
                deleteProfile(profile)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.red.opacity(0.85))
            .disabled(applying)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .insetSurfaceBackground(RoundedRectangle(cornerRadius: 8, style: .continuous), legacyFill: .primary.opacity(0.04))
    }

    private func saveProfile(_ profile: HostsProfile) {
        var next = storeState
        if let idx = next.profiles.firstIndex(where: { $0.id == profile.id }) {
            next.profiles[idx] = profile
        } else {
            next.profiles.append(profile)
        }
        do {
            try HostsProfileService.saveState(next)
            storeState = next
        } catch {
            feedbackOK = false
            feedbackText = error.localizedDescription
        }
    }

    private func deleteProfile(_ profile: HostsProfile) {
        var next = storeState
        next.profiles.removeAll { $0.id == profile.id }
        if next.lastAppliedProfileID == profile.id {
            next.lastAppliedProfileID = nil
        }
        try? HostsProfileService.saveState(next)
        storeState = next
    }

    private func requestApply(profile: HostsProfile) {
        guard !applying else { return }
        if HostsProfileService.containsLocalhostMapping(profile.content) {
            apply(profile: profile)
        } else {
            pendingUnsafeProfile = profile
        }
    }

    private func apply(profile: HostsProfile) {
        guard !applying else { return }
        applying = true
        feedbackText = nil
        feedbackOK = nil
        Task { @MainActor in
            defer {
                storeState = HostsProfileService.loadState()
                currentHosts = HostsProfileService.readSystemHosts()
                applying = false
            }
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    try HostsProfileService.applyHostsContent(profile.content, appliedProfileID: profile.id)
                }.value
                feedbackOK = true
                feedbackText = L("networkview.hosts.applied", profile.name)
            } catch {
                feedbackOK = false
                feedbackText = error.localizedDescription
            }
        }
    }

    private func restoreBackup() {
        guard let backup = storeState.originalBackup, !applying else { return }
        applying = true
        feedbackText = nil
        feedbackOK = nil
        Task { @MainActor in
            defer {
                storeState = HostsProfileService.loadState()
                currentHosts = HostsProfileService.readSystemHosts()
                applying = false
            }
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    try HostsProfileService.applyHostsContent(backup, appliedProfileID: nil)
                }.value
                feedbackOK = true
                feedbackText = L("networkview.hosts.restored")
            } catch {
                feedbackOK = false
                feedbackText = error.localizedDescription
            }
        }
    }
}

private struct HostsProfileEditorSheet: View {
    @State private var name: String
    @State private var content: String
    let profileID: UUID
    let isNew: Bool
    let onSave: (HostsProfile) -> Void
    let onCancel: () -> Void

    init(
        initial: HostsProfile,
        isNew: Bool,
        onSave: @escaping (HostsProfile) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.profileID = initial.id
        self.isNew = isNew
        self._name = State(initialValue: initial.name)
        self._content = State(initialValue: initial.content)
        self.onSave = onSave
        self.onCancel = onCancel
    }

    private var missingLocalhostWarning: Bool {
        !HostsProfileService.containsLocalhostMapping(content)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isNew ? L("networkview.hosts.editor.newTitle") : L("networkview.hosts.editor.editTitle"))
                .font(.title3.weight(.semibold))

            TextField(L("networkview.hosts.editor.namePlaceholder"), text: $name)
                .textFieldStyle(.soft)

            TextEditor(text: $content)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 260)
                .padding(6)
                .insetSurfaceBackground(
                    RoundedRectangle(cornerRadius: 8, style: .continuous),
                    legacyFill: .primary.opacity(0.05),
                    stroke: .primary.opacity(0.10)
                )

            if missingLocalhostWarning {
                Label(L("networkview.hosts.editor.localhostWarning"), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                Spacer()
                Button(L("common.cancel"), role: .cancel) { onCancel() }
                    .softActionButtonStyle(.secondary)
                Button(L("networkview.hosts.editor.save")) {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(HostsProfile(
                        id: profileID,
                        name: trimmed.isEmpty ? L("networkview.hosts.newDefaultName") : trimmed,
                        content: content,
                        updatedAt: Date()
                    ))
                }
                .keyboardShortcut(.defaultAction)
                .softActionButtonStyle(.prominent)
            }
        }
        .padding(20)
        .frame(minWidth: 540, minHeight: 420)
    }
}
