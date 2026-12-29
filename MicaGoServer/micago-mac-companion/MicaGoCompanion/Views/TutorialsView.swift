import SwiftUI
import AppKit

private struct TutorialEntry {
    let icon: String
    let title: String
    let subtitle: String
    let path: String
    let localized: Bool
}

struct TutorialsPage: View {
    private static let repoBase = "https://github.com/cinmou/MicaGo/blob/main"

    private var entries: [TutorialEntry] {
        [
            TutorialEntry(
                icon: "play.circle",
                title: L10n.tr("tutorials.gettingStarted.title"),
                subtitle: L10n.tr("tutorials.gettingStarted.subtitle"),
                path: "docs/getting-started",
                localized: true
            ),
            TutorialEntry(
                icon: "qrcode",
                title: L10n.tr("tutorials.clientConnection.title"),
                subtitle: L10n.tr("tutorials.clientConnection.subtitle"),
                path: "docs/android-client-connection",
                localized: false
            ),
            TutorialEntry(
                icon: "globe",
                title: L10n.tr("tutorials.webUi.title"),
                subtitle: L10n.tr("tutorials.webUi.subtitle"),
                path: "docs/web-ui-cli",
                localized: false
            ),
            TutorialEntry(
                icon: "network",
                title: L10n.tr("tutorials.remoteAccess.title"),
                subtitle: L10n.tr("tutorials.remoteAccess.subtitle"),
                path: "docs/remote-access-cloudflare",
                localized: false
            ),
            TutorialEntry(
                icon: "bell.badge",
                title: L10n.tr("tutorials.notifications.title"),
                subtitle: L10n.tr("tutorials.notifications.subtitle"),
                path: "docs/features/notifications",
                localized: false
            ),
            TutorialEntry(
                icon: "flame",
                title: L10n.tr("tutorials.firebase.title"),
                subtitle: L10n.tr("tutorials.firebase.subtitle"),
                path: "docs/setup/firebase/README",
                localized: false
            ),
            TutorialEntry(
                icon: "wrench.and.screwdriver",
                title: L10n.tr("tutorials.pushTroubleshooting.title"),
                subtitle: L10n.tr("tutorials.pushTroubleshooting.subtitle"),
                path: "docs/setup/firebase/troubleshooting",
                localized: false
            ),
            TutorialEntry(
                icon: "book.closed",
                title: L10n.tr("tutorials.documentation.title"),
                subtitle: L10n.tr("tutorials.documentation.subtitle"),
                path: "docs/index",
                localized: true
            ),
        ]
    }

    private var docSuffix: String {
        let lang = L10n.languageIdentifier.lowercased()
        if lang.hasPrefix("zh-hant") || lang.hasPrefix("zh-tw") || lang.hasPrefix("zh-hk") {
            return ".zh-Hant"
        } else if lang.hasPrefix("zh") {
            return ".zh-Hans"
        }
        return ""
    }

    private func url(for entry: TutorialEntry) -> URL? {
        let suffix = entry.localized ? docSuffix : ""
        return URL(string: "\(Self.repoBase)/\(entry.path)\(suffix).md")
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
