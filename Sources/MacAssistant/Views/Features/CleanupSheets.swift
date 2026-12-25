import SwiftUI
import AppKit
import MacAssistantKit

// MARK: - 清理前确认预览弹窗

struct CleanupConfirmSheet: View {
    let selectedItems: [CleanupScanItem]
    let totalBytes: Int64
    let onConfirm: (_ allowPermanentTrash: Bool) -> Void

    @SwiftUI.Environment(\.dismiss) private var dismiss
    @State private var permanentConfirmed = false

    private var permanentItems: [CleanupScanItem] {
        selectedItems
            .filter { $0.definition.action == .emptyTrashPermanently }
            .sorted { ($0.status.measuredBytes ?? 0) > ($1.status.measuredBytes ?? 0) }
    }

    private var cautionItems: [CleanupScanItem] {
        selectedItems
            .filter { $0.definition.risk == .caution && $0.definition.action != .emptyTrashPermanently }
            .sorted { ($0.status.measuredBytes ?? 0) > ($1.status.measuredBytes ?? 0) }
    }

    private var safeItems: [CleanupScanItem] {
        selectedItems
            .filter { $0.definition.risk == .safe }
            .sorted { ($0.status.measuredBytes ?? 0) > ($1.status.measuredBytes ?? 0) }
    }

    private var hasPermanent: Bool { !permanentItems.isEmpty }
    private var canProceed: Bool { !selectedItems.isEmpty && (!hasPermanent || permanentConfirmed) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: hasPermanent ? "exclamationmark.triangle.fill" : "trash.circle.fill")
                    .font(.title2)
                    .foregroundStyle(hasPermanent ? Color.red : (cautionItems.isEmpty ? Color.appAccent : Color.orange))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("cleanupview.confirm.sheet.title", selectedItems.count))
                        .font(.headline)
                    Text(
                        totalBytes > 0
                            ? L("cleanupview.confirm.sheet.subtitle.sized", FileSystemHelper.humanReadableSize(totalBytes))
                            : L("cleanupview.confirm.sheet.subtitle.plain")
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider().opacity(0.4)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !permanentItems.isEmpty {
                        confirmSection(
                            title: L("cleanupview.confirm.section.permanent"),
                            tint: .red,
                            icon: "trash.slash.fill",
                            items: permanentItems
                        )
                    }

                    if !cautionItems.isEmpty {
                        confirmSection(
                            title: L("cleanupview.confirm.section.caution", cautionItems.count),
                            tint: .orange,
                            icon: "exclamationmark.triangle.fill",
                            items: cautionItems
                        )
                    }

                    if !safeItems.isEmpty {
                        confirmSection(
                            title: L("cleanupview.confirm.section.safe", safeItems.count),
                            tint: .green,
                            icon: "checkmark.shield.fill",
                            items: safeItems
                        )
                    }

                    if hasPermanent {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(isOn: $permanentConfirmed) {
                                Text(L("cleanupview.confirm.permanentAck"))
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.red)
                            }
                            .toggleStyle(.checkbox)
                            Text(L("cleanupview.confirm.permanentHint"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .insetSurfaceBackground(
                            RoundedRectangle(cornerRadius: 10, style: .continuous),
                            legacyFill: Color.red.opacity(0.08),
                            glassFill: AnyShapeStyle(Color.red.opacity(0.12)),
                            stroke: Color.red.opacity(0.28)
                        )
                    }
                }
                .padding(16)
            }

            Divider().opacity(0.4)

            HStack(spacing: 10) {
                Label(L("cleanupview.confirm.trashRecoverable"), systemImage: "arrow.uturn.backward.circle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("common.cancel"), role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(role: .destructive) {
                    let allowPermanent = hasPermanent && permanentConfirmed
                    dismiss()
                    onConfirm(allowPermanent)
                } label: {
                    Text(
                        hasPermanent
                            ? L("cleanupview.confirm.action.permanent")
                            : L("cleanupview.confirm.action.trash")
                    )
                }
                .disabled(!canProceed)
                .keyboardShortcut(.defaultAction)
                .glassActionButtonStyle(prominent: canProceed)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 560, height: 460)
    }

    private func confirmSection(
        title: String,
        tint: Color,
        icon: String,
        items: [CleanupScanItem]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
            }

            VStack(spacing: 4) {
                ForEach(items) { item in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.definition.name)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Text(item.definition.detail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        if let bytes = item.status.measuredBytes, bytes > 0 {
                            Text(FileSystemHelper.humanReadableSize(bytes))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.primary)
                        } else {
                            Text("—")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .insetSurfaceBackground(
                        RoundedRectangle(cornerRadius: 8, style: .continuous),
                        legacyFill: tint.opacity(0.06),
                        glassFill: AnyShapeStyle(tint.opacity(0.09)),
                        stroke: tint.opacity(0.16)
                    )
                }
            }
        }
    }
}

