import SwiftUI
import AppKit

struct AboutPage: View {
    private let repoURL = URL(string: "https://github.com/cinmou/micaGO")!
    @ObservedObject private var updates = SparkleUpdater.shared

    var body: some View {
        SectionCard {
            VStack(spacing: 10) {
                ClickableAppIcon()
                Text("micaGO Companion")
                    .font(.largeTitle)
                    .fontWeight(.bold)
                Text(companionVersionLabel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        }

        SectionCard(title: "About") {
            AboutInfoButton(
                icon: "github",
                customSymbol: true,
                title: "GitHub",
                value: "github.com/cinmou/micaGO",
                accessoryIcon: "arrow.up.right.square"
            ) {
                NSWorkspace.shared.open(repoURL)
            }
            Divider()
            AboutInfoButton(
                icon: "square.and.arrow.down",
                title: "Check for Updates",
                value: "Open updater",
                accessoryIcon: "arrow.clockwise"
            ) {
                updates.checkForUpdates()
            }
            .disabled(!updates.canCheckForUpdates)
        }

        Text(verbatim: "Made with ❤️ for everyone.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private var companionVersionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let cleanVersion = (version?.isEmpty == false ? version : nil) ?? "0.0.0"
        if let build, !build.isEmpty, build != cleanVersion {
            return "v\(cleanVersion) (\(build)) Phlogopite"
        }
        return "v\(cleanVersion) Phlogopite"
    }
}

private struct ClickableAppIcon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var pressLocation: CGPoint?

    private let cardSize: CGFloat = 104

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let location = pressLocation ?? CGPoint(x: size.width / 2, y: size.height / 2)
            let x = reduceMotion ? 0 : min(1, max(-1, location.x / size.width * 2 - 1))
            let y = reduceMotion ? 0 : min(1, max(-1, location.y / size.height * 2 - 1))

            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: cardSize * 0.22, style: .continuous))
                .rotation3DEffect(.degrees(-y * 7), axis: (x: 1, y: 0, z: 0))
                .rotation3DEffect(.degrees(x * 7), axis: (x: 0, y: 1, z: 0))
                .scaleEffect(pressLocation == nil ? 1 : 0.96)
                .animation(
                    reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.24, dampingFraction: 0.78),
                    value: pressLocation != nil
                )
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($pressLocation) { value, location, _ in
                            location = value.location
                        }
                )
                .accessibilityHidden(true)
        }
        .frame(width: cardSize, height: cardSize)
    }
}

private struct AboutInfoButton: View {
    let icon: String
    var customSymbol: Bool = false
    let title: String
    let value: String
    var accessoryIcon = "chevron.right"
    var action: (() -> Void)? = nil

    var body: some View {
        if let action {
            Button(action: action) {
                row
            }
            .buttonStyle(.plain)
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 12) {
            Group {
                if customSymbol {
                    Image(icon)
                } else {
                    Image(systemName: icon)
                }
            }
            .frame(width: 24)
            .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(title)).fontWeight(.medium)
                Text(LocalizedStringKey(value)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if action != nil {
                Image(systemName: accessoryIcon)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }
}
