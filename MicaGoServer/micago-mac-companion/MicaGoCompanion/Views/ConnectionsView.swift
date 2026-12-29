import SwiftUI
import AppKit

// MARK: - Connections page

struct ConnectionsPage: View {
    @State private var tailscale = Tailscale.installed()
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var backend: BackendController

    var body: some View {
        CreateConnectionCard()
        ConnectionEndpointsSection()
        WebUICard()
        CloudflareTunnelCard()
        if let cli = tailscale { TailscalePanel(cli: cli) }
        ServerBindAddressCard()
            .task {
                await model.refresh()
                if model.urls?.public.enabled == true, !model.publicBusy {
                    await model.validatePublicURL()
                }
            }
            .onChange(of: backend.processState) { _ in
                Task { await model.refresh() }
            }
    }
}

// MARK: - Create Connection

/// Displays the single-use invitation QR and routes, keeping the 1Hz countdown
/// timer scoped strictly to the remaining-time label while active.
private struct CreateConnectionCard: View {
    @EnvironmentObject var model: AppModel
    @State private var countdownExpired = false

    private var hasEndpoint: Bool { model.hasLanCandidate || model.hasPublicCandidate }

    private var isReady: Bool {
        !countdownExpired
            && model.pairingState == .active
            && !model.pairingCode.isEmpty
            && hasEndpoint
            && model.pairingExpiresAt > Int64(Date().timeIntervalSince1970 * 1000)
    }

    var body: some View {
        let ready = isReady
        let payload = ready ? model.pairingPayload : "{}"
        let qrImage = (ready && payload != "{}") ? QRCode.image(from: payload) : nil

        SectionCard(title: "Create Connection") {
            if ready {
                if let qrImage {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 200, height: 200)
                }
                HStack(spacing: 12) {
                    StatusFlag(on: model.visibleLANEndpoints.contains { !model.isVPN($0.baseUrl) }, label: "LAN")
                    if model.visibleLANEndpoints.contains(where: { model.isVPN($0.baseUrl) }) {
                        StatusFlag(on: true, label: "VPN")
                    }
                    StatusFlag(on: model.hasPublicCandidate, label: "Public")
                }
                .font(.caption)

                PairingCountdownText(expiresAt: model.pairingExpiresAt) {
                    countdownExpired = true
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { pairingActions(ready: ready, payload: payload) }
                VStack(alignment: .leading, spacing: 10) { pairingActions(ready: ready, payload: payload) }
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
        }
        .onChange(of: model.pairingCode) { _ in countdownExpired = false }
        .onChange(of: model.pairingExpiresAt) { _ in countdownExpired = false }
        .onChange(of: model.pairingState) { state in
            if state == .active { countdownExpired = false }
        }
    }

    @ViewBuilder
    private func pairingActions(ready: Bool, payload: String) -> some View {
        Button {
            Task { await model.refreshPairingCode() }
        } label: {
            Label("New pairing code", systemImage: "arrow.clockwise")
        }
        .disabled(!hasEndpoint || !model.reachable)

        if ready {
            Button {
                if payload != "{}" { copyToPasteboard(payload) }
            } label: {
                Label("Copy connection JSON", systemImage: "doc.on.doc")
            }
        }
    }
}

private struct PairingCountdownText: View {
    let expiresAt: Int64
    let onExpired: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(ceil(Double(expiresAt) / 1000 - context.date.timeIntervalSince1970)))
            Text(String(format: L10n.tr("pairing.remaining"), String(format: "%d:%02d", remaining / 60, remaining % 60)))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .onChange(of: remaining) { next in
                    if next <= 0 { onExpired() }
                }
        }
    }
}

