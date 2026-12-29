import Foundation

/// One connection candidate for the unified payload. `kind` is "lan" or "public".
struct ConnectionCandidate: Codable, Equatable {
    let kind: String
    let baseUrl: String
    let wsUrl: String
    var vpn: Bool? = nil
}

struct PairingPayload: Codable, Equatable {
    struct IndexedCandidate: Codable, Equatable {
        let kind: String
        let baseUrl: String
        let wsUrl: String
        let priority: Int
        let vpn: Bool?
    }

    let version: Int
    let tlsFingerprint: String
    let expiresAt: Int64
    let pairingCode: String
    let serverName: String
    let configRevision: String
    let candidates: [IndexedCandidate]
}

private let pairingPayloadEncoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return encoder
}()

/// Encodes the visible LAN routes and optional public route in a v4 invitation.
/// Invalid or empty candidates produce "{}", which the UI treats as unavailable.
func unifiedConnectionPayload(
    lan lanCandidates: [ConnectionCandidate],
    publicCandidate: ConnectionCandidate?,
    pairingCode: String,
    serverName: String,
    configRevision: String,
    tlsFingerprint: String,
    expiresAt: Int64
) -> String {
    var all = lanCandidates
    if let publicCandidate { all.append(publicCandidate) }

    guard !all.isEmpty, tlsFingerprint.count == 64, expiresAt > 0,
          all.allSatisfy({ $0.baseUrl.hasPrefix("https://") && $0.wsUrl.hasPrefix("wss://") }) else {
        return "{}"
    }

    let indexed = all.enumerated().map { index, c in
        PairingPayload.IndexedCandidate(
            kind: c.kind,
            baseUrl: c.baseUrl,
            wsUrl: c.wsUrl,
            priority: index + 1,
            vpn: c.vpn
        )
    }

    let payload = PairingPayload(
        version: 4,
        tlsFingerprint: tlsFingerprint,
        expiresAt: expiresAt,
        pairingCode: pairingCode,
        serverName: serverName,
        configRevision: configRevision,
        candidates: indexed
    )
    guard let data = try? pairingPayloadEncoder.encode(payload),
          let json = String(data: data, encoding: .utf8) else {
        return "{}"
    }
    return json
}
