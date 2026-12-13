import Foundation
import HunterGatherersGameLoop

enum CampSaveError: Error { case existingTable, sessionChanged, unreadableSave, invalidRoster, unsupportedEdition }

actor HotseatGameStore {
    // Keep the original HotseatSave keys at the top level, readable by older
    // installations. Clan names and emblems belong to the same atomic record.
    private struct Roster: Codable { let campPlayers: [UI.GameBoard.PlayerConfig]? }
    private struct Record: Encodable {
        let game: HotseatSave
        let players: [UI.GameBoard.PlayerConfig]?
        func encode(to encoder: any Encoder) throws {
            try game.encode(to: encoder)
            try Roster(campPlayers: players).encode(to: encoder)
        }
    }

    private enum Keys {
        static let hotseatSave = "com.tundraclans.huntergatherers.hotseat.save"
    }

    static let shared = HotseatGameStore()

    private let defaults: UserDefaults
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(defaults: @Sendable () -> UserDefaults = { .standard }) {
        self.defaults = defaults()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        self.encoder = encoder

        self.decoder = JSONDecoder()
    }

    func hasSave() -> Bool {
        defaults.data(forKey: Keys.hotseatSave) != nil
    }

    func load() -> HotseatSave? {
        guard let data = defaults.data(forKey: Keys.hotseatSave) else { return nil }
        return try? decoder.decode(HotseatSave.self, from: data)
    }

    func save(_ save: HotseatSave) {
        try? persist(save, players: savedPlayers())
    }

    func savedPlayers() -> [UI.GameBoard.PlayerConfig]? {
        guard let data = defaults.data(forKey: Keys.hotseatSave) else { return nil }
        return (try? decoder.decode(Roster.self, from: data))?.campPlayers
    }

    func resumeRecord() throws -> (HotseatSave, [UI.GameBoard.PlayerConfig]?) {
        guard let data = defaults.data(forKey: Keys.hotseatSave),
              let game = try? decoder.decode(HotseatSave.self, from: data) else { throw CampSaveError.unreadableSave }
        let colors = game.setup.players.map(\.id)
        guard (2...5).contains(colors.count), Set(colors).count == colors.count else { throw CampSaveError.unreadableSave }
        let players = (try? decoder.decode(Roster.self, from: data))?.campPlayers
        let valid = players.map {
            $0.map(\.color) == colors && Set($0.map(\.id)).count == $0.count
        } ?? false
        return (game, valid ? players : nil)
    }

    private func persist(_ game: HotseatSave, players: [UI.GameBoard.PlayerConfig]?) throws {
        let data = try encoder.encode(Record(game: game, players: players))
        defaults.set(data, forKey: Keys.hotseatSave)
    }

    func clear() {
        defaults.removeObject(forKey: Keys.hotseatSave)
    }

    func startNewGame(setup: GameSetup) {
        try? persist(.init(setup: setup, moves: []), players: nil)
    }

    func startConfiguredGame(setup: GameSetup, players: [UI.GameBoard.PlayerConfig], replacing: Bool) throws {
        guard replacing || !hasSave() else { throw CampSaveError.existingTable }
        try persist(.init(setup: setup, moves: []), players: players)
    }

    func appendMove(_ move: HotseatMove) {
        guard var current = load() else { return }
        if case let .commitTurn(request) = move,
           let lastMove = current.moves.last,
           case let .placeTile(coordinate, _) = lastMove,
           coordinate == request.coordinate,
           current.moves.count > current.undoLowerBound {
            current.moves.removeLast()
        }
        current.moves.append(move)
        switch move {
        case .commitTurn, .placeMeeple, .placeHut, .passMeepleAction:
            current.undoLowerBound = current.moves.count
        case .setDraftRotation, .placeTile, .returnMeeple:
            break
        }
        save(current)
    }

    @discardableResult
    func popLastMove() -> HotseatSave? {
        guard var current = load(), current.moves.count > current.undoLowerBound else { return nil }
        current.moves.removeLast()
        save(current)
        return current
    }

    @discardableResult
    func undoTurnToStart() -> HotseatSave? {
        guard var current = load() else { return nil }

        // If we have any uncommitted actions in the current turn, drop them to return to the
        // start of the turn (tile-in-hand).
        if current.moves.count > current.undoLowerBound {
            current.moves = Array(current.moves.prefix(current.undoLowerBound))
            save(current)
            return current
        }

        // If we're already at a commit boundary (start of the next turn), allow undoing the most
        // recently committed turn by rewinding to the previous boundary.
        guard current.undoLowerBound > 0 else { return nil }

        let lastCommittedIndex = current.undoLowerBound - 1
        var previousBoundary = 0
        if lastCommittedIndex > 0 {
            for index in stride(from: lastCommittedIndex - 1, through: 0, by: -1) {
                if current.moves[index].isTurnCommitMarker {
                    previousBoundary = index + 1
                    break
                }
            }
        }

        current.moves = Array(current.moves.prefix(previousBoundary))
        current.undoLowerBound = previousBoundary
        save(current)
        return current
    }
}

private extension HotseatMove {
    var isTurnCommitMarker: Bool {
        switch self {
        case .commitTurn, .placeMeeple, .placeHut, .passMeepleAction:
            return true
        case .setDraftRotation, .placeTile, .returnMeeple:
            return false
        }
    }
}
