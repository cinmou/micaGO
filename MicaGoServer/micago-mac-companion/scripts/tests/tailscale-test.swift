import Foundation

@main
struct TailscaleTests {
    static func main() async throws {
        precondition(isVPNAddress("https://100.64.0.0:3001"))
        precondition(isVPNAddress("https://100.127.255.255:3001"))
        precondition(!isVPNAddress("https://100.128.0.1:3001"))
        let cli = Tailscale(executable: CommandLine.arguments[1])
        let node = try await cli.status()
        precondition(node.ready && node.origin == "https://mac.example.ts.net")
        for json in [
            #"{"TCP":{"443":{"TCPForward":"127.0.0.1:80"}}}"#,
            #"{"Foreground":{"session":{"TCP":{"443":{"HTTPS":true}}}}}"#,
            #"{"AllowFunnel":{"mac.example.ts.net:443":true}}"#
        ] {
            let mapping = try Tailscale.mapping(Data(json.utf8), host: node.host)
            precondition(mapping == .occupied)
        }
        let target = "http://127.0.0.1:8080"
        let active = try await cli.change(node, target: target, start: true)
        precondition(active.mapping == .proxy(target))
        do {
            _ = try await cli.change(active, target: "http://127.0.0.1:3000", start: false)
            fatalError("Removed a different rule")
        } catch Tailscale.Failure.changed {}
        let stopped = try await cli.change(active, target: target, start: false)
        precondition(stopped.mapping == .available)
        print("Tailscale fixture passed")
    }
}
