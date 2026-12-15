import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Notifications page: UnifiedPush (Web Push) needs no setup on the Mac — each
/// phone picks its own distributor (ntfy, FCM via Google Play, ...). The
/// self-hosted Firebase project remains as a legacy, optional path.
struct NotificationsPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            ProviderStatusCard()
            UnifiedPushCard()
            FirebaseSetupCard()
        }
        .task { await model.refresh() }
    }
}

private struct ProviderStatusCard: View {
    @EnvironmentObject var model: AppModel

    private var pushDevices: [DeviceInfo] {
        model.devices.filter {
            $0.pushEnabled && $0.pushProvider != "none" && !$0.pushProvider.isEmpty
        }
    }

    var body: some View {
        SectionCard(title: "") {
            HStack(spacing: 8) {
                Text(L10n.tr("notif.status.title"))
                    .font(.title3).fontWeight(.semibold)
                Spacer()
                if model.testPushBusy {
                    ProgressView().controlSize(.small)
                }
                Button {
                    Task { await model.testAllPushDevices() }
                } label: {
                    Label(L10n.tr("notif.status.sendTest"), systemImage: "paperplane")
                }
                .controlSize(.small)
                .disabled(model.testPushBusy || !model.reachable || pushDevices.isEmpty)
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
                if model.firestoreSyncActive {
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
                            Text(routeLabel(device)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                if let result = model.testPushResult {
                    Divider()
                    Text(result).font(.caption)
                        .foregroundStyle(result.contains("sent") ? .green : .orange)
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

    private func routeLabel(_ device: DeviceInfo) -> String {
        switch device.pushProvider {
        case "unifiedpush":
            if let host = device.pushEndpointHost, !host.isEmpty {
                if host == "fcm.googleapis.com" {
                    return "Google Play Web Push"
                }
                return L10n.localized("via \(host)")
            }
            return "UnifiedPush"
        case "fcm": return L10n.tr("devices.push.selfHostedFcm")
        default: return device.pushProvider
        }
    }
}

/// DAVx5-style: the Mac only signs and encrypts; which push service carries
/// the ciphertext is chosen on each phone.
private struct UnifiedPushCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SectionCard(title: L10n.tr("notif.unifiedPush.title")) {
            Toggle("Notifications enabled", isOn: $model.notifEnabled)

            Picker("Notification preview", selection: $model.notifPreview) {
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
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(key, forType: .string)
                    }
                }
            } else {
                Text("UnifiedPush is unavailable: the running backend has no VAPID key. Update the backend.")
                    .font(.caption).foregroundStyle(.orange)
            }

            HStack(spacing: 12) {
                Button("Save") { Task { await model.saveNotificationsConfig() } }
                    .disabled(model.notifBusy)
                if model.notifBusy { ProgressView().controlSize(.small) }
            }
            if let result = model.notifResult {
                Text(result).font(.caption)
                    .foregroundStyle(result.hasPrefix("Saved") || result.contains("sent") ? .green : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct FirebaseSetupCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SectionCard(title: L10n.tr("notif.firebase.title")) {
            Toggle("Enable FCM delivery", isOn: $model.fcmEnabled)
                .onChange(of: model.fcmEnabled) { enabled in
                    if enabled { model.notifEnabled = true }
                }

            firebaseFileRow(
                icon: "iphone.gen3.radiowaves.left.and.right",
                ready: googleServicesReady,
                title: googleServicesLabel,
                button: "Choose google-services.json…",
                action: { chooseJSONFile(into: $model.googleServicesPath) }
            )

            firebaseFileRow(
                icon: "key.horizontal.fill",
                ready: serviceAccountReady,
                title: serviceAccountLabel,
                button: "Choose service-account JSON…",
                action: { chooseJSONFile(into: $model.serviceAccountPath) }
            )

            TextField(L10n.tr("notif.firebase.projectId"), text: $model.fcmProjectID)
                .textFieldStyle(.roundedBorder)
                .font(.system(.callout, design: .monospaced))

            Toggle(L10n.tr("notif.firebase.firestoreSync"), isOn: $model.firestoreURLSync)

            HStack(spacing: 12) {
                Button("Save") { Task { await model.saveNotificationsConfig() } }
                    .disabled(model.notifBusy)
                Button("Clear Firebase config", role: .destructive) { Task { await model.clearNotificationsConfig() } }
                    .disabled(model.notifBusy)
                Spacer()
                Link("Firebase Console", destination: URL(string: "https://console.firebase.google.com")!)
                    .font(.caption)
            }
        }
    }

    private var serviceAccountReady: Bool {
        model.serviceAccountPath.isEmpty && (model.status?.notifications.fcmServiceAccountConfigured ?? false)
    }

    private var googleServicesReady: Bool {
        model.googleServicesPath.isEmpty && (model.status?.notifications.fcmClientConfigured ?? false)
    }

    private var serviceAccountLabel: String {
        if model.serviceAccountPath.isEmpty {
            return serviceAccountReady ? L10n.localized( "Service account already configured") : L10n.localized( "No service-account file selected")
        }
        return L10n.localized( "Selected: \((model.serviceAccountPath as NSString).lastPathComponent)")
    }

    private var googleServicesLabel: String {
        if model.googleServicesPath.isEmpty {
            return googleServicesReady ? L10n.localized( "google-services.json already configured") : L10n.localized( "No google-services.json selected")
        }
        return L10n.localized( "Selected: \((model.googleServicesPath as NSString).lastPathComponent)")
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
