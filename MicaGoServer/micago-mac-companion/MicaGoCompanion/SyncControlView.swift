import SwiftUI
import AppKit

// MARK: - Sync Control Page

struct SyncControlPage: View {
    @ObservedObject var store: SyncControlStore
    @ObservedObject var preferences: ChatPreferenceStore
    let model: AppModel
    @EnvironmentObject var contacts: ContactsStore

    @State private var showingAddSheet = false

    var body: some View {
        Group {
            if let err = store.actionError {
                AppErrorBanner(message: err, onDismiss: { store.setActionError(nil) })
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
                await model.syncContactCacheIfNeeded(contacts: contacts)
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
        SectionCard {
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
        SectionCard {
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

    private var updatedTimeText: String? {
        guard let date = contacts.lastRefreshedAt else { return nil }
        return String(format: L10n.tr("sync.contacts.updatedAt"), AppDateFormatters.timeOfDay(date))
    }

    var body: some View {
        SectionCard {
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
                            await model.syncContactCacheIfNeeded(contacts: contacts)
                        }
                    } label: {
                        Label(L10n.tr("sync.contacts.refresh"), systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .disabled(refreshing)
                }
            }

            if contacts.isAuthorized {
                let matched = store.matchedChatCount(contacts: contacts)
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
                        value: store.chatsList.isEmpty ? "—" : "\(matched) / \(store.chatsList.count)",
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
                        get: { store.contactSyncEnabled },
                        set: { next in Task { await store.setContactSyncEnabled(next, model: model) } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(store.contactSyncBusy || !store.reachable)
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
        SectionCard {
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
        SectionCard {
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
                    get: { store.syncRules?.defaultSyncPolicy ?? .allowAll },
                    set: { next in Task { await store.saveDefaultPolicy(next, model: model) } }
                )) {
                    Text(L10n.tr("sync.policy.allowAll")).tag(DefaultSyncPolicy.allowAll)
                    Text(L10n.tr("sync.policy.blockAll")).tag(DefaultSyncPolicy.blockAll)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(store.busy || !store.reachable)
            }
        }
    }
}

// MARK: - Card 4: Rules / Allowlist

private struct UnifiedRulesCard: View {
    @ObservedObject var store: SyncControlStore
    @ObservedObject var preferences: ChatPreferenceStore
    let model: AppModel
    @EnvironmentObject var contacts: ContactsStore
    @Binding var showingAddSheet: Bool

    private let pageSize = 10

    @AppStorage(AppDefaultsKey.syncControlRulesFilter) private var filterSelection = "all"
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

        SectionCard {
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

            if batchMode {
                let selectedEntries = allEntries.filter { selectedIds.contains($0.id) }
                let selectedTargets = selectedEntries.map(\.target)
                let onlyHandles = !selectedEntries.isEmpty && selectedEntries.allSatisfy { $0.kind == .handle }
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
                return entry.kind == .handle ? [.normal, .mute] : [.normal, .mute, .hide]
            } else {
                return entry.kind == .handle ? [.mute, .block] : [.mute, .hide, .block]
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

// MARK: - Multi-Select Picker Sheet

private struct AddTargetsSheet: View {
    @ObservedObject var store: SyncControlStore
    @ObservedObject var preferences: ChatPreferenceStore
    let model: AppModel
    @EnvironmentObject var contacts: ContactsStore
    @Environment(\.dismiss) private var dismiss

    enum Tab: String { case chats, contacts }

    @AppStorage(AppDefaultsKey.syncControlAddSheetTab) private var tab: Tab = .chats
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
        let onlyHandlesSelected = !selected.isEmpty && selected.allSatisfy { $0.kind == .handle }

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
                let target = RuleTargetRef(kind: .chat, value: chat.guid)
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
                let target = RuleTargetRef(kind: .handle, value: row.address)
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
