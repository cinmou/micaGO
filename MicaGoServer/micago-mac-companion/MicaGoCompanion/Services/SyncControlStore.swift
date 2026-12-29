import Foundation

/// Mutually exclusive per-target tier shown in the unified list.
/// - Blacklist mode (`allow_all`): `.mute` | `.hide` | `.block`
/// - Whitelist mode (`block_all`): `.normal` | `.mute` | `.hide`
enum SyncRuleTier: String, Hashable {
    case normal
    case mute
    case hide
    case block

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
    let kind: RuleTargetKind
    let value: String
    var id: String { "\(kind.rawValue):\(value)" }
}

struct UnifiedRuleEntry: Identifiable, Hashable {
    let kind: RuleTargetKind
    let value: String
    let title: String
    let subtitle: String
    let tier: SyncRuleTier

    var id: String { "\(kind.rawValue):\(value)" }
    var target: RuleTargetRef { RuleTargetRef(kind: kind, value: value) }
}

/// Isolated sync-control store so 3s status polling never redraws SyncControlPage.
@MainActor
final class SyncControlStore: ObservableObject {
    @Published private(set) var syncRules: SyncRulesResponse?
    @Published private(set) var chatsList: [ChatSummary] = []
    @Published private(set) var savedSettings: SyncSettings = .defaults
    @Published var draftSettings: SyncSettings = .defaults
    @Published private(set) var busy = false
    @Published private(set) var debugFlagsBusy = false
    @Published private(set) var syncNowBusy = false
    @Published private(set) var contactSyncEnabled = true
    @Published private(set) var contactSyncBusy = false
    @Published private(set) var loadError: String?
    @Published private(set) var actionError: String?

    @Published private(set) var reachable = false
    @Published private(set) var lastSyncError: String?

    private(set) var chatsByGuid: [String: ChatSummary] = [:]
    private(set) var rulesById: [String: SyncRule] = [:]
    private var settingsLoaded = false

    private var rulesVersion = 0
    private var chatsVersion = 0

    // Memoized derived data
    private var cachedUnifiedKey: (rulesVersion: Int, chatsVersion: Int, hidden: Set<String>, contactsRevision: Int)?
    private var cachedUnifiedEntries: [UnifiedRuleEntry] = []
    private var cachedMatchedKey: (chatsVersion: Int, authorized: Bool, contactsRevision: Int)?
    private var cachedMatchedCount = 0

    var isAllowlistMode: Bool {
        (syncRules?.defaultSyncPolicy ?? .allowAll) == .blockAll
    }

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

    func applyContactSyncEnabled(_ enabled: Bool) {
        guard !contactSyncBusy else { return }
        if contactSyncEnabled != enabled { contactSyncEnabled = enabled }
    }

