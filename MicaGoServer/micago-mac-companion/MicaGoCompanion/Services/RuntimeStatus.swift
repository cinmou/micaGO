import Foundation
import AppKit
import IOKit.pwr_mgt

/// Local checks/actions for Messages.app. The companion runs on the same Mac as
/// the server, so it can check this directly via NSWorkspace — no server round
/// trip and no Automation permission required.
enum MessagesApp {
    static let bundleID = "com.apple.MobileSMS"

    static func isRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    static func open() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Launches Messages.app silently in the background (hidden, without stealing focus)
    /// when it is not already running — used on login / backend startup so sending works immediately.
    static func launchInBackgroundIfNeeded() {
        guard !isRunning() else { return }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.hides = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}

/// In-process Keep Awake assertions; accepted assertions are released on stop or quit.
private final class PowerAssertions {
    private var ids: [IOPMAssertionID] = []
    private var activityToken: NSObjectProtocol?

    /// Takes the strongest user-space sleep-prevention assertions available on macOS.
    /// Returns false (and holds none) when macOS refuses all of them.
    func acquire(reason: String) -> Bool {
        guard ids.isEmpty else { return true }
        // PreventSystemSleep (equivalent to `caffeinate -s`, prevents system sleep on AC)
        // + PreventUserIdleSystemSleep (equivalent to `caffeinate -i`, prevents idle sleep)
        // + NetworkClientActive (keeps network traffic awake).
        let types = [
            kIOPMAssertionTypePreventSystemSleep,
            kIOPMAssertionTypePreventUserIdleSystemSleep,
            kIOPMAssertNetworkClientActive,
        ]
        var acquired: [IOPMAssertionID] = []
        for type in types {
            var id: IOPMAssertionID = IOPMAssertionID(0)
            let status = IOPMAssertionCreateWithName(
                type as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason as CFString,
                &id
            )
            if status == kIOReturnSuccess {
                acquired.append(id)
            }
        }
        // Retain the assertions accepted by macOS.
        guard !acquired.isEmpty else { return false }
        ids = acquired
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .suddenTerminationDisabled, .automaticTerminationDisabled],
            reason: reason
        )
        return true
    }

    func release() {
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
        for id in ids { IOPMAssertionRelease(id) }
        ids.removeAll()
    }

    deinit { release() }
}

/// RuntimeMonitor is a single shared source of macOS-local runtime state
/// (Messages.app running, Keep-Awake) so multiple companion surfaces (Dashboard,
/// Permissions) reflect the same values. Keep-awake lives in the companion,
/// never in the Go relay core.
@MainActor
final class RuntimeMonitor: ObservableObject {
    static let shared = RuntimeMonitor()

    @Published private(set) var messagesRunning: Bool = MessagesApp.isRunning()
    @Published private(set) var keepAwakeActive: Bool = false
    /// Default ON: automatically open Messages.app silently in the background when
    /// micaGO Companion starts or the backend launches (including after macOS reboot).
    @Published var autoLaunchMessages: Bool {
        didSet { UserDefaults.standard.set(autoLaunchMessages, forKey: Self.autoLaunchMessagesKey) }
    }

    private static let autoLaunchMessagesKey = "autoLaunchMessages"
    private static let keepAwakeEnabledKey = "keepAwakeEnabled"
    private let powerAssertions = PowerAssertions()
    private var pollTask: Task<Void, Never>?

    init() {
        if UserDefaults.standard.object(forKey: Self.autoLaunchMessagesKey) == nil {
            autoLaunchMessages = true
        } else {
            autoLaunchMessages = UserDefaults.standard.bool(forKey: Self.autoLaunchMessagesKey)
        }
    }

    func startMonitoring() {
        guard pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.messagesRunning = MessagesApp.isRunning()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    func openMessages() {
        MessagesApp.open()
    }

    func ensureMessagesRunningIfEnabled() {
        guard autoLaunchMessages else { return }
        guard !MessagesApp.isRunning() else {
            messagesRunning = true
            return
        }
        MessagesApp.launchInBackgroundIfNeeded()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            self?.messagesRunning = MessagesApp.isRunning()
        }
    }

    /// Re-acquires Keep Mac Awake on app launch / reboot if the user left it enabled.
    func restoreKeepAwakeIfEnabled() {
        guard UserDefaults.standard.bool(forKey: Self.keepAwakeEnabledKey) else { return }
        let ok = powerAssertions.acquire(reason: "micaGO is relaying messages")
        keepAwakeActive = ok
    }

    /// Toggles Keep Mac Awake and persists the user's choice across restarts.
    /// The published flag mirrors the assertions actually held, so a refusal by
    /// macOS shows as "off" instead of a lying switch.
    func setKeepAwake(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.keepAwakeEnabledKey)
        if on {
            let ok = powerAssertions.acquire(reason: "micaGO is relaying messages")
            keepAwakeActive = ok
        } else {
            powerAssertions.release()
            keepAwakeActive = false
        }
    }

    /// Releases the assertions on quit — power assertions are process-scoped, but
    /// dropping them explicitly keeps `pmset -g assertions` clean during restarts.
    /// Does not clear the persisted preference so it restores on next launch.
    func releaseKeepAwake() {
        powerAssertions.release()
        keepAwakeActive = false
    }
}
