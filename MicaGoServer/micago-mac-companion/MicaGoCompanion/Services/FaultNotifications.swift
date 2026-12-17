import AppKit
import Foundation
import UserNotifications

enum FaultNotificationSettings {
    static let enabledKey = "faultNotif.enabled"
    static let backendKey = "faultNotif.backend"
    static let messagesKey = "faultNotif.messages"
    static let fullDiskAccessKey = "faultNotif.fullDiskAccess"
    static let tunnelKey = "faultNotif.tunnel"

    static func bool(forKey key: String) -> Bool {
        if let value = UserDefaults.standard.object(forKey: key) as? Bool {
            return value
        }
        return true
    }

    static var isEnabled: Bool { bool(forKey: enabledKey) }

    static func key(for rawFault: String) -> String {
        switch rawFault {
        case "backend": return backendKey
        case "messages": return messagesKey
        case "fullDiskAccess": return fullDiskAccessKey
        case "tunnel": return tunnelKey
        default: return enabledKey
        }
    }

    static func isFaultEnabled(_ rawFault: String) -> Bool {
        isEnabled && bool(forKey: key(for: rawFault))
    }
}

@MainActor
final class FaultNotifications: NSObject, UNUserNotificationCenterDelegate {
    private enum Fault: String {
        case messages, backend, fullDiskAccess, tunnel

        var notificationIdentifier: String { "micago.fault.\(rawValue)" }

        var gracePeriod: Duration {
            switch self {
            case .messages: return .seconds(12)
            case .tunnel: return .seconds(30)
            case .backend: return .seconds(6)
            case .fullDiskAccess: return .zero
            }
        }

        var message: String {
            switch self {
            case .messages:
                return L10n.localized("Open Messages on this Mac to send messages from paired devices.")
            case .backend:
                return L10n.localized("The micaGO server could not start or stopped unexpectedly.")
            case .fullDiskAccess:
                return L10n.localized("Full Disk Access is required to read the Messages database.")
            case .tunnel:
                return L10n.localized("Cloudflare Tunnel could not connect. Check its status in Connections.")
            }
        }
    }

    private let clock = ContinuousClock()
    private var firstObserved: [Fault: ContinuousClock.Instant] = [:]
    private var reported: Set<Fault> = []
    private var monitor: Task<Void, Never>?

    func installDelegate() {
        UNUserNotificationCenter.current().delegate = self
    }

    func start() {
        guard monitor == nil else { return }
        installDelegate()
        if FaultNotificationSettings.isEnabled {
            Task { @MainActor in
                await Self.requestAuthorizationIfNotDetermined()
            }
        }
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    @discardableResult
    static func requestAuthorizationIfNotDetermined() async -> UNAuthorizationStatus {
        let current = await authorizationStatus()
        guard current == .notDetermined else { return current }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        return await authorizationStatus()
    }

    @discardableResult
    static func requestAuthorization() async -> UNAuthorizationStatus {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        return await authorizationStatus()
    }

    static func openSystemNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Sends a local test banner from Developer Tools to verify macOS alert
    /// delivery and permission status.
    static func sendTestAlert() async -> (sent: Bool, denied: Bool, error: String?) {
        let center = UNUserNotificationCenter.current()
        let status = await requestAuthorizationIfNotDetermined()
        let authorized = status == .authorized || status == .provisional
        guard authorized else {
            return (false, status == .denied, nil)
        }
        let content = UNMutableNotificationContent()
        content.title = "micaGO"
        content.body = L10n.tr("debug.serverAlerts.testBody")
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "micago.fault.test",
            content: content,
            trigger: nil
        )
        do {
            try await center.add(request)
            return (true, false, nil)
        } catch {
            return (false, false, error.localizedDescription)
        }
    }

    private func activeFaults() -> Set<Fault> {
        guard FaultNotificationSettings.isEnabled else { return [] }
        let backend = BackendController.shared
        let model = AppModel.shared
        var faults: Set<Fault> = []

        if model.authValid && backend.processState != .stopping {
            if !RuntimeMonitor.shared.messagesRunning { faults.insert(.messages) }
            if model.status?.permissions.fullDiskAccess.status == "denied" {
                faults.insert(.fullDiskAccess)
            }
        }
        if backend.hasUnrecoveredFailure && !model.authValid {
            faults.insert(backend.failureKind == .fullDiskAccess ? .fullDiskAccess : .backend)
        }
        if TunnelController.shared.hasUnregisteredTunnel { faults.insert(.tunnel) }
        return faults.filter { FaultNotificationSettings.isFaultEnabled($0.rawValue) }
    }

    private func check() async {
        let faults = activeFaults()
        let now = clock.now
        let resolved = reported.subtracting(faults)
        if !resolved.isEmpty {
            UNUserNotificationCenter.current().removeDeliveredNotifications(
                withIdentifiers: resolved.map(\.notificationIdentifier)
            )
        }
        firstObserved = firstObserved.filter { faults.contains($0.key) }
        reported.formIntersection(faults)

        for fault in faults.subtracting(reported) {
            let since = firstObserved[fault, default: now]
            firstObserved[fault] = since
            guard since.duration(to: now) >= fault.gracePeriod else { continue }
            await post(fault)
            guard !Task.isCancelled else { return }
        }
    }

    private func post(_ fault: Fault) async {
        let center = UNUserNotificationCenter.current()
        let status = await Self.requestAuthorizationIfNotDetermined()
        let authorized = status == .authorized || status == .provisional
        guard !Task.isCancelled, activeFaults().contains(fault) else { return }
        reported.insert(fault)
        guard authorized else { return }

        let content = UNMutableNotificationContent()
        content.title = "micaGO"
        content.body = fault.message
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: fault.notificationIdentifier, content: content, trigger: nil
        )
        try? await center.add(request)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let tunnel = response.notification.request.identifier == Fault.tunnel.notificationIdentifier
        await presentDashboardFromAppKit(selection: tunnel ? .connections : .dashboard)
    }
}
