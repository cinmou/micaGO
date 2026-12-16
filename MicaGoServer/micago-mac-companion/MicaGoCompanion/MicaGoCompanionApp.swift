import SwiftUI
import AppKit
import Combine

@main
struct MicaGoCompanionApp: App {
    @AppStorage(L10n.languageKey) private var appLanguage = "system"
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    // Shared singletons so bootstrap/shutdown work even with no window open
    // (silent launch / menu-bar-only mode) and the AppDelegate can reach them.
    @StateObject private var model = AppModel.shared
    @StateObject private var runtime = RuntimeMonitor.shared
    @StateObject private var backend = BackendController.shared
    @StateObject private var contacts = ContactsStore.shared
    @StateObject private var tunnel = TunnelController.shared
    @StateObject private var updates = SparkleUpdater.shared

    var body: some Scene { dashboardScene }

    private var dashboardScene: some Scene {
        // The menu must work before SwiftUI creates any dashboard content.
        let action = openWindow
        DispatchQueue.main.async {
            DashboardWindowOpener.shared.install { action(id: "dashboard", value: "dashboard") }
        }
        // A stable scene value keeps every open request on the same dashboard.
        return WindowGroup(id: "dashboard", for: String.self) { _ in
            ContentView()
                .environment(\.locale, Locale(identifier: L10n.languageIdentifier(for: appLanguage)))
                .environmentObject(model)
                .environmentObject(runtime)
                .environmentObject(backend)
                .environmentObject(contacts)
                .environmentObject(tunnel)
                .task {
                    await contacts.loadIfAuthorized()
                    if contacts.loaded {
                        await model.syncContactCache(contacts.serverEntries, avatars: contacts.avatarUploadsByHash)
                    }
                }
                .onReceive(contacts.$contactRevision) { _ in
                    guard contacts.loaded else { return }
                    Task { await model.syncContactCache(contacts.serverEntries, avatars: contacts.avatarUploadsByHash) }
                }
                .onReceive(model.$authValid) { valid in
                    guard valid, contacts.loaded else { return }
                    Task { await model.syncContactCache(contacts.serverEntries, avatars: contacts.avatarUploadsByHash) }
                }
        } defaultValue: {
            "dashboard"
        }
        .defaultSize(width: 1000, height: 720)
        .defaultPosition(.center)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button(L10n.tr("menu.aboutApp")) {
                    presentDashboardFromAppKit(selection: .about)
                }
            }
            CommandGroup(after: .appInfo) {
                Button(L10n.tr("menu.checkUpdates")) {
                    updates.checkForUpdates()
                }
                .disabled(!updates.canCheckForUpdates)
            }
            CommandGroup(replacing: .appSettings) {
                Button(L10n.tr("menu.settings")) {
                    presentDashboardFromAppKit(selection: .advanced)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }

    }
}

/// AppKit owns the menu-bar item because SwiftUI `MenuBarExtra` does not
/// reliably apply label modifiers to the actual NSStatusBarButton.
@MainActor
final class MenuBarStatusItemController: NSObject, NSMenuDelegate {
    private struct Appearance {
        var assetName: String
        var appearsDisabled: Bool
        var helpText: String
    }

    private let model: AppModel
    private let runtime: RuntimeMonitor
    private let backend: BackendController
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var cancellables = Set<AnyCancellable>()

