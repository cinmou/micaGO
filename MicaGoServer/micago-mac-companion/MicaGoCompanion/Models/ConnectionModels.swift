import Foundation

// Codable mirrors of GET /api/server/urls and the public-url endpoints.

/// Tri-state reachability decoded from JSON `true`, `false`, or `"unknown"`.
enum Reachability: Codable, Hashable {
    case yes
    case no
    case unknown

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let bool = try? container.decode(Bool.self) {
            self = bool ? .yes : .no
            return
        }
        if let string = try? container.decode(String.self) {
            switch string {
            case "true": self = .yes
            case "false": self = .no
            default: self = .unknown
            }
            return
        }
        self = .unknown
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .yes: try container.encode(true)
        case .no: try container.encode(false)
        case .unknown: try container.encode("unknown")
        }
    }
}

struct ConnectionEndpoint: Codable, Identifiable, Hashable {
    var kind: String
    var label: String
    var baseUrl: String
    var wsUrl: String
    var reachable: Reachability
    var hidden: Bool? = nil
    var vpn: Bool? = nil

    var id: String { baseUrl }
}

struct PublicEndpoint: Codable, Equatable {
    var enabled: Bool
    var kind: String?
    var baseUrl: String
    var wsUrl: String
    var reachable: Reachability
    var providerHint: String?
    var verifyTls: Bool
}

struct ServerURLs: Codable, Equatable {
    var lan: [ConnectionEndpoint]
    var `public`: PublicEndpoint
    var preferredPairingEndpoint: String
    var connectionRevision: String?
}

struct PublicURLCheckResult: Codable, Equatable {
    var ok: Bool
    var reachable: Bool
    var status: Int
    var baseUrl: String
    var message: String
}

struct WebUIConfig: Codable, Equatable {
    var enabled: Bool
    var hasPassword: Bool
    var activeSessions: Int
    var updatedAt: Int64
}
