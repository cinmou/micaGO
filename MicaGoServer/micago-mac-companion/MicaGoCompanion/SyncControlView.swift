import SwiftUI
import AppKit

// MARK: - Unified rule tier & models

/// Mutually exclusive per-target tier shown in the unified list.
/// - Blacklist mode (`allow_all`): `.mute` | `.hide` | `.block`
/// - Whitelist mode (`block_all`): `.normal` | `.mute` | `.hide`
enum SyncRuleTier: String, Hashable {
    case normal // allow sync + normal push (whitelist mode)
    case mute   // sync (allow/inherit) + push muted
    case hide   // sync (allow/inherit) + hidden across devices (chats only)
    case block  // stop syncing new messages (blacklist mode)

    var label: String {
        switch self {
        case .normal: return L10n.tr("sync.tier.normal")
        case .mute: return L10n.tr("sync.tier.mute")
        case .hide: return L10n.tr("sync.tier.hide")
        case .block: return L10n.tr("sync.tier.block")
        }
    }
}

struct RuleTargetRef: Identifiable, Hashable {
    let kind: String   // "chat" | "handle"
    let value: String  // chat GUID or raw/normalized handle
    var id: String { "\(kind):\(value)" }
}

struct UnifiedRuleEntry: Identifiable, Hashable {
    let kind: String   // "chat" | "handle"
    let value: String
    let title: String
    let subtitle: String
    let tier: SyncRuleTier

    var id: String { "\(kind):\(value)" }
    var target: RuleTargetRef { RuleTargetRef(kind: kind, value: value) }
}

// MARK: - Isolated Sync Control Store (immune to 3s status polling)

@MainActor
final class SyncControlStore: ObservableObject {
    @Published private(set) var syncRules: SyncRulesResponse?
    @Published private(set) var chatsList: [ChatSummary] = []
    @Published private(set) var savedSettings: SyncSettings = .defaults
    @Published var draftSettings: SyncSettings = .defaults
    @Published private(set) var busy = false
    @Published private(set) var debugFlagsBusy = false
    @Published private(set) var syncNowBusy = false
    @Published private(set) var loadError: String?
    @Published private(set) var actionError: String?

    // Mirrored selectively from AppModel only when values actually change.
    @Published private(set) var reachable = false
    @Published private(set) var lastSyncError: String?

    // O(1) lookup caches rebuilt only when data changes.
    private(set) var chatsByGuid: [String: ChatSummary] = [:]
    private(set) var rulesById: [String: SyncRule] = [:]
    private var settingsLoaded = false

    var isAllowlistMode: Bool {
        (syncRules?.defaultSyncPolicy ?? "allow_all") == "block_all"
    }

    /// Compares only the user-facing sync settings managed on the Sync Control page.
    /// Debug flags (`includeUnknown`, `includeDebugInNormal`) are saved directly on the Debug page.
    var isSettingsDirty: Bool {
        draftSettings.backfillMode != savedSettings.backfillMode
            || draftSettings.recentMessagesPerChat != savedSettings.recentMessagesPerChat
            || draftSettings.includeIMessage != savedSettings.includeIMessage
            || draftSettings.includeSMS != savedSettings.includeSMS
            || draftSettings.includeRCS != savedSettings.includeRCS
            || draftSettings.allowSmsSend != savedSettings.allowSmsSend
    }

    func updateEnvironment(reachable: Bool, lastSyncError: String?) {
        if self.reachable != reachable { self.reachable = reachable }
        let normalizedErr = (lastSyncError?.isEmpty == false) ? lastSyncError : nil
        if self.lastSyncError != normalizedErr { self.lastSyncError = normalizedErr }
    }

    func setSyncNowBusy(_ value: Bool) {
        if syncNowBusy != value { syncNowBusy = value }
    }

    func setActionError(_ message: String?) {
        if actionError != message { actionError = message }
    }

    func discardDraftSettings() {
        draftSettings = savedSettings
    }

    func storedRule(kind: String, value: String) -> SyncRule? {
        if let exact = rulesById["\(kind):\(value)"] { return exact }
        if kind == "handle" {
            let norm = ContactsStore.normalize(value)
            return rulesById["handle:\(norm)"]
        }
        return nil
    }

    private func applyRules(_ next: SyncRulesResponse?) {
        guard syncRules != next else { return }
        syncRules = next
        var map: [String: SyncRule] = [:]
        if let rules = next?.rules {
            map.reserveCapacity(rules.count)
            for rule in rules {
                map[rule.id] = rule
            }
        }
        rulesById = map
    }

    private func applyChats(_ next: [ChatSummary]) {
        guard chatsList != next else { return }
        chatsList = next
        chatsByGuid = Dictionary(uniqueKeysWithValues: next.map { ($0.guid, $0) })
    }

    private func applyFetchedSettings(_ fetched: SyncSettings) {
        let wasDirty = isSettingsDirty
        savedSettings = fetched
        settingsLoaded = true
        if !wasDirty {
            draftSettings = fetched
        } else {
            // Preserve user's unsaved sync-control edits while reflecting latest debug flags.
            draftSettings.includeUnknown = fetched.includeUnknown
            draftSettings.includeDebugInNormal = fetched.includeDebugInNormal
        }
    }

