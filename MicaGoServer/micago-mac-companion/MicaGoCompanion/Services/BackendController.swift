import Foundation
import AppKit
import Combine

/// Lifecycle state of the companion-launched backend process.
enum BackendProcessState: Equatable {
    case notInstalled
    case stopped
    case starting
    case running
    case stopping
    case exited(Int32)
    case failed(String)
}

/// Classified backend failure, used to drive remediation UI and suppress pointless auto-restarts.
enum BackendFailureKind: Equatable {
    case fullDiskAccess
    case addressInUse
    case messagesNotRunning
    case configInvalid
    case unknown
}

/// Isolated log store so backend stdout lines only invalidate LogsPage.
@MainActor
final class BackendLogStore: ObservableObject {
    @Published private(set) var lines: [String] = []
    private(set) var lastLine: String?
    private static let maxLogLines = 300

    func append(_ safeLine: String) {
        lines.append(safeLine)
        lastLine = safeLine
        if lines.count > Self.maxLogLines {
            lines.removeFirst(lines.count - Self.maxLogLines)
        }
    }

    func recentText(limit: Int = 30) -> String {
        lines.suffix(limit).joined(separator: "\n")
    }
}

/// Isolated, testable process manager for the bundled Go relay binary.
@MainActor
final class BackendController: ObservableObject {
    let logStore = BackendLogStore()

    @Published private(set) var processState: BackendProcessState = .stopped
    @Published private(set) var lastStderrLine: String?
    @Published private(set) var failureKind: BackendFailureKind?
    @Published private(set) var nextRestartInfo: String?
    @Published private(set) var binarySource: String = "none"
    @Published private(set) var launchedBindAddress: String?
    @Published private(set) var resolvedBinary: ResolvedBinary?
    @Published private(set) var launchedVersionLine: String?
    @Published private(set) var staleBinaryWarning: String?

    var hasUnrecoveredFailure: Bool {
        guard case .failed = processState else { return false }
        return !intentionalStop && (!autoRestart || restartWork == nil)
    }

    @Published var userBinaryPath: String {
        didSet {
            defaults.set(userBinaryPath, forKey: AppDefaultsKey.serverBinaryPath)
            refreshInstalledState()
        }
    }
    @Published var manageLifecycleWithApp: Bool {
        didSet { defaults.set(manageLifecycleWithApp, forKey: AppDefaultsKey.autoStartServer) }
    }
    @Published var autoRestart: Bool {
        didSet { defaults.set(autoRestart, forKey: AppDefaultsKey.autoRestartServer) }
    }
    @Published var launchHidden: Bool {
        didSet { defaults.set(launchHidden, forKey: AppDefaultsKey.launchHidden) }
    }
    @Published var hideDockIcon: Bool {
        didSet { defaults.set(hideDockIcon, forKey: AppDefaultsKey.hideDockIcon) }
    }
    @Published var bindAddress: String {
        didSet { defaults.set(bindAddress, forKey: AppDefaultsKey.serverBindAddress) }
    }

    private var process: Process?
    private var outputHandle: FileHandle?
    private var intentionalStop = false
    private var restartAfterStop = false
    private var restartAttempt = 0
    private var restartWork: DispatchWorkItem?
    private var healthyResetWork: DispatchWorkItem?
    private var freshnessGeneration = UUID()

