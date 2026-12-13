import Foundation
import HunterGatherersCore
import HunterGatherersGameLoop
import Relux

extension EntryPoint {
    /// Called on launch - prepares tile data but does NOT start the game.
    /// The game starts when the user presses "Start Game" in the setup sheet.
    @MainActor
    static func prepareGameData() async {
        let mode = UserDefaults.standard.string(forKey: GameBoardPreferenceKey.tileDatabaseMode.rawValue)
            .flatMap(TileDatabaseMode.init(rawValue:)) ?? .new
        _ = try? await GameDataLoader.shared.definitions(named: mode.filename)
    }

    /// Validate the requested edition before replacing a stored game or changing the visible table.
    @MainActor
    static func startGame(with clans: [UI.GameBoard.PlayerConfig], rules: GameRuleset, resourceName: String,
                          replacing: Bool, store: HotseatGameStore = .shared,
                          beforeStart: @MainActor () -> Void) async throws {
        let setup = try await GameDataLoader.shared.makeSetup(players: clans.map { $0.toPlayer() },
                                                              rules: rules, resourceName: resourceName)
        try await store.startConfiguredGame(setup: setup, players: clans, replacing: replacing)
        beforeStart()
        await actions { GameEffect.startGame(setup) }
    }

    /// Restarts the game with the current player setup (used for database mode changes).
    @MainActor
    static func restartGame() async {
        do {
            // Reload tile data in case database mode changed
            let mode = UserDefaults.standard.string(forKey: GameBoardPreferenceKey.tileDatabaseMode.rawValue)
                .flatMap(TileDatabaseMode.init(rawValue:)) ?? .new
            let rules = UserDefaults.standard.string(forKey: GameBoardPreferenceKey.sharedRuleset.rawValue)
                .flatMap(GameRuleset.init(rawValue:)) ?? .classic
            let setup = try await GameDataLoader.shared.makeSetup(players: [
                Player(color: .yellow),
                Player(color: .red),
                Player(color: .blue)
            ], rules: rules, resourceName: mode.filename)
            await HotseatGameStore.shared.startNewGame(setup: setup)
            await actions {
                GameEffect.startGame(setup)
            }
        } catch {
            print("[GameDataLoader] restartGame failed: \(error)")
        }
    }

    @MainActor
    static func hasSavedHotseatGame() async -> Bool {
        await HotseatGameStore.shared.hasSave()
    }

    @MainActor
    static func continueSavedHotseatGame(beforeRestore: @MainActor (HotseatSave, [UI.GameBoard.PlayerConfig]?) -> Void) async {
        guard let save = await HotseatGameStore.shared.load() else { return }
        let profiles = await HotseatGameStore.shared.savedPlayers()
        beforeRestore(save, profiles)
        await restoreHotseatGame(save)
    }

    @MainActor
    static func discardSavedHotseatGame() async {
        await HotseatGameStore.shared.clear()
    }

    @MainActor
    static func recordHotseatMove(_ move: HotseatMove) async {
        await HotseatGameStore.shared.appendMove(move)
    }

    @MainActor
    static func undoLastHotseatMove() async {
        guard let save = await HotseatGameStore.shared.undoTurnToStart() else { return }
        await restoreHotseatGame(save)
    }

    @MainActor
    static func popLastHotseatMove() async {
        _ = await HotseatGameStore.shared.popLastMove()
    }

    @MainActor
    private static var hotseatRestoreTask: Task<Void, Never>?

    @MainActor
    private static func restoreHotseatGame(_ save: HotseatSave) async {
        // Serialize restores: the dispatcher is reentrant, so a second Undo/Continue tap
        // mid-replay would interleave two startGame + move sequences and corrupt the board.
        while let running = hotseatRestoreTask {
            await running.value
        }

        let task = Task { @MainActor in
            await actions { UI.GameBoard.Action.setHotseatRestoreInProgress(true) }
            await actions { GameEffect.startGame(save.setup) }
            for move in save.moves {
                await actions { makeEffect(for: move) }
            }
            // Cleared in-line (not via a detached defer) so the flag cannot flip off while
            // a later restore is still replaying.
            await actions { UI.GameBoard.Action.setHotseatRestoreInProgress(false) }
        }
        hotseatRestoreTask = task
        await task.value
        if hotseatRestoreTask == task {
            hotseatRestoreTask = nil
        }
    }

    private static func makeEffect(for move: HotseatMove) -> GameEffect {
        switch move {
        case let .commitTurn(request):
            return .commitTurn(request)
        case let .setDraftRotation(rotation):
            return .setDraftRotation(rotation)
        case let .placeTile(coordinate, rotation):
            return .placeTile(.init(coordinate: coordinate, rotation: rotation))
        case let .placeMeeple(featureID, pose, coordinate, connectionID):
            return .placeMeeple(.init(featureID: featureID, pose: pose, coordinate: coordinate, connectionID: connectionID))
        case let .placeHut(featureID, coordinate, connectionID):
            return .placeHut(.init(featureID: featureID, coordinate: coordinate, connectionID: connectionID))
        case .passMeepleAction:
            return .passMeepleAction
        case let .returnMeeple(featureID, occupantIndex, player, piece):
            return .returnMeeple(.init(featureID: featureID, occupantIndex: occupantIndex, player: player, piece: piece))
        }
    }
}

private actor GameDataLoader {
    static let shared = GameDataLoader()

    private var cached: (name: String, definitions: [TileDefinition])?

    func definitions(named resourceName: String) async throws -> [TileDefinition] {
        if let cached, cached.name == resourceName { return cached.definitions }
        let definitions = try await TileDefinitionLoader(bundle: .main, resourceName: resourceName).loadDefinitions()
        guard definitions.contains(where: { $0.id == "START_01" }) else { throw TileDataError.missingStartTile }
        cached = (resourceName, definitions)
        return definitions
    }

    func makeSetup(players: [Player], rules: GameRuleset, resourceName: String) async throws -> GameSetup {
        let definitions = try await definitions(named: resourceName)
        let decks = try TileDeckBuilder().makeDecks(from: definitions, startTileID: "START_01")
        return GameSetup(tileDefinitions: definitions, decks: decks, players: players, ruleset: rules)
    }
}