    func load(model: AppModel) async {
        guard let client = model.apiClient else {
            loadError = L10n.tr("sync.notConnected")
            return
        }
        var failures: [String] = []
        do { applyRules(try await client.syncRules()) }
        catch { failures.append("sync rules — \(error.localizedDescription)") }
        do { applyFetchedSettings(try await client.syncSettings()) }
        catch { failures.append("sync settings — \(error.localizedDescription)") }
        do { applyChats(try await client.chats()) }
        catch { failures.append("chats — \(error.localizedDescription)") }

        await model.chatPreferences.sync(client: client)

        actionError = nil
        if failures.isEmpty {
            loadError = nil
        } else {
            loadError = L10n.tr("sync.requestsFailed") + "\n"
                + failures.map { "• \($0)" }.joined(separator: "\n")
        }
    }

    /// Loads current sync settings for the Debug page without needing Sync Control to open first.
    func loadSettingsForDebug(model: AppModel) async {
        guard let client = model.apiClient else { return }
        if let fetched = try? await client.syncSettings() {
            applyFetchedSettings(fetched)
        }
    }

    /// Updates debug-only sync flags from the Debug page without disturbing user-facing settings.
    func saveDebugFlags(includeUnknown: Bool, includeDebugInNormal: Bool, model: AppModel) async -> String? {
        guard let client = model.apiClient else { return L10n.tr("sync.notConnected") }
        debugFlagsBusy = true
        defer { debugFlagsBusy = false }
        do {
            var base = settingsLoaded ? savedSettings : (try await client.syncSettings())
            base.includeUnknown = includeUnknown
            base.includeDebugInNormal = includeDebugInNormal
            let resp = try await client.putSyncSettings(base)
            applyFetchedSettings(resp.settings)
            if let d = resp.diagnostics { model.lastSyncDiagnostics = d }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func saveSettings(model: AppModel) async {
        guard let client = model.apiClient else { return }
        busy = true
        defer { busy = false }
        do {
            var payload = draftSettings
            // Keep latest debug flags from savedSettings so Sync Control never clobbers Debug changes.
            payload.includeUnknown = savedSettings.includeUnknown
            payload.includeDebugInNormal = savedSettings.includeDebugInNormal
            let resp = try await client.putSyncSettings(payload)
            savedSettings = resp.settings
            draftSettings = resp.settings
            settingsLoaded = true
            if let d = resp.diagnostics { model.lastSyncDiagnostics = d }
            actionError = nil
            await load(model: model)
        } catch {
            actionError = error.localizedDescription
        }
    }

    func saveDefaultPolicy(_ policy: String, model: AppModel) async {
        guard let client = model.apiClient else { return }
        guard (syncRules?.defaultSyncPolicy ?? "allow_all") != policy else { return }
        busy = true
        defer { busy = false }
        let pushPolicy = syncRules?.defaultPushPolicy ?? "enabled"
        do {
            applyRules(try await client.setSyncPolicy(defaultSync: policy, defaultPush: pushPolicy))
            actionError = nil
        } catch {
            actionError = error.localizedDescription
        }
    }

    func applyTier(_ tier: SyncRuleTier, to targets: [RuleTargetRef], model: AppModel) async {
        guard let client = model.apiClient, !targets.isEmpty else { return }
        busy = true
        defer { busy = false }

        let allowlist = isAllowlistMode
        var hiddenUpdates: [(String, Bool)] = []
        var latestRules = syncRules
        var firstError: String?

        for target in targets {
            let effectiveTier: SyncRuleTier = (tier == .hide && target.kind == "handle") ? .mute : tier
            let isChat = target.kind == "chat"
            let currentlyHidden = isChat && model.chatPreferences.hidden.contains(target.value)
            let hasStoredRule = storedRule(kind: target.kind, value: target.value) != nil

            let desiredSync: String?
            let desiredPush: String?
            let desiredHidden: Bool

            if allowlist {
                switch effectiveTier {
                case .normal:
                    desiredSync = "allow"
                    desiredPush = "inherit"
                    desiredHidden = false
                case .mute:
                    desiredSync = "allow"
                    desiredPush = "muted"
                    desiredHidden = false
                case .hide:
                    desiredSync = "allow"
                    desiredPush = "inherit"
                    desiredHidden = true
                case .block:
                    desiredSync = "block"
                    desiredPush = "inherit"
                    desiredHidden = false
                }
            } else {
                switch effectiveTier {
                case .mute:
                    desiredSync = "inherit"
                    desiredPush = "muted"
                    desiredHidden = false
                case .hide:
                    desiredSync = nil
                    desiredPush = nil
                    desiredHidden = true
                case .block:
                    desiredSync = "block"
                    desiredPush = "inherit"
                    desiredHidden = false
                case .normal:
                    desiredSync = nil
                    desiredPush = nil
                    desiredHidden = false
                }
            }

            do {
                if let s = desiredSync, let p = desiredPush {
                    latestRules = try await client.putSyncRule(
                        targetKind: target.kind,
                        targetValue: target.value,
                        syncMode: s,
                        pushMode: p
                    )
                } else if hasStoredRule {
                    let storedValue = storedRule(kind: target.kind, value: target.value)?.targetValue ?? target.value
                    latestRules = try await client.deleteSyncRule(
                        targetKind: target.kind,
                        targetValue: storedValue
                    )
                }
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }

            if isChat && currentlyHidden != desiredHidden {
                hiddenUpdates.append((target.value, desiredHidden))
            }
        }

        applyRules(latestRules)
        if !hiddenUpdates.isEmpty {
            await model.chatPreferences.setHiddenBatch(hiddenUpdates, client: client)
        }
        actionError = firstError
    }

    func removeTargets(_ targets: [RuleTargetRef], model: AppModel) async {
        guard let client = model.apiClient, !targets.isEmpty else { return }
        busy = true
        defer { busy = false }

        var hiddenUpdates: [(String, Bool)] = []
        var latestRules = syncRules
        var firstError: String?

        for target in targets {
            if let existing = storedRule(kind: target.kind, value: target.value) {
                do {
                    latestRules = try await client.deleteSyncRule(
                        targetKind: existing.targetKind,
                        targetValue: existing.targetValue
                    )
                } catch {
                    if firstError == nil { firstError = error.localizedDescription }
                }
            }
            if target.kind == "chat" && model.chatPreferences.hidden.contains(target.value) {
                hiddenUpdates.append((target.value, false))
            }
        }

        applyRules(latestRules)
        if !hiddenUpdates.isEmpty {
            await model.chatPreferences.setHiddenBatch(hiddenUpdates, client: client)
        }
        actionError = firstError
    }

    /// Builds the deduplicated unified rules/allowlist entries in O(R + H).
    func unifiedEntries(hiddenGuids: Set<String>, contacts: ContactsStore) -> [UnifiedRuleEntry] {
        let allowlist = isAllowlistMode
        var entriesById: [String: UnifiedRuleEntry] = [:]

        if allowlist {
            for rule in syncRules?.rules ?? [] where rule.syncMode == "allow" {
                let tier: SyncRuleTier
                if rule.targetKind == "chat" && hiddenGuids.contains(rule.targetValue) {
                    tier = .hide
                } else if rule.pushMode == "muted" {
                    tier = .mute
                } else {
                    tier = .normal
                }
                let (title, subtitle) = displayInfo(kind: rule.targetKind, value: rule.targetValue, contacts: contacts)
                let entry = UnifiedRuleEntry(
                    kind: rule.targetKind,
                    value: rule.targetValue,
                    title: title,
                    subtitle: subtitle,
                    tier: tier
                )
                entriesById[entry.id] = entry
            }
        } else {
            for rule in syncRules?.rules ?? [] {
                let isChatHidden = rule.targetKind == "chat" && hiddenGuids.contains(rule.targetValue)
                let tier: SyncRuleTier?
                if rule.syncMode == "block" {
                    tier = .block
                } else if isChatHidden {
                    tier = .hide
                } else if rule.pushMode == "muted" {
                    tier = .mute
                } else {
                    tier = nil
                }
                guard let tier else { continue }
                let (title, subtitle) = displayInfo(kind: rule.targetKind, value: rule.targetValue, contacts: contacts)
                let entry = UnifiedRuleEntry(
                    kind: rule.targetKind,
                    value: rule.targetValue,
                    title: title,
                    subtitle: subtitle,
                    tier: tier
                )
                entriesById[entry.id] = entry
            }

            for guid in hiddenGuids {
                let id = "chat:\(guid)"
                guard entriesById[id] == nil else { continue }
                let (title, subtitle) = displayInfo(kind: "chat", value: guid, contacts: contacts)
                entriesById[id] = UnifiedRuleEntry(
                    kind: "chat",
                    value: guid,
                    title: title,
                    subtitle: subtitle,
                    tier: .hide
                )
            }
        }

        return entriesById.values.sorted { lhs, rhs in
            let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return lhs.id < rhs.id
        }
    }

    func displayInfo(kind: String, value: String, contacts: ContactsStore) -> (title: String, subtitle: String) {
        if kind == "chat" {
            if let chat = chatsByGuid[value] {
                return chatDisplayInfo(chat, contacts: contacts)
            }
            let (service, ident, isGroup) = parseChatGuid(value)
            let resolved = (!isGroup && !ident.isEmpty) ? (contacts.displayName(forHandle: ident) ?? ident) : value
            let sub = formatSubtitle(service: service, detail: resolved == ident ? nil : ident, isGroup: isGroup)
            return (resolved, sub)
        } else {
            if let name = contacts.displayName(forHandle: value) {
                return (name, value)
            }
            return (value, "")
        }
    }

    func chatDisplayInfo(_ chat: ChatSummary, contacts: ContactsStore) -> (title: String, subtitle: String) {
        let (service, parsedIdent, isGroup) = parseChatGuid(chat.guid)
        let ident = (chat.chatIdentifier?.isEmpty == false) ? chat.chatIdentifier! : parsedIdent

        let title: String
        if let display = chat.displayName, !display.isEmpty {
            title = display
        } else if !isGroup, !ident.isEmpty, let contactName = contacts.displayName(forHandle: ident) {
            title = contactName
        } else {
            title = chat.label
        }

        let detail = (title == ident || isGroup) ? nil : ident
        let subtitle = formatSubtitle(service: service, detail: detail, isGroup: isGroup)
        return (title, subtitle)
    }

    private func parseChatGuid(_ guid: String) -> (service: String?, identifier: String, isGroup: Bool) {
        let parts = guid.split(separator: ";", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3 else { return (nil, guid, false) }
        let service = String(parts[0])
        let kindFlag = String(parts[1])
        let identifier = String(parts[2])
        return (service.isEmpty ? nil : service, identifier, kindFlag == "+")
    }

    private func formatSubtitle(service: String?, detail: String?, isGroup: Bool) -> String {
        var parts: [String] = []
        if let service, !service.isEmpty { parts.append(service) }
        if isGroup { parts.append("Group") }
        if let detail, !detail.isEmpty { parts.append(detail) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Sync Control Page (Native macOS controls matching Dashboard, Connections, Notifications & Settings)

struct SyncControlPage: View {
    @ObservedObject var store: SyncControlStore
    @ObservedObject var preferences: ChatPreferenceStore
    let model: AppModel
    @EnvironmentObject var contacts: ContactsStore

    @State private var showingAddSheet = false

    var body: some View {
        Group {
            if let err = store.actionError {
                SectionCard(title: "") {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(err)
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button { store.setActionError(nil) } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            if let err = store.loadError {
                SyncControlErrorCard(store: store, model: model, message: err)
            }

            if preferences.hasConflicts || preferences.errorKey != nil || preferences.errorMessage != nil {
                PreferencesConflictBanner(preferences: preferences, model: model)
            }

            if store.isSettingsDirty {
                UnsavedSyncSettingsBanner(store: store, model: model)
            }

            ContactsCompactCard(store: store, model: model)
            HistoryFetchCard(store: store, model: model)
            SourcesAndPolicyCard(store: store, model: model)
            UnifiedRulesCard(
                store: store,
                preferences: preferences,
                model: model,
                showingAddSheet: $showingAddSheet
            )
        }
        .task {
            await store.load(model: model)
            await contacts.loadIfAuthorized()
            if contacts.isAuthorized {
                await model.syncContactCache(contacts.serverEntries, avatars: contacts.avatarUploadsByHash)
            }
        }
        .sheet(isPresented: $showingAddSheet) {
            AddTargetsSheet(store: store, preferences: preferences, model: model)
                .environmentObject(contacts)
        }
    }
}

// MARK: - Error & Conflict Banners

private struct SyncControlErrorCard: View {
    @ObservedObject var store: SyncControlStore
    let model: AppModel
    let message: String

    var body: some View {
        SectionCard(title: L10n.tr("sync.loadErrorTitle")) {
            Text(message)
                .font(.callout).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Text(L10n.tr("sync.loadErrorHelp"))
                .font(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { Task { await store.load(model: model) } } label: {
                    Label(L10n.tr("sync.retry"), systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                Button {
                    copyToPasteboard(model.syncControlDiagnosticsText)
                } label: {
                    Label(L10n.tr("sync.copyDiagnostics"), systemImage: "doc.on.doc")
                }
                .controlSize(.small)
                Spacer()
            }
        }
    }
}

private struct PreferencesConflictBanner: View {
    @ObservedObject var preferences: ChatPreferenceStore
    let model: AppModel

    var body: some View {
        SectionCard(title: "") {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(preferences.errorMessage ?? L10n.tr(preferences.errorKey ?? "prefs.conflict"))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if preferences.hasConflicts {
                    Button(L10n.tr("prefs.server")) {
                        Task { await preferences.resolve(useMine: false, client: model.apiClient) }
                    }
                    .controlSize(.small)
                    Button(L10n.tr("prefs.mine")) {
                        Task { await preferences.resolve(useMine: true, client: model.apiClient) }
                    }
                    .controlSize(.small)
                } else {
                    Button(L10n.tr("sync.retry")) {
                        Task { if let client = model.apiClient { await preferences.sync(client: client) } }
                    }
                    .controlSize(.small)
                }
            }
            .disabled(preferences.busy)
        }
    }
}

private struct UnsavedSyncSettingsBanner: View {
    @ObservedObject var store: SyncControlStore
    let model: AppModel

    var body: some View {
        SectionCard(title: "") {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 7, height: 7)
                Text(L10n.tr("sync.unsavedNotice"))
                    .font(.callout)
                Spacer()
                if store.busy {
                    ProgressView().controlSize(.small)
                }
                Button(L10n.tr("sync.action.discard")) {
                    store.discardDraftSettings()
                }
                .controlSize(.small)
                .disabled(store.busy)

                Button(L10n.tr("sync.action.saveAndSync")) {
                    Task { await store.saveSettings(model: model) }
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .disabled(store.busy || !store.reachable)
            }
        }
    }
}

// MARK: - Card 1: Contacts

private struct ContactsCompactCard: View {
    @ObservedObject var store: SyncControlStore
    let model: AppModel
    @EnvironmentObject var contacts: ContactsStore
    @State private var refreshing = false

    private var matchedChatCount: Int {
        guard contacts.isAuthorized else { return 0 }
        var count = 0
        for chat in store.chatsList {
            if let ident = chat.chatIdentifier, !ident.isEmpty,
               contacts.displayName(forHandle: ident) != nil {
                count += 1
            }
        }
        return count
    }

    private var updatedTimeText: String? {
        guard let date = contacts.lastRefreshedAt else { return nil }
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return String(format: L10n.tr("sync.contacts.updatedAt"), f.string(from: date))
    }

    var body: some View {
        SectionCard(title: "") {
            HStack(spacing: 10) {
                Text(L10n.tr("sync.contacts"))
                    .font(.title3).fontWeight(.semibold)

                HStack(spacing: 6) {
                    Circle()
                        .fill(contacts.isAuthorized ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(contacts.isAuthorized
                         ? L10n.tr("sync.contacts.authorizedCount")
                         : L10n.tr("sync.contacts.unauthorized"))
                        .font(.caption)
                        .foregroundStyle(contacts.isAuthorized ? Color.secondary : Color.orange)
                    if contacts.isAuthorized, let updated = updatedTimeText {
                        Text("· \(updated)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if contacts.status == .notDetermined {
                    Button(L10n.tr("sync.requestContacts")) { contacts.requestAccess() }
                        .controlSize(.small)
                } else if !contacts.isAuthorized {
                    Button(L10n.tr("sync.openSystemSettings")) { contacts.openSystemSettings() }
                        .controlSize(.small)
                } else {
                    if refreshing { ProgressView().controlSize(.small) }
                    Button {
                        Task {
                            refreshing = true
                            defer { refreshing = false }
                            await contacts.load()
                            await model.syncContactCache(contacts.serverEntries, avatars: contacts.avatarUploadsByHash)
                        }
                    } label: {
                        Label(L10n.tr("sync.contacts.refresh"), systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .disabled(refreshing)
                }
            }

            if contacts.isAuthorized {
                Divider()
                HStack(spacing: 0) {
                    contactMetricCell(
                        title: L10n.tr("sync.contacts.metricContacts"),
                        value: "\(contacts.contactCount)",
                        leadingPadding: 0
                    )
                    Divider().frame(height: 30)
                    contactMetricCell(
                        title: L10n.tr("sync.contacts.metricAddresses"),
                        value: "\(contacts.addressCount)",
                        leadingPadding: 14
                    )
                    Divider().frame(height: 30)
                    contactMetricCell(
                        title: L10n.tr("sync.contacts.metricMatchedChats"),
                        value: store.chatsList.isEmpty ? "—" : "\(matchedChatCount) / \(store.chatsList.count)",
                        leadingPadding: 14
                    )
                }
                .padding(.vertical, 2)
                Divider()
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.tr("sync.contacts.syncToDevices"))
                            .font(.callout)
                        Text(L10n.tr("sync.contacts.syncToDevicesHelp"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { model.contactSyncEnabled },
                        set: { next in Task { await model.setContactSyncEnabled(next) } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(model.contactSyncBusy || !model.reachable)
                }
            }

            if !contacts.isAuthorized, let error = contacts.lastError, !error.isEmpty {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func contactMetricCell(title: String, value: String, leadingPadding: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
        }
        .padding(.leading, leadingPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Card 2: History Message Fetch

private struct HistoryFetchCard: View {
    @ObservedObject var store: SyncControlStore
    let model: AppModel

    private let limits = [50, 100, 200, 500]

    var body: some View {
        SectionCard(title: "") {
            HStack(spacing: 8) {
                Text(L10n.tr("sync.history.title"))
                    .font(.title3).fontWeight(.semibold)
                Spacer()
                if store.syncNowBusy {
                    ProgressView().controlSize(.small)
                }
                Button {
                    Task { await model.runSyncNow() }
                } label: {
                    Label(L10n.tr("sync.history.fetchNow"), systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(store.syncNowBusy || !store.reachable)
            }

            Picker(L10n.tr("sync.history.fetchMode"), selection: $store.draftSettings.backfillMode) {
                Text(L10n.tr("sync.history.mode.hybrid")).tag("hybrid")
                Text(L10n.tr("sync.history.mode.perChat")).tag("per_chat_recent")
                Text(L10n.tr("sync.history.mode.global")).tag("global_recent")
            }
            .pickerStyle(.menu)

            HStack(spacing: 10) {
                Text(L10n.tr("sync.history.perChatLimit"))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $store.draftSettings.recentMessagesPerChat) {
                    ForEach(limits, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            if let err = store.lastSyncError, !err.isEmpty {
                Divider()
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Card 3: Sources & Policy

private struct SourcesAndPolicyCard: View {
    @ObservedObject var store: SyncControlStore
    let model: AppModel

    var body: some View {
        SectionCard(title: "") {
            HStack(spacing: 8) {
                Text(L10n.tr("sync.sources.title"))
                    .font(.title3).fontWeight(.semibold)
                Spacer()
                if store.busy {
                    ProgressView().controlSize(.small)
                }
            }

            Toggle("iMessage", isOn: $store.draftSettings.includeIMessage)
            Toggle("SMS", isOn: Binding(
                get: { store.draftSettings.includeSMS },
                set: { enabled in
                    store.draftSettings.includeSMS = enabled
                    if !enabled { store.draftSettings.allowSmsSend = false }
                }
            ))
            Toggle(L10n.tr("sync.sources.allowSmsSend"), isOn: $store.draftSettings.allowSmsSend)
                .disabled(!store.draftSettings.includeSMS)
            Toggle("RCS", isOn: $store.draftSettings.includeRCS)

            Divider()

            HStack(spacing: 10) {
                Text(L10n.tr("sync.sources.defaultPolicy"))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { store.syncRules?.defaultSyncPolicy ?? "allow_all" },
                    set: { next in Task { await store.saveDefaultPolicy(next, model: model) } }
                )) {
                    Text(L10n.tr("sync.policy.allowAll")).tag("allow_all")
                    Text(L10n.tr("sync.policy.blockAll")).tag("block_all")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(store.busy || !store.reachable)
            }
        }
    }
}

// MARK: - Card 4: Rules / Allowlist (Native segmented filter & row pickers, matching Dashboard & Settings)

private struct UnifiedRulesCard: View {
    @ObservedObject var store: SyncControlStore
    @ObservedObject var preferences: ChatPreferenceStore
    let model: AppModel
    @EnvironmentObject var contacts: ContactsStore
    @Binding var showingAddSheet: Bool

    private let pageSize = 10

    @AppStorage("syncControl.rulesFilter") private var filterSelection = "all" // "all" | SyncRuleTier.rawValue
    @State private var searchQuery = ""
    @State private var currentPage = 0
    @State private var batchMode = false
    @State private var selectedIds: Set<String> = []

    var body: some View {
        let allowlist = store.isAllowlistMode
        let allEntries = store.unifiedEntries(hiddenGuids: preferences.hidden, contacts: contacts)
        let filterTiers: [SyncRuleTier] = allowlist ? [.normal, .mute, .hide] : [.mute, .hide, .block]
        let filteredEntries = applyFilters(allEntries)
        let totalPages = max(1, (filteredEntries.count + pageSize - 1) / pageSize)
        let safePage = min(max(0, currentPage), totalPages - 1)
        let startIndex = safePage * pageSize
        let endIndex = min(filteredEntries.count, startIndex + pageSize)
        let pageEntries = startIndex < endIndex ? Array(filteredEntries[startIndex..<endIndex]) : []
        let showSearch = allEntries.count > pageSize
        let showPagination = filteredEntries.count > pageSize

        SectionCard(title: "") {
            // Header — matches DashboardDevicesCard
            HStack(spacing: 8) {
                Text(allowlist ? L10n.tr("sync.rules.whitelistTitle") : L10n.tr("sync.rules.blacklistTitle"))
                    .font(.title3).fontWeight(.semibold)
                if !allEntries.isEmpty {
                    Text("(\(allEntries.count))")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !allEntries.isEmpty {
                    Button(batchMode ? L10n.tr("sync.rules.done") : L10n.tr("sync.rules.select")) {
                        batchMode.toggle()
                        if !batchMode { selectedIds.removeAll() }
                    }
                    .controlSize(.small)
                }
                Button {
                    showingAddSheet = true
                } label: {
                    Label(L10n.tr("sync.rules.add"), systemImage: "plus")
                }
                .controlSize(.small)
                .disabled(!store.reachable)
            }

            // Native segmented filter bar + optional search
            if !allEntries.isEmpty {
                HStack(spacing: 10) {
                    Picker("", selection: $filterSelection) {
                        Text("\(L10n.tr("sync.rules.all")) (\(allEntries.count))").tag("all")
                        ForEach(filterTiers, id: \.self) { tier in
                            let count = allEntries.filter { $0.tier == tier }.count
                            Text("\(tier.label) (\(count))").tag(tier.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    if showSearch {
                        TextField(L10n.tr("sync.rules.searchPlaceholder"), text: $searchQuery)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)
                    }
                }
            }

            // Batch edit strip (only in multi-select mode)
            if batchMode {
                let selectedEntries = allEntries.filter { selectedIds.contains($0.id) }
                let selectedTargets = selectedEntries.map(\.target)
                let onlyHandles = !selectedEntries.isEmpty && selectedEntries.allSatisfy { $0.kind == "handle" }
                let pageIds = Set(pageEntries.map(\.id))
                let pageAllSelected = !pageIds.isEmpty && pageIds.isSubset(of: selectedIds)

                Divider()
                HStack(spacing: 8) {
                    Button(pageAllSelected ? L10n.tr("sync.rules.clearSelection") : L10n.tr("sync.rules.selectPage")) {
                        if pageAllSelected {
                            selectedIds.subtract(pageIds)
                        } else {
                            selectedIds.formUnion(pageIds)
                        }
                    }
                    .controlSize(.small)
                    .disabled(pageEntries.isEmpty)

                    Text(String(format: L10n.tr("sync.rules.selectedCount"), selectedTargets.count))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    Spacer()

                    ForEach(filterTiers, id: \.self) { tier in
                        Button(tier.label) {
                            Task {
                                await store.applyTier(tier, to: selectedTargets, model: model)
                                selectedIds.removeAll()
                                batchMode = false
                            }
                        }
                        .controlSize(.small)
                        .disabled(selectedTargets.isEmpty || store.busy || (tier == .hide && onlyHandles))
                    }

                    Button(L10n.tr("sync.rules.remove"), role: .destructive) {
                        Task {
                            await store.removeTargets(selectedTargets, model: model)
                            selectedIds.removeAll()
                            batchMode = false
                        }
                    }
                    .controlSize(.small)
                    .disabled(selectedTargets.isEmpty || store.busy)
                }
            }

            // Flat rows directly inside SectionCard — matches DashboardDevicesCard
            if pageEntries.isEmpty {
                Text(L10n.tr("sync.rules.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                Divider()
                ForEach(Array(pageEntries.enumerated()), id: \.element.id) { idx, entry in
                    UnifiedRuleRow(
                        entry: entry,
                        allowlist: allowlist,
                        batchMode: batchMode,
                        isSelected: selectedIds.contains(entry.id),
                        busy: store.busy || preferences.busy,
                        onToggleSelect: {
                            if selectedIds.contains(entry.id) { selectedIds.remove(entry.id) }
                            else { selectedIds.insert(entry.id) }
                        },
                        onChangeTier: { nextTier in
                            Task { await store.applyTier(nextTier, to: [entry.target], model: model) }
                        },
                        onRemove: {
                            Task { await store.removeTargets([entry.target], model: model) }
                        }
                    )
                    if idx < pageEntries.count - 1 {
                        Divider()
                    }
                }
            }

            // Pagination footer (only when > 10 entries)
            if showPagination {
                Divider()
                HStack(spacing: 8) {
                    Text(String(format: L10n.tr("sync.rules.pageRange"), startIndex + 1, endIndex, filteredEntries.count))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        currentPage = max(0, safePage - 1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .controlSize(.small)
                    .disabled(safePage == 0)

                    Text("\(safePage + 1) / \(totalPages)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 42, alignment: .center)

                    Button {
                        currentPage = min(totalPages - 1, safePage + 1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .controlSize(.small)
                    .disabled(safePage >= totalPages - 1)
                }
                .padding(.top, 2)
            }
        }
        .onChange(of: store.isAllowlistMode) { _ in
            filterSelection = "all"
            searchQuery = ""
            currentPage = 0
            batchMode = false
            selectedIds.removeAll()
        }
        .onChange(of: filterSelection) { _ in currentPage = 0 }
        .onChange(of: searchQuery) { _ in currentPage = 0 }
        .onChange(of: filteredEntries.count) { newCount in
            let maxPage = max(0, (newCount - 1) / pageSize)
            if currentPage > maxPage { currentPage = maxPage }
        }
    }

    private func applyFilters(_ entries: [UnifiedRuleEntry]) -> [UnifiedRuleEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entries.filter { entry in
            if filterSelection != "all", entry.tier.rawValue != filterSelection {
                return false
            }
            if !q.isEmpty {
                return entry.title.lowercased().contains(q)
                    || entry.subtitle.lowercased().contains(q)
                    || entry.value.lowercased().contains(q)
            }
            return true
        }
    }
}

private struct UnifiedRuleRow: View {
    let entry: UnifiedRuleEntry
    let allowlist: Bool
    let batchMode: Bool
    let isSelected: Bool
    let busy: Bool
    let onToggleSelect: () -> Void
    let onChangeTier: (SyncRuleTier) -> Void
    let onRemove: () -> Void

    var body: some View {
        let tiers: [SyncRuleTier] = {
            if allowlist {
                return entry.kind == "handle" ? [.normal, .mute] : [.normal, .mute, .hide]
            } else {
                return entry.kind == "handle" ? [.mute, .block] : [.mute, .hide, .block]
            }
        }()

        HStack(alignment: .center, spacing: 10) {
            if batchMode {
                Toggle("", isOn: Binding(get: { isSelected }, set: { _ in onToggleSelect() }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                if !entry.subtitle.isEmpty {
                    Text(entry.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 8)

            Picker("", selection: Binding(
                get: { entry.tier },
                set: { next in
                    guard next != entry.tier else { return }
                    onChangeTier(next)
                }
            )) {
                ForEach(tiers, id: \.self) { tier in
                    Text(tier.label).tag(tier)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .labelsHidden()
            .fixedSize()
            .disabled(busy)

            if !batchMode {
                Button(role: .destructive, action: onRemove) {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .disabled(busy)
                .help(L10n.tr("sync.rules.remove"))
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Multi-Select Picker Sheet (Native macOS sheet matching RenameDeviceSheet)

private struct AddTargetsSheet: View {
    @ObservedObject var store: SyncControlStore
    @ObservedObject var preferences: ChatPreferenceStore
    let model: AppModel
    @EnvironmentObject var contacts: ContactsStore
    @Environment(\.dismiss) private var dismiss

    enum Tab: String { case chats, contacts }

    @AppStorage("syncControl.addSheetTab") private var tab: Tab = .chats
    @State private var query = ""
    @State private var selected: Set<RuleTargetRef> = []
    @State private var submitting = false

    private struct CandidateRow: Identifiable {
        let target: RuleTargetRef
        let title: String
        let subtitle: String
        let alreadyAdded: Bool
        var id: String { target.id }
    }

    var body: some View {
        let allowlist = store.isAllowlistMode
        let existingIds = Set(store.unifiedEntries(hiddenGuids: preferences.hidden, contacts: contacts).map(\.id))
        let rows = filteredCandidates(existingIds: existingIds)
        let onlyHandlesSelected = !selected.isEmpty && selected.allSatisfy { $0.kind == "handle" }

        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(allowlist ? L10n.tr("sync.picker.addWhitelist") : L10n.tr("sync.picker.addBlacklist"))
                    .font(.headline)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            VStack(spacing: 10) {
                Picker("", selection: $tab) {
                    Text(String(format: L10n.tr("sync.picker.chatsTab"), store.chatsList.count)).tag(Tab.chats)
                    Text(String(format: L10n.tr("sync.picker.contactsTab"), contacts.contactCount)).tag(Tab.contacts)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                TextField(L10n.tr("sync.picker.searchPlaceholder"), text: $query)
                    .textFieldStyle(.roundedBorder)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 10)

            if tab == .contacts && !contacts.isAuthorized {
                VStack(spacing: 10) {
                    Text(L10n.tr("sync.picker.contactsLocked"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if contacts.status == .notDetermined {
                        Button(L10n.tr("sync.requestContacts")) { contacts.requestAccess() }
                    } else {
                        Button(L10n.tr("sync.openSystemSettings")) { contacts.openSystemSettings() }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if rows.isEmpty {
                Text(L10n.tr("sync.picker.noMatches"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                            let isPicked = selected.contains(row.target)
                            HStack(spacing: 10) {
                                Toggle("", isOn: Binding(
                                    get: { row.alreadyAdded || isPicked },
                                    set: { checked in
                                        guard !row.alreadyAdded else { return }
                                        if checked { selected.insert(row.target) }
                                        else { selected.remove(row.target) }
                                    }
                                ))
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                                .disabled(row.alreadyAdded)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.title)
                                        .font(.callout.weight(.medium))
                                        .lineLimit(1)
                                    if !row.subtitle.isEmpty {
                                        Text(row.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }

                                Spacer()

                                if row.alreadyAdded {
                                    Text(L10n.tr("sync.picker.added"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                            .opacity(row.alreadyAdded ? 0.5 : 1)
                            .onTapGesture {
                                guard !row.alreadyAdded else { return }
                                if isPicked { selected.remove(row.target) }
                                else { selected.insert(row.target) }
                            }
                            if idx < rows.count - 1 {
                                Divider().padding(.leading, 44)
                            }
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 8) {
                Text(String(format: L10n.tr("sync.rules.selectedCount"), selected.count))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if submitting { ProgressView().controlSize(.small) }
                Spacer()

                if allowlist {
                    Button(L10n.tr("sync.picker.addWhitelistMutedBtn")) {
                        commit(.mute)
                    }
                    .disabled(selected.isEmpty || submitting)

                    Button(L10n.tr("sync.picker.addWhitelistBtn")) {
                        commit(.normal)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty || submitting)
                } else {
                    Button(L10n.tr("sync.tier.mute")) {
                        commit(.mute)
                    }
                    .disabled(selected.isEmpty || submitting)

                    Button(L10n.tr("sync.tier.hide")) {
                        commit(.hide)
                    }
                    .disabled(selected.isEmpty || submitting || onlyHandlesSelected)

                    Button(L10n.tr("sync.tier.block")) {
                        commit(.block)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty || submitting)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 480, height: 500)
    }

    private func commit(_ tier: SyncRuleTier) {
        let targets = Array(selected)
        submitting = true
        Task {
            await store.applyTier(tier, to: targets, model: model)
            submitting = false
            dismiss()
        }
    }

    private func filteredCandidates(existingIds: Set<String>) -> [CandidateRow] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch tab {
        case .chats:
            return store.chatsList.compactMap { chat in
                let (title, subtitle) = store.chatDisplayInfo(chat, contacts: contacts)
                if !q.isEmpty {
                    let hayTitle = title.lowercased()
                    let haySub = subtitle.lowercased()
                    let hayIdent = (chat.chatIdentifier ?? "").lowercased()
                    if !hayTitle.contains(q) && !haySub.contains(q) && !hayIdent.contains(q) {
                        return nil
                    }
                }
                let target = RuleTargetRef(kind: "chat", value: chat.guid)
                return CandidateRow(
                    target: target,
                    title: title,
                    subtitle: subtitle,
                    alreadyAdded: existingIds.contains(target.id)
                )
            }
        case .contacts:
            let rows = contacts.searchAddresses(q)
            return rows.map { row in
                let normalized = ContactsStore.normalize(row.address)
                let target = RuleTargetRef(kind: "handle", value: row.address)
                let added = existingIds.contains("handle:\(row.address)") || existingIds.contains("handle:\(normalized)")
                return CandidateRow(
                    target: target,
                    title: row.name,
                    subtitle: row.address,
                    alreadyAdded: added
                )
            }
        }
    }
}