private struct StatusFlag: View {
    let on: Bool
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: on ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(on ? Color.green : Color.secondary)
            Text(LocalizedStringKey(label)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Connection Endpoints

private struct ConnectionEndpointsSection: View {
    @EnvironmentObject var model: AppModel

    private var publicReachability: Reachability {
        if let check = model.publicCheckResult {
            return check.ok ? .yes : .no
        }
        return model.urls?.public.reachable ?? .unknown
    }

    var body: some View {
        SectionCard(title: "Connection Endpoints") {
            let endpoints = model.urls?.lan ?? []
            let lan = endpoints.filter { !model.isVPN($0.baseUrl) }
            let vpn = endpoints.filter { model.isVPN($0.baseUrl) }
            let pub = model.urls?.public
            let hasPublic = (pub?.enabled == true) && !(pub?.baseUrl.isEmpty ?? true)
            if lan.isEmpty && vpn.isEmpty && !hasPublic {
                Text("No local Wi-Fi or Ethernet address available.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(lan) { LANEndpointRow(endpoint: $0) }
            if !vpn.isEmpty {
                if !lan.isEmpty { Divider() }
                ForEach(vpn) { LANEndpointRow(endpoint: $0) }
            }
            if hasPublic, let pub {
                if !lan.isEmpty || !vpn.isEmpty { Divider() }
                HStack(spacing: 8) {
                    ReachableDot(publicReachability)
                    Text(L10n.tr("endpoint.public"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 34, alignment: .leading)
                    Text(pub.baseUrl)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button { copyToPasteboard(pub.baseUrl) } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless)
                }
                .padding(.vertical, 2)
            }
            if !model.hiddenLANBaseURLs.isEmpty {
                Button("Reset hidden LAN endpoints (\(model.hiddenLANBaseURLs.count))") {
                    model.resetHiddenLANEndpoints()
                }
                .controlSize(.small).font(.caption)
            }
        }
    }
}

private struct LANEndpointRow: View {
    @EnvironmentObject var model: AppModel
    let endpoint: ConnectionEndpoint

    var body: some View {
        let hidden = model.isLANHidden(endpoint.baseUrl)
        HStack(spacing: 8) {
            ReachableDot(endpoint.reachable)
            Text(model.isVPN(endpoint.baseUrl) ? L10n.tr("endpoint.virtualLan") : "LAN")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(minWidth: 34, alignment: .leading)
            Text(endpoint.baseUrl)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            if hidden {
                Text("hidden").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Toggle(L10n.tr("endpoint.virtualLan"), isOn: Binding(
                get: { model.isVPN(endpoint.baseUrl) },
                set: { model.setVPN(endpoint.baseUrl, enabled: $0) }
            ))
            .toggleStyle(.checkbox)
            .controlSize(.small)
            Button {
                model.setLANHidden(endpoint.baseUrl, hidden: !hidden)
            } label: {
                Image(systemName: hidden ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .help(hidden ? L10n.localized("Show this address for pairing") : L10n.localized("Hide this address from pairing"))
            Button { copyToPasteboard(endpoint.baseUrl) } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.borderless)
                .disabled(endpoint.baseUrl.isEmpty)
        }
        .opacity(hidden ? 0.55 : 1)
        .padding(.vertical, 2)
    }
}

private struct ReachableDot: View {
    let reachable: Reachability
    init(_ reachable: Reachability) { self.reachable = reachable }

    var body: some View {
        Circle().fill(color).frame(width: 8, height: 8)
    }

    private var color: Color {
        switch reachable {
        case .yes: return .green
        case .no: return .red
        case .unknown: return .secondary
        }
    }
}

// MARK: - Web UI

private struct WebUICard: View {
    @EnvironmentObject var model: AppModel
    @State private var passwordInput = ""
    @State private var editingPassword = false
    @State private var selectedURL = ""

    private struct WebAddressOption: Identifiable, Hashable {
        let label: String
        let url: String
        var id: String { url }
    }

    private var addressOptions: [WebAddressOption] {
        var list: [WebAddressOption] = []
        var seen = Set<String>()
        func add(_ tagKey: String, _ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
            list.append(WebAddressOption(label: "\(L10n.tr(tagKey)) · \(trimmed)", url: trimmed))
        }

        if let pub = model.urls?.public, pub.enabled, !pub.baseUrl.isEmpty {
            add("webui.addr.public", pub.baseUrl)
        }
        let lanEndpoints = model.visibleLANEndpoints
        for ep in lanEndpoints where model.isVPN(ep.baseUrl) {
            add("webui.addr.vpn", ep.baseUrl)
        }
        for ep in lanEndpoints where !model.isVPN(ep.baseUrl) {
            add("webui.addr.lan", ep.baseUrl)
        }
        if let local = model.baseURL?.absoluteString {
            add("webui.addr.local", local)
        }
        return list
    }

    private var activeURL: String? {
        let options = addressOptions
        guard !options.isEmpty else { return nil }
        if options.contains(where: { $0.url == selectedURL }) {
            return selectedURL
        }
        return options.first?.url
    }

    private var config: WebUIConfig {
        model.webUIConfig ?? WebUIConfig(enabled: false, hasPassword: false, activeSessions: 0, updatedAt: 0)
    }

    var body: some View {
        SectionCard {
            HStack(spacing: 8) {
                Text(L10n.tr("webui.title"))
                    .font(.title3).fontWeight(.semibold)
                HStack(spacing: 5) {
                    Circle()
                        .fill(config.enabled ? Color.green : Color.secondary)
                        .frame(width: 7, height: 7)
                    Text(config.enabled ? L10n.tr("webui.enabled") : L10n.tr("webui.disabled"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.webUIBusy {
                    ProgressView().controlSize(.small)
                }
                Toggle("", isOn: Binding(
                    get: { config.enabled },
                    set: { wantEnabled in
                        if wantEnabled && !config.hasPassword {
                            editingPassword = true
                            model.webUIError = L10n.tr("webui.needPassword")
                            return
                        }
                        Task { await model.setWebUIEnabled(wantEnabled) }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!model.reachable || model.webUIBusy)
            }

            if config.enabled, let urlStr = activeURL {
                let options = addressOptions
                HStack(spacing: 8) {
                    Text(L10n.tr("webui.url"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if options.count > 1 {
                        Picker("", selection: Binding(
                            get: { activeURL ?? "" },
                            set: { selectedURL = $0 }
                        )) {
                            ForEach(options) { option in
                                Text(option.label)
                                    .font(.system(.caption, design: .monospaced))
                                    .tag(option.url)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(options.first?.label ?? urlStr)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                    }
                    Button { copyToPasteboard(urlStr) } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("Copy")
                    if let url = URL(string: urlStr) {
                        Button(L10n.tr("webui.open")) {
                            NSWorkspace.shared.open(url)
                        }
                        .controlSize(.small)
                    }
                }
            }

            if !config.hasPassword || editingPassword {
                HStack(spacing: 8) {
                    SecureField(
                        config.hasPassword ? L10n.tr("webui.newPasswordPlaceholder") : L10n.tr("webui.passwordPlaceholder"),
                        text: $passwordInput
                    )
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .disabled(!model.reachable || model.webUIBusy)

                    Button(config.hasPassword ? L10n.tr("webui.savePassword") : L10n.tr("webui.saveAndEnable")) {
                        let pw = passwordInput
                        let shouldEnable: Bool? = config.hasPassword ? nil : true
                        Task {
                            if await model.saveWebUIPassword(pw, enable: shouldEnable) {
                                passwordInput = ""
                                editingPassword = false
                            }
                        }
                    }
                    .controlSize(.small)
                    .disabled(!model.reachable || model.webUIBusy || passwordInput.count < 6)

                    if config.hasPassword {
                        Button(L10n.tr("webui.cancel")) {
                            passwordInput = ""
                            editingPassword = false
                            model.webUIError = nil
                        }
                        .controlSize(.small)
                        .disabled(model.webUIBusy)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Text(String(format: L10n.tr("webui.sessions"), config.activeSessions))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.tr("webui.changePassword")) {
                        editingPassword = true
                        model.webUIError = nil
                    }
                    .controlSize(.small)
                    .disabled(!model.reachable || model.webUIBusy)

                    if config.activeSessions > 0 {
                        Button(L10n.tr("webui.signOutAll")) {
                            Task { await model.revokeAllWebSessions() }
                        }
                        .controlSize(.small)
                        .disabled(!model.reachable || model.webUIBusy)
                    }
                }
            }

            if let err = model.webUIError, !err.isEmpty {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Cloudflare Tunnel & Public URL

private struct CloudflareTunnelCard: View {
    @EnvironmentObject var tunnel: TunnelController
    @EnvironmentObject var model: AppModel

    var body: some View {
        SectionCard {
            HStack {
                Text("Cloudflare Tunnel")
                    .font(.title3).fontWeight(.semibold)
                if tunnel.installed {
                    tunnelStatusChip
                }
                Spacer()
                Button { tunnel.refreshDiscovery() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderless)
                .help("Re-check cloudflared/config")
            }

            if tunnel.installed {
                if !tunnel.publicURL.isEmpty && tunnel.publicURL != model.urls?.public.baseUrl {
                    CopyableRow(label: "Tunnel", value: tunnel.publicURL)
                }
                if let err = tunnel.lastError {
                    Text(err).font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let delay = tunnel.retryDelay {
                    Text(String(format: L10n.tr("tunnel.retry"), Int(delay)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Button { tunnel.start() } label: { Label("Start", systemImage: "play.fill") }
                        .disabled(!tunnel.installed || !tunnel.configFound || tunnel.isProcessAlive || tunnel.state == .runningExternally)
                    Button { tunnel.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                        .disabled(!tunnel.isProcessAlive && tunnel.retryDelay == nil)
                    Button { tunnel.restart() } label: { Label("Restart", systemImage: "arrow.clockwise") }
                        .disabled(!tunnel.installed || !tunnel.configFound)
                    Spacer()
                }
                HStack(spacing: 16) {
                    Toggle("Start tunnel with the server", isOn: $tunnel.startWithServer)
                        .font(.caption)
                    Toggle("Stop tunnel when the server stops", isOn: $tunnel.stopWithServer)
                        .font(.caption)
                }
                Divider()
            }

            PublicURLEditor()
        }
    }

    private var tunnelStatusChip: some View {
        let (color, label): (Color, String) = {
            switch tunnel.state {
            case .stopped: return (.secondary, L10n.localized("Stopped"))
            case .starting: return (.orange, L10n.localized("Starting…"))
            case .running: return (.green, L10n.localized("Running"))
            case .failed: return (.red, L10n.localized("Failed"))
            case .runningExternally: return (.blue, L10n.localized("Running externally"))
            case .unknown: return (.secondary, L10n.localized("Unknown"))
            }
        }()
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.leading, 6)
    }
}

private struct PublicURLEditor: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("https://micago.example.com", text: $model.publicURLInput)
                .textFieldStyle(.roundedBorder)
                .font(.system(.callout, design: .monospaced))

            if let warning = originWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 12) {
                Button("Save") { Task { await model.savePublicURL() } }
                    .disabled(model.publicBusy || originWarning != nil)
                Button("Validate Public URL") { Task { await model.validatePublicURL() } }
                    .disabled(model.publicBusy || (model.urls?.public.enabled != true))
                if model.publicBusy { ProgressView().controlSize(.small) }
                Spacer()
                if let pub = model.urls?.public, pub.enabled {
                    Button { copyToPasteboard(pub.baseUrl) } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless)
                }
            }

            if let status = publicStatusIcon {
                HStack(spacing: 6) {
                    Text("Public status:").font(.caption).foregroundStyle(.secondary)
                    Image(systemName: status.system)
                        .foregroundStyle(status.color)
                        .help(status.help)
                    if let pub = model.urls?.public, pub.enabled,
                       let hint = pub.providerHint, hint != "custom" {
                        Text("· \(providerLabel(hint))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var publicStatusIcon: (color: Color, system: String, help: String)? {
        if let r = model.publicCheckResult {
            if r.ok {
                return (.green, "checkmark.circle.fill", L10n.tr("publicStatus.ok"))
            }
            let detail = r.status > 0 ? "\(L10n.tr("publicStatus.unreachable")) (HTTP \(r.status))" : L10n.tr("publicStatus.unreachable")
            return (.orange, "exclamationmark.triangle.fill", detail)
        }
        guard let pub = model.urls?.public, pub.enabled else {
            return (.secondary, "minus.circle", L10n.tr("publicStatus.notConfigured"))
        }
        switch pub.reachable {
        case .yes: return (.green, "checkmark.circle.fill", L10n.tr("publicStatus.ok"))
        case .no: return (.orange, "exclamationmark.triangle.fill", L10n.tr("publicStatus.unreachable"))
        case .unknown: return (.secondary, "questionmark.circle", L10n.tr("publicStatus.unchecked"))
        }
    }

    private func providerLabel(_ hint: String) -> String {
        switch hint {
        case "cloudflare_tunnel": return "Cloudflare Tunnel"
        case "ngrok": return "Ngrok"
        case "tailscale": return "Tailscale"
        default: return hint
        }
    }

    private var originWarning: String? {
        let raw = model.publicURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return nil }
        guard let comps = URLComponents(string: raw),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = comps.host, !host.isEmpty else {
            return L10n.localized("Enter a full origin like https://micago.example.com")
        }
        if !(comps.path.isEmpty || comps.path == "/") {
            return L10n.localized("Remove the path. Enter only the origin, without /api, /ws, or any other path.")
        }
        if comps.query != nil || comps.fragment != nil {
            return L10n.localized("Remove the query or fragment. Enter only the origin.")
        }
        return nil
    }
}

// MARK: - Tailscale

private struct TailscalePanel: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(AppDefaultsKey.tailscaleServeOrigin) private var managedOrigin = ""
    @AppStorage(AppDefaultsKey.tailscaleServeTarget) private var managedTarget = ""
    @State private var node: Tailscale.Status?
    @State private var busy = false
    @State private var failure: String?
    let cli: Tailscale

    var body: some View {
        SectionCard(title: "Tailscale") {
            HStack {
                if let node {
                    Label(node.state, systemImage: node.ready ? "checkmark.circle" : "network.slash")
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Refresh") { Task { await refresh() } }.disabled(busy)
            }
            if let node, node.ready {
                CopyableRow(label: "HTTPS", value: node.origin)
                Text("Private HTTPS for your tailnet. Serve stays on after micaGO quits.")
                    .font(.caption).foregroundStyle(.secondary)
                switch node.mapping {
                case .available:
                    Button("Enable Tailscale Serve") {
                        Task { await change(node, start: true) }
                    }.disabled(busy || !model.reachable || model.publicBusy)
                case .proxy(let target) where node.origin == managedOrigin && target == managedTarget:
                    HStack {
                        Button("Stop Tailscale Serve") {
                            Task { await change(node, start: false) }
                        }.disabled(busy || model.publicBusy)
                        if model.baseURL?.absoluteString != target {
                            Text("The backend port changed. Stop and enable Serve again.")
                        } else if model.publicURLInput != node.origin {
                            Button("Fill remote address") { model.publicURLInput = node.origin }
                                .disabled(busy || model.publicBusy)
                        }
                    }
                default:
                    Text("Port 443 is managed outside micaGO. Existing rules are unchanged.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let failure { Text(LocalizedStringKey(failure)).foregroundStyle(.orange) }
        }
        .task { await refresh() }
    }

    private func refresh() async {
        busy = true
        defer { busy = false }
        failure = nil
        do { node = try await cli.status() }
        catch {
            node = nil
            failure = "Cannot read Tailscale status. Check the CLI and sign in."
        }
    }

    private func change(_ current: Tailscale.Status, start: Bool) async {
        guard let target = start ? model.baseURL?.absoluteString : managedTarget else { return }
        busy = true
        defer { busy = false }
        failure = nil
        do {
            node = try await cli.change(current, target: target, start: start)
            managedOrigin = start ? current.origin : ""
            managedTarget = start ? target : ""
            let previous = start ? "" : current.origin
            if !model.publicBusy, model.urls?.public.baseUrl == previous, model.publicURLInput == previous {
                model.publicURLInput = managedOrigin
                await model.savePublicURL()
            }
        } catch {
            await refresh()
            failure = "Could not change Serve. Check tailnet HTTPS permissions and port 443."
        }
    }
}

// MARK: - Server Bind Address

private enum BindMode: String, CaseIterable, Identifiable {
    case localNetwork, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .localNetwork: return L10n.localized("Local network")
        case .custom: return L10n.localized("Custom")
        }
    }
}

private struct ServerBindAddressCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var backend: BackendController

    @State private var mode: BindMode = .localNetwork
    @State private var host: String = "0.0.0.0"
    @State private var port: String = "3000"
    @State private var loaded = false

    var body: some View {
        SectionCard(title: "Server Bind Address") {
            Picker("", selection: $mode) {
                ForEach(BindMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: mode) { newMode in applyModeDefaults(newMode) }

            HStack(spacing: 8) {
                if mode == .custom {
                    TextField("Host", text: $host)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.callout, design: .monospaced))
                        .frame(maxWidth: 180)
                }
                Text("Port").foregroundStyle(.secondary)
                TextField("3000", text: $port)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.callout, design: .monospaced))
                    .frame(maxWidth: 90)
                Spacer()
            }

            if mode == .custom {
                Text("Examples: 192.168.1.23:3000 · 0.0.0.0:3000")
                    .font(.caption2).foregroundStyle(.secondary)
            }

            if let lan = model.urls?.lan.first {
                Text("Devices connect to: \(lan.baseUrl)")
                    .font(.caption).foregroundStyle(.secondary)
            } else if model.status?.address.listen.isEmpty == false {
                Text("Listening, but no LAN address was found. Check that this Mac is on Wi‑Fi or Ethernet.")
                    .font(.caption).foregroundStyle(.orange)
            } else {
                Text("Server is not running. The change applies the next time it starts.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if restartRequired {
                Text("Restart required for this change to take effect.")
                    .font(.caption).foregroundStyle(.orange)

                HStack(spacing: 12) {
                    Button { saveAndRestart() } label: { Label("Save & Restart", systemImage: "arrow.clockwise") }
                        .disabled(!isValid || !backend.binaryExists || displayState(backend, model) == .externalUnmanaged)
                    Spacer()
                }
            }

            if displayState(backend, model) == .externalUnmanaged {
                Text("Change the bind address in the external server's configuration.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear(perform: loadInitial)
    }

    private var portNumber: Int? {
        guard let n = Int(port.trimmingCharacters(in: .whitespaces)), (1...65535).contains(n) else { return nil }
        return n
    }

    private var isValid: Bool {
        guard portNumber != nil else { return false }
        if mode == .custom {
            return !host.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return true
    }

    private var desiredAddress: String {
        let p = port.trimmingCharacters(in: .whitespaces)
        switch mode {
        case .localNetwork: return "0.0.0.0:\(p)"
        case .custom: return "\(host.trimmingCharacters(in: .whitespaces)):\(p)"
        }
    }

    private var restartRequired: Bool {
        guard isValid else { return false }
        if let listen = model.status?.address.listen, !listen.isEmpty {
            return desiredAddress != listen
        }
        return desiredAddress != backend.effectiveBindAddress
    }

    private func loadInitial() {
        guard !loaded else { return }
        loaded = true
        let liveListen = model.status?.address.listen ?? ""
        let source = liveListen.isEmpty ? backend.effectiveBindAddress : liveListen
        let (h, p) = splitHostPort(source)
        host = h.isEmpty ? "0.0.0.0" : h
        port = p.isEmpty ? "3000" : p
        switch host {
        case "0.0.0.0", "", "127.0.0.1", "localhost", "::1": mode = .localNetwork
        default: mode = .custom
        }
    }

    private func applyModeDefaults(_ newMode: BindMode) {
        if newMode == .localNetwork { host = "0.0.0.0" }
    }

    private func saveAndRestart() {
        backend.bindAddress = desiredAddress
        backend.restart()
    }
}

private func splitHostPort(_ value: String) -> (String, String) {
    guard let idx = value.lastIndex(of: ":") else { return (value, "") }
    let host = String(value[value.startIndex..<idx])
    let port = String(value[value.index(after: idx)...])
    return (host, port)
}