    init(model: AppModel, runtime: RuntimeMonitor, backend: BackendController) {
        self.model = model
        self.runtime = runtime
        self.backend = backend
        super.init()

        menu.autoenablesItems = false
        menu.delegate = self

        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
        }
        statusItem.menu = menu
        updateStatusItem()

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in L10n.languageIdentifier }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateStatusItem() }
            .store(in: &cancellables)

        backend.$processState
            .combineLatest(model.$reachable)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in self?.updateStatusItem() }
            .store(in: &cancellables)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu(menu)
    }

    private var displayState: ServerDisplayState {
        serverDisplayState(process: backend.processState, reachable: model.reachable)
    }

    private var appearance: Appearance {
        switch displayState {
        case .running:
            return Appearance(
                assetName: "mica",
                appearsDisabled: false,
                helpText: L10n.tr("menu.running")
            )
        case .externalUnmanaged:
            return Appearance(
                assetName: "mica",
                appearsDisabled: false,
                helpText: L10n.tr("menu.external")
            )
        case .stopped, .starting, .stopping:
            return Appearance(
                assetName: "mica",
                appearsDisabled: true,
                helpText: L10n.tr("menu.notRunning")
            )
        case .notInstalled, .startingUnreachable, .crashed:
            return Appearance(
                assetName: "mica.error",
                appearsDisabled: false,
                helpText: L10n.tr("menu.notRunning")
            )
        }
    }

    /// Menu-bar icons should render at ~18×18 pt so they match system items.
    /// The SVG assets are 64×64; without an explicit size the button may blow
    /// them up to the raw pixel dimensions.
    private let menuBarIconSize = NSSize(width: 18, height: 18)

    private func updateStatusItem() {
        guard let button = statusItem.button else { return }
        let current = appearance
        let image = NSImage(named: current.assetName)
        image?.isTemplate = true
        image?.size = menuBarIconSize
        button.image = image
        button.appearsDisabled = current.appearsDisabled
        button.toolTip = current.helpText
    }

    private func rebuildMenu(_ menu: NSMenu) {
        let state = displayState
        menu.removeAllItems()

        let title = NSMenuItem(title: "micaGO — \(state.label)", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        menu.addItem(item(L10n.tr("menu.openDashboard"), action: #selector(openDashboard)))

        let start = item(L10n.tr("menu.startServer"), action: #selector(startServer))
        start.isEnabled = canStart(state)
        menu.addItem(start)

        let stop = item(L10n.tr("menu.stopServer"), action: #selector(stopServer))
        stop.isEnabled = canStop
        menu.addItem(stop)

        let keepAwake = item(L10n.tr("menu.keepAwake"), action: #selector(toggleKeepAwake))
        keepAwake.state = runtime.keepAwakeActive ? .on : .off
        menu.addItem(keepAwake)

        menu.addItem(.separator())
        menu.addItem(item(L10n.tr("menu.quit"), action: #selector(quit)))
    }

    private func item(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func canStart(_ state: ServerDisplayState) -> Bool {
        guard backend.binaryExists else { return false }
        if state == .externalUnmanaged { return false }
        switch backend.processState {
        case .stopped, .exited, .failed, .notInstalled: return true
        default: return false
        }
    }

    private var canStop: Bool {
        switch backend.processState {
        case .running, .starting: return true
        default: return false
        }
    }

    @objc private func openDashboard() {
        presentDashboardFromAppKit()
    }

    @objc private func startServer() {
        backend.start()
    }

    @objc private func stopServer() {
        backend.stop()
    }

    @objc private func toggleKeepAwake() {
        runtime.setKeepAwake(!runtime.keepAwakeActive)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

/// AppDelegate owns app-lifetime bootstrap (so polling/auto-start run even when
/// launched silently with no window) and clean shutdown of the child backend.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var cancellables = Set<AnyCancellable>()
    private var menuBarStatusItem: MenuBarStatusItemController?
    private let faultNotifications = FaultNotifications()

    func applicationDidFinishLaunching(_ notification: Notification) {
        faultNotifications.installDelegate()
        menuBarStatusItem = MenuBarStatusItemController(
            model: AppModel.shared,
            runtime: RuntimeMonitor.shared,
            backend: BackendController.shared
        )

        let hidden = UserDefaults.standard.bool(forKey: "launchHidden")
        if hidden {
            // Keep the SwiftUI scene alive so its window-opening bridge can
            // register even when startup never displays a window.
            DispatchQueue.main.async {
                for window in NSApp.windows where window.styleMask.contains(.titled) {
                    window.orderOut(nil)
                }
                applyActivationPolicy()
            }
        }

        // Apply the Dock-icon policy now (and again whenever a window opens/closes).
        applyActivationPolicy()

        // Re-evaluate the policy whenever a window closes so the app can drop
        // back to menu-bar-only (accessory) once the Dashboard is dismissed.
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { notification in
            if let window = notification.object as? NSWindow,
               window === DashboardWindowBridgeView.dashboardWindow {
                DashboardWindowBridgeView.dashboardWindow = nil
            }
            // willClose fires before the window leaves the list; re-evaluate next tick.
            DispatchQueue.main.async { applyActivationPolicy() }
        }

        // Bootstrap regardless of whether a window is shown.
        Task { @MainActor in
            installTunnelFollower()
            RuntimeMonitor.shared.restoreKeepAwakeIfEnabled()
            RuntimeMonitor.shared.ensureMessagesRunningIfEnabled()
            await AppModel.shared.refresh()
            await BackendController.shared.resumeAfterAppUpdateIfNeeded(externalReachable: AppModel.shared.reachable)
            BackendController.shared.autoStartIfNeeded(externalReachable: AppModel.shared.reachable)
            AppModel.shared.refreshAfterBackendStart()
            AppModel.shared.startPolling()
            RuntimeMonitor.shared.startMonitoring()
            faultNotifications.start()
            await ContactsStore.shared.loadIfAuthorized()
            if ContactsStore.shared.loaded {
                await AppModel.shared.syncContactCache(
                    ContactsStore.shared.serverEntries,
                    avatars: ContactsStore.shared.avatarUploadsByHash
                )
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        faultNotifications.stop()
        BackendController.shared.shutdownForQuitIfNeeded()
        TunnelController.shared.shutdownForQuit()
        RuntimeMonitor.shared.releaseKeepAwake()
    }

    // Keep the app (and menu bar) alive when the Dashboard window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        presentDashboardFromAppKit()
        return false
    }

    @MainActor
    private func installTunnelFollower() {
        guard cancellables.isEmpty else { return }
        AppModel.shared.$reachable
            .removeDuplicates()
            .sink { healthy in
                Task { @MainActor in
                    TunnelController.shared.serverHealthChanged(healthy: healthy)
                }
            }
            .store(in: &cancellables)
        BackendController.shared.$processState
            .removeDuplicates()
            .sink { state in
                guard case .running = state else { return }
                Task { @MainActor in
                    RuntimeMonitor.shared.ensureMessagesRunningIfEnabled()
                    AppModel.shared.refreshAfterBackendStart()
                }
            }
            .store(in: &cancellables)
        ContactsStore.shared.$contactRevision
            .dropFirst()
            .sink { _ in
                Task { @MainActor in
                    guard ContactsStore.shared.loaded else { return }
                    await AppModel.shared.syncContactCache(
                        ContactsStore.shared.serverEntries,
                        avatars: ContactsStore.shared.avatarUploadsByHash
                    )
                }
            }
            .store(in: &cancellables)
        AppModel.shared.$authValid
            .removeDuplicates()
            .filter { $0 }
            .sink { _ in
                Task { @MainActor in
                    guard ContactsStore.shared.loaded else { return }
                    await AppModel.shared.syncContactCache(
                        ContactsStore.shared.serverEntries,
                        avatars: ContactsStore.shared.avatarUploadsByHash
                    )
                }
            }
            .store(in: &cancellables)
    }
}

extension BackendController {
    static let shared = BackendController()
}

/// Only the scene's dashboard counts here. An updater or permission window
/// must not be mistaken for the dashboard by menu/Dock reopen actions.
func hasVisibleDashboardWindow() -> Bool {
    guard let window = existingDashboardWindow() else { return false }
    return window.isVisible || window.isMiniaturized
}

private func existingDashboardWindow() -> NSWindow? {
    DashboardWindowBridgeView.dashboardWindow
}

private final class DashboardWindowBridgeView: NSView {
    static weak var dashboardWindow: NSWindow?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { Self.dashboardWindow = window }
    }
}

/// Tracks only the dashboard's native window. Window creation belongs to App.
private struct DashboardWindowTrackingBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DashboardWindowBridgeView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

extension View {
    func dashboardWindowTrackingBridge() -> some View {
        background(DashboardWindowTrackingBridge().frame(width: 0, height: 0))
    }
}

/// Single source of truth for the app's Dock presence. Accessory (no Dock icon)
/// only when the user enabled "Hide Dock icon" AND no Dashboard window is open;
/// otherwise regular. The menu-bar item is unaffected by activation policy.
func applyActivationPolicy() {
    let hideDock = UserDefaults.standard.bool(forKey: "hideDockIcon")
    let target: NSApplication.ActivationPolicy = (hideDock && !hasVisibleDashboardWindow()) ? .accessory : .regular
    if NSApp.activationPolicy() != target {
        NSApp.setActivationPolicy(target)
    }
}

@MainActor
func presentDashboardFromAppKit(selection: SidebarItem? = nil) {
    if let selection {
        NavState.shared.selection = selection
    }
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)

    // A hidden dashboard still exists and should be reused. If none exists,
    // the App-level action creates its SwiftUI scene without waiting for a view.
    if let existing = existingDashboardWindow() {
        existing.deminiaturize(nil)
        existing.makeKeyAndOrderFront(nil)
        applyActivationPolicy()
        return
    }
    DashboardWindowOpener.shared.requestOpen()
}
