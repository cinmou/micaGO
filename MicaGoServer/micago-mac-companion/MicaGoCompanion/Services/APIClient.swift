import Foundation

/// 本机控制 API 客户端。
struct APIClient {
    var baseURL: URL
    var token: String
    var session: URLSession = Self.sharedSession

    private static let pathSegmentAllowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    private static func encodePathSegment(_ segment: String) -> String {
        if segment == "." { return "%2E" }
        if segment == ".." { return "%2E%2E" }
        return segment.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? segment
    }

    private func request(_ path: String, method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil) -> URLRequest {
        request(segments: path.split(separator: "/").map(String.init), method: method, query: query, body: body)
    }

    private func request(segments: [String], method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil) -> URLRequest {
        var url = baseURL
        if var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) {
            let basePath = comps.percentEncodedPath.hasSuffix("/")
                ? String(comps.percentEncodedPath.dropLast())
                : comps.percentEncodedPath
            let encoded = segments.map(Self.encodePathSegment).joined(separator: "/")
            comps.percentEncodedPath = encoded.isEmpty ? (basePath.isEmpty ? "/" : basePath) : "\(basePath)/\(encoded)"
            if !query.isEmpty {
                comps.queryItems = query
            }
            if let built = comps.url { url = built }
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        // 大型 relay.db 查询可能耗时数秒。
        req.timeoutInterval = 20
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return req
    }

    private func jsonRequest<Body: Encodable>(_ path: String, method: String, body: Body) throws -> URLRequest {
        request(path, method: method, body: try Self.encoder.encode(body))
    }

    private func jsonRequest<Body: Encodable>(segments: [String], method: String, body: Body) throws -> URLRequest {
        request(segments: segments, method: method, body: try Self.encoder.encode(body))
    }

