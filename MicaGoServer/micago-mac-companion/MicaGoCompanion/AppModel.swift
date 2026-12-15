import Foundation
import Combine

/// Companion 的控制状态与后台轮询。
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var config: MicaConfig?
    @Published var reachable = false
    /// False also covers checks that could not complete; it does not imply 401.
    @Published var authValid = false
    @Published var status: ServerStatus?
    @Published var stats: ServerStatsResponse?
    @Published var statsDays: Int = 7
    @Published var statsUnsupported = false
    @Published var devices: [DeviceInfo] = []
    @Published var activeConnections: [ActiveConnectionInfo] = []
    @Published var lastError: String?
    /// 后台诊断请求的错误仅供调试，不作为操作失败横幅。
    @Published var lastPollError: String?
    @Published var developerModeEnabled: Bool {
        didSet { UserDefaults.standard.set(developerModeEnabled, forKey: "developerModeEnabled") }
    }

    // Connection endpoints
    @Published var urls: ServerURLs?
    @Published var publicURLInput: String = ""
    @Published var publicCheckResult: PublicURLCheckResult?
    @Published var publicBusy = false

    // Web UI
    @Published var webUIConfig: WebUIConfig?
    @Published var webUIBusy = false
    @Published var webUIError: String?

    @Published var helperInstalling = false
    @Published var helperInstallMessage: String?


    /// 配对地址的隐藏偏好同步给后端，不改变监听接口。
    @Published private var vpnOverrides = UserDefaults.standard.dictionary(forKey: "vpnOverrides") as? [String: Bool] ?? [:]
    @Published var hiddenLANBaseURLs: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: "hiddenLANEndpoints") ?? [])

    private var pollTask: Task<Void, Never>?
    private var startupRefreshTask: Task<Void, Never>?
    private var refreshing = false
    private var lastStatsFetchAt: Date = .distantPast
    private var testContactRestoredForSession = false
    private let pollInterval: UInt64 = 3 * 1_000_000_000 // 3s
    // 上次回填值用于识别未保存的编辑。
    private var lastSeededPublicURL = ""

    init() {
        developerModeEnabled = UserDefaults.standard.bool(forKey: "developerModeEnabled")
        let savedDays = UserDefaults.standard.integer(forKey: "dashboard.statsDays")
        statsDays = savedDays == 30 ? 30 : 7
        reloadConfig()
        syncControl.updateEnvironment(reachable: reachable, lastSyncError: nil)
    }

    // Notifications / FCM config
    @Published var notifEnabled = false
    @Published var notifPreview = "sender_and_text"
    @Published var fcmEnabled = false
    @Published var fcmProjectID = ""
    @Published var serviceAccountPath = ""
    @Published var googleServicesPath = ""
    @Published var firestoreURLSync = false
    @Published var notifBusy = false
    @Published var notifResult: String?
    @Published var testPushBusy = false
    @Published var testPushResult: String?
    @Published var firestoreSyncActive = false
    private var lastSeededNotifications: NotificationFormValues?

    // Sync control (isolated store prevents 3s status polling from redrawing SyncControlPage)
    let syncControl = SyncControlStore()
    let chatPreferences = ChatPreferenceStore()

    // Live sync monitor
    @Published var syncNowBusy = false
    @Published var lastSyncDiagnostics: SyncDiagnostics?
    @Published var contactSyncEnabled = true
    @Published var contactSyncBusy = false
    private var lastSyncedContactCacheSignature: Int?
    private var latestContactEntries: [ServerContactEntry] = []
    private var latestContactAvatars: [String: ContactAvatarUpload] = [:]

    /// Prefer the newest completed pass so manual snapshots cannot freeze the
    /// monitor once background polling has newer results.
    var syncDiagnostics: SyncDiagnostics? {
        SyncDiagnostics.latest(live: status?.sync.diagnostics, manual: lastSyncDiagnostics)
    }

    /// Triggers an immediate server sync (C11 debug) and refreshes status.
    func runSyncNow() async {
        guard let baseURL else { return }
        syncNowBusy = true
        syncControl.setSyncNowBusy(true)
        defer {
            syncNowBusy = false
            syncControl.setSyncNowBusy(false)
        }
        let client = APIClient(baseURL: baseURL, token: token)
        do {
            lastSyncDiagnostics = try await client.runSyncNow()
            lastStatsFetchAt = .distantPast
            await refresh()
        } catch {
            lastError = error.localizedDescription
            syncControl.setActionError(error.localizedDescription)
        }
    }

    func setStatsDays(_ days: Int) {
        let normalized = days == 30 ? 30 : 7
        guard statsDays != normalized else { return }
        statsDays = normalized
        UserDefaults.standard.set(normalized, forKey: "dashboard.statsDays")
        Task { await refreshStats(force: true) }
    }

    func refreshStats(force: Bool = false) async {
        guard let baseURL, reachable, authValid else { return }
        if !force && Date().timeIntervalSince(lastStatsFetchAt) < 15 && stats?.days == statsDays {
            return
        }
        let client = APIClient(baseURL: baseURL, token: token)
        do {
            let fetched = try await client.serverStats(days: statsDays)
            stats = fetched
            statsUnsupported = false
            lastStatsFetchAt = Date()
        } catch let error as APIError {
            if case .status(let code, _) = error, code == 404 || code == 501 {
                statsUnsupported = true
                lastStatsFetchAt = Date()
            }
        } catch {
            // Keep last known stats snapshot on transient poll errors.
        }
    }

    /// Redaction-safe, copyable diagnostics text (no token, no message text).
    var syncDiagnosticsText: String {
        guard let d = syncDiagnostics else { return L10n.localized( "No sync diagnostics yet.") }
        func ms(_ v: Int64?) -> String { v.map { "\($0)" } ?? "—" }
        return """
        micaGO sync diagnostics
        lastTrigger: \(d.lastTriggerReason ?? "—")
        lastStartedAt: \(ms(d.lastStartedAt))  lastCompletedAt: \(ms(d.lastCompletedAt))
        lastDurationMs: \(ms(d.lastDurationMillis))
        mode: \(d.lastBackfillMode ?? "—")  perChatLimit: \(d.lastPerChatLimit ?? 0)
        inserted: \(d.lastInsertedMessages ?? 0)  synced: \(d.lastSyncedMessages ?? 0)  rowsScanned: \(d.lastRowsScanned ?? 0)
        renderable: \(d.lastRenderableRows ?? 0)  hiddenDebug: \(d.lastHiddenDebugRows ?? 0)  updates: \(d.lastUpdatePassCount ?? 0)  unsent: \(d.lastUnsentCount ?? 0)
        scannedRowId: \(ms(d.lastScannedMessageRowId))
        chatDbMtime: \(ms(d.lastChatDbMtime))  walMtime: \(ms(d.lastWalMtime))  shmMtime: \(ms(d.lastShmMtime))
        totalTriggers: \(d.pendingTriggerCount ?? 0)  lockRetries: \(d.lockRetryCount ?? 0)
        pendingSends: \(d.pendingSendsCount ?? 0)  lateMatchedSends: \(d.lateMatchedSendsCount ?? 0)
        lastEvent: \(d.lastEmittedEventType ?? "—")  chat: \(d.lastEmittedChatGuid ?? "—")
        lastError: \(d.lastSyncError ?? "—")
        """
    }

    var baseURL: URL? {
        guard let config else { return nil }
        return ConfigReader.baseURL(for: config, launchedAddress: BackendController.shared.launchedBindAddress)
    }

    var token: String { config?.token ?? "" }

    var apiClient: APIClient? {
        baseURL.map { APIClient(baseURL: $0, token: token) }
    }

    /// v4 配对邀请包含可见 LAN 地址、可选公网地址和连接配置版本。
    @Published var pairingCode = ""
    @Published var pairingExpiresAt: Int64 = 0
    @Published var pairingFingerprint = ""
    @Published var pairingState = "idle"
    private var creatingPairingCode = false

    func refreshPairingCode() async {
        guard !creatingPairingCode, let baseURL else { return }
        creatingPairingCode = true
        defer { creatingPairingCode = false }
        do {
            let invitation = try await APIClient(baseURL: baseURL, token: token).createPairingCode()
            pairingCode = invitation.pairingCode
            pairingExpiresAt = invitation.expiresAt
            pairingFingerprint = invitation.tlsFingerprint
            pairingState = "active"
        } catch { lastError = error.localizedDescription }
    }

    private func refreshPairingStatus(client: APIClient) async {
        guard !pairingCode.isEmpty, pairingState == "active" else { return }
        let code = pairingCode
        if let state = try? await client.pairingStatus(code: code),
           code == pairingCode, ["active", "used", "expired", "invalidated"].contains(state) {
            pairingState = state
        }
    }
    /// Single-use secure invitation encoded into the QR code.
    var pairingPayload: String {
        guard pairingState == "active", !pairingCode.isEmpty,
              pairingExpiresAt > Int64(Date().timeIntervalSince1970 * 1000) else { return "{}" }
        let lan = visibleLANEndpoints.map {
            ConnectionCandidate(kind: "lan", baseUrl: $0.baseUrl, wsUrl: $0.wsUrl, vpn: isVPN($0.baseUrl))
        }
        let publicCandidate = urls.flatMap { urls in
            urls.public.enabled
                ? ConnectionCandidate(kind: "public", baseUrl: urls.public.baseUrl, wsUrl: urls.public.wsUrl)
                : nil
        }
        return unifiedConnectionPayload(
            lan: lan,
            publicCandidate: publicCandidate,
            pairingCode: pairingCode,
            serverName: Host.current().localizedName ?? "micaGO Server",
            configRevision: urls?.connectionRevision ?? "",
            tlsFingerprint: pairingFingerprint,
            expiresAt: pairingExpiresAt
        )
    }

    var hasLanCandidate: Bool { !visibleLANEndpoints.isEmpty }
    var hasPublicCandidate: Bool { urls?.public.enabled == true }

    /// LAN endpoints that should appear in user-facing summaries (Dashboard) and
    /// be offered for pairing — the user's hidden VPN/virtual endpoints are
    /// excluded. The full list (with hide/unhide/reset) lives in Connections.
    var visibleLANEndpoints: [ConnectionEndpoint] {
        (urls?.lan ?? []).filter { !hiddenLANBaseURLs.contains($0.baseUrl) }
    }

    // MARK: - Hidden LAN endpoints

    func isVPN(_ base: String) -> Bool {
        vpnOverrides[base] ?? isVPNAddress(base)
    }

    func setVPN(_ base: String, enabled: Bool) {
        vpnOverrides[base] = enabled == isVPNAddress(base) ? nil : enabled
        UserDefaults.standard.set(vpnOverrides, forKey: "vpnOverrides")
        Task { await refresh() }
    }

    func isLANHidden(_ baseUrl: String) -> Bool { hiddenLANBaseURLs.contains(baseUrl) }

    func setLANHidden(_ baseUrl: String, hidden: Bool) {
        if hidden { hiddenLANBaseURLs.insert(baseUrl) } else { hiddenLANBaseURLs.remove(baseUrl) }
        persistHiddenLAN()
    }

    func resetHiddenLANEndpoints() {
        hiddenLANBaseURLs.removeAll()
        persistHiddenLAN()
    }

    private func persistHiddenLAN() {
        UserDefaults.standard.set(Array(hiddenLANBaseURLs), forKey: "hiddenLANEndpoints")
        Task { await refresh() }
    }

    func reloadConfig() {
        let next = ConfigReader.read()
        if config != next {
            config = next
        }
        if config == nil {
            let msg = L10n.localized( "Could not read \(ConfigReader.configPath). Start the server once to create it.")
            if lastError != msg { lastError = msg }
        } else if lastError?.contains(ConfigReader.configPath) == true {
            lastError = nil
        }
    }

    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: self?.pollInterval ?? 3_000_000_000)
            }
        }
    }

    /// 等待后端完成配置创建或迁移，并刷新连接地址。
    func refreshAfterBackendStart() {
        lastSyncedContactCacheSignature = nil
        startupRefreshTask?.cancel()
        startupRefreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for _ in 0..<16 {
                guard !Task.isCancelled else { return }
                await self.refresh()
                if self.reachable, self.authValid, self.urls != nil {
                    return
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        reloadConfig()
        guard let baseURL else {
            if reachable { reachable = false }
            if authValid { authValid = false }
            clearServerSnapshot()
            syncControl.updateEnvironment(reachable: false, lastSyncError: nil)
            return
        }
        var client = APIClient(baseURL: baseURL, token: token)
        do {
            do {
                try await client.checkAuth()
            } catch let error as APIError {
                // A backend upgrade may rotate credentials while this request
                // is in flight. Retry once only if the file actually changed.
                guard case .status(401, _) = error,
                      let latest = ConfigReader.read(),
                      let latestURL = ConfigReader.baseURL(for: latest, launchedAddress: BackendController.shared.launchedBindAddress),
                      latest.token != client.token || latestURL != client.baseURL else { throw error }
                if config != latest { config = latest }
                client = APIClient(baseURL: latestURL, token: latest.token)
                try await client.checkAuth()
            }
            if !reachable { reachable = true }
            if !authValid { authValid = true }
        } catch {
            // An HTTP error proves an endpoint answered. A transport/decoding
            // failure cannot establish that its credentials were rejected.
            guard !Task.isCancelled else { return }
            let nextReachable = error is APIError
            if reachable != nextReachable { reachable = nextReachable }
            if authValid { authValid = false }
            clearServerSnapshot()
            if lastError != error.localizedDescription { lastError = error.localizedDescription }
            syncControl.updateEnvironment(reachable: reachable, lastSyncError: nil)
            return
        }
        if !pairingCode.isEmpty && pairingState == "active" {
            await refreshPairingStatus(client: client)
        }
        await chatPreferences.sync(client: client, background: true)
        if !latestContactEntries.isEmpty {
            await syncContactCache(latestContactEntries, avatars: latestContactAvatars)
        }

        // 各接口独立处理错误，避免单次失败阻断地址发现。
        var pollError: String?
        do { status = try await client.status() } catch { pollError = error.localizedDescription }
        do { activeConnections = try await client.activeConnections() } catch { pollError = error.localizedDescription }
        do { devices = try await client.devices() } catch { pollError = error.localizedDescription }
        do { webUIConfig = try await client.webUIConfig() } catch { /* older backend without web-ui */ }
        if !contactSyncBusy {
            if let settings = try? await client.contactSettings() {
                if contactSyncEnabled != settings.syncEnabled {
                    contactSyncEnabled = settings.syncEnabled
                }
            }
        }
        do {
            var fetched = try await client.serverURLs()
            // Preserve hidden interfaces when upgrading from HTTP to TLS.
            var migratedHidden = hiddenLANBaseURLs
            for endpoint in fetched.lan {
                guard var legacy = URLComponents(string: endpoint.baseUrl),
                      legacy.scheme == "https", let port = legacy.port, port > 1 else { continue }
                legacy.scheme = "http"
                legacy.port = port - 1
                if let oldURL = legacy.string, migratedHidden.remove(oldURL) != nil {
                    migratedHidden.insert(endpoint.baseUrl)
                }
            }
            if migratedHidden != hiddenLANBaseURLs {
                hiddenLANBaseURLs = migratedHidden
                UserDefaults.standard.set(Array(migratedHidden), forKey: "hiddenLANEndpoints")
            }
            let reportedHidden = Set(fetched.lan.filter { $0.hidden == true }.map(\.baseUrl))
            let changedVPN = fetched.lan.contains { $0.vpn != nil && $0.vpn != isVPN($0.baseUrl) }
            if changedVPN || fetched.lan.contains(where: { $0.hidden == nil }) || reportedHidden != hiddenLANBaseURLs.intersection(Set(fetched.lan.map(\.baseUrl))) {
                // Older backends keep the local pairing filter until upgraded.
                let overrides = fetched.lan.first?.vpn == nil ? nil : vpnOverrides
                if let updated = try? await client.setLANVisibility(hiddenLANBaseURLs, vpnOverrides: overrides) {
                    fetched = updated
                }
            }
            applyURLs(fetched)
        } catch {
            pollError = error.localizedDescription
        }
        seedNotificationsForm()
        await refreshStats(force: false)
        if !testContactRestoredForSession {
            testContactRestoredForSession = true
            if developerModeEnabled && UserDefaults.standard.bool(forKey: "debug.testContactEnabled") {
                if let info = try? await client.testContactInfo(), !info.enabled {
                    _ = try? await client.setTestContact(enabled: true)
                }
            }
        }
        // 后台诊断错误只写入调试字段。
        if lastPollError != pollError { lastPollError = pollError }
        if lastError != nil { lastError = nil }
        syncControl.updateEnvironment(
            reachable: reachable,
            lastSyncError: syncDiagnostics?.lastSyncError
        )
    }

    private func clearServerSnapshot() {
        status = nil
        stats = nil
        statsUnsupported = false
        lastStatsFetchAt = .distantPast
        devices = []
        activeConnections = []
        urls = nil
        webUIConfig = nil
        webUIError = nil
        lastSyncDiagnostics = nil
        lastSyncedContactCacheSignature = nil
        testContactRestoredForSession = false
    }

    // Mirror server changes without overwriting unsaved edits. File paths are
    // never returned by status and remain user-entered.
    private func seedNotificationsForm() {
        guard let n = status?.notifications else { return }
        firestoreSyncActive = (n.publicUrlSync ?? false) && n.implemented.contains("fcm")
        let server = NotificationFormValues(enabled: n.enabled, preview: n.preview,
            fcmEnabled: n.fcmEnabled ?? (n.provider == "fcm"),
            projectID: n.fcmProjectId ?? "", publicURLSync: n.publicUrlSync ?? false)
        let current = NotificationFormValues(enabled: notifEnabled, preview: notifPreview,
            fcmEnabled: fcmEnabled, projectID: fcmProjectID, publicURLSync: firestoreURLSync)
        let merged = current.merging(server: server, previousServer: lastSeededNotifications)
        if merged != current {
            notifEnabled = merged.enabled
            notifPreview = merged.preview
            fcmEnabled = merged.fcmEnabled
            fcmProjectID = merged.projectID
            firestoreURLSync = merged.publicURLSync
        }
        lastSeededNotifications = server
    }

    private func applyURLs(_ fetched: ServerURLs) {
        urls = fetched

        // 仅在没有未保存编辑时回填公网地址。
        let serverPublic = fetched.public.baseUrl
        if publicURLInput == lastSeededPublicURL {
            publicURLInput = serverPublic
        }
        lastSeededPublicURL = serverPublic
        // No per-pairing LAN selection to maintain — the unified v4 payload
        // already includes every LAN candidate (C23/C25).
    }

    // MARK: - Public endpoint actions

    func savePublicURL() async {
        guard let baseURL else { return }
        publicBusy = true
        defer { publicBusy = false }
        let client = APIClient(baseURL: baseURL, token: token)
        do {
            let updated = try await client.setPublicURL(
                publicURLInput.trimmingCharacters(in: .whitespacesAndNewlines),
                verifyTLS: true,
                preferred: urls?.preferredPairingEndpoint ?? "auto")
            applyURLs(updated)
            publicCheckResult = nil
            lastError = nil
        } catch {
            lastError = L10n.localized( "Could not save public URL: \(error.localizedDescription)")
        }
    }

    func validatePublicURL() async {
        guard let baseURL else { return }
        publicBusy = true
        defer { publicBusy = false }
        let client = APIClient(baseURL: baseURL, token: token)
        do {
            publicCheckResult = try await client.checkPublicURL()
            await refresh()
        } catch {
            lastError = L10n.localized( "Could not validate public URL: \(error.localizedDescription)")
        }
    }

    // MARK: - Web UI actions

    func setWebUIEnabled(_ enabled: Bool) async {
        guard let baseURL else { return }
        webUIBusy = true
        webUIError = nil
        defer { webUIBusy = false }
        let client = APIClient(baseURL: baseURL, token: token)
        do {
            webUIConfig = try await client.updateWebUIConfig(enabled: enabled)
            devices = (try? await client.devices()) ?? devices
        } catch {
            webUIError = error.localizedDescription
        }
    }

    func saveWebUIPassword(_ password: String, enable: Bool? = nil) async -> Bool {
        guard let baseURL else { return false }
        webUIBusy = true
        webUIError = nil
        defer { webUIBusy = false }
        let client = APIClient(baseURL: baseURL, token: token)
        do {
            webUIConfig = try await client.updateWebUIConfig(enabled: enable, password: password, revokeSessions: true)
            devices = (try? await client.devices()) ?? devices
            return true
        } catch {
            webUIError = error.localizedDescription
            return false
        }
    }

    func revokeAllWebSessions() async {
        guard let baseURL else { return }
        webUIBusy = true
        webUIError = nil
        defer { webUIBusy = false }
        let client = APIClient(baseURL: baseURL, token: token)
        do {
            webUIConfig = try await client.revokeAllWebSessions()
            devices = (try? await client.devices()) ?? devices
        } catch {
            webUIError = error.localizedDescription
        }
    }

    func setContactSyncEnabled(_ enabled: Bool) async {
        guard let baseURL, !contactSyncBusy else { return }
        contactSyncBusy = true
        defer { contactSyncBusy = false }
        let previous = contactSyncEnabled
        contactSyncEnabled = enabled
        let client = APIClient(baseURL: baseURL, token: token)
        do {
            let res = try await client.setContactSyncEnabled(enabled)
            contactSyncEnabled = res.syncEnabled
        } catch {
            contactSyncEnabled = previous
            lastError = error.localizedDescription
        }
    }

    func syncContactCache(_ contacts: [ServerContactEntry], avatars: [String: ContactAvatarUpload] = [:]) async {
        latestContactEntries = contacts
        latestContactAvatars = avatars
        guard let baseURL else { return }
        var hasher = Hasher()
        hasher.combine(contacts.count)
        for contact in contacts {
            hasher.combine(contact)
        }
        let signature = hasher.finalize()
        if lastSyncedContactCacheSignature == signature { return }
        let client = APIClient(baseURL: baseURL, token: token)
        do {
            let missingHashes = try await client.putContactCache(contacts)
            if !missingHashes.isEmpty {
                let toUpload = missingHashes.compactMap { avatars[$0] }
                var batch: [ContactAvatarUpload] = []
                var batchBytes = 0
                for item in toUpload {
                    if !batch.isEmpty && (batch.count >= 20 || batchBytes + item.data.count > 1_200_000) {
                        try await client.putContactAvatars(batch)
                        batch.removeAll(keepingCapacity: true)
                        batchBytes = 0
                    }
                    batch.append(item)
                    batchBytes += item.data.count
                }
                if !batch.isEmpty {
                    try await client.putContactAvatars(batch)
                }
            }
            lastSyncedContactCacheSignature = signature
        } catch {
            lastPollError = "contact cache — \(error.localizedDescription)"
        }
    }

    // MARK: - IMCore helper install (C26 / C28)

    /// Installs the bundled IMCore helper into `~/.micago/bin` (the location the
    /// backend also scans), forces the running backend to re-scan immediately,
    /// then reloads status — so the card flips to "ready" with no manual restart
    /// or Save (C28). MicaGo owns this — the user never installs imsg/imsgbridge
    /// by hand. When this build ships no helper component, it reports that
    /// honestly instead of faking success.
    func installIMCoreHelper() {
        guard !helperInstalling else { return }
        helperInstalling = true
        helperInstallMessage = nil
        Task { @MainActor in
            defer { helperInstalling = false }
            let path: String
            do {
                path = try IMCoreHelperInstaller.install()
            } catch {
                helperInstallMessage = error.localizedDescription
                return
            }
            guard let baseURL else {
                helperInstallMessage = L10n.localized( "Installed the IMCore helper at \(path). Start the server to turn on Edit, Unsend, and Delete.")
                return
            }
            let client = APIClient(baseURL: baseURL, token: token)
            do {
                // Primary path: ask the running backend to drop its cached probe
                // and re-scan now (no restart, no TTL wait).
                let caps = try await client.refreshMessageActions()
                await refresh()
                helperInstallMessage = installResultMessage(state: caps.state ?? "missing", path: path)
            } catch {
                // Fallback for an older backend without the refresh endpoint:
                // restart it explicitly so the new helper is picked up, then
                // reload status.
                BackendController.shared.restart()
                helperInstallMessage = L10n.localized( "Installed the IMCore helper at \(path). Restarting the server to apply…")
                refreshAfterBackendStart()
            }
        }
    }

    /// Force a fresh helper probe on the backend without re-installing, then
    /// reload status. Used by the card's "Re-scan" button.
    func rescanIMCoreHelper() {
        guard !helperInstalling, let baseURL else { return }
        helperInstalling = true
        helperInstallMessage = nil
        Task { @MainActor in
            defer { helperInstalling = false }
            let client = APIClient(baseURL: baseURL, token: token)
            do {
                let caps = try await client.refreshMessageActions()
                await refresh()
                helperInstallMessage = installResultMessage(state: caps.state ?? "missing", path: caps.helper ?? "~/.micago/bin")
            } catch {
                helperInstallMessage = L10n.localized( "Could not re-scan: \(error.localizedDescription)")
            }
        }
    }

    /// C79: removes the installed helper and re-scans, so the card immediately
    /// reflects "not installed". Needed on macOS 26+, where the helper can never
    /// work and users who installed it earlier had no way to remove it.
    func uninstallIMCoreHelper() {
        guard !helperInstalling else { return }
        helperInstalling = true
        helperInstallMessage = nil
        Task { @MainActor in
            defer { helperInstalling = false }
            let removed: Bool
            do {
                removed = try IMCoreHelperInstaller.uninstall()
            } catch {
                helperInstallMessage = error.localizedDescription
                return
            }
            guard removed else {
                helperInstallMessage = L10n.localized( "No IMCore helper was installed.")
                return
            }
            guard let baseURL else {
                helperInstallMessage = L10n.localized( "Removed the IMCore helper.")
                return
            }
            let client = APIClient(baseURL: baseURL, token: token)
            do {
                _ = try await client.refreshMessageActions()
                await refresh()
                helperInstallMessage = L10n.localized( "Removed the IMCore helper.")
            } catch {
                helperInstallMessage = L10n.localized( "Removed the IMCore helper. Restart the server to refresh its status.")
            }
        }
    }

    /// True when a helper binary is present in `~/.micago/bin`.
    var helperInstalledOnDisk: Bool { IMCoreHelperInstaller.isInstalled }

    /// User-facing line for each post-install helper state.
    private func installResultMessage(state: String, path: String) -> String {
        switch state {
        case "ready":
            return L10n.localized( "The IMCore helper is ready. Edit, Unsend, and Delete are available.")
        case "not_runnable":
            return L10n.localized( "Installed at \(path), but the helper won\u{2019}t run. Check that macOS allows it to run.")
        case "unsupported_selectors":
            return L10n.localized( "Installed, but this version of macOS doesn’t offer the IMCore actions, so Edit, Unsend, and Delete stay off.")
        default:
            return L10n.localized( "Installed the IMCore helper at \(path), but the backend still reports it as unavailable.")
        }
    }

    // MARK: - Sync control diagnostics

    /// Redaction-safe diagnostics for the Sync Control error card (no token, no
    /// message text) — what the Copy diagnostics button puts on the pasteboard.
    var syncControlDiagnosticsText: String {
        var lines = ["micaGO Sync Control diagnostics"]
        lines.append("server: \(baseURL?.absoluteString ?? "—")")
        lines.append("reachable: \(reachable)  authValid: \(authValid)")
        lines.append("loaded: chats \(syncControl.chatsList.count) · rules \(syncControl.syncRules?.rules.count ?? 0)")
        lines.append("error: \(syncControl.loadError ?? "none")")
        // Background-poll diagnostic failure (status/connections/devices/urls).
        // Captured here so it isn't swallowed, but never shown as a banner.
        lines.append("pollDiagnostic: \(lastPollError ?? "none")")
        return lines.joined(separator: "\n")
    }

    // MARK: - Notifications / FCM config actions (v0.12)

    @discardableResult
    func saveNotificationsConfig(clearFirebaseConfig: Bool = false) async -> Bool {
        guard let baseURL else { return false }
        notifBusy = true
        defer { notifBusy = false }
        let submittedServiceAccount = serviceAccountPath
        let submittedGoogleServices = googleServicesPath
        let client = APIClient(baseURL: baseURL, token: token)
        do {
            let resp = try await client.setNotificationsConfig(
                enabled: notifEnabled,
                provider: fcmEnabled ? "fcm" : "none",
                preview: notifPreview,
                fcmEnabled: fcmEnabled, fcmProjectID: fcmProjectID,
                serviceAccountPath: submittedServiceAccount,
                googleServicesPath: submittedGoogleServices,
                publicURLSync: firestoreURLSync,
                clearFirebaseConfig: clearFirebaseConfig)
            // Empty editors preserve saved backend references. Keep newer,
            // unsaved selections made while the request was in flight.
            if serviceAccountPath == submittedServiceAccount { serviceAccountPath = "" }
            if googleServicesPath == submittedGoogleServices { googleServicesPath = "" }
            firestoreSyncActive = resp.firestoreSyncEnabled
            let fcmReady = resp.implemented.contains("fcm")
            notifResult = "Saved. FCM \(fcmReady ? "configured" : (fcmEnabled ? "config invalid" : "off"))."
            await refresh()
            lastError = nil
            return true
        } catch {
            notifResult = "Save failed: \(error.localizedDescription)"
            return false
        }
    }

    func clearNotificationsConfig() async {
        guard await saveNotificationsConfig(clearFirebaseConfig: true) else { return }
        notifEnabled = false
        fcmEnabled = false
        serviceAccountPath = ""
        googleServicesPath = ""
        fcmProjectID = ""
        firestoreURLSync = false
        notifResult = "Firebase configuration cleared."
    }

    func testAllPushDevices() async {
        guard let baseURL else { return }
        testPushBusy = true
        defer { testPushBusy = false }
        let client = APIClient(baseURL: baseURL, token: token)
        testPushResult = await client.testNotifications()
        devices = (try? await client.devices()) ?? devices
    }

    /// Revoke device credentials and active sockets, then refresh the list.
    func deleteDevice(deviceID: String) async {
        guard let baseURL else { return }
        let client = APIClient(baseURL: baseURL, token: token)
        do {
            try await client.deleteDevice(deviceID: deviceID)
            devices.removeAll { $0.id == deviceID }
            devices = (try? await client.devices()) ?? devices
        } catch {
            notifResult = "Could not revoke device: \(error.localizedDescription)"
        }
    }

    /// Rename a paired device (persisted server-side across client reconnects).
    @discardableResult
    func renameDevice(deviceID: String, name: String) async -> Bool {
        guard let baseURL else { return false }
        let client = APIClient(baseURL: baseURL, token: token)
        do {
            let updated = try await client.renameDevice(deviceID: deviceID, name: name)
            if let idx = devices.firstIndex(where: { $0.id == deviceID }) {
                devices[idx] = updated
            } else {
                devices = (try? await client.devices()) ?? devices
            }
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }
}
