import AppKit
import SwiftUI
import MacAssistantKit

@MainActor
final class OrphanLeftoversModel: ObservableObject {
    static let shared = OrphanLeftoversModel()

    @Published var survey: OrphanLeftoverSurvey?
    @Published var selectedPaths: Set<String> = []
    @Published var scanning = false
    @Published var cleaning = false
    @Published var searchQuery = ""
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    var filteredGroups: [OrphanLeftoverGroup] {
        guard let survey else { return [] }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return survey.groups }
        return survey.groups.filter { group in
            group.bundleIdentifier.localizedCaseInsensitiveContains(q)
                || group.displayName.localizedCaseInsensitiveContains(q)
                || group.items.contains { $0.path.localizedCaseInsensitiveContains(q) }
        }
    }

    var allVisibleItems: [OrphanLeftoverItem] {
        filteredGroups.flatMap(\.items)
    }

    var selectedItems: [OrphanLeftoverItem] {
        guard let survey else { return [] }
        return survey.groups.flatMap(\.items).filter { selectedPaths.contains($0.path) }
    }

    var selectedBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.bytes }
    }

    var allSelected: Bool {
        let items = allVisibleItems
        return !items.isEmpty && items.allSatisfy { selectedPaths.contains($0.path) }
    }

    func scanIfNeeded() {
        if survey == nil && !scanning {
            scan()
        }
    }

    func scan() {
        guard !scanning && !cleaning else { return }
        scanning = true
        errorMessage = nil
        statusMessage = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                OrphanLeftoverService.scan()
            }.value
            self.survey = result
            let validPaths = Set(result.groups.flatMap(\.items).map(\.path))
            self.selectedPaths = self.selectedPaths.intersection(validPaths)
            self.scanning = false
        }
    }

    func toggleAllVisible() {
        let visible = allVisibleItems.map(\.path)
        if allSelected {
            selectedPaths.subtract(visible)
        } else {
            selectedPaths.formUnion(visible)
        }
    }

    func toggleGroup(_ group: OrphanLeftoverGroup) {
        let paths = group.items.map(\.path)
        let allInGroupSelected = paths.allSatisfy { selectedPaths.contains($0) }
        if allInGroupSelected {
            selectedPaths.subtract(paths)
        } else {
            selectedPaths.formUnion(paths)
        }
    }

    func toggleItem(_ item: OrphanLeftoverItem) {
        if selectedPaths.contains(item.path) {
            selectedPaths.remove(item.path)
        } else {
            selectedPaths.insert(item.path)
        }
    }

    func moveSelectedToTrash() {
        let items = selectedItems
        guard !items.isEmpty, !scanning, !cleaning else { return }
        cleaning = true
        errorMessage = nil
        statusMessage = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                OrphanLeftoverService.moveToTrash(items: items)
            }.value
            let trashedSet = Set(result.trashed)
            selectedPaths.subtract(trashedSet)
            if let current = survey {
                let remainingGroups = current.groups.compactMap { group -> OrphanLeftoverGroup? in
                    let left = group.items.filter { !trashedSet.contains($0.path) }
                    return left.isEmpty ? nil : OrphanLeftoverGroup(bundleIdentifier: group.bundleIdentifier, items: left)
                }
                survey = OrphanLeftoverSurvey(groups: remainingGroups, unreadableRoots: current.unreadableRoots)
            }
            if !result.trashed.isEmpty {
                statusMessage = L("orphan.status.trashed", result.trashed.count)
            }
            if let firstError = result.failures.first {
                errorMessage = "\(firstError.path): \(firstError.message)"
            }
            cleaning = false
        }
    }
}

struct OrphanLeftoversPane: View {
    @ObservedObject private var model = OrphanLeftoversModel.shared
    @State private var expandedGroups: Set<String> = []
    @State private var showTrashConfirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            toolbarCard

            if let error = model.errorMessage {
                NoticeBanner(text: error, icon: "exclamationmark.triangle.fill", tint: .red) {
                    model.errorMessage = nil
                }
            }
            if let status = model.statusMessage {
                NoticeBanner(text: status, icon: "checkmark.circle.fill", tint: .green) {
                    model.statusMessage = nil
                }
            }