// MARK: - 清理记录与废纸篓还原弹窗

struct CleanupHistorySheet: View {
    let revealLogFile: () -> Void
    let onRestored: () -> Void

    @SwiftUI.Environment(\.dismiss) private var dismiss
    @State private var entries: [CleanupHistoryEntry] = []
    @State private var restorableByID: [String: Bool] = [:]
    @State private var loadError: String?
    @State private var restoringKey: String?
    @State private var restoredKeys: Set<String> = []
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false
    @State private var expandedEntryIDs: Set<Double> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶栏
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.appAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("cleanupview.history.sheet.title"))
                        .font(.headline)
                    Text(L("cleanupview.history.sheet.subtitle"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("common.close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider().opacity(0.4)

            if let feedbackMessage {
                HStack(spacing: 8) {
                    Image(systemName: feedbackIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(feedbackIsError ? Color.orange : Color.green)
                    Text(feedbackMessage)
                        .font(.caption)
                    Spacer()
                    Button {
                        self.feedbackMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background((feedbackIsError ? Color.orange : Color.green).opacity(0.10))
            }

            if let loadError {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    Text(loadError)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(L("cleanupview.history.empty"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(entries) { entry in
                            historyEntryCard(entry)
                        }
                    }
                    .padding(16)
                }
            }

            Divider().opacity(0.4)

            HStack {
                Button {
                    revealLogFile()
                } label: {
                    Label(L("cleanupview.history.revealLog"), systemImage: "doc.text.magnifyingglass")
                        .font(.caption)
                }
                .buttonStyle(.borderless)

                Spacer()

                Text(L("cleanupview.history.count", entries.count))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
        .frame(width: 640, height: 500)
        .task { await reload() }
    }

    private func historyEntryCard(_ entry: CleanupHistoryEntry) -> some View {
        let isExpanded = expandedEntryIDs.contains(entry.id)
        let restorableCount = entry.items
            .flatMap(\.trashedItems)
            .filter { !restoredKeys.contains($0.id) && (restorableByID[$0.id] ?? false) }
            .count

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        if isExpanded {
                            expandedEntryIDs.remove(entry.id)
                        } else {
                            expandedEntryIDs.insert(entry.id)
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 12)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.dateFormatter.string(from: entry.completedAt))
                                .font(.callout.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                            HStack(spacing: 6) {
                                Text(L("cleanupview.history.stats", entry.successCount, entry.skippedCount, entry.failureCount))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                if restorableCount > 0 {
                                    Text(L("cleanupview.history.restorableCount", restorableCount))
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(Color.appAccent)
                                }
                            }
                        }

                        Spacer()

                        Text(FileSystemHelper.humanReadableSize(entry.processedBytes))
                            .font(.callout.weight(.bold).monospacedDigit())
                            .foregroundStyle(entry.failureCount > 0 ? Color.orange : Color.primary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if isExpanded {
                Divider().opacity(0.35)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(entry.items) { item in
                        historyItemRow(item)
                    }
                }
            }
        }
        .padding(12)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 10, style: .continuous),
            legacyFill: Color.primary.opacity(0.035),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.045)),
            stroke: Color.primary.opacity(0.07)
        )
    }

    private func historyItemRow(_ item: CleanupHistoryEntry.Item) -> some View {
        let restorable = item.trashedItems.filter {
            !restoredKeys.contains($0.id) && (restorableByID[$0.id] ?? false)
        }

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle()
                    .fill(outcomeColor(item.outcome))
                    .frame(width: 6, height: 6)
                Text(item.targetName)
                    .font(.caption.weight(.semibold))
                Spacer()
                if item.processedBytes > 0 {
                    Text(FileSystemHelper.humanReadableSize(item.processedBytes))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if restorable.count > 1 {
                    Button {
                        restoreBatch(restorable, targetName: item.targetName)
                    } label: {
                        Label(L("cleanupview.history.restoreAll", restorable.count), systemImage: "arrow.uturn.backward")
                            .font(.caption2.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                    .disabled(restoringKey != nil)
                }
            }

            if !item.trashedItems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(item.trashedItems.prefix(8)) { trashed in
                        let alreadyRestored = restoredKeys.contains(trashed.id)
                        let canRestore = !alreadyRestored && (restorableByID[trashed.id] ?? false)
                        HStack(spacing: 6) {
                            Text(URL(fileURLWithPath: trashed.originalPath).lastPathComponent)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            if trashed.bytes > 0 {
                                Text(FileSystemHelper.humanReadableSize(trashed.bytes))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            if alreadyRestored {
                                Text(L("cleanupview.history.restored"))
                                    .font(.caption2)
                                    .foregroundStyle(.green)
                            } else if canRestore {
                                Button {
                                    restoreSingle(trashed)
                                } label: {
                                    Text(L("cleanupview.history.restore"))
                                        .font(.caption2.weight(.medium))
                                }
                                .buttonStyle(.borderless)
                                .disabled(restoringKey != nil)
                            } else {
                                Text(L("cleanupview.history.unavailable"))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.leading, 14)
                    }
                    if item.trashedItems.count > 8 {
                        Text(L("cleanupview.history.moreTrashed", item.trashedItems.count - 8))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 14)
                    }
                }
            }
        }
    }

    private func reload() async {
        let outcome: Result<([CleanupHistoryEntry], [String: Bool]), Error> = await Task.detached(
            priority: .userInitiated
        ) {
            do {
                let loaded = try CleanupService.loadHistory()
                let reversed = Array(loaded.reversed())
                var restorable: [String: Bool] = [:]
                for entry in reversed {
                    for item in entry.items {
                        for trashed in item.trashedItems where restorable[trashed.id] == nil {
                            restorable[trashed.id] = CleanupService.canRestoreFromTrash(trashed)
                        }
                    }
                }
                return .success((reversed, restorable))
            } catch {
                return .failure(error)
            }
        }.value

        switch outcome {
        case let .success((loadedEntries, restorable)):
            entries = loadedEntries
            restorableByID = restorable
            if let first = entries.first {
                expandedEntryIDs.insert(first.id)
            }
            loadError = nil
        case let .failure(error):
            loadError = error.localizedDescription
        }
    }

    private func refreshRestorableFlags() async {
        let snapshot = entries
        let updated = await Task.detached(priority: .utility) {
            var restorable: [String: Bool] = [:]
            for entry in snapshot {
                for item in entry.items {
                    for trashed in item.trashedItems where restorable[trashed.id] == nil {
                        restorable[trashed.id] = CleanupService.canRestoreFromTrash(trashed)
                    }
                }
            }
            return restorable
        }.value
        restorableByID = updated
    }

    private func restoreSingle(_ trashed: CleanupTrashedItem) {
        restoringKey = trashed.id
        Task {
            let outcome: Result<URL, Error> = await Task.detached(priority: .userInitiated) {
                Result { try CleanupService.restoreFromTrash(trashed) }
            }.value
            restoringKey = nil
            switch outcome {
            case let .success(dest):
                restoredKeys.insert(trashed.id)
                restorableByID[trashed.id] = false
                feedbackIsError = false
                feedbackMessage = L("cleanupview.history.restoreSuccess", dest.lastPathComponent)
                onRestored()
                await refreshRestorableFlags()
            case let .failure(error):
                feedbackIsError = true
                feedbackMessage = error.localizedDescription
                await refreshRestorableFlags()
            }
        }
    }

    private func restoreBatch(_ items: [CleanupTrashedItem], targetName: String) {
        let key = "batch:\(targetName)"
        restoringKey = key
        Task {
            let result: (restored: [String], firstError: String?) = await Task.detached(priority: .userInitiated) {
                var ok: [String] = []
                var err: String?
                for item in items {
                    do {
                        _ = try CleanupService.restoreFromTrash(item)
                        ok.append(item.id)
                    } catch {
                        if err == nil { err = error.localizedDescription }
                    }
                }
                return (ok, err)
            }.value
            restoringKey = nil
            restoredKeys.formUnion(result.restored)
            for id in result.restored {
                restorableByID[id] = false
            }
            if !result.restored.isEmpty {
                onRestored()
            }
            if let err = result.firstError {
                feedbackIsError = true
                feedbackMessage = L("cleanupview.history.restorePartial", result.restored.count, err)
            } else {
                feedbackIsError = false
                feedbackMessage = L("cleanupview.history.restoreBatchSuccess", targetName, result.restored.count)
            }
            await refreshRestorableFlags()
        }
    }

    private func outcomeColor(_ outcome: CleanupItemOutcome) -> Color {
        switch outcome {
        case .success: return .green
        case .partial: return .orange
        case .skipped, .cancelled: return .secondary
        case .failed: return .red
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

// MARK: - 清理规则与白名单偏好弹窗

struct CleanupPreferencesSheet: View {
    let preferences: CleanupPreferences
    let itemNamesByID: [String: String]
    let onToggleAutoSelectSafe: (Bool) -> Void
    let onUpdateAgeDays: (Int) -> Void
    let onRemoveIgnored: (String) -> Void
    let onClearIgnored: () -> Void
    let onAddCustomProjectRoot: (URL) -> String?
    let onRemoveCustomProjectRoot: (String) -> Void

    @SwiftUI.Environment(\.dismiss) private var dismiss
    @State private var autoSelectSafe: Bool
    @State private var selectedAgeDays: Int
    @State private var rootError: String?

    private static let ageOptions = [0, 7, 30, 90]

    init(
        preferences: CleanupPreferences,
        itemNamesByID: [String: String],
        onToggleAutoSelectSafe: @escaping (Bool) -> Void,
        onUpdateAgeDays: @escaping (Int) -> Void,
        onRemoveIgnored: @escaping (String) -> Void,
        onClearIgnored: @escaping () -> Void,
        onAddCustomProjectRoot: @escaping (URL) -> String?,
        onRemoveCustomProjectRoot: @escaping (String) -> Void
    ) {
        self.preferences = preferences
        self.itemNamesByID = itemNamesByID
        self.onToggleAutoSelectSafe = onToggleAutoSelectSafe
        self.onUpdateAgeDays = onUpdateAgeDays
        self.onRemoveIgnored = onRemoveIgnored
        self.onClearIgnored = onClearIgnored
        self.onAddCustomProjectRoot = onAddCustomProjectRoot
        self.onRemoveCustomProjectRoot = onRemoveCustomProjectRoot
        _autoSelectSafe = State(initialValue: preferences.autoSelectSafeItems)
        _selectedAgeDays = State(initialValue: preferences.minimumAgeDays)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "slider.horizontal.3")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.appAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("cleanupview.prefs.title"))
                        .font(.headline)
                    Text(L("cleanupview.prefs.subtitle"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("common.close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider().opacity(0.4)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    autoSelectSection
                    Divider().opacity(0.35)
                    ageProtectionSection
                    Divider().opacity(0.35)
                    customRootsSection
                    Divider().opacity(0.35)
                    whitelistSection
                }
                .padding(18)
            }
        }
        .frame(width: 560, height: 540)
    }

    private var autoSelectSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $autoSelectSafe) {
                Label(L("cleanupview.prefs.autoSafe.title"), systemImage: "checkmark.shield")
                    .font(.callout.weight(.semibold))
            }
            .toggleStyle(.switch)
            .onChange(of: autoSelectSafe) { newValue in
                onToggleAutoSelectSafe(newValue)
            }
            Text(L("cleanupview.prefs.autoSafe.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var ageProtectionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L("cleanupview.prefs.age.title"), systemImage: "calendar.badge.clock")
                .font(.callout.weight(.semibold))
            Text(L("cleanupview.prefs.age.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("", selection: $selectedAgeDays) {
                ForEach(Self.ageOptions, id: \.self) { days in
                    Text(ageLabel(days)).tag(days)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: selectedAgeDays) { newValue in
                onUpdateAgeDays(newValue)
            }
        }
    }

    private var customRootsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L("cleanupview.prefs.roots.title"), systemImage: "folder.badge.plus")
                    .font(.callout.weight(.semibold))
                Spacer()
                Button {
                    pickFolder()
                } label: {
                    Label(L("cleanupview.prefs.roots.add"), systemImage: "plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.borderless)
            }

            Text(L("cleanupview.prefs.roots.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)

            if let rootError {
                Text(rootError)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if preferences.customProjectRoots.isEmpty {
                Text(L("cleanupview.prefs.roots.empty"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 5) {
                    ForEach(preferences.customProjectRoots, id: \.self) { root in
                        HStack(spacing: 8) {
                            Image(systemName: "folder")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(root)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                onRemoveCustomProjectRoot(root)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .insetSurfaceBackground(
                            RoundedRectangle(cornerRadius: 8, style: .continuous),
                            legacyFill: Color.primary.opacity(0.04),
                            glassFill: AnyShapeStyle(Color.primary.opacity(0.05))
                        )
                    }
                }
            }
        }
    }

    private var whitelistSection: some View {
        let sortedIDs = preferences.ignoredTargetIDs.sorted()
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L("cleanupview.prefs.whitelist.title"), systemImage: "eye.slash")
                    .font(.callout.weight(.semibold))
                Spacer()
                if !sortedIDs.isEmpty {
                    Button(L("cleanupview.prefs.whitelist.clear")) {
                        onClearIgnored()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }

            Text(L("cleanupview.prefs.whitelist.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)

            if sortedIDs.isEmpty {
                Text(L("cleanupview.prefs.whitelist.empty"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 5) {
                    ForEach(sortedIDs, id: \.self) { id in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(itemNamesByID[id] ?? id)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                if itemNamesByID[id] != nil {
                                    Text(id)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                            Spacer()
                            Button(L("cleanupview.prefs.whitelist.restore")) {
                                onRemoveIgnored(id)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .insetSurfaceBackground(
                            RoundedRectangle(cornerRadius: 8, style: .continuous),
                            legacyFill: Color.primary.opacity(0.04),
                            glassFill: AnyShapeStyle(Color.primary.opacity(0.05))
                        )
                    }
                }
            }
        }
    }

    private func ageLabel(_ days: Int) -> String {
        if days == 0 {
            return L("cleanupview.prefs.age.all")
        }
        return L("cleanupview.prefs.age.days", days)
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        guard panel.runModal() == .OK, let url = panel.url else { return }
        rootError = onAddCustomProjectRoot(url)
    }
}
