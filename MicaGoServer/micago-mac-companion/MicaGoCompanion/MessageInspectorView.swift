import SwiftUI

// MARK: - Message Inspector (debug)

/// A debug/power-user tool for finding and inspecting problematic messages.
/// Backed by GET /api/debug/recent-messages (live chat.db, bearer-auth). It is
/// not a chat client — read-only, with redaction-safe payloads.
struct MessageInspectorPage: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var vm = MessageInspectorModel()
    @State private var selected: DebugMessage?

    var body: some View {
        Group {
            LiveSyncMonitorCard()

            TestContactDebugCard()

            DebugSyncOptionsCard(store: model.syncControl, model: model)

            DatabaseMaintenanceCard(onRebuilt: {
                Task { await vm.reload() }
            })

            ServerAlertsDebugCard()

            BackendIdentityCard()

            FilesAndPathsCard()

            CapabilitiesCard()

            FiltersCard(vm: vm)

            if let err = vm.error {
                SectionCard(title: "Message Inspector") {
                    Label(err, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !vm.groups.isEmpty {
                GroupSummaryCard(vm: vm)
            }

            ResultsCard(vm: vm, selected: $selected)
        }
        .task { await vm.autoRefresh(model) }
        .sheet(item: $selected) { msg in
            MessageDetailSheet(message: msg)
        }
    }
}

// MARK: - View model

@MainActor
final class MessageInspectorModel: ObservableObject {
    private static let keySenderMode = "inspector.senderMode"
    private static let keyDirection = "inspector.direction"
    private static let keyType = "inspector.type"
    private static let keyAttachments = "inspector.attachments"
    private static let keyGroupBy = "inspector.groupBy"
    private static let keyLimit = "inspector.limit"

    @Published var query = ""
    @Published var senderMode: SenderMode = .all {
        didSet { UserDefaults.standard.set(senderMode.rawValue, forKey: Self.keySenderMode) }
    }
    @Published var specificSender = ""
    @Published var chatGuid = ""        // "" = all
    @Published var direction = "all" {
        didSet { UserDefaults.standard.set(direction, forKey: Self.keyDirection) }
    }
    @Published var type = "all" {
        didSet { UserDefaults.standard.set(type, forKey: Self.keyType) }
    }
    @Published var attachments = "all" {
        didSet { UserDefaults.standard.set(attachments, forKey: Self.keyAttachments) }
    }
    @Published var groupBy = "flat" {
        didSet { UserDefaults.standard.set(groupBy, forKey: Self.keyGroupBy) }
    }
    @Published var limit = 100 {
        didSet { UserDefaults.standard.set(limit, forKey: Self.keyLimit) }
    }

    init() {
        let d = UserDefaults.standard
        if let raw = d.string(forKey: Self.keySenderMode), let mode = SenderMode(rawValue: raw) {
            senderMode = mode
        }
        if let val = d.string(forKey: Self.keyDirection) { direction = val }
        if let val = d.string(forKey: Self.keyType) { type = val }
        if let val = d.string(forKey: Self.keyAttachments) { attachments = val }
        if let val = d.string(forKey: Self.keyGroupBy) { groupBy = val }
        let savedLimit = d.integer(forKey: Self.keyLimit)
        if [20, 50, 100, 500].contains(savedLimit) { limit = savedLimit }
    }

    @Published private(set) var messages: [DebugMessage] = []
    @Published private(set) var groups: [DebugGroup] = []
    @Published private(set) var loading = false
    @Published private(set) var error: String?

    enum SenderMode: String, CaseIterable, Identifiable {
        case all, fromMe, unknown, specific
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return L10n.localized( "All senders")
            case .fromMe: return L10n.localized( "From me")
            case .unknown: return L10n.localized( "Unknown sender")
            case .specific: return L10n.localized( "Specific handle")
            }
        }
    }

    private weak var model: AppModel?

    func autoRefresh(_ model: AppModel) async {
        self.model = model
        while !Task.isCancelled {
            await reload()
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
    }

    func reload() async {
        guard let model, let base = model.baseURL else {
            error = L10n.localized( "Server is not reachable. Start the server first.")
            return
        }
        loading = true
        error = nil
        let client = APIClient(baseURL: base, token: model.token)

        // The sender filters map onto direction (from me) or a server-side
        // handle filter; "unknown sender" is refined client-side (no handle).
        var dir = direction
        var senderParam = ""
        switch senderMode {
        case .all: break
        case .fromMe: dir = "outgoing"
        case .specific: senderParam = specificSender
        case .unknown: break
        }

        do {
            var resp = try await client.debugRecentMessages(
                q: query, chatGuid: chatGuid, sender: senderParam,
                direction: dir, type: type, hasAttachments: attachments,
                groupBy: groupBy, limit: limit)

            if senderMode == .unknown {
                resp.data = resp.data.filter { !$0.isFromMe && ($0.handleId?.isEmpty ?? true) }
            }
            messages = resp.data
            groups = resp.groups ?? []
        } catch {
            self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription
            messages = []
            groups = []
        }
        loading = false
    }

    /// Distinct senders in the current result set, for the specific-handle menu.
    var sendersInResults: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for m in messages where !m.isFromMe {
            if let h = m.handleId, !h.isEmpty, !seen.contains(h) {
                seen.insert(h); out.append(h)
            }
        }
        return out.sorted()
    }
}

