import Foundation

// Codable mirrors of the server's GET /api/server/status payload.

enum PairingState: String, Codable, Equatable {
    case idle
    case active
    case used
    case expired
    case invalidated
}

enum PermissionState: String, Codable, Equatable {
    case ok
    case denied
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PermissionState(rawValue: raw) ?? .unknown
    }
}

enum MessageActionState: String, Codable, Equatable {
    case missing
    case notRunnable = "not_runnable"
    case unsupportedSelectors = "unsupported_selectors"
    case ready
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MessageActionState(rawValue: raw) ?? .unknown
    }
}

struct ServerStatus: Codable, Equatable {
    var ok: Bool
    var version: String
    var uptimeSeconds: Int64
    var address: AddressStatus
    var store: String
    var auth: AuthStatus
    var sync: SyncStatus
    var notifications: NotificationStatus
    var devices: DevicesStatus
    var permissions: PermissionStatus
    var capabilities: ServerCapabilities?
    var messageActions: MessageActionsStatus?
    var backend: BackendStatus?

    func equalsIgnoringUptime(_ other: ServerStatus?) -> Bool {
        guard var other else { return false }
        other.uptimeSeconds = uptimeSeconds
        return self == other
    }
}

struct MessageActionsStatus: Codable, Equatable {
    var available: Bool
    var state: MessageActionState?
    var edit: Bool
    var retract: Bool
    var delete: Bool
    var helper: String?
    var reason: String?
    var minimumMacOS: String?
    var platformSupported: Bool?
    var platformWarning: String?
}

struct BackendStatus: Codable, Equatable {
    var version: String
    var commit: String
    var buildTime: String
    var goVersion: String
    var osArch: String
    var executablePath: String
    var configPath: String
    var relayDbPath: String
    var chatDbPath: String
    var chatDbOpenOptions: String
    var chatDbImmutable: Bool
}

struct SyncSettingsStatus: Codable, Equatable {
    var backfillMode: String
    var recentMessagesPerChat: Int
    var includeIMessage: Bool
    var includeSMS: Bool
    var includeRCS: Bool
    var includeUnknown: Bool
    var includeDebugInNormal: Bool
}

struct ServerCapabilities: Codable, Equatable {
    var schema: SchemaCapabilities
}

struct SchemaCapabilities: Codable, Equatable {
    var editedMessages: Bool
    var unsentMessages: Bool
    var readStatus: Bool
    var deliveredStatus: Bool
    var sendError: Bool
    var groupActions: Bool
    var attachmentMetadata: Bool
}

struct AddressStatus: Codable, Equatable {
    var listen: String
    var baseUrl: String
    var lan: [String]
}

struct AuthStatus: Codable, Equatable {
    var enabled: Bool
}

struct SyncStatus: Codable, Equatable {
    var diagnostics: SyncDiagnostics?
    var settings: SyncSettingsStatus?
}

struct SyncNowResponse: Codable {
    var ok: Bool
    var diagnostics: SyncDiagnostics
}

struct SyncDiagnostics: Codable, Equatable {
    var lastStartedAt: Int64?
    var lastCompletedAt: Int64?
    var lastDurationMillis: Int64?
    var lastTriggerReason: String?
    var lastInsertedMessages: Int?
    var lastSyncedMessages: Int?
    var lastRowsScanned: Int?
    var lastRenderableRows: Int?
    var lastHiddenDebugRows: Int?
    var lastPerChatLimit: Int?
    var lastBackfillMode: String?
    var lastUpdatePassCount: Int?
    var lastUnsentCount: Int?
    var lastScannedMessageRowId: Int64?
    var lastChatDbMtime: Int64?
    var lastWalMtime: Int64?
    var lastShmMtime: Int64?
    var lastSyncError: String?
    var pendingSendsCount: Int?
    var pendingTriggerCount: Int?
    var lockRetryCount: Int?
    var lateMatchedSendsCount: Int?
    var lastEmittedEventType: String?
    var lastEmittedChatGuid: String?

    static func latest(live: SyncDiagnostics?, manual: SyncDiagnostics?) -> SyncDiagnostics? {
        guard let live else { return manual }
        guard let manual else { return live }
        return (manual.lastCompletedAt ?? 0) > (live.lastCompletedAt ?? 0) ? manual : live
    }
}

struct NotificationStatus: Codable, Equatable {
    var enabled: Bool
    var provider: String
    var preview: String
    var implemented: [String]
    var fcmServiceAccountConfigured: Bool?
    var fcmClientConfigured: Bool?
    var fcmEnabled: Bool?
    var fcmProjectId: String?
    var publicUrlSync: Bool?
    var unifiedPushAvailable: Bool?
    var unifiedPushVapidPublicKey: String?
}

struct DevicesStatus: Codable, Equatable {
    var count: Int
}

struct ActiveConnectionListResponse: Codable {
    var data: [ActiveConnectionInfo]
}

struct ActiveConnectionInfo: Codable, Identifiable, Equatable {
    var id: String
    var clientName: String?
    var clientType: String?
    var platform: String?
    var appVersion: String?
    var remoteAddress: String?
    var connectedAt: Int64
    var lastSeenAt: Int64

    var displayTitle: String {
        let name = clientName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { return name }
        let platformLabel = platform?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !platformLabel.isEmpty { return platformLabel.capitalized }
        return "micaGO Client"
    }