    private let backoff: [TimeInterval] = [1, 2, 5, 15, 30, 60]
    private let maxConsecutiveCrashes = 5
    static let defaultLANBindAddress = "0.0.0.0:3000"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        userBinaryPath = defaults.string(forKey: AppDefaultsKey.serverBinaryPath) ?? ""
        manageLifecycleWithApp = defaults.object(forKey: AppDefaultsKey.autoStartServer) as? Bool ?? true
        autoRestart = defaults.bool(forKey: AppDefaultsKey.autoRestartServer)
        launchHidden = defaults.bool(forKey: AppDefaultsKey.launchHidden)
        hideDockIcon = defaults.bool(forKey: AppDefaultsKey.hideDockIcon)
        bindAddress = Self.normalizedLaunchBind(defaults.string(forKey: AppDefaultsKey.serverBindAddress))
        refreshInstalledState()
    }

    // MARK: - Binary resolution

    struct ResolvedBinary: Equatable {
        let path: String
        let source: String
    }

    /// Returns the cached resolved binary without disk I/O or log mutations.
    func resolveBinary() -> ResolvedBinary? {
        resolvedBinary
    }

    @discardableResult
    private func recomputeResolvedBinary(logWarnings: Bool = false) -> ResolvedBinary? {
        let fm = FileManager.default
        let envOverride = (ProcessInfo.processInfo.environment["MICAGO_BACKEND_BIN"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var next: ResolvedBinary?
        if !envOverride.isEmpty {
            if fm.isExecutableFile(atPath: envOverride) {
                next = ResolvedBinary(path: envOverride, source: "env-override")
            } else if logWarnings {
                appendLog("backend: MICAGO_BACKEND_BIN set to \(envOverride) but it is not an executable file — ignoring")
            }
        }
        if next == nil {
            let override = userBinaryPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !override.isEmpty, fm.isExecutableFile(atPath: override) {
                next = ResolvedBinary(path: override, source: "override")
            }
        }
        if next == nil, let bundled = Self.bundledBackendPath, fm.isExecutableFile(atPath: bundled) {
            next = ResolvedBinary(path: bundled, source: "bundled")
        }
        if next == nil {
            let def = (NSHomeDirectory() as NSString).appendingPathComponent(".micago/bin/micago")
            if fm.isExecutableFile(atPath: def) {
                next = ResolvedBinary(path: def, source: "default")
            }
        }
        if resolvedBinary != next {
            resolvedBinary = next
        }
        return next
    }

    private nonisolated static var bundledBackendPath: String? {
        Bundle.main.url(forAuxiliaryExecutable: "micago-server")?.path
            ?? Bundle.main.resourceURL?.appendingPathComponent("micago").path
    }

    private nonisolated static func modificationDate(_ path: String) -> Date {
        (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)
            .flatMap { $0 } ?? .distantPast
    }

    // MARK: - Version probing and binary freshness

    /// Runs `path --version` off-main, draining stdout before waiting to avoid pipe deadlock.
    nonisolated static func probeVersionLine(at path: String) async -> String? {
        await Task.detached(priority: .utility) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: path)
            proc.arguments = ["--version"]
            proc.standardInput = FileHandle.nullDevice
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            do { try proc.run() } catch { return nil }
            let watchdog = DispatchWorkItem {
                if proc.isRunning { proc.terminate() }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: watchdog)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            watchdog.cancel()
            guard proc.terminationStatus == 0 else { return nil }
            let line = String(data: data, encoding: .utf8)?
                .split(separator: "\n").first.map(String.init)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            return line.hasPrefix("MicaGoServer") ? line : nil
        }.value
    }

    /// Probes the resolved binary asynchronously and updates freshness state.
    func refreshBinaryFreshness() {
        let resolved = recomputeResolvedBinary(logWarnings: true)
        let gen = UUID()
        freshnessGeneration = gen
        guard let resolved else {
            launchedVersionLine = nil
            staleBinaryWarning = nil
            return
        }
        Task { [weak self] in
            let line = await Self.probeVersionLine(at: resolved.path)
            let warning: String? = await Task.detached(priority: .utility) {
                if line == nil {
                    return L10n.localized("The selected backend (\(resolved.source)) did not return a usable version. Check that the binary can run and supports --version.")
                }
                if resolved.source == "override" {
                    let overrideDate = Self.modificationDate(resolved.path)
                    let def = (NSHomeDirectory() as NSString).appendingPathComponent(".micago/bin/micago")
                    let newerCached = FileManager.default.isExecutableFile(atPath: def) && Self.modificationDate(def) > overrideDate
                    let bundled = Self.bundledBackendPath
                    let newerBundled = bundled.map { FileManager.default.isExecutableFile(atPath: $0) && Self.modificationDate($0) > overrideDate } ?? false
                    if newerCached || newerBundled {
                        return L10n.localized("A newer backend build exists, but the override path points to an older one. Clear the override or update it.")
                    }
                }
                return nil
            }.value
            guard let self, self.freshnessGeneration == gen else { return }
            self.launchedVersionLine = line
            self.staleBinaryWarning = warning
            if let line { self.appendLog("backend freshness: \(line) [\(resolved.source)] \(resolved.path)") }
            else { self.appendLog("backend freshness: --version probe failed for \(resolved.path)") }
        }
    }

    func restartWithLatestBackend() {
        appendLog("restart with latest backend requested")
        refreshBinaryFreshness()
        restart()
    }

    func revealBinaryInFinder() {
        guard let path = resolvedBinaryPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    var binaryExists: Bool { resolvedBinary != nil }

    var resolvedBinaryPath: String? { resolvedBinary?.path }

    var isProcessAlive: Bool {
        switch processState {
        case .running, .starting, .stopping: return true
        default: return false
        }
    }

    private func refreshInstalledState() {
        if let r = recomputeResolvedBinary(logWarnings: false) {
            binarySource = r.source
            if case .notInstalled = processState { processState = .stopped }
        } else {
            binarySource = "none"
            if process == nil { processState = .notInstalled }
        }
    }

    // MARK: - Lifecycle

    func start() {
        restartAfterStop = false
        restartWork?.cancel(); restartWork = nil
        guard process == nil else { return }
        guard let resolved = recomputeResolvedBinary(logWarnings: true) else {
            processState = .notInstalled
            binarySource = "none"
            appendLog("error: no runnable backend binary (set a path, or build the bundled binary)")
            return
        }

        binarySource = resolved.source
        intentionalStop = false
        failureKind = nil
        nextRestartInfo = nil
        processState = .starting
        refreshBinaryFreshness()

        let mtime = Self.modificationDate(resolved.path)
        appendLog("backend launch: source=\(resolved.source) path=\(resolved.path)")
        appendLog("backend launch: modified=\(mtime)")
        if resolved.source == "env-override" {
            appendLog("backend launch: using MICAGO_BACKEND_BIN override")
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: resolved.path)
        let addr = effectiveBindAddress
        proc.arguments = ["--addr", addr]

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        outputHandle = pipe.fileHandleForReading
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak proc] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            guard let proc, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in
                guard let self, self.process === proc else { return }
                for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
                    self.appendLog(String(line))
                }
            }
        }
        proc.terminationHandler = { [weak self] p in
            let code = p.terminationStatus
            Task { @MainActor in
                guard let self, self.process === p else { return }
                self.handleTermination(code: code)
            }
        }

        do {
            try proc.run()
            process = proc
            launchedBindAddress = addr
            processState = .running
            appendLog("started backend (\(resolved.source)): \(resolved.path) --addr \(addr)")
            scheduleHealthyReset()
        } catch {
            outputHandle?.readabilityHandler = nil
            outputHandle = nil
            process = nil
            processState = .failed("could not launch: \(error.localizedDescription)")
            appendLog("error: failed to start backend: \(error.localizedDescription)")
        }
    }

    var effectiveBindAddress: String {
        Self.normalizedLaunchBind(bindAddress)
    }

    private static func normalizedLaunchBind(_ raw: String?) -> String {
        let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch value.lowercased() {
        case "", "127.0.0.1:3000", "localhost:3000", "[::1]:3000", "::1:3000":
            return defaultLANBindAddress
        default:
            return value
        }
    }

    func stop() {
        restartAfterStop = false
        restartWork?.cancel(); restartWork = nil
        healthyResetWork?.cancel(); healthyResetWork = nil
        nextRestartInfo = nil
        intentionalStop = true
        guard let proc = process else { return }
        guard processState != .stopping else { return }
        processState = .stopping
        appendLog("stopping backend…")
        proc.terminate()
    }

    func restart() {
        if process != nil {
            stop()
            restartAfterStop = true
        } else {
            start()
        }
    }

    /// Sparkle owns application replacement; only stop the backend child we launched.
    func prepareForAppUpdate() {
        defaults.set(process?.isRunning == true, forKey: AppDefaultsKey.resumeAfterAppUpdate)
        shutdownForQuit()
    }

    func resumeAfterAppUpdateIfNeeded(externalReachable: Bool) async {
        guard defaults.bool(forKey: AppDefaultsKey.resumeAfterAppUpdate) else { return }
        for _ in 0..<10 where process != nil {
            try? await Task.sleep(for: .milliseconds(200))
        }
        var reachable = externalReachable
        if reachable {
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(200))
                await AppModel.shared.refresh()
                reachable = AppModel.shared.reachable
                if !reachable { break }
            }
        }
        defaults.removeObject(forKey: AppDefaultsKey.resumeAfterAppUpdate)
        guard process == nil, binaryExists, !reachable else { return }
        appendLog("app update: restoring previously running backend")
        start()
    }

    func autoStartIfNeeded(externalReachable: Bool) {
        guard manageLifecycleWithApp, process == nil, binaryExists, !externalReachable else { return }
        appendLog("auto-start: launching backend")
        start()
    }

    /// Stop our child on quit (respecting `manageLifecycleWithApp` when `onlyIfManaged` is true).
    func shutdownForQuit(onlyIfManaged: Bool = false) {
        restartAfterStop = false
        restartWork?.cancel(); restartWork = nil
        healthyResetWork?.cancel(); healthyResetWork = nil
        if onlyIfManaged && !manageLifecycleWithApp { return }
        intentionalStop = true
        process?.terminate()
    }

    // MARK: - Termination handling + auto-restart backoff

    private func handleTermination(code: Int32) {
        outputHandle?.readabilityHandler = nil
        outputHandle = nil
        process = nil
        launchedBindAddress = nil
        healthyResetWork?.cancel(); healthyResetWork = nil

        if intentionalStop {
            processState = .stopped
            nextRestartInfo = nil
            restartAttempt = 0
            appendLog("backend stopped")
            if restartAfterStop {
                restartAfterStop = false
                start()
            }
            return
        }

        let kind = classifyFailure()
        failureKind = kind
        let reason = summarize(kind: kind, code: code)
        processState = .failed(reason)
        appendLog("backend exited unexpectedly (code \(code)): \(reason)")
        scheduleRestartIfEnabled(kind: kind)
    }

    private func scheduleRestartIfEnabled(kind: BackendFailureKind) {
        guard autoRestart else { nextRestartInfo = nil; return }
        if kind == .fullDiskAccess {
            nextRestartInfo = L10n.localized("Will not auto-restart: Full Disk Access is required.")
            return
        }
        if restartAttempt >= maxConsecutiveCrashes {
            nextRestartInfo = L10n.localized("Stopped after \(maxConsecutiveCrashes) crashes. Start it manually.")
            return
        }
        let delay = backoff[min(restartAttempt, backoff.count - 1)]
        restartAttempt += 1
        nextRestartInfo = L10n.localized("Restarting in \(Int(delay))s (attempt \(restartAttempt) of \(maxConsecutiveCrashes))…")
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.autoRestart, !self.intentionalStop, self.process == nil else { return }
            self.start()
        }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func scheduleHealthyReset() {
        healthyResetWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, case .running = self.processState else { return }
            self.restartAttempt = 0
            self.nextRestartInfo = nil
        }
        healthyResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work)
    }

    // MARK: - Failure classification

    private func classifyFailure() -> BackendFailureKind {
        let recent = logStore.recentText(limit: 30).lowercased()
        if recent.contains("operation not permitted") || recent.contains("unable to open database file") {
            return .fullDiskAccess
        }
        if recent.contains("address already in use") || recent.contains("bind:") || recent.contains("eaddrinuse") {
            return .addressInUse
        }
        if recent.contains("auth token is empty") ||
            recent.contains("read config file") ||
            recent.contains("write config file") ||
            recent.contains("stat config file") ||
            recent.contains("parse config file") ||
            recent.contains("create config directory") ||
            recent.contains("parse sync.") ||
            recent.contains("parse --sync-interval") ||
            recent.contains("invalid notifications.") ||
            recent.contains("invalid network.preferred_pairing_endpoint") ||
            recent.contains("invalid public_base_url") ||
            recent.contains("public_base_url must") {
            return .configInvalid
        }
        if recent.contains("messages") && recent.contains("not running") {
            return .messagesNotRunning
        }
        return .unknown
    }

    private func summarize(kind: BackendFailureKind, code: Int32) -> String {
        switch kind {
        case .fullDiskAccess: return L10n.localized("Full Disk Access is required to read the Messages database.")
        case .addressInUse: return L10n.localized("The listen address is already in use. Another server may be running.")
        case .configInvalid:
            if let last = lastStderrLine, !last.isEmpty {
                return L10n.localized("Server config error: \(last)")
            }
            return L10n.localized("The server configuration is missing or invalid (~/.micago/config.yaml).")
        case .messagesNotRunning: return L10n.localized("Messages.app is required for sending.")
        case .unknown: return lastStderrLine ?? "Backend exited with code \(code)."
        }
    }

    // MARK: - Logs (with token redaction)

    private static let hexRegex = try! NSRegularExpression(pattern: "[0-9a-fA-F]{24,}")
    private static let bearerRegex = try! NSRegularExpression(pattern: "(?i)bearer\\s+\\S+")

    private func appendLog(_ line: String) {
        let safe = Self.redact(line)
        logStore.append(safe)
        lastStderrLine = safe
    }

    /// Mask long hex values and bearer credentials in captured process output.
    static func redact(_ line: String) -> String {
        var out = hexRegex.stringByReplacingMatches(
            in: line,
            range: NSRange(line.startIndex..., in: line),
            withTemplate: "••••"
        )
        out = bearerRegex.stringByReplacingMatches(
            in: out,
            range: NSRange(out.startIndex..., in: out),
            withTemplate: "Bearer ••••"
        )
        return out
    }
}

