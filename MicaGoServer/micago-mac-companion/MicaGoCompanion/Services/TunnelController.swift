import Foundation
import Combine

/// Lifecycle of the companion-launched cloudflared tunnel.
enum TunnelState: Equatable {
    case stopped
    case starting
    case running
    case failed(String)
    case runningExternally
    case unknown
}

/// Optional integration with an already-configured Cloudflare Tunnel.
@MainActor
final class TunnelController: ObservableObject {
    static let shared = TunnelController()

    // Discovery
    @Published private(set) var installed = false
    @Published private(set) var configFound = false
    @Published private(set) var tunnelName = "micago-server"
    @Published private(set) var publicHostname = ""
    @Published private(set) var cloudflaredPath: String?

    // Runtime
    @Published private(set) var state: TunnelState = .stopped
    @Published private(set) var logLines: [String] = []
    @Published private(set) var lastError: String?
    @Published private(set) var retryDelay: TimeInterval?

    // Persisted settings
    @Published var startWithServer: Bool {
        didSet {
            defaults.set(startWithServer, forKey: AppDefaultsKey.tunnelStartWithServer)
            if !startWithServer { cancelRecovery() }
        }
    }
    @Published var stopWithServer: Bool {
        didSet {
            defaults.set(stopWithServer, forKey: AppDefaultsKey.tunnelStopWithServer)
            if stopWithServer && lastObservedServerHealthy == false { stop() }
        }
    }

    var publicURL: String { publicHostname.isEmpty ? "" : "https://\(publicHostname)" }

    private var process: Process?
    private var intentionalStop = false
    private let defaults: UserDefaults
    private let externalProbe: () async -> Bool
    private let makeProcess: (String, String) -> Process
    private let sleep: (TimeInterval) async throws -> Void
    private let uptime: () -> TimeInterval
    private var recovery = TunnelRecovery()
    private var retryTask: Task<Void, Never>?
    private var launchTask: Task<Void, Never>?
    private var retryGeneration = UUID()
    private var processGeneration: UUID?
    private var outputHandle: FileHandle?
    private var connectedAt: TimeInterval?
    private var restartAfterTermination = false
    private var quitting = false
    private var lifecycleGeneration = UUID()
    private var discoveryGeneration = UUID()
    private var processOutput = ""
    private static let maxLogLines = 200