    var subtitle: String {
        var parts: [String] = []
        if let platform, !platform.isEmpty { parts.append(platform) }
        if let appVersion, !appVersion.isEmpty { parts.append("micaGO \(appVersion)") }
        if let remoteAddress, !remoteAddress.isEmpty { parts.append(remoteAddress) }
        return parts.isEmpty ? "Active WebSocket session" : parts.joined(separator: " · ")
    }

    var connectedLabel: String {
        Self.relativeTime(connectedAt)
    }

    var lastSeenLabel: String {
        Self.relativeTime(lastSeenAt)
    }

    private static let shortRelativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    private static func relativeTime(_ millis: Int64) -> String {
        guard millis > 0 else { return "unknown" }
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
        return shortRelativeFormatter.localizedString(for: date, relativeTo: Date())
    }
}

struct PermissionStatus: Codable, Equatable {
    var fullDiskAccess: PermissionCheck
    var attachments: PermissionCheck
    var automation: PermissionCheck
}

struct PermissionCheck: Codable, Equatable {
    var status: PermissionState
    var detail: String?
}

struct ServerStatsResponse: Codable, Equatable {
    var days: Int
    var todayCount: Int
    var periodTotal: Int
    var incomingCount: Int
    var outgoingCount: Int
    var activeChats: Int
    var daily: [DailyMessageStat]
    var topContacts: [TopContactStat]
}

struct DailyMessageStat: Codable, Equatable, Identifiable {
    var date: String
    var incoming: Int
    var outgoing: Int

    var id: String { date }
    var total: Int { incoming + outgoing }
}

struct TopContactStat: Codable, Equatable, Identifiable {
    var chatGuid: String
    var displayName: String
    var identifier: String
    var isGroup: Bool
    var messageCount: Int
    var incomingCount: Int
    var outgoingCount: Int
    var lastMessageAt: Int64

    var id: String { chatGuid }
}

struct DeviceListResponse: Codable {
    var data: [DeviceInfo]
}

struct DeviceSingleResponse: Codable {
    var data: DeviceInfo
}

struct DeviceInfo: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var platform: String
    var clientType: String
    var appVersion: String?
    var mode: String?
    var pushProvider: String
    var pushEnabled: Bool
    var pushEndpointHost: String?
    var background: Bool?
    var connected: Bool?
    var lastSeenAt: Int64?
    var createdAt: Int64
    var updatedAt: Int64

    var platformAssetName: String? {
        switch platform.lowercased() {
        case "android": return "platform-android"
        case "linux": return "platform-linux"
        case "windows": return "platform-windows"
        case "ios": return "platform-ios"
        case "harmonyos": return "platform-harmonyos"
        case "web":
            let m = (mode ?? "").lowercased()
            let n = name.lowercased()
            if m == "web-firefox" || n.contains("firefox") {
                return "platform-firefox"
            }
            if m == "web-safari" || n.contains("safari") {
                return "platform-safari"
            }
            if m == "web-chromium" || n.contains("chrome") || n.contains("chromium") || n.contains("edge") || n.contains("opera") || n.contains("brave") || n.contains("arc") {
                return "platform-chromium"
            }
            return nil
        default: return nil
        }
    }

    var platformSymbol: String {
        switch platform.lowercased() {
        case "ios": return "iphone"
        case "web":
            let m = (mode ?? "").lowercased()
            let n = name.lowercased()
            if m == "web-safari" || n.contains("safari") {
                return "safari"
            }
            return "globe"
        default: return "laptopcomputer"
        }
    }

    var versionLabel: String? {
        guard let raw = appVersion?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw.hasPrefix("v") ? raw : "v\(raw)"
    }

    /// Concise push status for paired-device and notification status rows.
    var compactPushLabel: String {
        if pushProvider == "none" || pushProvider.isEmpty {
            return L10n.tr("devices.push.none")
        }
        guard pushEnabled else { return L10n.tr("devices.push.off") }
        switch pushProvider.lowercased() {
        case "unifiedpush":
            if let host = pushEndpointHost, !host.isEmpty {
                if host == "fcm.googleapis.com" {
                    return "Google Play Web Push"
                }
                return "UnifiedPush (\(host))"
            }
            return "UnifiedPush"
        case "fcm":
            return L10n.tr("devices.push.selfHostedFcm")
        default:
            return pushProvider
        }
    }

    var showsPushStatus: Bool {
        let p = platform.lowercased()
        if p == "web" || p.contains("win") || p.contains("linux") || p.contains("mac") || p.contains("darwin") {
            return pushEnabled && !pushProvider.isEmpty && pushProvider != "none"
        }
        return true
    }

    var compactMetaLine: String {
        var parts: [String] = []
        if let v = versionLabel {
            parts.append(v)
        }
        if showsPushStatus {
            parts.append("\(L10n.tr("devices.push.prefix")): \(compactPushLabel)")
        }
        return parts.joined(separator: " · ")
    }

    var isConnected: Bool { connected ?? false }
    var awaitingRegistration: Bool { platform == "unknown" && lastSeenAt == nil && !isConnected }

    private static let abbreviatedRelativeFormatter: RelativeDateTimeFormatter = {
        let fmt = RelativeDateTimeFormatter()
        fmt.unitsStyle = .abbreviated
        return fmt
    }()

    var lastConnectedLabel: String {
        guard let ms = lastSeenAt else { return "never" }
        let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
        return Self.abbreviatedRelativeFormatter.localizedString(for: date, relativeTo: Date())
    }
}
