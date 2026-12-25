import SwiftUI
import AppKit
import MacAssistantKit

struct OpenSourceView: View {
    private struct Credit: Identifiable {
        let id: String
        let title: String
        let url: URL
    }

    private var credits: [Credit] {
        var items: [Credit] = [
            Credit(id: "altSign", title: L("about.thirdParty.altSign"), url: ProductLinks.altSignProject),
            Credit(id: "xtool", title: L("about.thirdParty.xtool"), url: ProductLinks.xtoolProject),
            Credit(id: "libimobiledevice", title: L("about.thirdParty.libimobiledevice"), url: ProductLinks.libimobiledevice),
            Credit(id: "atbClone", title: L("about.thirdParty.atbClone"), url: ProductLinks.atbCloneProject),
            Credit(id: "statusTrio", title: L("about.thirdParty.statusTrio"), url: ProductLinks.statusTrioProject),
            Credit(id: "ice", title: L("about.thirdParty.ice"), url: ProductLinks.iceProject),
            Credit(id: "hiddenBar", title: L("about.thirdParty.hiddenBar"), url: ProductLinks.hiddenBarProject),
            Credit(id: "alDente", title: L("about.thirdParty.alDente"), url: ProductLinks.alDenteProject),
            Credit(id: "batt", title: L("about.thirdParty.batt"), url: ProductLinks.battProject),
        ]
        #if DEV_APP_DECRYPT
        items.insert(
            Credit(id: "unfairplay", title: DevDecryptStrings.text("about.thirdParty.unfairplay"), url: DevDecryptStrings.unfairplayProject),
            at: 2
        )
        items.insert(
            Credit(id: "ipatool", title: DevDecryptStrings.text("about.thirdParty.ipatool"), url: DevDecryptStrings.ipatoolProject),
            at: 3
        )
        items.insert(
            Credit(
                id: "fairPlay3uFPSync",
                title: DevDecryptStrings.text("about.thirdParty.fairPlay3uFPSync"),
                url: DevDecryptStrings.fairPlay3uFPSyncProject
            ),
            at: 4
        )
        #endif
        return items
    }

    var body: some View {
        FeatureScaffold(
            title: SidebarItem.opensource.title,
            subtitle: L("opensource.subtitle")
        ) {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("opensource.license.title"))
                        .font(.headline)
                    Text(L("about.license"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }

            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("about.thirdParty"))
                        .font(.headline)
                    Text(L("about.thirdParty.detail"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)

                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(credits.enumerated()), id: \.element.id) { index, credit in
                            if index > 0 {
                                Divider().opacity(0.45)
                            }
                            OpenSourceCreditRow(
                                id: credit.id,
                                title: credit.title,
                                url: credit.url
                            )
                        }
                    }
                }
            }
        }
    }
}

private struct OpenSourceCreditRow: View {
    let id: String
    let title: String
    let url: URL
    @State private var hovering = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            HStack(spacing: 10) {
                Text(title)
                    .foregroundStyle(hovering ? Color.appAccent : .primary)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(hovering ? Color.appAccent : .secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 9)
            .insetSurfaceBackground(
                RoundedRectangle(cornerRadius: 8, style: .continuous),
                legacyFill: hovering ? Color.primary.opacity(0.05) : .clear,
                glassFill: AnyShapeStyle(hovering ? Color.primary.opacity(0.06) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityHint(url.absoluteString)
        .accessibilityIdentifier("opensource.credit.\(id)")
    }
}
