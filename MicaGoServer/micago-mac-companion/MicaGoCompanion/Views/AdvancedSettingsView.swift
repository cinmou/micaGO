import SwiftUI
import AppKit
import UserNotifications

// MARK: - Advanced Settings page

struct AdvancedPage: View {
    @AppStorage(L10n.languageKey) private var appLanguage = "system"
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var backend: BackendController
    @EnvironmentObject var runtime: RuntimeMonitor
    @ObservedObject private var updates = SparkleUpdater.shared

    private var shouldShowMessageActions: Bool {
        guard let actions = model.status?.messageActions else { return false }
        if actions.available { return true }
        if actions.platformSupported == false { return false }
        if actions.state == .unsupportedSelectors { return false }
        if let warning = actions.platformWarning, !warning.isEmpty { return false }
        return true
    }

    var body: some View {
        if fdaNeeded(backend, model) {
            FullDiskAccessBanner()
        }

        SectionCard(title: L10n.localized("settings.general.title")) {
            Picker(L10n.tr("language.title"), selection: $appLanguage) {
                Text(L10n.tr("language.system")).tag("system")
                Text("English").tag("en")
                Text("简体中文").tag("zh-Hans")
                Text("繁體中文").tag("zh-Hant")
            }
            .pickerStyle(.menu)
            Divider()
            LaunchAtLoginControls()
            Toggle(L10n.tr("settings.messages.autoLaunch"), isOn: $runtime.autoLaunchMessages)
            Toggle(L10n.localized("settings.server.lifecycleWithApp"), isOn: $backend.manageLifecycleWithApp)
            Toggle(L10n.localized("settings.server.restartOnCrash"), isOn: $backend.autoRestart)
            Toggle(L10n.localized("settings.app.launchHidden"), isOn: $backend.launchHidden)
            Toggle(L10n.localized("settings.app.hideDockIcon"), isOn: $backend.hideDockIcon)
                .onChange(of: backend.hideDockIcon) { _ in
                    applyActivationPolicy()
                }
        }

        ServerAlertsSettingsCard()

        SectionCard(title: "Updates") {
            Toggle("Automatically check for updates", isOn: $updates.automaticallyChecksForUpdates)
            Toggle("Automatically download updates", isOn: $updates.automaticallyDownloadsUpdates)
                .disabled(!updates.automaticallyChecksForUpdates)
            if !backend.userBinaryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("A custom backend path is selected. That external backend is updated separately from micaGO Companion.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }

        DiagnosticsSection()

        if shouldShowMessageActions {
            MessageActionsCard()
        }

        SectionCard(title: L10n.localized("settings.developer.title")) {
            Toggle(L10n.tr("settings.developer.toggle"), isOn: $model.developerModeEnabled)
        }
    }
}

// MARK: - Server Alerts

private struct ServerAlertsSettingsCard: View {
    @AppStorage(FaultNotificationSettings.enabledKey) private var alertsEnabled = true
    @AppStorage(FaultNotificationSettings.backendKey) private var backendAlert = true
    @AppStorage(FaultNotificationSettings.messagesKey) private var messagesAlert = true
    @AppStorage(FaultNotificationSettings.fullDiskAccessKey) private var fdaAlert = true
    @AppStorage(FaultNotificationSettings.tunnelKey) private var tunnelAlert = true
    @State private var authStatus: UNAuthorizationStatus = .authorized

    var body: some View {
        SectionCard(title: L10n.tr("settings.serverAlerts.title")) {
            if authStatus == .denied {
                HStack(spacing: 10) {
                    Label(L10n.tr("settings.serverAlerts.denied"), systemImage: "bell.slash")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button(L10n.tr("settings.serverAlerts.openSystemSettings")) {
                        FaultNotifications.openSystemNotificationSettings()
                    }
                    .controlSize(.small)
                }
                Divider()
            } else if authStatus == .notDetermined {
                HStack(spacing: 10) {
                    Text(L10n.tr("settings.serverAlerts.notDetermined"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.tr("settings.serverAlerts.allow")) {
                        Task {
                            authStatus = await FaultNotifications.requestAuthorization()
                        }
                    }
                    .controlSize(.small)
                }
                Divider()
            }

            Toggle(L10n.tr("settings.serverAlerts.enabled"), isOn: $alertsEnabled)
                .onChange(of: alertsEnabled) { enabled in
                    if enabled && authStatus == .notDetermined {
                        Task {
                            authStatus = await FaultNotifications.requestAuthorization()
                        }
                    }
                }

            Divider()

            Toggle(L10n.tr("settings.serverAlerts.backend"), isOn: $backendAlert)
                .disabled(!alertsEnabled)
            Toggle(L10n.tr("settings.serverAlerts.messages"), isOn: $messagesAlert)
                .disabled(!alertsEnabled)
            Toggle(L10n.tr("settings.serverAlerts.fullDiskAccess"), isOn: $fdaAlert)
                .disabled(!alertsEnabled)
            Toggle(L10n.tr("settings.serverAlerts.tunnel"), isOn: $tunnelAlert)
                .disabled(!alertsEnabled)
        }
        .task {
            authStatus = await FaultNotifications.authorizationStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                authStatus = await FaultNotifications.authorizationStatus()
            }
        }
    }
}

// MARK: - Diagnostics

private struct DiagnosticsSection: View {
    @EnvironmentObject var model: AppModel

    private var hasDenied: Bool {
        guard let p = model.status?.permissions else { return false }
        return p.fullDiskAccess.status == .denied
            || p.attachments.status == .denied
            || p.automation.status == .denied
    }

    var body: some View {
        SectionCard {
            HStack(spacing: 8) {
                Text(L10n.tr("settings.permissions.title"))
                    .font(.title3).fontWeight(.semibold)
                Spacer()
                if hasDenied {
                    Button(L10n.tr("settings.permissions.openSettings")) {
                        openFullDiskAccessSettings()
                    }
                    .controlSize(.small)
                }
            }

            if let p = model.status?.permissions {
                PermissionRow(label: L10n.tr("settings.permissions.fda"), check: p.fullDiskAccess)
                PermissionRow(label: L10n.tr("settings.permissions.attachments"), check: p.attachments)
                PermissionRow(label: L10n.tr("settings.permissions.automation"), check: p.automation)
            } else {
                Text("Start the server to read diagnostics.").foregroundStyle(.secondary)
            }
        }
    }
}

private struct PermissionRow: View {
    let label: String
    let check: PermissionCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(statusLabel)
                        .font(.callout)
                        .foregroundStyle(check.status == .ok ? Color.primary : color)
                }
            }
            if check.status != .ok, let detail = check.detail, !detail.isEmpty {
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    private var statusLabel: String {
        switch check.status {
        case .ok: return L10n.tr("settings.permissions.ok")
        case .denied: return L10n.tr("settings.permissions.denied")
        case .unknown: return L10n.tr("settings.permissions.unknown")
        }
    }

    private var color: Color {
        switch check.status {
        case .ok: return .green
        case .denied: return .red
        case .unknown: return .secondary
        }
    }
}

// MARK: - Message Actions (IMCore Helper)

private struct MessageActionsCard: View {
    @EnvironmentObject var model: AppModel

