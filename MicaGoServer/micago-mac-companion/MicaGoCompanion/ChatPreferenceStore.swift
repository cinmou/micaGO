import SwiftUI

struct ChatPreference: Codable, Equatable {
    var chatGuid: String
    var hidden: Bool
    var revision: Int64
}

struct ChatPreferencesResponse: Codable {
    var serverId: String
    var revision: Int64
    var data: [ChatPreference]
}

struct ChatPreferenceChange: Codable, Equatable {
    var chatGuid: String
    var hidden: Bool
    var baseRevision: Int64
}

struct ChatPreferenceMutation: Codable, Equatable {
    var serverId: String
    var mutationId: String
    var changes: [ChatPreferenceChange]
}

@MainActor
final class ChatPreferenceStore: ObservableObject {
    private struct State: Codable, Equatable {
        var serverId: String?
        var rows: [String: ChatPreference] = [:]
        var queue: [ChatPreferenceMutation] = []
        var conflicts: [ChatPreferenceMutation] = []
    }
    private let key = "chat.preferences.v1"
    private let defaults: UserDefaults
    private var state: State
    private var lastPersistedState: State?
    private var syncing = false
    @Published private(set) var hidden: Set<String> = []
    @Published private(set) var errorKey: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var busy = false
    var hasConflicts: Bool { !state.conflicts.isEmpty }
    var pending: Bool { !state.queue.isEmpty }
    var ready: Bool { state.serverId != nil }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode(State.self, from: data) {
            state = saved
            lastPersistedState = saved
        } else {
            state = State()
        }
        publish(forcePersist: false)
    }

    private func publish(forcePersist: Bool = false) {
        if forcePersist || state != lastPersistedState {
            defaults.set(try? JSONEncoder().encode(state), forKey: key)
            lastPersistedState = state
        }
        var result = Set(state.rows.values.filter(\.hidden).map(\.chatGuid))
        for change in state.queue.flatMap(\.changes) {
            if change.hidden { result.insert(change.chatGuid) }
            else { result.remove(change.chatGuid) }
        }
        if hidden != result {
            hidden = result
        }
    }

    private func setError(key nextKey: String?, message nextMessage: String?) {
        if errorKey != nextKey { errorKey = nextKey }
        if errorMessage != nextMessage { errorMessage = nextMessage }
    }

    func sync(client: APIClient, background: Bool = false) async {
        guard !syncing else { return }
        syncing = true
        let showBusy = !background || !state.queue.isEmpty
        if showBusy && !busy { busy = true }
        defer {
            syncing = false
            if busy { busy = false }
            publish()
        }
        do {
            let snapshot = try await client.chatPreferences()
            if let old = state.serverId, old != snapshot.serverId {
                defaults.set(try? JSONEncoder().encode(state), forKey: key + "." + old)
                if let saved = defaults.data(forKey: key + "." + snapshot.serverId) {
                    state = try JSONDecoder().decode(State.self, from: saved)
                } else { state = State() }
            }
            state.serverId = snapshot.serverId
            state.rows = Dictionary(uniqueKeysWithValues: snapshot.data.map { ($0.chatGuid, $0) })
            while let mutation = state.queue.first {
                if !busy { busy = true }
                do {
                    let reply = try await client.patchChatPreferences(mutation)
                    state.queue.removeFirst()
                    for row in reply.data {
                        if (state.rows[row.chatGuid]?.revision ?? 0) <= row.revision {
                            state.rows[row.chatGuid] = row
                        }
                        let old = mutation.changes.first { $0.chatGuid == row.chatGuid }?.baseRevision
                        for i in state.queue.indices {
                            for j in state.queue[i].changes.indices {
                                if state.queue[i].changes[j].chatGuid == row.chatGuid,
                                   state.queue[i].changes[j].baseRevision == old {
                                    state.queue[i].changes[j].baseRevision = row.revision
                                }
                            }
                        }
                    }
                } catch APIError.status(409, _) {
                    let fresh = try await client.chatPreferences()
                    guard fresh.serverId == state.serverId else { throw APIError.status(409) }
                    state.conflicts.append(state.queue.removeFirst())
                    state.rows = Dictionary(uniqueKeysWithValues: fresh.data.map { ($0.chatGuid, $0) })
                }
                publish()
            }
            setError(key: hasConflicts ? "prefs.conflict" : nil, message: nil)
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch let error as URLError where [
            .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost,
            .dnsLookupFailed, .networkConnectionLost, .timedOut,
        ].contains(error.code) {
            setError(key: "prefs.offline", message: nil)
        } catch {
            setError(key: nil, message: error.localizedDescription)
        }
    }

    func setHidden(_ guid: String, hidden: Bool, client: APIClient?) async {
        await setHiddenBatch([(guid, hidden)], client: client)
    }

    func setHiddenBatch(_ updates: [(String, Bool)], client: APIClient?) async {
        guard !busy, let server = state.serverId, !updates.isEmpty else { return }
        var deduped: [(String, Bool)] = []
        var seen: [String: Int] = [:]
        for (guid, value) in updates {
            if let idx = seen[guid] {
                deduped[idx] = (guid, value)
            } else {
                seen[guid] = deduped.count
                deduped.append((guid, value))
            }
        }
        let changes = deduped.map { guid, value in
            ChatPreferenceChange(
                chatGuid: guid,
                hidden: value,
                baseRevision: state.rows[guid]?.revision ?? 0
            )
        }
        state.queue.append(ChatPreferenceMutation(
            serverId: server,
            mutationId: UUID().uuidString,
            changes: changes
        ))
        publish()
        if let client {
            if syncing {
                for _ in 0..<20 where syncing {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
            }
            await sync(client: client, background: false)
        } else {
            setError(key: "prefs.offline", message: nil)
        }
    }

    func resolve(useMine: Bool, client: APIClient?) async {
        guard !busy else { return }
        if useMine, let server = state.serverId {
            var desired: [String: Bool] = [:]
            for change in state.conflicts.flatMap(\.changes) { desired[change.chatGuid] = change.hidden }
            for (guid, hidden) in desired {
                state.queue.append(ChatPreferenceMutation(serverId: server, mutationId: UUID().uuidString,
                    changes: [ChatPreferenceChange(chatGuid: guid, hidden: hidden, baseRevision: state.rows[guid]?.revision ?? 0)]))
            }
        }
        state.conflicts.removeAll()
        setError(key: nil, message: nil)
        publish()
        if let client { await sync(client: client, background: false) }
    }
}
