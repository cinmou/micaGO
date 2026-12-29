import SwiftUI
import AppKit

private struct TutorialEntry {
    let icon: String
    let title: String
    let subtitle: String
    let path: String
}

struct TutorialsPage: View {
    private static let repoBase = "https://github.com/cinmou/micaGO/blob/main"

    private var entries: [TutorialEntry] {
        [
            TutorialEntry(
                icon: "play.circle",
                title: L10n.tr("tutorials.gettingStarted.title"),
                subtitle: L10n.tr("tutorials.gettingStarted.subtitle"),
                path: "docs/getting-started"
            ),
            TutorialEntry(
                icon: "qrcode",
                title: L10n.tr("tutorials.clientConnection.title"),
                subtitle: L10n.tr("tutorials.clientConnection.subtitle"),
                path: "docs/android-client-connection"
            ),
            TutorialEntry(
                icon: "globe",
                title: L10n.tr("tutorials.webUi.title"),
                subtitle: L10n.tr("tutorials.webUi.subtitle"),
                path: "docs/web-ui-cli"
            ),
            TutorialEntry(
                icon: "network",
                title: L10n.tr("tutorials.remoteAccess.title"),
                subtitle: L10n.tr("tutorials.remoteAccess.subtitle"),
                path: "docs/remote-access-cloudflare"
            ),
            TutorialEntry(
                icon: "bell.badge",
                title: L10n.tr("tutorials.notifications.title"),
                subtitle: L10n.tr("tutorials.notifications.subtitle"),
                path: "docs/notifications"
            ),
            TutorialEntry(
                icon: "flame",
                title: L10n.tr("tutorials.firebase.title"),
                subtitle: L10n.tr("tutorials.firebase.subtitle"),
                path: "docs/setup/firebase/README"
            ),
            TutorialEntry(
                icon: "wrench.and.screwdriver",
                title: L10n.tr("tutorials.pushTroubleshooting.title"),
                subtitle: L10n.tr("tutorials.pushTroubleshooting.subtitle"),
                path: "docs/setup/firebase/troubleshooting"
            ),
            TutorialEntry(
                icon: "book.closed",
                title: L10n.tr("tutorials.documentation.title"),
                subtitle: L10n.tr("tutorials.documentation.subtitle"),
                path: "docs/index"
            ),
        ]
    }

    private var docSuffix: String {
        L10n.languageIdentifier.lowercased().hasPrefix("zh") ? ".zh-Hans" : ""
    }

    private func url(for entry: TutorialEntry) -> URL? {
        URL(string: "\(Self.repoBase)/\(entry.path)\(docSuffix).md")
    }

    var body: some View {
        let items = entries
        SectionCard(title: L10n.tr("sidebar.tutorials")) {
            ForEach(Array(items.enumerated()), id: \.element.path) { index, entry in
                Button {
                    if let url = url(for: entry) { NSWorkspace.shared.open(url) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: entry.icon)
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.title).fontWeight(.medium)
                            Text(entry.subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, 4)
                if index < items.count - 1 {
                    Divider()
                }
            }
        }
    }
}
