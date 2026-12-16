import Foundation
import UserNotifications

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

    private func activeFaults() -> Set<Fault> {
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
        return faults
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
        // Request permission when the first actionable fault persists.
        let authorized = (try? await center.requestAuthorization(options: [.alert])) == true
        guard !Task.isCancelled, activeFaults().contains(fault) else { return }
        reported.insert(fault)
        guard authorized else { return }

        let content = UNMutableNotificationContent()
        content.title = "micaGO"
        content.body = fault.message
        let request = UNNotificationRequest(
            identifier: fault.notificationIdentifier, content: content, trigger: nil
        )
        try? await center.add(request)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let tunnel = response.notification.request.identifier == Fault.tunnel.notificationIdentifier
        await presentDashboardFromAppKit(selection: tunnel ? .connections : .dashboard)
    }
}