    func setContactSyncEnabled(_ enabled: Bool, model: AppModel) async {
        guard let client = model.apiClient, !contactSyncBusy else { return }
        contactSyncBusy = true
        defer { contactSyncBusy = false }
        let previous = contactSyncEnabled
        contactSyncEnabled = enabled
        do {
            let res = try await client.setContactSyncEnabled(enabled)
            contactSyncEnabled = res.syncEnabled
            actionError = nil
        } catch {
            contactSyncEnabled = previous
            actionError = error.localizedDescription
            model.reportActionError(error.localizedDescription)
        }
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

    func storedRule(kind: RuleTargetKind, value: String) -> SyncRule? {
        if let exact = rulesById["\(kind.rawValue):\(value)"] { return exact }
        if kind == .handle {
            let norm = ContactsStore.normalize(value)
            return rulesById["handle:\(norm)"]
        }
        return nil
    }

    private func applyRules(_ next: SyncRulesResponse?) {
        guard syncRules != next else { return }
        syncRules = next
        rulesVersion &+= 1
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
        chatsVersion &+= 1
        chatsByGuid = Dictionary(uniqueKeysWithValues: next.map { ($0.guid, $0) })
    }

    private func applyFetchedSettings(_ fetched: SyncSettings) {
        let wasDirty = isSettingsDirty
        savedSettings = fetched
        settingsLoaded = true
        if !wasDirty {
            draftSettings = fetched
        } else {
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

    func loadSettingsForDebug(model: AppModel) async {
        guard let client = model.apiClient else { return }
        if let fetched = try? await client.syncSettings() {
            applyFetchedSettings(fetched)
        }
    }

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

    func saveDefaultPolicy(_ policy: DefaultSyncPolicy, model: AppModel) async {
        guard let client = model.apiClient else { return }
        guard (syncRules?.defaultSyncPolicy ?? .allowAll) != policy else { return }
        busy = true
        defer { busy = false }
        let pushPolicy = syncRules?.defaultPushPolicy ?? .enabled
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
            let effectiveTier: SyncRuleTier = (tier == .hide && target.kind == .handle) ? .mute : tier
            let isChat = target.kind == .chat
            let currentlyHidden = isChat && model.chatPreferences.hidden.contains(target.value)
            let hasStoredRule = storedRule(kind: target.kind, value: target.value) != nil

            let desiredSync: SyncMode?
            let desiredPush: PushMode?
            let desiredHidden: Bool

            if allowlist {
                switch effectiveTier {
                case .normal:
                    desiredSync = .allow
                    desiredPush = .inherit
                    desiredHidden = false
                case .mute:
                    desiredSync = .allow
                    desiredPush = .muted
                    desiredHidden = false
                case .hide:
                    desiredSync = .allow
                    desiredPush = .inherit
                    desiredHidden = true
                case .block:
                    desiredSync = .block
                    desiredPush = .inherit
                    desiredHidden = false
                }
            } else {
                switch effectiveTier {
                case .mute:
                    desiredSync = .inherit
                    desiredPush = .muted
                    desiredHidden = false
                case .hide:
                    desiredSync = nil
                    desiredPush = nil
                    desiredHidden = true
                case .block:
                    desiredSync = .block
                    desiredPush = .inherit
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
            if target.kind == .chat && model.chatPreferences.hidden.contains(target.value) {
                hiddenUpdates.append((target.value, false))
            }
        }

        applyRules(latestRules)
        if !hiddenUpdates.isEmpty {
            await model.chatPreferences.setHiddenBatch(hiddenUpdates, client: client)
        }
        actionError = firstError
    }

    func matchedChatCount(contacts: ContactsStore) -> Int {
        let key = (chatsVersion, contacts.isAuthorized, contacts.contactRevision)
        if let cached = cachedMatchedKey, cached == key {
            return cachedMatchedCount
        }
        guard contacts.isAuthorized else {
            cachedMatchedKey = key
            cachedMatchedCount = 0
            return 0
        }
        var count = 0
        for chat in chatsList {
            if let ident = chat.chatIdentifier, !ident.isEmpty,
               contacts.displayName(forHandle: ident) != nil {
                count += 1
            }
        }
        cachedMatchedKey = key
        cachedMatchedCount = count
        return count
    }

    /// Memoized deduplicated unified rules/allowlist entries.
    func unifiedEntries(hiddenGuids: Set<String>, contacts: ContactsStore) -> [UnifiedRuleEntry] {
        let key = (rulesVersion, chatsVersion, hiddenGuids, contacts.contactRevision)
        if let cached = cachedUnifiedKey, cached == key {
            return cachedUnifiedEntries
        }

        let allowlist = isAllowlistMode
        var entriesById: [String: UnifiedRuleEntry] = [:]

        if allowlist {
            for rule in syncRules?.rules ?? [] where rule.syncMode == .allow {
                let tier: SyncRuleTier
                if rule.targetKind == .chat && hiddenGuids.contains(rule.targetValue) {
                    tier = .hide
                } else if rule.pushMode == .muted {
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
                let isChatHidden = rule.targetKind == .chat && hiddenGuids.contains(rule.targetValue)
                let tier: SyncRuleTier?
                if rule.syncMode == .block {
                    tier = .block
                } else if isChatHidden {
                    tier = .hide
                } else if rule.pushMode == .muted {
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
                let (title, subtitle) = displayInfo(kind: .chat, value: guid, contacts: contacts)
                entriesById[id] = UnifiedRuleEntry(
                    kind: .chat,
                    value: guid,
                    title: title,
                    subtitle: subtitle,
                    tier: .hide
                )
            }
        }

        let sorted = entriesById.values.sorted { lhs, rhs in
            let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return lhs.id < rhs.id
        }
        cachedUnifiedKey = key
        cachedUnifiedEntries = sorted
        return sorted
    }

    func displayInfo(kind: RuleTargetKind, value: String, contacts: ContactsStore) -> (title: String, subtitle: String) {
        if kind == .chat {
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
