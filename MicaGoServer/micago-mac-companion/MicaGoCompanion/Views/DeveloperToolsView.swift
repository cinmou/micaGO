import SwiftUI
import AppKit

// MARK: - Developer Tools page

struct DeveloperToolsPage: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var inspector = MessageInspectorModel()
    @State private var selectedMessage: DebugMessage?

    var body: some View {
        Group {
            LiveSyncMonitorCard()
            TestContactDebugCard()
            DebugSyncOptionsCard(store: model.syncControl, model: model)
            DatabaseMaintenanceCard(onRebuilt: {
                inspector.triggerReload()
            })
            ServerAlertsDebugCard()
            BackendIdentityCard()
            FilesAndPathsCard()
            CapabilitiesCard()
            MessageInspectorSection(vm: inspector, selected: $selectedMessage)
        }
        .task { await inspector.autoRefresh(model) }
        .sheet(item: $selectedMessage) { msg in
            MessageDetailSheet(message: msg)
        }
    }
}

// MARK: - Live Sync Monitor

private struct LiveSyncMonitorCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SectionCard {
            let d = model.syncDiagnostics
            HStack(spacing: 8) {
                Text("Live Sync Monitor")
                    .font(.title3).fontWeight(.semibold)
                HStack(spacing: 5) {
                    Circle()
                        .fill(model.reachable ? Color.green : Color.secondary)
                        .frame(width: 7, height: 7)
                    Text(model.reachable ? L10n.localized("Server running") : L10n.localized("Server unreachable"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.syncNowBusy { ProgressView().controlSize(.small) }
                Button { Task { await model.runSyncNow() } } label: {
                    Label("Run sync now", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(model.syncNowBusy || !model.reachable)
                Button { copyToPasteboard(model.syncDiagnosticsText) } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .controlSize(.small)
            }

            Divider()

            if let d {
                LabeledRow(label: "Last trigger", value: d.lastTriggerReason ?? "—")
                LabeledRow(label: "Last sync", value: AppDateFormatters.timeOfDay(unixMs: d.lastCompletedAt))
                LabeledRow(label: "Duration", value: "\(d.lastDurationMillis ?? 0) ms")
                LabeledRow(label: "Inserted / updated / unsent",
                           value: "\(d.lastInsertedMessages ?? 0) / \(d.lastUpdatePassCount ?? 0) / \(d.lastUnsentCount ?? 0)")
                LabeledRow(label: "chat.db / WAL / SHM mtime",
                           value: "\(AppDateFormatters.timeOfDay(unixMs: d.lastChatDbMtime)) / \(AppDateFormatters.timeOfDay(unixMs: d.lastWalMtime)) / \(AppDateFormatters.timeOfDay(unixMs: d.lastShmMtime))")
                LabeledRow(label: "Total triggers / lock retries",
                           value: "\(d.pendingTriggerCount ?? 0) / \(d.lockRetryCount ?? 0)")
                LabeledRow(label: "Pending / late-matched sends",
                           value: "\(d.pendingSendsCount ?? 0) / \(d.lateMatchedSendsCount ?? 0)")
                LabeledRow(label: "Last event",
                           value: "\(d.lastEmittedEventType ?? "—") \(d.lastEmittedChatGuid ?? "")")
                if let err = d.lastSyncError, !err.isEmpty {
                    Text("Last error: \(err)").font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("No sync diagnostics yet.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Test contact (offline loopback) debug card

private struct TestContactDebugCard: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var vm = TestContactDebugModel()
    @State private var draft = ""
    @State private var sending = false

    var body: some View {
        SectionCard {
            HStack(spacing: 8) {
                Text("Test Contact")
                    .font(.title3).fontWeight(.semibold)
                Spacer()
                if vm.busy { ProgressView().controlSize(.small) }
                Toggle("", isOn: Binding(
                    get: { vm.available },
                    set: { enabled in Task { await vm.setEnabled(enabled, model) } }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .disabled(vm.busy || !model.reachable)
            }

            if !vm.available {
                if !vm.statusText.isEmpty {
                    Text(vm.statusText)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Divider()
                if let err = vm.error {
                    Label(err, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                conversation
                composer
            }
        }
        .task(id: model.reachable) {
            await vm.refreshOnce(model)
        }
        .task(id: vm.available && model.reachable) {
            guard vm.available && model.reachable else { return }
            await vm.pollWhileEnabled(model)
        }
    }

    private var conversation: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if vm.messages.isEmpty {
                    Text("No messages yet. Say hello 👋")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(vm.messages.reversed()) { msg in
                    TestContactBubble(message: msg)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
        }
        .frame(height: 200)
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("Message as the test contact…", text: $draft, onCommit: submit)
                .textFieldStyle(.roundedBorder)
                .disabled(vm.busy || sending)
            Button(sending ? L10n.localized("Sending…") : L10n.localized("Send"), action: submit)
                .disabled(!canSend)
        }
    }

    private var canSend: Bool {
        !vm.busy && !sending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func submit() {
        guard canSend else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        sending = true
        Task {
            let ok = await vm.send(text, model)
            if ok { draft = "" }
            sending = false
        }
    }
}

private struct TestContactBubble: View {
    let message: RecentMessage

    private var fromCard: Bool { !message.isFromMe }

    var body: some View {
        HStack {
            if fromCard { Spacer(minLength: 40) }
            Text(message.text?.isEmpty == false ? message.text! : "[attachment]")
                .font(.callout)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(fromCard ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.18))
                .foregroundStyle(fromCard ? Color.white : Color.primary)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            if !fromCard { Spacer(minLength: 40) }
        }
    }
}

@MainActor
private final class TestContactDebugModel: ObservableObject {
    @Published private(set) var available = false
    @Published private(set) var messages: [RecentMessage] = []
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var statusText = ""

    private var chatGuid = ""

    func refreshOnce(_ model: AppModel) async {
        await reload(model)
    }

    func pollWhileEnabled(_ model: AppModel) async {
        while !Task.isCancelled && available {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled && available else { break }
            await reload(model)
        }
    }

    func reload(_ model: AppModel) async {
        guard let client = model.apiClient else {
            statusText = L10n.localized("Start the server first.")
            return
        }
        do {
            let info = try await client.testContactInfo()
            if available != info.enabled { available = info.enabled }
            chatGuid = info.chatGuid ?? ""
            if available, !chatGuid.isEmpty {
                let fetched = try await client.chatMessages(guid: chatGuid)
                if messages != fetched { messages = fetched }
                if error != nil { error = nil }
            }
        } catch {
            guard !Task.isCancelled else { return }
            self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }

    func send(_ text: String, _ model: AppModel) async -> Bool {
        guard let client = model.apiClient else { return false }
        busy = true
        defer { busy = false }
        do {
            try await client.sendTestInbound(text)
            await reload(model)
            return true
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return false
        }
    }

    func setEnabled(_ enabled: Bool, _ model: AppModel) async {
        guard let client = model.apiClient else { return }
        busy = true
        defer { busy = false }
        UserDefaults.standard.set(enabled, forKey: AppDefaultsKey.debugTestContactEnabled)
        do {
            let info = try await client.setTestContact(enabled: enabled)
            available = info.enabled
            chatGuid = info.chatGuid ?? ""
            await reload(model)
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }
}

// MARK: - Debug Sync Options

private struct DebugSyncOptionsCard: View {
    @ObservedObject var store: SyncControlStore
    let model: AppModel
    @State private var saveError: String?

    var body: some View {
        SectionCard {
            HStack(spacing: 8) {
                Text(L10n.tr("debug.syncOptions.title"))
                    .font(.title3).fontWeight(.semibold)
                Spacer()
                if store.debugFlagsBusy {
                    ProgressView().controlSize(.small)
                }
            }

            Toggle(L10n.tr("debug.syncOptions.unknown"), isOn: Binding(
                get: { store.savedSettings.includeUnknown },
                set: { next in
                    Task {
                        saveError = await store.saveDebugFlags(
                            includeUnknown: next,
                            includeDebugInNormal: store.savedSettings.includeDebugInNormal,
                            model: model
                        )
                    }
                }
            ))
            .disabled(store.debugFlagsBusy || !store.reachable)

            Toggle(L10n.tr("debug.syncOptions.noise"), isOn: Binding(
                get: { store.savedSettings.includeDebugInNormal },
                set: { next in
                    Task {
                        saveError = await store.saveDebugFlags(
                            includeUnknown: store.savedSettings.includeUnknown,
                            includeDebugInNormal: next,
                            model: model
                        )
                    }
                }
            ))
            .disabled(store.debugFlagsBusy || !store.reachable)

            if let saveError, !saveError.isEmpty {
                Text(saveError)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task {
            await store.loadSettingsForDebug(model: model)
        }
    }
}

// MARK: - Database Maintenance

private struct DatabaseMaintenanceCard: View {
    @EnvironmentObject var model: AppModel
    var onRebuilt: () -> Void
    @State private var confirmRebuild = false
    @State private var rebuilding = false
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        SectionCard {
            HStack(spacing: 8) {
                Text(L10n.tr("debug.database.title"))
                    .font(.title3).fontWeight(.semibold)
                Spacer()
                if rebuilding {
                    ProgressView().controlSize(.small)
                }
            }

            Text(L10n.tr("debug.database.body"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button(role: .destructive) {
                    confirmRebuild = true
                } label: {
                    Label(
                        rebuilding
                            ? L10n.tr("debug.database.rebuilding")
                            : L10n.tr("debug.database.rebuildButton"),
                        systemImage: "arrow.triangle.2.circlepath.circle"
                    )
                }
                .buttonStyle(.bordered)
                .disabled(rebuilding || !model.reachable)
                Spacer()
            }

            if let resultMessage, !resultMessage.isEmpty {
                Text(resultMessage)
                    .font(.caption)
                    .foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .alert(L10n.tr("debug.database.confirmTitle"), isPresented: $confirmRebuild) {
            Button(L10n.tr("debug.database.cancel"), role: .cancel) {}
            Button(L10n.tr("debug.database.confirmAction"), role: .destructive) {
                Task { await performRebuild() }
            }
        } message: {
            Text(L10n.tr("debug.database.confirmBody"))
        }
    }

    @MainActor
    private func performRebuild() async {
        guard let client = model.apiClient, !rebuilding else { return }
        rebuilding = true
        resultMessage = nil
        errorMessage = nil
        do {
            let res = try await client.rebuildDatabase()
            let seconds = Double(res.durationMs) / 1000.0
            resultMessage = String(
                format: L10n.tr("debug.database.doneSummary"),
                res.chatsSynced,
                res.messagesWritten,
                res.attachmentsWritten,
                res.mediaCacheCleared,
                seconds
            )
            await model.refresh()
            await model.refreshStats(force: true)
            onRebuilt()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
        rebuilding = false
    }
}

// MARK: - Server Alerts Test

private struct ServerAlertsDebugCard: View {
    @State private var sending = false
    @State private var statusText: String?
    @State private var statusIsError = false
    @State private var showOpenSettings = false

    var body: some View {
        SectionCard {
            HStack(spacing: 8) {
                Text(L10n.tr("debug.serverAlerts.title"))
                    .font(.title3).fontWeight(.semibold)
                Spacer()
                if sending {
                    ProgressView().controlSize(.small)
                }
            }

            Text(L10n.tr("debug.serverAlerts.body"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button {
                    Task { await sendTest() }
                } label: {
                    Label(L10n.tr("debug.serverAlerts.sendTest"), systemImage: "bell.badge")
                }
                .buttonStyle(.bordered)
                .disabled(sending)

                if showOpenSettings {
                    Button(L10n.tr("settings.serverAlerts.openSystemSettings")) {
                        FaultNotifications.openSystemNotificationSettings()
                    }
                    .buttonStyle(.link)
                    .controlSize(.small)
                }
                Spacer()
            }

            if let statusText, !statusText.isEmpty {
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(statusIsError ? .orange : .green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @MainActor
    private func sendTest() async {
        guard !sending else { return }
        sending = true
        statusText = nil
        showOpenSettings = false
        let res = await FaultNotifications.sendTestAlert()
        if res.sent {
            statusText = L10n.tr("debug.serverAlerts.sent")
            statusIsError = false
        } else if res.denied {
            statusText = L10n.tr("settings.serverAlerts.denied")
            statusIsError = true
            showOpenSettings = true
        } else {
            statusText = res.error ?? L10n.tr("debug.serverAlerts.failed")
            statusIsError = true
        }
        sending = false
    }
}

// MARK: - Backend Identity, Files & Paths, Capabilities

private struct BackendIdentityCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var backend: BackendController

    var body: some View {
        SectionCard(title: "Backend Build") {
            if let warning = backend.staleBinaryWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let b = model.status?.backend {
                LabeledRow(label: "Running version", value: "\(displayVersion(b.version)) (\(b.commit))")
                LabeledRow(label: "Built", value: b.buildTime)
                LabeledRow(label: "Toolchain", value: "\(b.goVersion) \(b.osArch)")
                LabeledRow(label: "Executable", value: b.executablePath)
                LabeledRow(label: "Relay DB", value: b.relayDbPath)
                LabeledRow(label: "chat.db", value: b.chatDbPath)
                LabeledRow(label: "chat.db open", value: b.chatDbOpenOptions)
                if b.chatDbImmutable {
                    Label("The running backend opens chat.db with immutable=1, so it predates the malformed-database fix. Restart it with the latest backend.",
                          systemImage: "exclamationmark.octagon.fill")
                        .font(.caption).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let s = model.status?.sync.settings {
                    LabeledRow(label: "Backfill", value: "\(s.backfillMode) (\(s.recentMessagesPerChat)/chat)")
                }
            } else if model.status != nil {
                Label("The running server does not report build details. Check which backend binary is running.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Server not reachable. Start it to see the running build.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let line = backend.launchedVersionLine {
                LabeledRow(label: "Selected binary", value: line)
            }
            Divider()
            HStack(spacing: 8) {
                Button("Restart with Latest Backend") {
                    backend.restartWithLatestBackend()
                }
                .controlSize(.small)
                Button("Open Backend Location") {
                    backend.revealBinaryInFinder()
                }
                .controlSize(.small)
                Button("Check Freshness") {
                    backend.refreshBinaryFreshness()
                }
                .controlSize(.small)
            }
        }
    }
}

private struct FilesAndPathsCard: View {
    var body: some View {
        SectionCard(title: "Files & Paths") {
            LabeledRow(label: "Config file", value: "~/.micago/config.yaml")
            BinaryPathRow()
        }
    }
}

private struct BinaryPathRow: View {
    @EnvironmentObject var backend: BackendController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Backend binary")
                .font(.caption).fontWeight(.medium)
            HStack(spacing: 8) {
                Image(systemName: backend.binaryExists ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(backend.binaryExists ? .green : .orange)
                TextField("Bundled backend (leave empty)", text: $backend.userBinaryPath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))
                Button("Choose…") { chooseBinary() }
                    .controlSize(.small)
            }
            Text(resolvedDescription)
                .font(.caption2).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
        }
        .padding(.top, 4)
    }

    private var resolvedDescription: String {
        if let r = backend.resolveBinary() {
            return L10n.localized("Using \(r.source) binary: \(r.path)")
        }
        return L10n.localized("No runnable backend found. The bundled binary is missing and no valid path is set.")
    }

    private func chooseBinary() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            backend.userBinaryPath = url.path
        }
    }
}

private struct CapabilitiesCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SectionCard(title: "Detected chat.db Capabilities") {
            if let schema = model.status?.capabilities?.schema {
                CapabilityRow(label: "Edited messages", on: schema.editedMessages)
                CapabilityRow(label: "Unsent / retracted", on: schema.unsentMessages)
                CapabilityRow(label: "Read status", on: schema.readStatus)
                CapabilityRow(label: "Delivered status", on: schema.deliveredStatus)
                CapabilityRow(label: "Send error", on: schema.sendError)
                CapabilityRow(label: "Group actions", on: schema.groupActions)
                CapabilityRow(label: "Attachment metadata", on: schema.attachmentMetadata)
            } else {
                Text("Start the server to read detected capabilities.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
