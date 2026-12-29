import Foundation

/// Isolated store for notification/FCM configuration and push-test status.
@MainActor
final class NotificationsSettingsStore: ObservableObject {
    @Published var enabled = false
    @Published var preview = "sender_and_text"
    @Published var fcmEnabled = false
    @Published var fcmProjectID = ""
    @Published var serviceAccountPath = ""
    @Published var googleServicesPath = ""
    @Published var firestoreURLSync = false
    @Published private(set) var busy = false
    @Published private(set) var resultBanner: OperationBanner?
    @Published private(set) var testPushBusy = false
    @Published private(set) var testPushBanner: OperationBanner?
    @Published private(set) var firestoreSyncActive = false

    private var lastSeeded: NotificationFormValues?

    /// Mirrors server changes without overwriting unsaved edits.
    func seed(from status: NotificationStatus?) {
        guard let n = status else { return }
        let nextFirestore = (n.publicUrlSync ?? false) && n.implemented.contains("fcm")
        if firestoreSyncActive != nextFirestore {
            firestoreSyncActive = nextFirestore
        }
        let server = NotificationFormValues(
            enabled: n.enabled,
            preview: n.preview,
            fcmEnabled: n.fcmEnabled ?? (n.provider == "fcm"),
            projectID: n.fcmProjectId ?? "",
            publicURLSync: n.publicUrlSync ?? false
        )
        let current = NotificationFormValues(
            enabled: enabled,
            preview: preview,
            fcmEnabled: fcmEnabled,
            projectID: fcmProjectID,
            publicURLSync: firestoreURLSync
        )
        let merged = current.merging(server: server, previousServer: lastSeeded)
        if merged != current {
            enabled = merged.enabled
            preview = merged.preview
            fcmEnabled = merged.fcmEnabled
            fcmProjectID = merged.projectID
            firestoreURLSync = merged.publicURLSync
        }
        lastSeeded = server
    }

    @discardableResult
    func save(model: AppModel, clearFirebaseConfig: Bool = false) async -> Bool {
        guard let client = model.apiClient else { return false }
        busy = true
        defer { busy = false }
        let submittedServiceAccount = serviceAccountPath
        let submittedGoogleServices = googleServicesPath
        do {
            let resp = try await client.setNotificationsConfig(
                enabled: enabled,
                provider: fcmEnabled ? "fcm" : "none",
                preview: preview,
                fcmEnabled: fcmEnabled,
                fcmProjectID: fcmProjectID,
                serviceAccountPath: submittedServiceAccount,
                googleServicesPath: submittedGoogleServices,
                publicURLSync: firestoreURLSync,
                clearFirebaseConfig: clearFirebaseConfig
            )
            if serviceAccountPath == submittedServiceAccount { serviceAccountPath = "" }
            if googleServicesPath == submittedGoogleServices { googleServicesPath = "" }
            firestoreSyncActive = resp.firestoreSyncEnabled
            let fcmReady = resp.implemented.contains("fcm")
            resultBanner = .success("Saved. FCM \(fcmReady ? "configured" : (fcmEnabled ? "config invalid" : "off")).")
            await model.refresh()
            return true
        } catch {
            resultBanner = .failure("Save failed: \(error.localizedDescription)")
            return false
        }
    }

    func clearFirebase(model: AppModel) async {
        guard await save(model: model, clearFirebaseConfig: true) else { return }
        enabled = false
        fcmEnabled = false
        serviceAccountPath = ""
        googleServicesPath = ""
        fcmProjectID = ""
        firestoreURLSync = false
        resultBanner = .success("Firebase configuration cleared.")
    }

    func testAllPushDevices(model: AppModel) async {
        guard let client = model.apiClient else { return }
        testPushBusy = true
        defer { testPushBusy = false }
        testPushBanner = await client.testNotificationsBanner()
        await model.refreshDevicesOnly()
    }
}