    init(
        defaults: UserDefaults = .standard,
        configuration: (path: String, tunnelName: String)? = nil,
        externalProbe: @escaping () async -> Bool = {
            await Task.detached(priority: .utility) { TunnelController.externalTunnelRunning() }.value
        },
        makeProcess: @escaping (String, String) -> Process = { path, name in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: path)
            proc.arguments = ["tunnel", "run", name]
            return proc
        },
        sleep: @escaping (TimeInterval) async throws -> Void = { seconds in
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        },
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.defaults = defaults
        self.externalProbe = externalProbe
        self.makeProcess = makeProcess
        self.sleep = sleep
        self.uptime = uptime
        startWithServer = defaults.bool(forKey: AppDefaultsKey.tunnelStartWithServer)
        stopWithServer = defaults.bool(forKey: AppDefaultsKey.tunnelStopWithServer)
        if let configuration {
            cloudflaredPath = configuration.path
            tunnelName = configuration.tunnelName
            installed = true
            configFound = true
        } else {
            refreshDiscovery()
        }
    }

    var isProcessAlive: Bool {
        switch state {
        case .starting, .running: return true
        default: return false
        }
    }

    var hasUnregisteredTunnel: Bool {
        guard !intentionalStop else { return false }
        switch state {
        case .starting, .failed: return true
        case .stopped: return startWithServer && lastObservedServerHealthy == true
        default: return false
        }
    }

    // MARK: - Discovery (async, never blocks the main thread)

    private struct Discovery: Sendable {
        let cloudflaredPath: String?
        let configFound: Bool
        let tunnelName: String?
        let publicHostname: String?
        let externalRunning: Bool
    }

    func refreshDiscovery() {
        let generation = UUID()
        discoveryGeneration = generation
        let observedLifecycle = lifecycleGeneration
        let probe = externalProbe
        Task { @MainActor [weak self] in
            async let pathAndConfig: (String?, (tunnelName: String?, hostname: String?)?) = Task.detached(priority: .utility) {
                (Self.findCloudflared(), Self.readConfigFile())
            }.value
            async let external = probe()
            let ((path, config), externalRunning) = await (pathAndConfig, external)
            let discovery = Discovery(
                cloudflaredPath: path,
                configFound: config != nil,
                tunnelName: config?.tunnelName,
                publicHostname: config?.hostname,
                externalRunning: externalRunning
            )
            self?.apply(discovery, generation: generation, observedLifecycle: observedLifecycle)
        }
    }

    private func apply(_ d: Discovery, generation: UUID, observedLifecycle: UUID) {
        guard discoveryGeneration == generation, !quitting else { return }
        cloudflaredPath = d.cloudflaredPath
        installed = d.cloudflaredPath != nil
        configFound = d.configFound
        if let name = d.tunnelName, !name.isEmpty { tunnelName = name }
        if let host = d.publicHostname, !host.isEmpty, publicHostname.isEmpty {
            publicHostname = host
        }
        if process == nil && lifecycleGeneration == observedLifecycle {
            if d.externalRunning {
                cancelRecovery()
                lastError = nil
                state = .runningExternally
            } else if state == .runningExternally {
                state = .stopped
            }
        }
    }

    private nonisolated static func readConfigFile() -> (tunnelName: String?, hostname: String?)? {
        let path = (NSHomeDirectory() as NSString).appendingPathComponent(".cloudflared/config.yml")
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return nil
        }
        var name: String?
        var hostname: String?
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("tunnel:") {
                let v = line.dropFirst("tunnel:".count).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if !v.isEmpty { name = v }
            } else if line.hasPrefix("- hostname:") || line.hasPrefix("hostname:") {
                let v = line.replacingOccurrences(of: "- hostname:", with: "")
                    .replacingOccurrences(of: "hostname:", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if !v.isEmpty && hostname == nil { hostname = v }
            }
        }
        return (name, hostname)
    }

    /// Locates cloudflared in common install paths, then the login-shell PATH.
    /// Drains stdout before waitUntilExit with a watchdog timeout to prevent deadlocks.
    private nonisolated static func findCloudflared() -> String? {
        let fm = FileManager.default
        let candidates = [
            "/opt/homebrew/bin/cloudflared",
            "/usr/local/bin/cloudflared",
            "/usr/bin/cloudflared",
        ]
        for c in candidates where fm.isExecutableFile(atPath: c) {
            return c
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-lc", "command -v cloudflared"]
        proc.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let watchdog = DispatchWorkItem {
                if proc.isRunning { proc.terminate() }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: watchdog)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            watchdog.cancel()
            guard proc.terminationStatus == 0 else { return nil }
            let out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !out.isEmpty, fm.isExecutableFile(atPath: out) { return out }
        } catch {}
        return nil
    }

    /// True if a `cloudflared tunnel run` process is already running.
    private nonisolated static func externalTunnelRunning() -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        proc.arguments = ["-f", "cloudflared tunnel run"]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let watchdog = DispatchWorkItem {
                if proc.isRunning { proc.terminate() }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: watchdog)
            proc.waitUntilExit()
            watchdog.cancel()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - Lifecycle

    func start() {
        guard !quitting, process == nil else { return }
        lifecycleGeneration = UUID()
        cancelRecovery()
        recovery.arm()
        launch()
    }

    private func launch() {
        guard !quitting, process == nil, recovery.enabled else { return }
        let launchGen = UUID()
        lifecycleGeneration = launchGen
        intentionalStop = false
        guard let path = cloudflaredPath, configFound else {
            cancelRecovery()
            let reason = cloudflaredPath == nil
                ? "cloudflared is not installed." : "No ~/.cloudflared/config.yml found."
            state = .failed(reason)
            lastError = reason
            return
        }

        launchTask?.cancel()
        let probe = externalProbe
        launchTask = Task { @MainActor [weak self] in
            let isExternal = await probe()
            guard let self, !Task.isCancelled, !self.quitting,
                  self.process == nil, self.recovery.enabled,
                  self.lifecycleGeneration == launchGen else { return }
            self.launchTask = nil
            if isExternal {
                self.cancelRecovery()
                self.lastError = nil
                self.state = .runningExternally
                self.appendLog("a cloudflared tunnel is already running (not launched by micaGO)")
                return
            }
            self.spawnProcess(path: path)
        }
    }

    private func spawnProcess(path: String) {
        lastError = nil
        connectedAt = nil
        processOutput = ""
        state = .starting
        let generation = UUID()
        processGeneration = generation
        let proc = makeProcess(path, tunnelName)
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        outputHandle = pipe.fileHandleForReading
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            guard let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in
                guard let self, self.processGeneration == generation, !self.intentionalStop else { return }
                self.processOutput += text
                while let end = self.processOutput.firstIndex(of: "\n") {
                    let line = String(self.processOutput[..<end])
                    self.processOutput.removeSubrange(...end)
                    self.appendLog(line)
                    if line.contains("Registered tunnel connection") { self.markRunning() }
                }
            }
        }
        proc.terminationHandler = { [weak self] p in
            let code = p.terminationStatus
            Task { @MainActor in self?.handleTermination(code: code, generation: generation) }
        }
        do {
            try proc.run()
            process = proc
            appendLog("started cloudflared tunnel run \(tunnelName)")
        } catch {
            releaseProcess()
            state = .failed("could not launch cloudflared: \(error.localizedDescription)")
            lastError = error.localizedDescription
            appendLog("error: \(error.localizedDescription)")
            scheduleRecovery()
        }
    }

    func stop() {
        lifecycleGeneration = UUID()
        launchTask?.cancel()
        launchTask = nil
        cancelRecovery()
        restartAfterTermination = false
        intentionalStop = true
        guard let proc = process else {
            if state != .runningExternally { state = .stopped; lastError = nil }
            return
        }
        appendLog("stopping tunnel…")
        if proc.isRunning { proc.terminate() }
    }

    func restart() {
        guard !quitting else { return }
        stop()
        if process != nil {
            restartAfterTermination = true
        } else {
            start()
        }
    }

    private var lastObservedServerHealthy: Bool?

    func serverHealthChanged(healthy: Bool) {
        let action = TunnelAutopilot.decide(
            previousHealthy: lastObservedServerHealthy,
            healthy: healthy,
            startWithServer: startWithServer,
            stopWithServer: stopWithServer,
            tunnelUsable: installed && configFound,
            tunnelStopped: state == .stopped,
            tunnelProcessAlive: process != nil
        )
        let previousHealthy = lastObservedServerHealthy
        lastObservedServerHealthy = healthy
        if previousHealthy == true && !healthy && stopWithServer && recovery.enabled {
            stop()
            return
        }
        switch action {
        case .none: break
        case .start: start()
        case .stop: stop()
        }
    }

    func shutdownForQuit() {
        quitting = true
        stop()
    }

    private func markRunning() {
        if state == .starting {
            connectedAt = uptime()
            state = .running
            appendLog("tunnel connected")
        }
    }

    private func releaseProcess() {
        lifecycleGeneration = UUID()
        outputHandle?.readabilityHandler = nil
        outputHandle = nil
        process = nil
        processGeneration = nil
    }

    private func handleTermination(code: Int32, generation: UUID) {
        guard processGeneration == generation else { return }
        let stableFor = connectedAt.map { uptime() - $0 } ?? 0
        connectedAt = nil
        releaseProcess()
        if intentionalStop {
            state = .stopped
            lastError = nil
            appendLog("tunnel stopped")
            if restartAfterTermination && !quitting {
                restartAfterTermination = false
                start()
            }
            return
        }
        let reason = code == 0 ? "tunnel exited" : "tunnel exited (code \(code))"
        state = .failed(reason)
        lastError = reason
        appendLog(reason)
        recovery.didDisconnect(stableFor: stableFor)
        scheduleRecovery()
    }

    private func cancelRecovery() {
        retryTask?.cancel()
        retryTask = nil
        retryGeneration = UUID()
        retryDelay = nil
        restartAfterTermination = false
        recovery.cancel()
    }

    private func scheduleRecovery() {
        guard !quitting, process == nil, retryTask == nil,
              let delay = recovery.nextDelay() else { return }
        retryDelay = delay
        let generation = UUID()
        retryGeneration = generation
        appendLog("retrying tunnel in \(Int(delay))s")
        retryTask = Task { [weak self, sleep] in
            do { try await sleep(delay) } catch { return }
            guard let self, !Task.isCancelled, self.retryGeneration == generation else { return }
            self.retryTask = nil
            self.retryDelay = nil
            self.launch()
        }
    }

    private func appendLog(_ line: String) {
        var safe = line
        if safe.lowercased().contains("token") { safe = "<redacted line>" }
        logLines.append(safe)
        if logLines.count > Self.maxLogLines {
            logLines.removeFirst(logLines.count - Self.maxLogLines)
        }
    }
}
