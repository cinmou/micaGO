import Foundation

// Codable mirrors of the server's GET /api/server/status payload.
// See docs/reference/api.md and docs/platforms/macos.md.

struct ServerStatus: Codable {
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
    // Added by v0.11.x schema probing. Optional so older servers still decode.
    var capabilities: ServerCapabilities?
    // C26: IMCore helper status for the advanced iMessage actions (edit/unsend/
    // delete). Optional so pre-C26 servers still decode (absence → unavailable).
    var messageActions: MessageActionsStatus?
    // Optional build details; absence leaves binary freshness unverified.
    var backend: BackendStatus?
}

/// C26: whether the bundled IMCore helper that performs edit / unsend / delete is
/// present and runnable. `available` is the gate; `reason` explains a missing or
/// failing helper. Mirrors the server's `messageActions` status block.
struct MessageActionsStatus: Codable {
    var available: Bool
    /// missing | not_runnable | unsupported_selectors | ready. Optional so a
    /// pre-C28 server (no `state`) still decodes.
    var state: String?
    var edit: Bool
    var retract: Bool
    var delete: Bool
    var helper: String?
    var reason: String?
    var minimumMacOS: String?
    var platformSupported: Bool?
    var platformWarning: String?
}

/// C17: identity of the running backend binary, from /api/server/status.
struct BackendStatus: Codable {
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

/// C17: live sync settings echoed by the server (backfill mode, service scope).
struct SyncSettingsStatus: Codable {
    var backfillMode: String
    var recentMessagesPerChat: Int
    var includeIMessage: Bool
    var includeSMS: Bool
    var includeRCS: Bool
    var includeUnknown: Bool
    var includeDebugInNormal: Bool
}

struct ServerCapabilities: Codable {
    var schema: SchemaCapabilities
}

struct SchemaCapabilities: Codable {
    var editedMessages: Bool
    var unsentMessages: Bool
    var readStatus: Bool
    var deliveredStatus: Bool
    var sendError: Bool
    var groupActions: Bool
    var attachmentMetadata: Bool
}

struct AddressStatus: Codable {
    var listen: String
    var baseUrl: String
    var lan: [String]
}

struct AuthStatus: Codable {
    var enabled: Bool
}

struct SyncStatus: Codable {
    // C11 live sync monitor. Optional so older servers still decode.
    var diagnostics: SyncDiagnostics?
    // C17: settings the running backend actually loaded.
    var settings: SyncSettingsStatus?
}

/// Envelope for POST /api/sync/now (`{ok, diagnostics}`).
struct SyncNowResponse: Codable {
    var ok: Bool
    var diagnostics: SyncDiagnostics
}

/// C11 live-sync diagnostics surfaced by GET /api/server/status (and the
/// POST /api/sync/now response). No tokens or full message text.
struct SyncDiagnostics: Codable {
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

struct NotificationStatus: Codable {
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

struct DevicesStatus: Codable {
    var count: Int
}

// GET /api/server/connections -> { "data": [ActiveConnectionInfo] }
struct ActiveConnectionListResponse: Codable {
    var data: [ActiveConnectionInfo]
}

struct ActiveConnectionInfo: Codable, Identifiable {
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
        // The client runtime ("flutter") isn't useful to the user — omit it.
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

    private static func relativeTime(_ millis: Int64) -> String {
        guard millis > 0 else { return "unknown" }
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

struct PermissionStatus: Codable {
    var fullDiskAccess: PermissionCheck
    var attachments: PermissionCheck
    var automation: PermissionCheck
}

struct PermissionCheck: Codable {
    var status: String   // "ok" | "denied" | "unknown"
    var detail: String?
}

// GET /api/server/stats?days=7 -> ServerStatsResponse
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

// GET /api/devices -> { "data": [DeviceInfo] }
struct DeviceListResponse: Codable {
    var data: [DeviceInfo]
}

struct DeviceSingleResponse: Codable {
    var data: DeviceInfo
}

struct DeviceInfo: Codable, Identifiable {
    var id: String
    var name: String
    var platform: String
    var clientType: String
    var appVersion: String?
    var mode: String?
    var pushProvider: String
    var pushEnabled: Bool
    /// UnifiedPush distributor host (e.g. ntfy.example.com, fcm.googleapis.com).
    var pushEndpointHost: String?
    var background: Bool?
    var connected: Bool?
    var lastSeenAt: Int64?
    var createdAt: Int64
    var updatedAt: Int64

    /// "{name} - micaGO {version}" — the card's main line (C21u).
    var displayTitle: String {
        if let v = appVersion, !v.isEmpty {
            return "\(name) - micaGO \(v)"
        }
        return name
    }

    /// "LAN" / "LAN + Public" for the secondary line.
    var modeLabel: String {
        switch mode {
        case "lan_public": return "LAN + Public"
        default: return "LAN"
        }
    }

    /// Push capability, shown plainly when not configured (C21u/C22).
    var pushLabel: String {
        if pushProvider == "none" || pushProvider.isEmpty {
            return "not configured"
        }
        guard pushEnabled else { return "disabled" }
        if pushProvider == "unifiedpush", let host = pushEndpointHost, !host.isEmpty {
            return "enabled (UnifiedPush via \(host))"
        }
        return "enabled (\(pushProvider))"
    }

    /// Background (FCM wake) capability for the secondary line (C22).
    var backgroundLabel: String {
        (background ?? false) ? "enabled" : "disabled"
    }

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

    /// Concise push status for the paired-device row (no mode/background noise).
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

    /// Desktop clients (Windows / Linux / macOS) receive live notifications over
    /// WebSocket rather than mobile push, so omit "Push: Not configured" unless
    /// a push provider was actually registered.
    var showsPushStatus: Bool {
        let p = platform.lowercased()
        if p == "web" || p.contains("win") || p.contains("linux") || p.contains("mac") || p.contains("darwin") {
            return pushEnabled && !pushProvider.isEmpty && pushProvider != "none"
        }
        return true
    }

    /// Secondary metadata line: version + push (when applicable).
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

    /// Human "last connected" string from `lastSeenAt`.
    var lastConnectedLabel: String {
        guard let ms = lastSeenAt else { return "never" }
        let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
        let fmt = RelativeDateTimeFormatter()
        fmt.unitsStyle = .abbreviated
        return fmt.localizedString(for: date, relativeTo: Date())
    }
}