    private var blockedByPlatform: Bool {
        guard let actions = model.status?.messageActions else { return false }
        if actions.platformSupported == false { return true }
        return !(actions.platformWarning ?? "").isEmpty && !actions.available
    }

    var body: some View {
        SectionCard(title: "Message Actions (Edit / Unsend / Delete)") {
            if let actions = model.status?.messageActions {
                let state = HelperUIState(actions)
                HStack(spacing: 8) {
                    if model.helperInstalling {
                        ProgressView().controlSize(.small)
                        Text("Installing…")
                    } else {
                        Image(systemName: state.icon).foregroundStyle(state.color)
                        Text(state.headline)
                    }
                    Spacer()
                }
                if actions.available {
                    CapabilityRow(label: "Edit", on: actions.edit)
                    CapabilityRow(label: "Unsend / retract", on: actions.retract)
                    CapabilityRow(label: "Delete", on: actions.delete)
                }
                if let reason = actions.reason, !reason.isEmpty {
                    Text(reason).font(.caption).foregroundStyle(.secondary)
                }
                if let warning = actions.platformWarning, !warning.isEmpty {
                    Text(warning).font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if actions.platformSupported == false {
                    Text("Requires macOS \(actions.minimumMacOS ?? "13.0") or newer.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let helper = actions.helper, !helper.isEmpty {
                    Text("Helper: \(helper)").font(.caption2).foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }
                HStack(spacing: 8) {
                    if !actions.available && !blockedByPlatform {
                        Button {
                            model.installIMCoreHelper()
                        } label: {
                            if model.helperInstalling {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Install helper", systemImage: "arrow.down.circle")
                            }
                        }
                        .disabled(model.helperInstalling)
                    }
                    if !actions.available || blockedByPlatform {
                        Button {
                            model.rescanIMCoreHelper()
                        } label: {
                            Label("Re-scan", systemImage: "arrow.clockwise")
                        }
                        .disabled(model.helperInstalling)
                    }
                    if model.helperInstalledOnDisk {
                        Button(role: .destructive) {
                            model.uninstallIMCoreHelper()
                        } label: {
                            Label("Uninstall helper", systemImage: "trash")
                        }
                        .disabled(model.helperInstalling)
                    }
                    Spacer()
                }
                .padding(.top, 2)
                if let msg = model.helperInstallMessage, !msg.isEmpty {
                    Text(msg).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Start the server to read the message-action helper status.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct HelperUIState {
    let icon: String
    let color: Color
    let headline: String

    init(_ actions: MessageActionsStatus) {
        switch actions.state {
        case .ready:
            icon = "checkmark.circle.fill"; color = .green
            headline = L10n.localized("IMCore helper is ready")
        case .notRunnable:
            icon = "exclamationmark.octagon.fill"; color = .orange
            headline = L10n.localized("Helper installed but not runnable")
        case .unsupportedSelectors:
            icon = "exclamationmark.triangle.fill"; color = .orange
            headline = L10n.localized("Not available on this version of macOS")
        case .missing, .unknown, nil:
            icon = "arrow.down.circle"; color = .secondary
            headline = L10n.localized("IMCore helper not installed, so these actions are hidden in the app")
        }
    }
}

// MARK: - Launch at login

private struct LaunchAtLoginControls: View {
    @State private var enabled = LaunchAtLogin.isEnabled
    @State private var error: String?

    var body: some View {
        Toggle(isOn: $enabled) {
            Text(L10n.localized("settings.login.startAtLogin"))
        }
        .onChange(of: enabled) { newValue in
            do {
                try LaunchAtLogin.set(newValue)
                error = nil
            } catch {
                self.error = error.localizedDescription
                enabled = LaunchAtLogin.isEnabled
            }
        }
        if LaunchAtLogin.needsApproval {
            Text(L10n.tr("settings.login.requiresApproval"))
                .font(.caption).foregroundStyle(.orange)
        }
        if let error {
            Text(error).font(.caption).foregroundStyle(.orange)
        }
    }
}