// MARK: - Combined display state (process + reachability)

enum ServerDisplayState: Equatable {
    case notInstalled
    case stopped
    case starting
    case running
    case startingUnreachable
    case stopping
    case externalUnmanaged
    case crashed

    var label: String {
        switch self {
        case .notInstalled: return L10n.localized("No backend installed")
        case .stopped: return L10n.localized("Stopped")
        case .starting, .startingUnreachable: return L10n.localized("Starting…")
        case .running: return L10n.localized("Running")
        case .stopping: return L10n.localized("Stopping…")
        case .externalUnmanaged: return L10n.localized("External server (unmanaged)")
        case .crashed: return L10n.localized("Crashed")
        }
    }

    var compactLabel: String {
        switch self {
        case .notInstalled: return L10n.localized("Not installed")
        case .stopped: return L10n.localized("Stopped")
        case .starting, .startingUnreachable: return L10n.localized("Starting…")
        case .running: return L10n.localized("Running")
        case .stopping: return L10n.localized("Stopping…")
        case .externalUnmanaged: return L10n.localized("External")
        case .crashed: return L10n.localized("Crashed")
        }
    }

    var isHealthyDot: Bool {
        switch self {
        case .running, .externalUnmanaged: return true
        default: return false
        }
    }
}

func serverDisplayState(process: BackendProcessState, reachable: Bool) -> ServerDisplayState {
    switch process {
    case .running:
        return reachable ? .running : .startingUnreachable
    case .starting:
        return .starting
    case .stopping:
        return .stopping
    case .notInstalled:
        return reachable ? .externalUnmanaged : .notInstalled
    case .stopped:
        return reachable ? .externalUnmanaged : .stopped
    case .exited, .failed:
        return reachable ? .externalUnmanaged : .crashed
    }
}
