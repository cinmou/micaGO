import Foundation
import Combine
import SystemConfiguration

/// Lightweight store for 3s uptime ticks so steady polling doesn't invalidate AppModel.
@MainActor
final class ServerUptimeStore: ObservableObject {
    @Published var uptimeSeconds: Int64?
}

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
        didSet { UserDefaults.standard.set(developerModeEnabled, forKey: AppDefaultsKey.developerModeEnabled) }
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
    @Published private var vpnOverrides = UserDefaults.standard.dictionary(forKey: AppDefaultsKey.vpnOverrides) as? [String: Bool] ?? [:]
    @Published var hiddenLANBaseURLs: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: AppDefaultsKey.hiddenLANEndpoints) ?? [])

    // Isolated sub-stores
    let syncControl = SyncControlStore()
    let chatPreferences = ChatPreferenceStore()
    let notifications = NotificationsSettingsStore()
    let uptimeStore = ServerUptimeStore()

    // Live sync monitor
    @Published var syncNowBusy = false
    @Published var lastSyncDiagnostics: SyncDiagnostics?

    // Pairing state
    @Published var pairingCode = ""
    @Published var pairingExpiresAt: Int64 = 0
    @Published var pairingFingerprint = ""
    @Published var pairingState: PairingState = .idle

    private var pollTask: Task<Void, Never>?
    private var startupRefreshTask: Task<Void, Never>?
    private var refreshing = false
    private var creatingPairingCode = false
    private var lastStatsFetchAt: Date = .distantPast
    private var testContactRestoredForSession = false
    private var didAutoApplyLANBind = false
    private var lastErrorSource: ErrorSource?
    private let pollInterval: UInt64 = 3 * 1_000_000_000
    private var lastSeededPublicURL = ""
    private var lastSyncedContactRevision: Int?

    private enum ErrorSource { case config, auth, action }

    private static let cachedServerName: String = {
        if let name = SCDynamicStoreCopyComputerName(nil, nil) as String? {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        let host = ProcessInfo.processInfo.hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        return host.isEmpty ? "micaGO Server" : host
    }()

    init() {
        developerModeEnabled = UserDefaults.standard.bool(forKey: AppDefaultsKey.developerModeEnabled)
        let savedDays = UserDefaults.standard.integer(forKey: AppDefaultsKey.dashboardStatsDays)
        statsDays = savedDays == 30 ? 30 : 7
        reloadConfig()
        syncControl.updateEnvironment(reachable: reachable, lastSyncError: nil)
    }

    func reportActionError(_ message: String) {
        lastErrorSource = .action
        if lastError != message { lastError = message }
    }

    func dismissError() {
        lastErrorSource = nil
        lastError = nil
    }

    private func setManagedError(_ message: String, source: ErrorSource) {
        if lastErrorSource == .action && source != .action { return }
        lastErrorSource = source
        if lastError != message { lastError = message }
    }

    private func clearManagedError(if source: ErrorSource) {
        if lastErrorSource == source {
            lastErrorSource = nil
            lastError = nil
        }
    }

    var syncDiagnostics: SyncDiagnostics? {
        SyncDiagnostics.latest(live: status?.sync.diagnostics, manual: lastSyncDiagnostics)
    }

    func runSyncNow() async {
        guard let client = apiClient else { return }
        syncNowBusy = true
        syncControl.setSyncNowBusy(true)
        defer {
            syncNowBusy = false
            syncControl.setSyncNowBusy(false)
        }
        do {
            lastSyncDiagnostics = try await client.runSyncNow()
            lastStatsFetchAt = .distantPast
            await refresh()
        } catch {
            reportActionError(error.localizedDescription)
            syncControl.setActionError(error.localizedDescription)
        }
    }

    func setStatsDays(_ days: Int) {
        let normalized = days == 30 ? 30 : 7
        guard statsDays != normalized else { return }
        statsDays = normalized
        UserDefaults.standard.set(normalized, forKey: AppDefaultsKey.dashboardStatsDays)
        Task { await refreshStats(force: true) }
    }

    func refreshStats(force: Bool = false) async {
        guard let client = apiClient, reachable, authValid else { return }
        if !force && Date().timeIntervalSince(lastStatsFetchAt) < 15 && stats?.days == statsDays {
            return
        }
        do {
            let fetched = try await client.serverStats(days: statsDays)
            if stats != fetched { stats = fetched }
            if statsUnsupported { statsUnsupported = false }
            lastStatsFetchAt = Date()
        } catch let error as APIError {
            if case .status(let code, _) = error, code == 404 || code == 501 {
                if !statsUnsupported { statsUnsupported = true }
                lastStatsFetchAt = Date()
            }
        } catch {
            // Keep last known stats snapshot on transient poll errors.
        }
    }

    var syncDiagnosticsText: String {
        guard let d = syncDiagnostics else { return L10n.localized("No sync diagnostics yet.") }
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

    func refreshPairingCode() async {
        guard !creatingPairingCode, let client = apiClient else { return }
        creatingPairingCode = true
        defer { creatingPairingCode = false }
        do {
            let invitation = try await client.createPairingCode()
            pairingCode = invitation.pairingCode
            pairingExpiresAt = invitation.expiresAt
            pairingFingerprint = invitation.tlsFingerprint
            pairingState = .active
            dismissError()
        } catch {
            reportActionError(error.localizedDescription)
        }
    }

    private func refreshPairingStatus(client: APIClient) async {
        guard !pairingCode.isEmpty, pairingState == .active else { return }
        let code = pairingCode
        if let state = try? await client.pairingStatus(code: code),
           code == pairingCode, state != .idle, pairingState != state {
            pairingState = state
        }
    }

    /// Single-use secure invitation encoded into the QR code.
    var pairingPayload: String {
        guard pairingState == .active, !pairingCode.isEmpty,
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
            serverName: Self.cachedServerName,
            configRevision: urls?.connectionRevision ?? "",
            tlsFingerprint: pairingFingerprint,
            expiresAt: pairingExpiresAt
        )
    }

    var hasLanCandidate: Bool { !visibleLANEndpoints.isEmpty }
    var hasPublicCandidate: Bool { urls?.public.enabled == true }

    var visibleLANEndpoints: [ConnectionEndpoint] {
        (urls?.lan ?? []).filter { !hiddenLANBaseURLs.contains($0.baseUrl) }
    }

    // MARK: - Hidden LAN endpoints

    func isVPN(_ base: String) -> Bool {
        vpnOverrides[base] ?? isVPNAddress(base)
    }

    func setVPN(_ base: String, enabled: Bool) {
        vpnOverrides[base] = enabled == isVPNAddress(base) ? nil : enabled
        UserDefaults.standard.set(vpnOverrides, forKey: AppDefaultsKey.vpnOverrides)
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
        UserDefaults.standard.set(Array(hiddenLANBaseURLs), forKey: AppDefaultsKey.hiddenLANEndpoints)
        Task { await refresh() }
    }

    func reloadConfig() {
        let next = ConfigReader.read()
        if config != next {
            config = next
        }
        if config == nil {
            let msg = L10n.localized("Could not read \(ConfigReader.configPath). Start the server once to create it.")
            setManagedError(msg, source: .config)
        } else {
            clearManagedError(if: .config)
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

    func refreshAfterBackendStart() {
        lastSyncedContactRevision = nil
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
        guard var client = apiClient else {
            if reachable { reachable = false }
            if authValid { authValid = false }
            clearServerSnapshot()
            syncControl.updateEnvironment(reachable: false, lastSyncError: nil)
            return
        }
        do {
            do {
                try await client.checkAuth()
            } catch let error as APIError {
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
            clearManagedError(if: .auth)
        } catch {
            guard !Task.isCancelled else { return }
            let nextReachable = error is APIError
            if reachable != nextReachable { reachable = nextReachable }
            if authValid { authValid = false }
            clearServerSnapshot()
            if nextReachable {
                setManagedError(error.localizedDescription, source: .auth)
            } else {
                clearManagedError(if: .auth)
                if lastPollError != error.localizedDescription {
                    lastPollError = error.localizedDescription
                }
            }
            syncControl.updateEnvironment(reachable: reachable, lastSyncError: nil)
            return
        }

        if !pairingCode.isEmpty && pairingState == .active {
            await refreshPairingStatus(client: client)
        }
        await chatPreferences.sync(client: client, background: true)

        // Fetch independent endpoints in parallel, then commit only changed values.
        let api = client
        async let statusResult: Result<ServerStatus, Error> = captureResult { try await api.status() }
        async let connectionsResult: Result<[ActiveConnectionInfo], Error> = captureResult { try await api.activeConnections() }
        async let devicesResult: Result<[DeviceInfo], Error> = captureResult { try await api.devices() }
        async let webUIResult: Result<WebUIConfig, Error> = captureResult { try await api.webUIConfig() }
        async let contactSettingsResult: Result<APIClient.ContactSyncSettings, Error> = captureResult { try await api.contactSettings() }
        async let urlsResult: Result<ServerURLs, Error> = captureResult { try await api.serverURLs() }

        let (sRes, cRes, dRes, wRes, csRes, uRes) = await (
            statusResult, connectionsResult, devicesResult, webUIResult, contactSettingsResult, urlsResult
        )

        var pollError: String?
        switch sRes {
        case .success(let fetched):
            if !fetched.equalsIgnoringUptime(status) { status = fetched }
            if uptimeStore.uptimeSeconds != fetched.uptimeSeconds {
                uptimeStore.uptimeSeconds = fetched.uptimeSeconds
            }
        case .failure(let error):
            pollError = error.localizedDescription
        }
        switch cRes {
        case .success(let fetched):
            if activeConnections != fetched { activeConnections = fetched }
        case .failure(let error):
            pollError = error.localizedDescription
        }
        switch dRes {
        case .success(let fetched):
            if devices != fetched { devices = fetched }
        case .failure(let error):
            pollError = error.localizedDescription
        }
        if case .success(let fetched) = wRes, webUIConfig != fetched {
            webUIConfig = fetched
        }
        if case .success(let settings) = csRes {
            syncControl.applyContactSyncEnabled(settings.syncEnabled)
        }
        switch uRes {
        case .success(var fetched):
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
                UserDefaults.standard.set(Array(migratedHidden), forKey: AppDefaultsKey.hiddenLANEndpoints)
            }
            let reportedHidden = Set(fetched.lan.filter { $0.hidden == true }.map(\.baseUrl))
            let changedVPN = fetched.lan.contains { $0.vpn != nil && $0.vpn != isVPN($0.baseUrl) }
            if changedVPN || fetched.lan.contains(where: { $0.hidden == nil }) || reportedHidden != hiddenLANBaseURLs.intersection(Set(fetched.lan.map(\.baseUrl))) {
                let overrides = fetched.lan.first?.vpn == nil ? nil : vpnOverrides
                if let updated = try? await client.setLANVisibility(hiddenLANBaseURLs, vpnOverrides: overrides) {
                    fetched = updated
                }
            }
            applyURLs(fetched)
        case .failure(let error):
            pollError = error.localizedDescription
        }

        autoApplyDefaultLANBindIfNeeded()
        notifications.seed(from: status?.notifications)
        await refreshStats(force: false)
        if !testContactRestoredForSession {
            testContactRestoredForSession = true
            if developerModeEnabled && UserDefaults.standard.bool(forKey: AppDefaultsKey.debugTestContactEnabled) {
                if let info = try? await client.testContactInfo(), !info.enabled {
                    _ = try? await client.setTestContact(enabled: true)
                }
            }
        }
        if lastPollError != pollError { lastPollError = pollError }
        syncControl.updateEnvironment(
            reachable: reachable,
            lastSyncError: syncDiagnostics?.lastSyncError
        )
    }

    private func captureResult<T>(_ work: () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await work()) }
        catch { return .failure(error) }
    }

    /// Ensures a legacy loopback bind on a companion-managed server automatically upgrades to LAN.
    private func autoApplyDefaultLANBindIfNeeded() {
        guard !didAutoApplyLANBind else { return }
        let backend = BackendController.shared
        guard serverDisplayState(process: backend.processState, reachable: reachable) != .externalUnmanaged else { return }
        guard let listen = status?.address.listen, !listen.isEmpty else { return }
        let host: String
        let port: String
        if let idx = listen.lastIndex(of: ":") {
            host = String(listen[listen.startIndex..<idx])
            port = String(listen[listen.index(after: idx)...])
        } else {
            return
        }
        guard ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host.lowercased()),
              let portNum = Int(port), (1...65535).contains(portNum) else { return }
        didAutoApplyLANBind = true
        backend.bindAddress = "0.0.0.0:\(portNum)"
        backend.restart()
    }

    private func clearServerSnapshot() {
        if status != nil { status = nil }
        if uptimeStore.uptimeSeconds != nil { uptimeStore.uptimeSeconds = nil }
        if stats != nil { stats = nil }
        if statsUnsupported { statsUnsupported = false }
        lastStatsFetchAt = .distantPast
        if !devices.isEmpty { devices = [] }
        if !activeConnections.isEmpty { activeConnections = [] }
        if urls != nil { urls = nil }
        if webUIConfig != nil { webUIConfig = nil }
        if webUIError != nil { webUIError = nil }
        if lastSyncDiagnostics != nil { lastSyncDiagnostics = nil }
        lastSyncedContactRevision = nil
        testContactRestoredForSession = false
    }

    private func applyURLs(_ fetched: ServerURLs) {
        if urls != fetched {
            urls = fetched
        }
        let serverPublic = fetched.public.baseUrl
        if publicURLInput == lastSeededPublicURL, publicURLInput != serverPublic {
            publicURLInput = serverPublic
        }
        lastSeededPublicURL = serverPublic
    }

    // MARK: - Public endpoint actions

    func savePublicURL() async {
        guard let client = apiClient else { return }
        publicBusy = true
        defer { publicBusy = false }
        do {
            let updated = try await client.setPublicURL(
                publicURLInput.trimmingCharacters(in: .whitespacesAndNewlines),
                verifyTLS: true,
                preferred: urls?.preferredPairingEndpoint ?? "auto"
            )
            applyURLs(updated)
            publicCheckResult = nil
            dismissError()
        } catch {
            reportActionError(L10n.localized("Could not save public URL: \(error.localizedDescription)"))
        }
    }

    func validatePublicURL() async {
        guard let client = apiClient else { return }
        publicBusy = true
        defer { publicBusy = false }
        do {
            publicCheckResult = try await client.checkPublicURL()
            await refresh()
        } catch {
            reportActionError(L10n.localized("Could not validate public URL: \(error.localizedDescription)"))
        }
    }

    // MARK: - Web UI actions

    func setWebUIEnabled(_ enabled: Bool) async {
        guard let client = apiClient else { return }
        webUIBusy = true
        webUIError = nil
        defer { webUIBusy = false }
        do {
            webUIConfig = try await client.updateWebUIConfig(enabled: enabled)
            await refreshDevicesOnly()
        } catch {
            webUIError = error.localizedDescription
        }
    }

    func saveWebUIPassword(_ password: String, enable: Bool? = nil) async -> Bool {
        guard let client = apiClient else { return false }
        webUIBusy = true
        webUIError = nil
        defer { webUIBusy = false }
        do {
            webUIConfig = try await client.updateWebUIConfig(enabled: enable, password: password, revokeSessions: true)
            await refreshDevicesOnly()
            return true
        } catch {
            webUIError = error.localizedDescription
            return false
        }
    }

    func revokeAllWebSessions() async {
        guard let client = apiClient else { return }
        webUIBusy = true
        webUIError = nil
        defer { webUIBusy = false }
        do {
            webUIConfig = try await client.revokeAllWebSessions()
            await refreshDevicesOnly()
        } catch {
            webUIError = error.localizedDescription
        }
    }

    // MARK: - Contacts cache sync (revision-gated)

    func syncContactCacheIfNeeded(contacts: ContactsStore) async {
        guard contacts.loaded, authValid, let client = apiClient else { return }
        let revision = contacts.contactRevision
        if lastSyncedContactRevision == revision { return }
        let entries = contacts.serverEntries
        let avatars = contacts.avatarUploadsByHash
        do {
            let missingHashes = try await client.putContactCache(entries)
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
            lastSyncedContactRevision = revision
        } catch {
            lastPollError = "contact cache — \(error.localizedDescription)"
        }
    }

    // MARK: - IMCore helper install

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
            guard let client = apiClient else {
                helperInstallMessage = L10n.localized("Installed the IMCore helper at \(path). Start the server to turn on Edit, Unsend, and Delete.")
                return
            }
            do {
                let caps = try await client.refreshMessageActions()
                await refresh()
                helperInstallMessage = installResultMessage(state: caps.state ?? .missing, path: path)
            } catch {
                BackendController.shared.restart()
                helperInstallMessage = L10n.localized("Installed the IMCore helper at \(path). Restarting the server to apply…")
                refreshAfterBackendStart()
            }
        }
    }

    func rescanIMCoreHelper() {
        guard !helperInstalling, let client = apiClient else { return }
        helperInstalling = true
        helperInstallMessage = nil
        Task { @MainActor in
            defer { helperInstalling = false }
            do {
                let caps = try await client.refreshMessageActions()
                await refresh()
                helperInstallMessage = installResultMessage(state: caps.state ?? .missing, path: caps.helper ?? "~/.micago/bin")
            } catch {
                helperInstallMessage = L10n.localized("Could not re-scan: \(error.localizedDescription)")
            }
        }
    }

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
                helperInstallMessage = L10n.localized("No IMCore helper was installed.")
                return
            }
            guard let client = apiClient else {
                helperInstallMessage = L10n.localized("Removed the IMCore helper.")
                return
            }
            do {
                _ = try await client.refreshMessageActions()
                await refresh()
                helperInstallMessage = L10n.localized("Removed the IMCore helper.")
            } catch {
                helperInstallMessage = L10n.localized("Removed the IMCore helper. Restart the server to refresh its status.")
            }
        }
    }

    var helperInstalledOnDisk: Bool { IMCoreHelperInstaller.isInstalled }

    private func installResultMessage(state: MessageActionState, path: String) -> String {
        switch state {
        case .ready:
            return L10n.localized("The IMCore helper is ready. Edit, Unsend, and Delete are available.")
        case .notRunnable:
            return L10n.localized("Installed at \(path), but the helper won\u{2019}t run. Check that macOS allows it to run.")
        case .unsupportedSelectors:
            return L10n.localized("Installed, but this version of macOS doesn’t offer the IMCore actions, so Edit, Unsend, and Delete stay off.")
        case .missing, .unknown:
            return L10n.localized("Installed the IMCore helper at \(path), but the backend still reports it as unavailable.")
        }
    }

    // MARK: - Sync control diagnostics

    var syncControlDiagnosticsText: String {
        var lines = ["micaGO Sync Control diagnostics"]
        lines.append("server: \(baseURL?.absoluteString ?? "—")")
        lines.append("reachable: \(reachable)  authValid: \(authValid)")
        lines.append("loaded: chats \(syncControl.chatsList.count) · rules \(syncControl.syncRules?.rules.count ?? 0)")
        lines.append("error: \(syncControl.loadError ?? "none")")
        lines.append("pollDiagnostic: \(lastPollError ?? "none")")
        return lines.joined(separator: "\n")
    }

    // MARK: - Devices

    func refreshDevicesOnly() async {
        guard let client = apiClient else { return }
        if let fetched = try? await client.devices(), devices != fetched {
            devices = fetched
        }
    }

    func deleteDevice(deviceID: String) async {
        guard let client = apiClient else { return }
        do {
            try await client.deleteDevice(deviceID: deviceID)
            devices.removeAll { $0.id == deviceID }
            await refreshDevicesOnly()
        } catch {
            reportActionError("Could not revoke device: \(error.localizedDescription)")
        }
    }

    @discardableResult
    func renameDevice(deviceID: String, name: String) async -> Bool {
        guard let client = apiClient else { return false }
        do {
            let updated = try await client.renameDevice(deviceID: deviceID, name: name)
            if let idx = devices.firstIndex(where: { $0.id == deviceID }) {
                devices[idx] = updated
            } else {
                await refreshDevicesOnly()
            }
            return true
        } catch {
            reportActionError(error.localizedDescription)
            return false
        }
    }
}
