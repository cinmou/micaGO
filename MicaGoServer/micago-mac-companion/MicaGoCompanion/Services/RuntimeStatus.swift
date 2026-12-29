import Foundation
import AppKit
import IOKit.pwr_mgt

/// Local checks/actions for Messages.app via NSWorkspace (no Automation permission needed).
enum MessagesApp {
    static let bundleID = "com.apple.MobileSMS"

    static func isRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    static func open() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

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

    func acquire(reason: String) -> Bool {
        guard ids.isEmpty else { return true }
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

/// Single shared source of macOS-local runtime state (Messages.app running, Keep-Awake).
@MainActor
final class RuntimeMonitor: ObservableObject {
    static let shared = RuntimeMonitor()

    @Published private(set) var messagesRunning: Bool = MessagesApp.isRunning()
    @Published private(set) var keepAwakeActive: Bool = false
    @Published var autoLaunchMessages: Bool {
        didSet { UserDefaults.standard.set(autoLaunchMessages, forKey: AppDefaultsKey.autoLaunchMessages) }
    }

    private let powerAssertions = PowerAssertions()
    private var workspaceObservers: [NSObjectProtocol] = []

    init() {
        if UserDefaults.standard.object(forKey: AppDefaultsKey.autoLaunchMessages) == nil {
            autoLaunchMessages = true
        } else {
            autoLaunchMessages = UserDefaults.standard.bool(forKey: AppDefaultsKey.autoLaunchMessages)
        }
    }

    func startMonitoring() {
        guard workspaceObservers.isEmpty else { return }
        updateMessagesRunning()
        let nc = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
        ]
        workspaceObservers = names.map { name in
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                   app.bundleIdentifier != MessagesApp.bundleID {
                    return
                }
                Task { @MainActor in self?.updateMessagesRunning() }
            }
        }
    }

    private func updateMessagesRunning() {
        let running = MessagesApp.isRunning()
        if messagesRunning != running {
            messagesRunning = running
        }
    }

    func openMessages() {
        MessagesApp.open()
    }

    func ensureMessagesRunningIfEnabled() {
        guard autoLaunchMessages else { return }
        if MessagesApp.isRunning() {
            if !messagesRunning { messagesRunning = true }
            return
        }
        MessagesApp.launchInBackgroundIfNeeded()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            self?.updateMessagesRunning()
        }
    }

    func restoreKeepAwakeIfEnabled() {
        guard UserDefaults.standard.bool(forKey: AppDefaultsKey.keepAwakeEnabled) else { return }
        keepAwakeActive = powerAssertions.acquire(reason: "micaGO is relaying messages")
    }

    func setKeepAwake(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: AppDefaultsKey.keepAwakeEnabled)
        if on {
            keepAwakeActive = powerAssertions.acquire(reason: "micaGO is relaying messages")
        } else {
            powerAssertions.release()
            keepAwakeActive = false
        }
    }

    func releaseKeepAwake() {
        powerAssertions.release()
        keepAwakeActive = false
    }
}
