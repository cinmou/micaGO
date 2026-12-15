import Foundation
import Network

func isVPNAddress(_ baseURL: String) -> Bool {
    guard let host = URL(string: baseURL)?.host, let address = IPv4Address(host) else { return false }
    let bytes = address.rawValue
    return bytes[0] == 100 && (64...127).contains(bytes[1])
}

/// Only the tailnet HTTPS root can be managed by this panel.
struct Tailscale {
    enum Mapping: Equatable { case available, proxy(String), occupied }
    struct Status {
        let state: String
        let host: String
        var mapping: Mapping = .available
        var origin: String { "https://" + host }
        var ready: Bool { state == "Running" && host.hasSuffix(".ts.net") }
    }

    enum Failure: Error { case cli, changed, serve }
    let executable: String

    static func installed() -> Tailscale? {
        let paths = ["/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale",
                     "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
                     FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Tailscale.app/Contents/MacOS/Tailscale").path]
        return paths.first(where: FileManager.default.isExecutableFile(atPath:)).map(Tailscale.init)
    }

    static func mapping(_ data: Data, host: String) throws -> Mapping {
        let json = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        if json is NSNull { return .available }
        typealias Object = [String: Any]
        guard let config = json as? Object else { throw Failure.cli }
        let key = host + ":443"
        func listener(_ section: Object) -> Object? {
            (section["TCP"] as? Object)?["443"] as? Object
        }
        let foreground = config["Foreground"] as? [String: Object] ?? [:]
        if foreground.values.contains(where: { listener($0) != nil }) ||
            (config["AllowFunnel"] as? [String: Bool])?[key] == true { return .occupied }
        let web = (config["Web"] as? [String: Object])?[key]
        guard let tcp = listener(config) else { return web == nil ? .available : .occupied }
        guard tcp["HTTPS"] as? Bool == true,
              let handlers = web?["Handlers"] as? [String: Object],
              let target = handlers["/"]?["Proxy"] as? String else { return .occupied }
        return .proxy(target)
    }

    func status() async throws -> Status {
        let data = try await run(["status", "--json", "--peers=false"])
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let state = json?["BackendState"] as? String else { throw Failure.cli }
        let name = (json?["Self"] as? [String: Any])?["DNSName"] as? String ?? ""
        var result = Status(state: state, host: name.trimmingCharacters(in: CharacterSet(charactersIn: ".")))
        if result.ready {
            result.mapping = try await Self.mapping(run(["serve", "status", "--json"]), host: result.host)
        }
        return result
    }

    func change(_ previous: Status, target: String, start: Bool) async throws -> Status {
        let current = try await status()
        guard current.ready, current.host == previous.host,
              current.mapping == (start ? .available : .proxy(target)) else { throw Failure.changed }
        let args = ["serve", "--bg", "--https=443", "--set-path=/", start ? target : "off"]
        _ = try await run(args)
        let updated = try await status()
        guard updated.host == current.host,
              start ? updated.mapping == .proxy(target) : updated.mapping != .proxy(target) else { throw Failure.serve }
        return updated
    }

    // Drain stdout before waiting (status JSON can exceed the pipe buffer).
    // Serve may wait for browser approval. Never put CLI output in app logs.
    private func run(_ args: [String]) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = args
                process.environment = ProcessInfo.processInfo.environment.merging(["TAILSCALE_BE_CLI": "1"]) { _, value in value }
                process.standardInput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                let output = Pipe()
                process.standardOutput = output
                do { try process.run() } catch { continuation.resume(throwing: error); return }
                DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
                    if process.isRunning { process.terminate() }
                }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus == 0 { continuation.resume(returning: data) }
                else { continuation.resume(throwing: Failure.cli) }
            }
        }
    }
}
