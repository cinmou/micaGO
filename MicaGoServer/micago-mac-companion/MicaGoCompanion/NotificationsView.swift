import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Notifications page: UnifiedPush (Web Push) needs no setup on the Mac — each
/// phone picks its own distributor (ntfy, FCM via Google Play, ...). The
/// self-hosted Firebase project remains as a legacy, optional path.
struct NotificationsPage: View {
    @ObservedObject var store: NotificationsSettingsStore
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            ProviderStatusCard(store: store)
            UnifiedPushCard(store: store)
            FirebaseSetupCard(store: store)
        }
        .task { await model.refresh() }
    }
}

private struct ProviderStatusCard: View {
    @ObservedObject var store: NotificationsSettingsStore
    @EnvironmentObject var model: AppModel

    private var pushDevices: [DeviceInfo] {
        model.devices.filter {
            $0.pushEnabled && $0.pushProvider != "none" && !$0.pushProvider.isEmpty
        }
    }

    var body: some View {
        SectionCard {
            HStack(spacing: 8) {
                Text(L10n.tr("notif.status.title"))
                    .font(.title3).fontWeight(.semibold)
                Spacer()
                if store.testPushBusy {
                    ProgressView().controlSize(.small)
                }
                Button {
                    Task { await store.testAllPushDevices(model: model) }
                } label: {
                    Label(L10n.tr("notif.status.sendTest"), systemImage: "paperplane")
                }
                .controlSize(.small)
                .disabled(store.testPushBusy || !model.reachable || pushDevices.isEmpty)
            }

            if let n = model.status?.notifications {
                let webPushReady = !(n.unifiedPushVapidPublicKey ?? "").isEmpty

                HStack {
                    Text(L10n.tr("notif.status.service")).foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(n.enabled ? Color.green : Color.secondary)
                            .frame(width: 7, height: 7)
                        Text(n.enabled ? L10n.tr("notif.status.enabled") : L10n.tr("notif.status.disabled"))
                    }
                }
                LabeledRow(
                    label: L10n.tr("notif.status.devices"),
                    value: String(format: L10n.tr("notif.status.deviceCount"), pushDevices.count)
                )
                HStack {
                    Text(L10n.tr("notif.status.webPush")).foregroundStyle(.secondary)
                    Spacer()
                    Text(webPushReady ? L10n.tr("notif.status.ready") : L10n.tr("notif.status.unavailable"))
                        .foregroundStyle(webPushReady ? Color.primary : Color.orange)
                }
                LabeledRow(
                    label: L10n.tr("notif.status.firebase"),
                    value: firebaseStateLabel(n)
                )
                if store.firestoreSyncActive {
                    LabeledRow(
                        label: L10n.tr("notif.firebase.firestoreSync"),
                        value: L10n.tr("notif.status.enabled")
                    )
                }

                if !pushDevices.isEmpty {
                    Divider()
                    ForEach(pushDevices) { device in
                        HStack(spacing: 8) {
                            Image(systemName: "iphone.gen3.radiowaves.left.and.right").foregroundStyle(.secondary)
                            Text(device.name).font(.callout)
                            Spacer()
                            Text(device.compactPushLabel).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                if let banner = store.testPushBanner {
                    Divider()
                    Text(banner.message).font(.caption)
                        .foregroundStyle(banner.isSuccess ? .green : .orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Start the server to read notification status.").foregroundStyle(.secondary)
            }
        }
    }

    private func firebaseStateLabel(_ n: NotificationStatus) -> String {
        let clientOk = n.fcmClientConfigured ?? false
        let saOk = n.fcmServiceAccountConfigured ?? false
        if clientOk && saOk {
            return L10n.tr("notif.status.configured")
        }
        if clientOk || saOk || n.provider == "fcm" {
            return L10n.tr("notif.status.incomplete")
        }
        return L10n.tr("notif.status.notConfigured")
    }
}

private struct UnifiedPushCard: View {
    @ObservedObject var store: NotificationsSettingsStore
    @EnvironmentObject var model: AppModel

    var body: some View {
        SectionCard(title: L10n.tr("notif.unifiedPush.title")) {
            Toggle("Notifications enabled", isOn: $store.enabled)

            Picker("Notification preview", selection: $store.preview) {
                Text("Sender & message").tag("sender_and_text")
                Text("Sender only").tag("sender")
                Text(L10n.tr("notif.preview.none")).tag("none")
            }
            .pickerStyle(.menu)

            if let key = model.status?.notifications.unifiedPushVapidPublicKey, !key.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                    Text("VAPID public key").font(.callout)
                    Text(key)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Copy") { copyToPasteboard(key) }
                }
            } else {
                Text("UnifiedPush is unavailable: the running backend has no VAPID key. Update the backend.")
                    .font(.caption).foregroundStyle(.orange)
            }

            HStack(spacing: 12) {
                Button("Save") { Task { await store.save(model: model) } }
                    .disabled(store.busy)
                if store.busy { ProgressView().controlSize(.small) }
            }
            if let banner = store.resultBanner {
                Text(banner.message).font(.caption)
                    .foregroundStyle(banner.isSuccess ? .green : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct FirebaseSetupCard: View {
    @ObservedObject var store: NotificationsSettingsStore
    @EnvironmentObject var model: AppModel

    var body: some View {
        SectionCard(title: L10n.tr("notif.firebase.title")) {
            Toggle("Enable FCM delivery", isOn: $store.fcmEnabled)
                .onChange(of: store.fcmEnabled) { enabled in
                    if enabled { store.enabled = true }
                }

            firebaseFileRow(
                icon: "iphone.gen3.radiowaves.left.and.right",
                ready: googleServicesReady,
                title: googleServicesLabel,
                button: "Choose google-services.json…",
                action: { chooseJSONFile(into: $store.googleServicesPath) }
            )

            firebaseFileRow(
                icon: "key.horizontal.fill",
                ready: serviceAccountReady,
                title: serviceAccountLabel,
                button: "Choose service-account JSON…",
                action: { chooseJSONFile(into: $store.serviceAccountPath) }
            )

            TextField(L10n.tr("notif.firebase.projectId"), text: $store.fcmProjectID)
                .textFieldStyle(.roundedBorder)
                .font(.system(.callout, design: .monospaced))

            Toggle(L10n.tr("notif.firebase.firestoreSync"), isOn: $store.firestoreURLSync)

            HStack(spacing: 12) {
                Button("Save") { Task { await store.save(model: model) } }
                    .disabled(store.busy)
                Button("Clear Firebase config", role: .destructive) { Task { await store.clearFirebase(model: model) } }
                    .disabled(store.busy)
                Spacer()
                Link("Firebase Console", destination: URL(string: "https://console.firebase.google.com")!)
                    .font(.caption)
            }
        }
    }

    private var serviceAccountReady: Bool {
        store.serviceAccountPath.isEmpty && (model.status?.notifications.fcmServiceAccountConfigured ?? false)
    }

    private var googleServicesReady: Bool {
        store.googleServicesPath.isEmpty && (model.status?.notifications.fcmClientConfigured ?? false)
    }

    private var serviceAccountLabel: String {
        if store.serviceAccountPath.isEmpty {
            return serviceAccountReady ? L10n.localized("Service account already configured") : L10n.localized("No service-account file selected")
        }
        return L10n.localized("Selected: \((store.serviceAccountPath as NSString).lastPathComponent)")
    }

    private var googleServicesLabel: String {
        if store.googleServicesPath.isEmpty {
            return googleServicesReady ? L10n.localized("google-services.json already configured") : L10n.localized("No google-services.json selected")
        }
        return L10n.localized("Selected: \((store.googleServicesPath as NSString).lastPathComponent)")
    }

    private func firebaseFileRow(icon: String, ready: Bool, title: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: ready ? "checkmark.seal.fill" : icon)
                .foregroundStyle(ready ? Color.green : Color.secondary)
            Text(title)
                .font(.callout).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button(LocalizedStringKey(button)) { action() }
        }
    }

    private func chooseJSONFile(into selection: Binding<String>) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            selection.wrappedValue = url.path
        }
    }
}
