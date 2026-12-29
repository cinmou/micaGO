import SwiftUI

// MARK: - Message Inspector (debug)

/// Read-only inspection section backed by GET /api/debug/recent-messages.
struct MessageInspectorSection: View {
    @ObservedObject var vm: MessageInspectorModel
    @Binding var selected: DebugMessage?

    var body: some View {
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
    @Published var chatGuid = ""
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
            case .all: return L10n.localized("All senders")
            case .fromMe: return L10n.localized("From me")
            case .unknown: return L10n.localized("Unknown sender")
            case .specific: return L10n.localized("Specific handle")
            }
        }
    }

    private weak var model: AppModel?
    private var reloadGeneration: UInt64 = 0
    private var activeReloadTask: Task<Void, Never>?

    func autoRefresh(_ model: AppModel) async {
        self.model = model
        while !Task.isCancelled {
            await reload()
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
        activeReloadTask?.cancel()
        activeReloadTask = nil
    }

    func triggerReload() {
        activeReloadTask?.cancel()
        reloadGeneration &+= 1
        let gen = reloadGeneration
        activeReloadTask = Task { [weak self] in
            await self?.performReload(generation: gen)
        }
    }

    func reload() async {
        activeReloadTask?.cancel()
        reloadGeneration &+= 1
        let gen = reloadGeneration
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.performReload(generation: gen)
        }
        activeReloadTask = task
        await task.value
    }

    private func performReload(generation: UInt64) async {
        guard let client = model?.apiClient else {
            if generation == reloadGeneration {
                error = L10n.localized("Server is not reachable. Start the server first.")
                loading = false
            }
            return
        }

        loading = true
        let currentQuery = query
        let currentChatGuid = chatGuid
        let currentSenderMode = senderMode
        let currentSpecificSender = specificSender
        let currentType = type
        let currentAttachments = attachments
        let currentGroupBy = groupBy
        let currentLimit = limit

        var dir = direction
        var senderParam = ""
        switch currentSenderMode {
        case .all: break
        case .fromMe: dir = "outgoing"
        case .specific: senderParam = currentSpecificSender
        case .unknown: break
        }

        do {
            var resp = try await client.debugRecentMessages(
                q: currentQuery,
                chatGuid: currentChatGuid,
                sender: senderParam,
                direction: dir,
                type: currentType,
                hasAttachments: currentAttachments,
                groupBy: currentGroupBy,
                limit: currentLimit
            )
            guard !Task.isCancelled, generation == reloadGeneration else { return }

            if currentSenderMode == .unknown {
                resp.data = resp.data.filter { !$0.isFromMe && ($0.handleId?.isEmpty ?? true) }
            }
            let nextGroups = resp.groups ?? []
            if messages != resp.data { messages = resp.data }
            if groups != nextGroups { groups = nextGroups }
            if error != nil { error = nil }
            loading = false
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            guard generation == reloadGeneration else { return }
            self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription
            messages = []
            groups = []
            loading = false
        }
    }

    var sendersInResults: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for m in messages where !m.isFromMe {
            if let h = m.handleId, !h.isEmpty, seen.insert(h).inserted {
                out.append(h)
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
        SectionCard {
            HStack(spacing: 8) {
                Text("Message Inspector")
                    .font(.title3).fontWeight(.semibold)
                Spacer()
                if vm.loading { ProgressView().controlSize(.small) }
                Button { vm.triggerReload() } label: {
                    Label("Apply", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
            }

            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search text, chat, sender, or attachment name", text: $vm.query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { vm.triggerReload() }
            }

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
        .onChange(of: vm.senderMode) { _ in vm.triggerReload() }
        .onChange(of: vm.direction) { _ in vm.triggerReload() }
        .onChange(of: vm.type) { _ in vm.triggerReload() }
        .onChange(of: vm.attachments) { _ in vm.triggerReload() }
        .onChange(of: vm.chatGuid) { _ in vm.triggerReload() }
        .onChange(of: vm.groupBy) { _ in vm.triggerReload() }
        .onChange(of: vm.limit) { _ in vm.triggerReload() }
        .onChange(of: vm.specificSender) { _ in vm.triggerReload() }
    }

    private var chatOptions: [(String, String)] {
        var seen = Set<String>()
        var out: [(String, String)] = []
        for m in vm.messages {
            guard let g = m.chatGuid, !g.isEmpty, seen.insert(g).inserted else { continue }
            out.append((g, m.chatLabel))
        }
        return out.sorted { $0.1 < $1.1 }
    }
}

// MARK: - Group summary

private struct GroupSummaryCard: View {
    @ObservedObject var vm: MessageInspectorModel

    var body: some View {
        SectionCard(title: L10n.localized("Groups (\(vm.groups.count))")) {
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
        if let ts = g.latestTimestamp { parts.append("latest \(AppDateFormatters.relativeShort(unixMs: ts))") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Results

private struct ResultsCard: View {
    @ObservedObject var vm: MessageInspectorModel
    @Binding var selected: DebugMessage?

    var body: some View {
        SectionCard(title: L10n.localized("Messages (\(vm.messages.count))")) {
            if vm.messages.isEmpty {
                Text(vm.loading ? L10n.localized("Loading…") : L10n.localized("No messages match the current filters."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(vm.messages) { msg in
                        Button { selected = msg } label: {
                            MessageInspectorRow(message: msg)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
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
                        Text(AppDateFormatters.relativeShort(unixMs: ts)).font(.caption2).foregroundStyle(.secondary)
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

// MARK: - Detail sheet

struct MessageDetailSheet: View {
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
