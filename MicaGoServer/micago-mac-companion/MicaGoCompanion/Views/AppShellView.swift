import SwiftUI
import AppKit

// MARK: - Sidebar

enum SidebarItem: String, CaseIterable, Identifiable {
    case dashboard, connections, syncControl, notifications, tutorials, about, advanced, debug, log

    var id: String { rawValue }

    static let primary: [SidebarItem] = [
        .dashboard, .connections, .syncControl, .notifications, .tutorials, .about,
    ]

    static func bottom(developerModeEnabled: Bool) -> [SidebarItem] {
        developerModeEnabled ? [.advanced, .debug, .log] : [.advanced]
    }

    var title: String {
        switch self {
        case .dashboard: return L10n.tr("sidebar.dashboard")
        case .connections: return L10n.tr("sidebar.connections")
        case .syncControl: return L10n.tr("sidebar.syncControl")
        case .debug: return L10n.tr("sidebar.debug")
        case .log: return L10n.tr("sidebar.log")
        case .notifications: return L10n.tr("sidebar.notifications")
        case .tutorials: return L10n.tr("sidebar.tutorials")
        case .about: return L10n.tr("sidebar.about")
        case .advanced: return L10n.tr("sidebar.advanced")
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: return "gauge.with.dots.needle.bottom.50percent"
        case .connections: return "network"
        case .syncControl: return "arrow.triangle.2.circlepath"
        case .debug: return "ladybug"
        case .log: return "doc.plaintext"
        case .notifications: return "bell"
        case .tutorials: return "book"
        case .about: return "info.circle"
        case .advanced: return "gearshape"
        }
    }
}

// MARK: - Shell

@MainActor
final class NavState: ObservableObject {
    static let shared = NavState()

    @Published var selection: SidebarItem? {
        didSet {
            if let selection {
                UserDefaults.standard.set(selection.rawValue, forKey: AppDefaultsKey.sidebarLastSelection)
            }
        }
    }

    private init() {
        let devEnabled = UserDefaults.standard.bool(forKey: AppDefaultsKey.developerModeEnabled)
        if let raw = UserDefaults.standard.string(forKey: AppDefaultsKey.sidebarLastSelection),
           let restored = SidebarItem(rawValue: raw),
           devEnabled || (restored != .debug && restored != .log) {
            selection = restored
        } else {
            selection = .dashboard
        }
    }
}

struct ContentView: View {
    @AppStorage(L10n.languageKey) private var appLanguage = "system"
    @AppStorage(AppDefaultsKey.developerModeEnabled) private var developerModeEnabled = false
    @ObservedObject private var nav = NavState.shared

    var body: some View {
        NavigationSplitView {
            List(selection: $nav.selection) {
                ForEach(SidebarItem.primary) { item in
                    Label(item.title, systemImage: item.symbol).tag(item)
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("micaGO")
            .frame(minWidth: 215)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                let bottomItems = SidebarItem.bottom(developerModeEnabled: developerModeEnabled)
                VStack(spacing: 0) {
                    Divider()
                    Spacer().frame(height: 6)
                    List(selection: $nav.selection) {
                        ForEach(bottomItems) { item in
                            Label(item.title, systemImage: item.symbol).tag(item)
                        }
                    }
                    .listStyle(.sidebar)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    .frame(height: 38 * CGFloat(bottomItems.count))
                }
            }
        } detail: {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        GlobalErrorBannerContainer()
                        detailContent.id(appLanguage)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .navigationTitle(nav.selection?.title ?? "micaGO")
                .toolbar {
                    ToolbarItem(placement: .primaryAction) { ServerStatusToolbarPill().id(appLanguage) }
                    ToolbarItem(placement: .primaryAction) { ServerPrimaryToolbarButton().id(appLanguage) }
                }
            }
        }
        .environmentObject(nav)
        .environment(\.locale, Locale(identifier: L10n.languageIdentifier(for: appLanguage)))
        .frame(minWidth: 820, idealWidth: 1000, minHeight: 560, idealHeight: 720)
        .dashboardWindowTrackingBridge()
        .onChange(of: developerModeEnabled) { enabled in
            if !enabled, nav.selection == .debug || nav.selection == .log {
                nav.selection = .advanced
            }
        }
    }

    @ViewBuilder private var detailContent: some View {
        switch nav.selection ?? .dashboard {
        case .dashboard: DashboardPage()
        case .connections: ConnectionsPage()
        case .syncControl:
            let model = AppModel.shared
            SyncControlPage(store: model.syncControl, preferences: model.chatPreferences, model: model)
        case .debug: DeveloperToolsPage()
        case .log: LogsPage(logStore: BackendController.shared.logStore)
        case .notifications: NotificationsPage(store: AppModel.shared.notifications)
        case .tutorials: TutorialsPage()
        case .about: AboutPage()
        case .advanced: AdvancedPage()
        }
    }
}

/// Isolated subview so `lastError` changes never invalidate the outer NavigationSplitView.
private struct GlobalErrorBannerContainer: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let err = model.lastError, !err.isEmpty {
            AppErrorBanner(message: err, onDismiss: { model.dismissError() })
        }
    }
}

// MARK: - Toolbar server status + control

private struct ServerStatusToolbarPill: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var backend: BackendController

    var body: some View {
        let state = displayState(backend, model)
        HStack(spacing: 8) {
            if state == .crashed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
            } else {
                Circle()
                    .fill(state.isHealthyDot ? Color.green : Color.secondary)
                    .frame(width: 9, height: 9)
            }
            Text(state.compactLabel)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .frame(minHeight: 24)
        .help(state.label)
    }
}

private struct ServerPrimaryToolbarButton: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var backend: BackendController

    var body: some View {
        control
            .padding(.leading, 6)
            .padding(.trailing, 12)
    }

    @ViewBuilder private var control: some View {
        let state = displayState(backend, model)

        switch backend.processState {
        case .starting, .stopping:
            ProgressView()
                .controlSize(.small)
                .help(backend.processState == .stopping ? L10n.localized("Stopping server…") : L10n.localized("Starting server…"))
        case .running:
            Button { backend.stop() } label: {
                Label("Stop server", systemImage: "stop.fill")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .help("Stop server")
        default:
            let canStart = backend.binaryExists && state != .externalUnmanaged
            Button { backend.start() } label: {
                Label("Start server", systemImage: "play.fill")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .disabled(!canStart)
            .help(startHelp(state))
        }
    }

    private func startHelp(_ state: ServerDisplayState) -> String {
        if state == .externalUnmanaged {
            return L10n.localized("An external server is running, so this app can't control it")
        }
        if !backend.binaryExists { return L10n.localized("No backend binary installed") }
        return L10n.localized("Start server")
    }
}

#Preview {
    ContentView()
        .environmentObject(AppModel.shared)
        .environmentObject(RuntimeMonitor.shared)
        .environmentObject(BackendController.shared)
        .environmentObject(ContactsStore.shared)
        .environmentObject(TunnelController.shared)
}