    private static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    private func data(for request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? Self.decoder.decode(ErrorEnvelope.self, from: data))?.error.message
            throw APIError.status(http.statusCode, message: message)
        }
        return data
    }

    private func decode<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        try Self.decoder.decode(type, from: await data(for: request))
    }

    // MARK: - Request Payloads

    private struct CheckResponse: Decodable { let ok: Bool }

    private struct LANVisibilityPayload: Encodable {
        let hiddenBaseUrls: [String]
        let vpnOverrides: [String: Bool]?
    }

    private struct PublicURLPayload: Encodable {
        let publicBaseUrl: String
        let verifyTls: Bool
        let preferredPairingEndpoint: String
    }

    private struct SyncRulePayload: Encodable {
        let targetKind: RuleTargetKind
        let targetValue: String
        let syncMode: SyncMode
        let pushMode: PushMode
    }

    private struct SyncPolicyPayload: Encodable {
        let defaultSyncPolicy: DefaultSyncPolicy
        let defaultPushPolicy: DefaultPushPolicy
    }

    private struct NotificationsConfigPayload: Encodable {
        let enabled: Bool
        let provider: String
        let preview: String
        let fcmEnabled: Bool
        let fcmProjectId: String
        let serviceAccountPath: String
        let googleServicesPath: String
        let publicUrlSync: Bool
        let clearFirebaseConfig: Bool
    }

    private struct ContactCachePayload: Encodable {
        struct Entry: Encodable {
            let id: String
            let name: String
            let addresses: [String]
            let avatarHash: String?
        }
        let contacts: [Entry]
    }

    private struct ContactAvatarsPayload: Encodable {
        struct Entry: Encodable {
            let hash: String
            let mimeType: String
            let dataBase64: String
        }
        let avatars: [Entry]
    }

    private struct ContactSyncEnabledPayload: Encodable {
        let syncEnabled: Bool
    }

    private struct WebUIUpdatePayload: Encodable {
        let enabled: Bool?
        let password: String?
        let revokeSessions: Bool
    }

    private struct PairingCodePayload: Encodable {
        let pairingCode: String
    }

    private struct RenameDevicePayload: Encodable {
        let name: String
    }

    private struct TestContactTogglePayload: Encodable {
        let enabled: Bool
    }

    private struct TestInboundPayload: Encodable {
        let text: String
    }

    // MARK: - Auth & Status

    /// Preserve HTTP failures and transport errors so callers do not confuse an
    /// interrupted request or unavailable authorization service with HTTP 401.
    func checkAuth() async throws {
        let response = try await decode(request("api/auth/check", method: "POST"), as: CheckResponse.self)
        guard response.ok else { throw APIError.badResponse }
    }

    func status() async throws -> ServerStatus {
        try await decode(request("api/server/status"), as: ServerStatus.self)
    }

    func serverStats(days: Int = 7) async throws -> ServerStatsResponse {
        try await decode(
            request("api/server/stats", query: [URLQueryItem(name: "days", value: "\(days)")]),
            as: ServerStatsResponse.self
        )
    }

    func chatPreferences() async throws -> ChatPreferencesResponse {
        try await decode(request("api/chat-preferences"), as: ChatPreferencesResponse.self)
    }

    func patchChatPreferences(_ mutation: ChatPreferenceMutation) async throws -> ChatPreferencesResponse {
        let req = try jsonRequest("api/chat-preferences", method: "PATCH", body: mutation)
        return try await decode(req, as: ChatPreferencesResponse.self)
    }

    func devices() async throws -> [DeviceInfo] {
        try await decode(request("api/devices"), as: DeviceListResponse.self).data
    }

    func activeConnections() async throws -> [ActiveConnectionInfo] {
        try await decode(request("api/server/connections"), as: ActiveConnectionListResponse.self).data
    }

    /// 安装 helper 后刷新后端能力探测缓存。
    @discardableResult
    func refreshMessageActions() async throws -> MessageActionsStatus {
        try await decode(request("api/messages/actions/refresh", method: "POST"), as: MessageActionsStatus.self)
    }

    // MARK: - Connection endpoints

    func serverURLs() async throws -> ServerURLs {
        try await decode(request("api/server/urls"), as: ServerURLs.self)
    }

    func setLANVisibility(_ hiddenBaseURLs: Set<String>, vpnOverrides: [String: Bool]? = nil) async throws -> ServerURLs {
        let req = try jsonRequest(
            "api/server/lan-visibility",
            method: "PUT",
            body: LANVisibilityPayload(hiddenBaseUrls: hiddenBaseURLs.sorted(), vpnOverrides: vpnOverrides)
        )
        return try await decode(req, as: ServerURLs.self)
    }

    /// Sets (or clears, with an empty string) the optional public endpoint.
    @discardableResult
    func setPublicURL(_ publicBaseURL: String, verifyTLS: Bool, preferred: String) async throws -> ServerURLs {
        let req = try jsonRequest(
            "api/server/public-url",
            method: "POST",
            body: PublicURLPayload(
                publicBaseUrl: publicBaseURL,
                verifyTls: verifyTLS,
                preferredPairingEndpoint: preferred
            )
        )
        return try await decode(req, as: ServerURLs.self)
    }

    func checkPublicURL() async throws -> PublicURLCheckResult {
        try await decode(request("api/server/public-url/check", method: "POST"), as: PublicURLCheckResult.self)
    }

    // MARK: - Sync

    @discardableResult
    func runSyncNow() async throws -> SyncDiagnostics {
        try await decode(request("api/sync/now", method: "POST"), as: SyncNowResponse.self).diagnostics
    }

    func rebuildDatabase() async throws -> DatabaseRebuildResult {
        var req = request("api/server/database/rebuild", method: "POST")
        req.timeoutInterval = 120
        return try await decode(req, as: DatabaseRebuildResult.self)
    }

    func syncSettings() async throws -> SyncSettings {
        try await decode(request("api/sync/settings"), as: SyncSettings.self)
    }

    @discardableResult
    func putSyncSettings(_ settings: SyncSettings) async throws -> SyncSettingsResponse {
        let req = try jsonRequest("api/sync/settings", method: "PUT", body: settings)
        return try await decode(req, as: SyncSettingsResponse.self)
    }

    // MARK: - Sync control

    func syncRules() async throws -> SyncRulesResponse {
        try await decode(request("api/sync/rules"), as: SyncRulesResponse.self)
    }

    @discardableResult
    func putSyncRule(targetKind: RuleTargetKind, targetValue: String, syncMode: SyncMode, pushMode: PushMode) async throws -> SyncRulesResponse {
        let req = try jsonRequest(
            "api/sync/rules",
            method: "PUT",
            body: SyncRulePayload(
                targetKind: targetKind,
                targetValue: targetValue,
                syncMode: syncMode,
                pushMode: pushMode
            )
        )
        return try await decode(req, as: SyncRulesResponse.self)
    }

    @discardableResult
    func deleteSyncRule(targetKind: RuleTargetKind, targetValue: String) async throws -> SyncRulesResponse {
        try await decode(
            request(segments: ["api", "sync", "rules", targetKind.rawValue, targetValue], method: "DELETE"),
            as: SyncRulesResponse.self
        )
    }

    @discardableResult
    func setSyncPolicy(defaultSync: DefaultSyncPolicy, defaultPush: DefaultPushPolicy) async throws -> SyncRulesResponse {
        let req = try jsonRequest(
            "api/sync/policy",
            method: "PUT",
            body: SyncPolicyPayload(defaultSyncPolicy: defaultSync, defaultPushPolicy: defaultPush)
        )
        return try await decode(req, as: SyncRulesResponse.self)
    }

    func debugRecentMessages(
        q: String = "",
        chatGuid: String = "",
        sender: String = "",
        direction: String = "",
        type: String = "",
        hasAttachments: String = "",
        groupBy: String = "",
        limit: Int = 100,
        offset: Int = 0
    ) async throws -> DebugRecentResponse {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "limit", value: "\(limit)"),
            URLQueryItem(name: "offset", value: "\(offset)"),
        ]
        func add(_ name: String, _ value: String) {
            let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { items.append(URLQueryItem(name: name, value: v)) }
        }
        add("q", q)
        add("chatGuid", chatGuid)
        add("sender", sender)
        add("direction", direction)
        add("type", type)
        add("hasAttachments", hasAttachments)
        add("groupBy", groupBy)

        return try await decode(request("api/debug/recent-messages", query: items), as: DebugRecentResponse.self)
    }

    func chats() async throws -> [ChatSummary] {
        try await decode(
            request(
                "api/chats",
                query: [
                    URLQueryItem(name: "service", value: "all"),
                    URLQueryItem(name: "withArchived", value: "true"),
                    URLQueryItem(name: "limit", value: "500"),
                ]
            ),
            as: ChatListResponse.self
        ).data
    }

    // MARK: - Notifications / FCM config

    @discardableResult
    func setNotificationsConfig(
        enabled: Bool,
        provider: String,
        preview: String,
        fcmEnabled: Bool,
        fcmProjectID: String,
        serviceAccountPath: String,
        googleServicesPath: String,
        publicURLSync: Bool,
        clearFirebaseConfig: Bool = false
    ) async throws -> NotificationsConfigResponse {
        let req = try jsonRequest(
            "api/server/notifications",
            method: "POST",
            body: NotificationsConfigPayload(
                enabled: enabled,
                provider: provider,
                preview: preview,
                fcmEnabled: fcmEnabled,
                fcmProjectId: fcmProjectID,
                serviceAccountPath: serviceAccountPath,
                googleServicesPath: googleServicesPath,
                publicUrlSync: publicURLSync,
                clearFirebaseConfig: clearFirebaseConfig
            )
        )
        return try await decode(req, as: NotificationsConfigResponse.self)
    }

    func testNotificationsBanner() async -> OperationBanner {
        do {
            let envelope = try await decode(request("api/server/notifications/test", method: "POST"), as: TestNotificationsEnvelope.self)
            let result = envelope.data
            if result.failed == 0 {
                return .success("Test push sent to \(result.sent) device\(result.sent == 1 ? "" : "s").")
            }
            let first = result.failures?.first ?? "Unknown error"
            return .failure("Sent \(result.sent), failed \(result.failed). \(first)")
        } catch is URLError {
            return .failure("Test push failed: could not reach server.")
        } catch {
            return .failure("Test push failed: \(error.localizedDescription)")
        }
    }

    func testNotifications() async -> String {
        await testNotificationsBanner().message
    }

    struct ContactCacheSyncEnvelope: Decodable {
        struct DataBody: Decodable {
            let contacts: Int
            let addresses: Int
            let revision: Int64?
            let missingAvatarHashes: [String]?
        }
        let data: DataBody
    }

    struct ContactSyncSettings: Decodable {
        let syncEnabled: Bool
        let revision: Int64?
    }

    @discardableResult
    func putContactCache(_ contacts: [ServerContactEntry]) async throws -> [String] {
        let rows = contacts.map { entry in
            ContactCachePayload.Entry(
                id: entry.id,
                name: entry.name,
                addresses: entry.addresses,
                avatarHash: entry.avatarHash?.isEmpty == false ? entry.avatarHash : nil
            )
        }
        let req = try jsonRequest("api/server/contacts/cache", method: "PUT", body: ContactCachePayload(contacts: rows))
        let raw = try await data(for: req)
        if let decoded = try? Self.decoder.decode(ContactCacheSyncEnvelope.self, from: raw) {
            return decoded.data.missingAvatarHashes ?? []
        }
        return []
    }

    func putContactAvatars(_ avatars: [ContactAvatarUpload]) async throws {
        guard !avatars.isEmpty else { return }
        let rows = avatars.map { av in
            ContactAvatarsPayload.Entry(
                hash: av.hash,
                mimeType: av.mimeType,
                dataBase64: av.data.base64EncodedString()
            )
        }
        let req = try jsonRequest("api/server/contacts/avatars", method: "PUT", body: ContactAvatarsPayload(avatars: rows))
        _ = try await data(for: req)
    }

    func contactSettings() async throws -> ContactSyncSettings {
        try await decode(request("api/server/contacts/settings"), as: ContactSyncSettings.self)
    }

    func setContactSyncEnabled(_ enabled: Bool) async throws -> ContactSyncSettings {
        let req = try jsonRequest("api/server/contacts/settings", method: "PUT", body: ContactSyncEnabledPayload(syncEnabled: enabled))
        return try await decode(req, as: ContactSyncSettings.self)
    }

    // MARK: - Web UI config

    func webUIConfig() async throws -> WebUIConfig {
        try await decode(request("api/server/web-ui"), as: WebUIConfig.self)
    }

    @discardableResult
    func updateWebUIConfig(enabled: Bool? = nil, password: String? = nil, revokeSessions: Bool = false) async throws -> WebUIConfig {
        let req = try jsonRequest(
            "api/server/web-ui",
            method: "PUT",
            body: WebUIUpdatePayload(enabled: enabled, password: password, revokeSessions: revokeSessions)
        )
        return try await decode(req, as: WebUIConfig.self)
    }

    @discardableResult
    func revokeAllWebSessions() async throws -> WebUIConfig {
        try await decode(request("api/server/web-ui/revoke-all", method: "POST"), as: WebUIConfig.self)
    }

    struct PairingInvitation: Decodable {
        let pairingCode: String
        let expiresAt: Int64
        let tlsFingerprint: String
    }

    func createPairingCode() async throws -> PairingInvitation {
        try await decode(request("api/pairing/create", method: "POST"), as: PairingInvitation.self)
    }

    struct PairingStatus: Decodable { let state: String }

    func pairingStatus(code: String) async throws -> PairingState? {
        let req = try jsonRequest("api/pairing/status", method: "POST", body: PairingCodePayload(pairingCode: code))
        let raw = try await decode(req, as: PairingStatus.self).state
        return PairingState(rawValue: raw)
    }

    func deleteDevice(deviceID: String) async throws {
        let req = request(segments: ["api", "devices", deviceID], method: "DELETE")
        _ = try await data(for: req)
    }

    @discardableResult
    func renameDevice(deviceID: String, name: String) async throws -> DeviceInfo {
        let req = try jsonRequest(segments: ["api", "devices", deviceID], method: "PATCH", body: RenameDevicePayload(name: name))
        return try await decode(req, as: DeviceSingleResponse.self).data
    }

    // MARK: - Test contact (offline loopback)

    func testContactInfo() async throws -> TestContactInfo {
        try await decode(request("api/test-contact"), as: TestContactInfo.self)
    }

    func setTestContact(enabled: Bool) async throws -> TestContactInfo {
        let req = try jsonRequest("api/test-contact", method: "PUT", body: TestContactTogglePayload(enabled: enabled))
        _ = try await data(for: req)
        return try await testContactInfo()
    }

    func sendTestInbound(_ text: String) async throws {
        let req = try jsonRequest("api/test-contact/inbound", method: "POST", body: TestInboundPayload(text: text))
        _ = try await data(for: req)
    }

    func chatMessages(guid: String, limit: Int = 200) async throws -> [RecentMessage] {
        let req = request(segments: ["api", "chats", guid, "messages"], query: [URLQueryItem(name: "limit", value: "\(limit)")])
        return try await decode(req, as: RecentMessagesResponse.self).data
    }
}

struct DatabaseRebuildResult: Codable {
    var ok: Bool
    var chatsSynced: Int
    var messagesWritten: Int
    var attachmentsWritten: Int
    var mediaCacheCleared: Int
    var durationMs: Int64
    var diagnostics: SyncDiagnostics?
}

struct TestContactInfo: Codable {
    var available: Bool
    var enabled: Bool
    var handle: String?
    var chatGuid: String?
}

enum APIError: LocalizedError {
    case badResponse
    case status(Int, message: String? = nil)

    var errorDescription: String? {
        switch self {
        case .badResponse: return L10n.localized("Unexpected response from the server.")
        case .status(let code, let message):
            if let message, !message.isEmpty { return "HTTP \(code): \(message)" }
            return L10n.localized("Server returned HTTP \(code).")
        }
    }
}
