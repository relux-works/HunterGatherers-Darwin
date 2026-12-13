import Foundation

/// One microphone can be heard for each clan. Keep an individual subscription failure
/// until that participant supplies audio, withdraws that publication, or leaves the table.
struct AppleVoiceReception: Equatable {
    private struct Peer: Equatable {
        let instance: ObjectIdentifier
        var missing: String?
        var withdrawn = Set<String>()
    }

    private var peers: [String: Peer] = [:]
    func isUnavailable(_ member: String) -> Bool { peers[member]?.missing != nil }

    mutating func arrived(_ member: String, participant: ObjectIdentifier) {
        if let prior = peers[member], prior.instance != participant { peers.removeValue(forKey: member) }
    }

    mutating func failed(_ member: String, participant: ObjectIdentifier, track: String, hearingAudio: Bool) {
        var state = peers[member].flatMap { $0.instance == participant ? $0 : nil } ?? Peer(instance: participant)
        if hearingAudio { state.missing = nil }
        else if !state.withdrawn.contains(track) { state.missing = track }
        peers[member] = state
    }

    mutating func heard(_ member: String, participant: ObjectIdentifier, track: String) {
        var state = peers[member].flatMap { $0.instance == participant ? $0 : nil } ?? Peer(instance: participant)
        state.missing = nil
        state.withdrawn.remove(track)
        peers[member] = state
    }

    mutating func withdrew(_ member: String, participant: ObjectIdentifier, track: String) {
        var state = peers[member] ?? Peer(instance: participant)
        guard state.instance == participant else { return }
        state.withdrawn.insert(track)
        if state.missing == track { state.missing = nil }
        peers[member] = state
    }

    mutating func departed(_ participant: ObjectIdentifier) { peers = peers.filter { $0.value.instance != participant } }
    mutating func retain(_ roster: Set<String>) { peers = peers.filter { roster.contains($0.key) } }

}

/// Keep the same touch target alive until the release edge, even after publication has started.
struct AppleVoiceHold {
    private(set) var down = false
    func offered(listening: Bool, changing: Bool) -> Bool { down || (listening && !changing) }
    mutating func begin(listening: Bool, changing: Bool) -> Bool {
        guard listening, !changing, !down else { return false }
        down = true
        return true
    }
    mutating func end() -> Bool {
        guard down else { return false }
        down = false
        return true
    }
}