// MARK: - Filters

private struct FiltersCard: View {
    @ObservedObject var vm: MessageInspectorModel
    private let limits = [20, 50, 100, 500]

    var body: some View {
        SectionCard(title: "") {
            HStack(spacing: 8) {
                Text("Message Inspector")
                    .font(.title3).fontWeight(.semibold)
                Spacer()
                if vm.loading { ProgressView().controlSize(.small) }
                Button { Task { await vm.reload() } } label: {
                    Label("Apply", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
            }

            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search text, chat, sender, or attachment name", text: $vm.query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await vm.reload() } }
            }

            // Row 1: sender + direction
            HStack(spacing: 12) {
                Picker("Sender", selection: $vm.senderMode) {
                    ForEach(MessageInspectorModel.SenderMode.allCases) { Text($0.label).tag($0) }
                }
                if vm.senderMode == .specific {
                    Picker("Handle", selection: $vm.specificSender) {
                        Text("—").tag("")
                        ForEach(vm.sendersInResults, id: \.self) { Text($0).tag($0) }
                    }
                }
                Picker("Direction", selection: $vm.direction) {
                    Text("All").tag("all")
                    Text("Incoming").tag("incoming")
                    Text("Outgoing").tag("outgoing")
                }
                .disabled(vm.senderMode == .fromMe)
            }

            // Row 2: type + attachments
            HStack(spacing: 12) {
                Picker("Type", selection: $vm.type) {
                    Text("All").tag("all")
                    Text("Text").tag("text")
                    Text("Attachment").tag("attachment")
                    Text("Image").tag("image")
                    Text("Video").tag("video")
                    Text("Audio").tag("audio")
                    Text("Voice").tag("voice")
                    Text("File").tag("file")
                    Text("Reaction candidate").tag("reaction")
                    Text("Reply candidate").tag("reply")
                    Text("Service candidate").tag("service")
                    Text("Unsupported").tag("unsupported")
                }
                Picker("Attachments", selection: $vm.attachments) {
                    Text("All").tag("all")
                    Text("Has attachments").tag("has")
                    Text("No attachments").tag("none")
                    Text("Image").tag("image")
                    Text("Audio/voice").tag("audio")
                    Text("Unsupported type").tag("unsupported")
                }
            }

            // Row 3: chat + group-by + limit
            HStack(spacing: 12) {
                Picker("Chat", selection: $vm.chatGuid) {
                    Text("All chats").tag("")
                    ForEach(chatOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
                Picker("Group by", selection: $vm.groupBy) {
                    Text("Flat").tag("flat")
                    Text("Sender").tag("sender")
                    Text("Chat").tag("chat")
                    Text("Type").tag("type")
                    Text("Unsupported reason").tag("unsupported")
                }
                Picker("", selection: $vm.limit) {
                    ForEach(limits, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
        // Re-query immediately on discrete picker changes (search uses Submit/Apply).
        .onChange(of: vm.senderMode) { _ in Task { await vm.reload() } }
        .onChange(of: vm.direction) { _ in Task { await vm.reload() } }
        .onChange(of: vm.type) { _ in Task { await vm.reload() } }
        .onChange(of: vm.attachments) { _ in Task { await vm.reload() } }
        .onChange(of: vm.chatGuid) { _ in Task { await vm.reload() } }
        .onChange(of: vm.groupBy) { _ in Task { await vm.reload() } }
        .onChange(of: vm.limit) { _ in Task { await vm.reload() } }
        .onChange(of: vm.specificSender) { _ in Task { await vm.reload() } }
    }

    // Build a chat option list from whatever chats appear in the loaded model.
    @EnvironmentObject var model: AppModel
    private var chatOptions: [(String, String)] {
        var seen = Set<String>()
        var out: [(String, String)] = []
        for m in vm.messages {
            guard let g = m.chatGuid, !g.isEmpty, !seen.contains(g) else { continue }
            seen.insert(g)
            out.append((g, m.chatLabel))
        }
        return out.sorted { $0.1 < $1.1 }
    }
}

// MARK: - Group summary

private struct GroupSummaryCard: View {
    @ObservedObject var vm: MessageInspectorModel

    var body: some View {
        SectionCard(title: L10n.localized( "Groups (\(vm.groups.count))")) {
            ForEach(Array(vm.groups.enumerated()), id: \.element.id) { index, g in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(g.label).fontWeight(.medium).lineLimit(1)
                        Text(subtitle(g)).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(g.count)").font(.callout).monospacedDigit().fontWeight(.semibold)
                    if g.unsupportedCount > 0 {
                        Text("· \(g.unsupportedCount) unsupported")
                            .font(.caption2).foregroundStyle(.orange)
                    }
                }
                .padding(.vertical, 2)
                if index < vm.groups.count - 1 {
                    Divider()
                }
            }
        }
    }

    private func subtitle(_ g: DebugGroup) -> String {
        var parts: [String] = []
        if g.attachmentCount > 0 { parts.append("\(g.attachmentCount) attachments") }
        if let ts = g.latestTimestamp { parts.append("latest \(relativeTime(ts))") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Results

private struct ResultsCard: View {
    @ObservedObject var vm: MessageInspectorModel
    @Binding var selected: DebugMessage?

    var body: some View {
        SectionCard(title: L10n.localized( "Messages (\(vm.messages.count))")) {
            if vm.messages.isEmpty {
                Text(vm.loading ? L10n.localized( "Loading…") : L10n.localized( "No messages match the current filters."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(vm.messages) { msg in
                    Button { selected = msg } label: {
                        MessageInspectorRow(message: msg)
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
                Text("Click a row to open the debug detail and copy redacted JSON.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

private struct MessageInspectorRow: View {
    let message: DebugMessage

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: message.isFromMe ? "arrow.up.right" : "arrow.down.left")
                .foregroundStyle(.secondary).font(.caption)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(message.senderLabel).font(.callout).fontWeight(.medium).lineLimit(1)
                    Text("· \(message.chatLabel)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if let ts = message.dateCreated {
                        Text(relativeTime(ts)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Text(message.safePreview)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                HStack(spacing: 4) {
                    TypeBadges(message: message)
                    if message.cacheHasAttachments && message.attachments.isEmpty {
                        Badge(text: "no attachment rows", color: .orange)
                    }
                }
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

private struct TypeBadges: View {
    let message: DebugMessage

    var body: some View {
        let (text, color) = badge(for: message.kind)
        HStack(spacing: 4) {
            Badge(text: text, color: color)
            if message.payloadDataPresent { Badge(text: "payload", color: .purple) }
            if message.balloonBundleId != nil { Badge(text: "interactive", color: .purple) }
        }
    }

    private func badge(for kind: String) -> (String, Color) {
        switch kind {
        case "text": return ("text", .secondary)
        case "image": return ("image", .blue)
        case "video": return ("video", .blue)
        case "audio": return ("audio", .teal)
        case "voice": return ("voice", .teal)
        case "file": return ("file", .gray)
        case "reaction_candidate": return ("reaction?", .pink)
        case "reply_candidate": return ("reply?", .indigo)
        case "service_candidate": return ("service?", .orange)
        case "unsupported_candidate": return ("unsupported", .red)
        default: return (kind, .secondary)
        }
    }
}

struct Badge: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

// MARK: - Detail sheet

private struct MessageDetailSheet: View {
    let message: DebugMessage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Message Debug").font(.headline)
                Spacer()
                Button {
                    copyToPasteboard(message.clientFixtureJSON)
                } label: { Label("Copy client fixture", systemImage: "ladybug") }
                Button {
                    copyToPasteboard(debugJSON)
                } label: { Label("Copy Debug JSON", systemImage: "doc.on.doc") }
                Button("Close") { dismiss() }
            }
            .padding(16)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Badge(text: message.kind, color: message.kind == "unsupported_candidate" ? .red : .secondary)
                    if !message.candidates.isEmpty {
                        Text("candidates: \(message.candidates.joined(separator: ", "))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }

                    group("Rendering recommendation") {
                        kv("Recommendation", message.renderingRecommendation)
                        if message.isReactionRow {
                            kv("Reaction target", message.reactionTargetGuid ?? "—")
                        }
                        if message.isReplyRow {
                            kv("Reply target", message.threadOriginatorGuid ?? "—")
                        }
                        if let eff = message.effectLabelText {
                            kv("Effect", "Sent with \(eff)")
                        }
                        if message.isRetractedRow { kv("Unsent", "yes") }
                        if message.isEdited == true { kv("Edited", "yes") }
                    }

                    group("Identity") {
                        kv("GUID", message.guid)
                        kv("ROWID", "\(message.rowid)")
                        kv("Chat GUID", message.chatGuid ?? "—")
                        kv("Chat identifier", message.chatIdentifier ?? "—")
                        kv("Chat display name", message.chatDisplayName ?? "—")
                        kv("Handle / sender", message.handleId ?? "—")
                        kv("Is from me", message.isFromMe ? "yes" : "no")
                        kv("Service", message.service ?? "—")
                        if let acc = message.account { kv("Account", acc) }
                    }

                    group("Text") {
                        kv("Length", "\(message.textLength)")
                        kv("Sanitized preview", message.safePreview)
                        kv("Raw text", message.text ?? "—", mono: true)
                        kv("Has attributedBody", message.hasAttributedBody ? "yes" : "no")
                        if let s = message.subject { kv("Subject", s) }
                    }

                    group("Dates (Unix ms)") {
                        kv("Created", message.dateCreated.map { "\($0)" } ?? "—")
                        kv("Delivered", message.dateDelivered.map { "\($0)" } ?? "—")
                        kv("Read", message.dateRead.map { "\($0)" } ?? "—")
                    }

                    group("iMessage compatibility fields") {
                        kv("associatedMessageType", message.associatedMessageType.map { "\($0)" } ?? "—")
                        kv("associatedMessageGuid", message.associatedMessageGuid ?? "—")
                        kv("threadOriginatorGuid", message.threadOriginatorGuid ?? "—")
                        kv("dateRetracted", message.dateRetracted.map { "\($0)" } ?? "—")
                        kv("dateEdited", message.dateEdited.map { "\($0)" } ?? "—")
                        kv("itemType", message.itemType.map { "\($0)" } ?? "—")
                        kv("groupActionType", message.groupActionType.map { "\($0)" } ?? "—")
                        kv("groupTitle", message.groupTitle ?? "—")
                        kv("balloonBundleId", message.balloonBundleId ?? "—")
                        kv("expressiveSendStyleId", message.expressiveSendStyleId ?? "—")
                        kv("payloadData present", message.payloadDataPresent ? "yes" : "no")
                        kv("error", message.error.map { "\($0)" } ?? "—")
                    }

                    if !message.attachments.isEmpty {
                        group("Attachments (\(message.attachments.count))") {
                            ForEach(message.attachments) { a in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.displayName).fontWeight(.medium).font(.caption)
                                    kv("GUID", a.guid)
                                    kv("MIME / UTI", "\(a.mimeType ?? "—") / \(a.uti ?? "—")")
                                    kv("Transfer name", a.transferName ?? "—")
                                    kv("Kind", a.attachmentKind)
                                    kv("Voice message", a.isVoiceMessage ? "yes" : "no")
                                    kv("Total bytes", "\(a.totalBytes)")
                                    kv("Download URL present", a.hasDownloadUrl ? "yes" : "no")
                                }
                                .padding(.vertical, 3)
                                Divider()
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 520, height: 640)
    }

    @ViewBuilder private func group(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).fontWeight(.semibold)
            content()
        }
    }

    private func kv(_ k: String, _ v: String, mono: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(k).font(.caption2).foregroundStyle(.secondary)
                .frame(width: 170, alignment: .leading)
            Text(v)
                .font(mono ? .system(.caption2, design: .monospaced) : .caption)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Pretty-printed, redaction-safe debug JSON for this message. The server
    /// payload already omits the token, local paths, and tokenized URLs; this
    /// re-encodes the decoded message so the copied text matches what is shown.
    private var debugJSON: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(message),
              let s = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return s
    }
}

// MARK: - Shared

/// Compact relative time for inspector rows/groups.
func relativeTime(_ unixMs: Int64) -> String {
    let date = Date(timeIntervalSince1970: TimeInterval(unixMs) / 1000)
    let diff = Date().timeIntervalSince(date)
    if diff < 60 { return "now" }
    if diff < 3600 { return "\(Int(diff / 60))m" }
    if diff < 86400 { return "\(Int(diff / 3600))h" }
    let fmt = DateFormatter()
    fmt.dateFormat = "MMM d"
    return fmt.string(from: date)
}

// MARK: - Test contact (offline loopback) debug card

/// A two-way scratchpad for the offline test contact, pinned at the top of the
/// Debug page. Type here → the message pushes to the phone like a received
/// iMessage; the phone's replies (looped back, never sent) show up here. The
/// conversation resets to empty on each server start.
struct TestContactDebugCard: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var vm = TestContactDebugModel()
    @State private var draft = ""
    @State private var sending = false

    var body: some View {
        SectionCard(title: "") {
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
        .task { await vm.autoRefresh(model) }
    }

    private var conversation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if vm.messages.isEmpty {
                    Text("No messages yet. Say hello 👋")
                        .font(.caption).foregroundStyle(.secondary)
                }
                // Oldest first (the API returns newest-first).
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
            Button(sending ? L10n.localized( "Sending…") : L10n.localized( "Send"), action: submit)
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
            await MainActor.run {
                if ok {
                    draft = ""
                }
                sending = false
            }
        }
    }
}

private struct TestContactBubble: View {
    let message: RecentMessage

    // Relay perspective: isFromMe == the phone user sent it. In this card the Mac
    // operator plays the test contact, so the test contact's messages (!isFromMe)
    // sit on the right and the phone's on the left.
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
final class TestContactDebugModel: ObservableObject {
    @Published private(set) var available = false
    @Published private(set) var messages: [RecentMessage] = []
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var statusText = ""

    private var chatGuid = ""
    private weak var model: AppModel?

    func autoRefresh(_ model: AppModel) async {
        self.model = model
        while !Task.isCancelled {
            await reload()
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    private func client() -> APIClient? {
        guard let base = model?.baseURL else { return nil }
        return APIClient(baseURL: base, token: model?.token ?? "")
    }

    func reload() async {
        guard let client = client() else { statusText = L10n.localized( "Start the server first."); return }
        do {
            let info = try await client.testContactInfo()
            available = info.enabled
            chatGuid = info.chatGuid ?? ""
            if available, !chatGuid.isEmpty {
                messages = try await client.chatMessages(guid: chatGuid)
                error = nil
            }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }

    func send(_ text: String, _ model: AppModel) async -> Bool {
        guard let client = client() else { return false }
        busy = true; defer { busy = false }
        do {
            try await client.sendTestInbound(text)
            await reload()
            return true
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return false
        }
    }

    func setEnabled(_ enabled: Bool, _ model: AppModel) async {
        guard let client = client() else { return }
        busy = true; defer { busy = false }
        UserDefaults.standard.set(enabled, forKey: "debug.testContactEnabled")
        do {
            let info = try await client.setTestContact(enabled: enabled)
            available = info.enabled
            chatGuid = info.chatGuid ?? ""
            await reload()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }
}

// MARK: - Debug Sync Options (migrated from Sync Control)

private struct DebugSyncOptionsCard: View {
    @ObservedObject var store: SyncControlStore
    let model: AppModel
    @State private var saveError: String?

    var body: some View {
        SectionCard(title: "") {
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

// MARK: - Database Maintenance (Developer Tools)

private struct DatabaseMaintenanceCard: View {
    @EnvironmentObject var model: AppModel
    var onRebuilt: () -> Void
    @State private var confirmRebuild = false
    @State private var rebuilding = false
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        SectionCard(title: "") {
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
        guard let base = model.baseURL, !rebuilding else { return }
        let client = APIClient(baseURL: base, token: model.token)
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

// MARK: - Server Alerts Test (Developer Tools)

private struct ServerAlertsDebugCard: View {
    @State private var sending = false
    @State private var statusText: String?
    @State private var statusIsError = false
    @State private var showOpenSettings = false

    var body: some View {
        SectionCard(title: "") {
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
