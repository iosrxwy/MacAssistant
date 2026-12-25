import SwiftUI
import MacAssistantKit

struct RecipesView: View {
    @ObservedObject var workspace: WorkspaceStore
    @State private var query = ""
    @State private var runningID: String?
    @State private var resultText = ""
    @State private var resultOK: Bool?
    @State private var pendingDangerousRecipe: ShellRecipe?

    private var filtered: [ShellRecipe] {
        RecipeLibrary.search(query)
    }

    private var grouped: [(String, [ShellRecipe])] {
        let dict = Dictionary(grouping: filtered, by: \.categoryID)
        return RecipeLibrary.categoryIDs.compactMap { categoryID in
            guard let items = dict[categoryID], let first = items.first else { return nil }
            return (first.category, items)
        }
    }

    var body: some View {
        FeatureScaffold(title: L("recipesview.title"), subtitle: L("recipesview.subtitle")) {
            SoftSearchField(
                placeholder: L("recipesview.searchPrompt"),
                text: $query
            )

            if !resultText.isEmpty {
                NoticeBanner(
                    text: resultText.isEmpty ? "—" : resultText,
                    icon: resultOK == false ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                    tint: resultOK == false ? .red : .green
                ) {
                    resultText = ""
                    resultOK = nil
                }
            }

            if grouped.isEmpty {
                Card {
                    Text(L("recipesview.empty"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 60)
                }
            }

            ForEach(grouped, id: \.0) { category, items in
                Card {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(category)
                            .font(.headline)
                            .padding(.bottom, 8)
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, recipe in
                            if index > 0 {
                                Divider().padding(.vertical, 8)
                            }
                            RecipeRow(
                                recipe: recipe,
                                running: runningID == recipe.id,
                                anyRunning: runningID != nil,
                                onRun: { requestRun(recipe) }
                            )
                        }
                    }
                }
            }
        }
        .task {
            applyPendingSearch()
        }
        .onChange(of: workspace.pendingSearchQuery) { _ in
            applyPendingSearch()
        }
        .confirmationDialog(
            pendingDangerousRecipe?.name ?? "",
            isPresented: Binding(
                get: { pendingDangerousRecipe != nil },
                set: { if !$0 { pendingDangerousRecipe = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let recipe = pendingDangerousRecipe {
                Button(L("recipesview.run"), role: .destructive) {
                    pendingDangerousRecipe = nil
                    run(recipe)
                }
            }
            Button(L("common.cancel"), role: .cancel) {
                pendingDangerousRecipe = nil
            }
        } message: {
            if let recipe = pendingDangerousRecipe {
                Text("\(recipe.detail)\n\(recipe.command)")
            }
        }
    }

    private func applyPendingSearch() {
        guard let pending = workspace.consumePendingSearchQuery(), !pending.isEmpty else { return }
        query = pending
    }

    private func requestRun(_ recipe: ShellRecipe) {
        guard runningID == nil, !recipe.isCopyOnly else { return }
        if recipe.dangerous {
            pendingDangerousRecipe = recipe
        } else {
            run(recipe)
        }
    }

    private func run(_ recipe: ShellRecipe) {
        guard runningID == nil else { return }
        runningID = recipe.id
        resultText = ""
        resultOK = nil
        let r = recipe
        Task { @MainActor in
            defer { runningID = nil }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try RecipeLibrary.run(r)
                }.value
                let output = result.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                resultOK = result.succeeded
                if !output.isEmpty {
                    resultText = output
                } else if result.succeeded {
                    resultText = L("recipesview.executed", r.name)
                } else {
                    resultText = L("repairview.exitCode", Int(result.exitCode))
                }
            } catch {
                resultOK = false
                resultText = error.localizedDescription
            }
        }
    }
}

private struct RecipeRow: View {
    let recipe: ShellRecipe
    let running: Bool
    let anyRunning: Bool
    let onRun: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(recipe.name).font(.callout.weight(.semibold))
                    if recipe.needsSudo {
                        tag(L("recipesview.tag.password"), color: .orange)
                    }
                    if recipe.dangerous {
                        tag(L("recipesview.tag.careful"), color: .red)
                    }
                }
                Text(recipe.detail).font(.caption).foregroundStyle(.secondary)
                Text(recipe.command).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            CopyButton(text: recipe.command)
            if recipe.isCopyOnly {
                Text(L("recipesview.copyToRun")).font(.caption).foregroundStyle(.secondary)
            } else {
                Button(action: onRun) {
                    Label(running ? L("recipesview.running") : L("recipesview.run"), systemImage: "play.fill")
                }
                .softActionButtonStyle(.secondary)
                .controlSize(.small)
                .disabled(anyRunning)
            }
        }
        .padding(.vertical, 2)
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .insetSurfaceBackground(
                Capsule(),
                legacyFill: color.opacity(0.14),
                glassFill: AnyShapeStyle(color.opacity(0.22)),
                stroke: color.opacity(0.32)
            )
            .foregroundStyle(color)
    }
}