            contentCard
        }
        .onAppear {
            model.scanIfNeeded()
        }
        .confirmationDialog(
            L("orphan.confirm.title"),
            isPresented: $showTrashConfirm,
            titleVisibility: .visible
        ) {
            Button(L("diskspace.trash.confirmAction"), role: .destructive) {
                model.moveSelectedToTrash()
            }
            Button(L("common.cancel"), role: .cancel) {}
        } message: {
            Text(
                L(
                    "orphan.confirm.message",
                    model.selectedItems.count,
                    DiskSpaceService.formatBytes(model.selectedBytes)
                )
            )
        }
    }

    private var toolbarCard: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let survey = model.survey {
                            Text(
                                L(
                                    "orphan.summary",
                                    survey.groups.count,
                                    survey.totalItemCount,
                                    DiskSpaceService.formatBytes(survey.totalBytes)
                                )
                            )
                            .font(.callout.weight(.semibold))
                        } else {
                            Text(L("orphan.summary.idle"))
                                .font(.callout.weight(.semibold))
                        }
                        Text(L("orphan.subtitle"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 8) {
                        Button {
                            model.scan()
                        } label: {
                            Label(
                                model.scanning ? L("appuninstall.scanning") : L("orphan.rescan"),
                                systemImage: "arrow.clockwise"
                            )
                        }
                        .disabled(model.scanning || model.cleaning)
                        .softActionButtonStyle(.secondary)

                        Button(role: .destructive) {
                            showTrashConfirm = true
                        } label: {
                            Label(
                                model.selectedItems.isEmpty
                                    ? L("diskspace.moveToTrash")
                                    : L("orphan.trashSelected", DiskSpaceService.formatBytes(model.selectedBytes)),
                                systemImage: "trash"
                            )
                        }
                        .disabled(model.selectedItems.isEmpty || model.scanning || model.cleaning)
                        .softActionButtonStyle(.destructive)
                    }
                    .labelStyle(.titleAndIcon)
                    .fixedSize(horizontal: true, vertical: false)
                }

                HStack(spacing: 10) {
                    Button {
                        model.toggleAllVisible()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: model.allSelected ? "checkmark.square.fill" : "square")
                                .font(.body)
                                .foregroundStyle(Color.appAccent)
                                .symbolRenderingMode(.hierarchical)
                            Text(model.allSelected ? L("orphan.deselectAll") : L("orphan.selectAll"))
                                .font(.callout.weight(.semibold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .insetSurfaceBackground(
                            Capsule(),
                            legacyFill: Color.appAccent.opacity(0.08),
                            glassFill: AnyShapeStyle(Color.appAccent.opacity(0.14))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(model.allVisibleItems.isEmpty || model.cleaning)

                    Spacer()

                    SoftSearchField(
                        placeholder: L("orphan.search.placeholder"),
                        text: $model.searchQuery
                    )
                    .frame(width: 240)
                }
            }
        }
    }

    private var contentCard: some View {
        Card(padding: 0) {
            Group {
                if model.scanning && model.survey == nil {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(L("orphan.scanning"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.filteredGroups.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title)
                            .foregroundStyle(.green)
                        Text(L("orphan.empty"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ScrollView {
                            LazyVStack(spacing: 8) {
                                ForEach(model.filteredGroups) { group in
                                    groupCard(group)
                                }
                            }
                            .padding(12)
                        }
                        .softScrollEdgeEffect()

                        if let unreadable = model.survey?.unreadableRoots, !unreadable.isEmpty {
                            Divider().opacity(0.4)
                            Text(L("appuninstall.unreadable", unreadable.count))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func groupCard(_ group: OrphanLeftoverGroup) -> some View {
        let isExpanded = expandedGroups.contains(group.id)
        let selectedInGroup = group.items.filter { model.selectedPaths.contains($0.path) }.count
        let allInGroup = selectedInGroup == group.items.count
        let partialInGroup = selectedInGroup > 0 && !allInGroup

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    model.toggleGroup(group)
                } label: {
                    Image(systemName: allInGroup ? "checkmark.square.fill" : (partialInGroup ? "minus.square.fill" : "square"))
                        .foregroundStyle(allInGroup || partialInGroup ? Color.appAccent : .secondary)
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isExpanded {
                            expandedGroups.remove(group.id)
                        } else {
                            expandedGroups.insert(group.id)
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 12)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(group.displayName)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(group.bundleIdentifier)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(L("diskspace.itemCount", group.items.count))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(DiskSpaceService.formatBytes(group.totalBytes))
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .frame(minWidth: 74, alignment: .trailing)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if isExpanded {
                VStack(spacing: 4) {
                    ForEach(group.items) { item in
                        let selected = model.selectedPaths.contains(item.path)
                        HStack(spacing: 8) {
                            Button {
                                model.toggleItem(item)
                            } label: {
                                Image(systemName: selected ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(selected ? Color.appAccent : .secondary)
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)

                            Text(L("appuninstall.kind.\(item.kind.rawValue)"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .insetSurfaceBackground(Capsule(), legacyFill: .primary.opacity(0.06))

                            Text(item.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Spacer(minLength: 6)

                            Text(DiskSpaceService.formatBytes(item.bytes))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)

                            Button {
                                revealInFinder(URL(fileURLWithPath: item.path))
                            } label: {
                                Image(systemName: "folder")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help(L("diskspace.revealInFinder"))
                        }
                        .padding(.leading, 24)
                        .padding(.vertical, 3)
                    }
                }
            }
        }
        .padding(10)
        .insetSurfaceBackground(RoundedRectangle(cornerRadius: 10, style: .continuous), legacyFill: .primary.opacity(0.03))
    }
}
