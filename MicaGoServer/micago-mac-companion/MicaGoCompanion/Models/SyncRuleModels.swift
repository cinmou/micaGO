import Foundation

// Codable mirrors of the sync-control API.

enum RuleTargetKind: String, Codable, Hashable, ExpressibleByStringLiteral {
    case chat
    case handle

    init(stringLiteral value: String) {
        self = RuleTargetKind(rawValue: value) ?? .chat
    }
}

enum SyncMode: String, Codable, Hashable {
    case allow
    case block
    case inherit

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SyncMode(rawValue: raw) ?? .inherit
    }
}

enum PushMode: String, Codable, Hashable {
    case enabled
    case muted
    case inherit

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PushMode(rawValue: raw) ?? .inherit
    }
}

enum DefaultSyncPolicy: String, Codable, Hashable {
    case allowAll = "allow_all"
    case blockAll = "block_all"

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = raw == Self.blockAll.rawValue ? .blockAll : .allowAll
    }
}

enum DefaultPushPolicy: String, Codable, Hashable {
    case enabled
    case muted

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = raw == Self.muted.rawValue ? .muted : .enabled
    }
}

struct SyncRule: Codable, Identifiable, Hashable {
    var targetKind: RuleTargetKind
    var targetValue: String
    var syncMode: SyncMode
    var pushMode: PushMode
    var createdAt: Int64
    var updatedAt: Int64

    var id: String { "\(targetKind.rawValue):\(targetValue)" }
}

struct SyncRulesResponse: Codable, Equatable {
    var defaultSyncPolicy: DefaultSyncPolicy
    var defaultPushPolicy: DefaultPushPolicy
    var rules: [SyncRule]
}

struct SyncSettings: Codable, Equatable {
    var backfillMode: String
    var recentMessagesPerChat: Int
    var includeIMessage: Bool
    var includeSMS: Bool
    var includeRCS: Bool
    var includeUnknown: Bool
    var includeDebugInNormal: Bool
    var allowSmsSend: Bool

    static let defaults = SyncSettings(
        backfillMode: "hybrid",
        recentMessagesPerChat: 200,
        includeIMessage: true,
        includeSMS: true,
        includeRCS: true,
        includeUnknown: false,
        includeDebugInNormal: false,
        allowSmsSend: false
    )
}

extension SyncSettings {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        backfillMode = try c.decode(String.self, forKey: .backfillMode)
        recentMessagesPerChat = try c.decode(Int.self, forKey: .recentMessagesPerChat)
        includeIMessage = try c.decode(Bool.self, forKey: .includeIMessage)
        includeSMS = try c.decode(Bool.self, forKey: .includeSMS)
        includeRCS = try c.decode(Bool.self, forKey: .includeRCS)
        includeUnknown = try c.decode(Bool.self, forKey: .includeUnknown)
        includeDebugInNormal = try c.decode(Bool.self, forKey: .includeDebugInNormal)
        allowSmsSend = try c.decodeIfPresent(Bool.self, forKey: .allowSmsSend) ?? false
    }
}

struct SyncSettingsResponse: Codable {
    var settings: SyncSettings
    var diagnostics: SyncDiagnostics?
}

/// Conversation rows used by the offline test-contact panel.
struct RecentMessagesResponse: Codable {
    var data: [RecentMessage]
}

struct RecentMessage: Codable, Identifiable, Equatable {
    var guid: String
    var text: String?
    var isFromMe: Bool
    var id: String { guid }
}

// GET /api/chats -> { data: [ChatSummary], meta: {...} }
struct ChatListResponse: Codable {
    var data: [ChatSummary]
}

struct ChatSummary: Codable, Identifiable, Equatable {
    var guid: String
    var chatIdentifier: String?
    var displayName: String?

    var id: String { guid }

    var label: String {
        if let d = displayName, !d.isEmpty { return d }
        if let c = chatIdentifier, !c.isEmpty { return c }
        return guid
    }
}
