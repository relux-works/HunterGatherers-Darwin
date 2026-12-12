import Foundation
import HunterGatherersCore
import HunterGatherersGameLoop
import Relux

extension EntryPoint {
    /// Called on launch - prepares tile data but does NOT start the game.
    /// The game starts when the user presses "Start Game" in the setup sheet.
    @MainActor
    static func prepareGameData() async {
        guard await GameDataLoader.shared.shouldLoad else { return }
        do {
            try await GameDataLoader.shared.loadTileData()
        } catch {
            print("[GameDataLoader] failed: \(error)")
        }
    }

    /// Starts a game with the given player configurations.
    @MainActor
    static func startGame(with playerConfigs: [UI.GameBoard.PlayerConfig]) async {
        do {
            let setup = try await GameDataLoader.shared.makeSetup(players: playerConfigs.map { $0.toPlayer() })
            await HotseatGameStore.shared.startNewGame(setup: setup)
            await actions {
                GameEffect.startGame(setup)
            }
        } catch {
            print("[GameDataLoader] startGame failed: \(error)")
        }
    }

    /// Restarts the game with the current player setup (used for database mode changes).
    @MainActor
    static func restartGame() async {
        do {
            // Reload tile data in case database mode changed
            try await GameDataLoader.shared.reloadTileData()
            let setup = try await GameDataLoader.shared.makeSetup(players: [
                Player(color: .yellow),
                Player(color: .red),
                Player(color: .blue)
            ])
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
    static func continueSavedHotseatGame() async {
        guard let save = await HotseatGameStore.shared.load() else { return }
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

    private var didLoad = false
    private var cachedDefinitions: [TileDefinition]?
    private var cachedDecks: TileDeckSet?

    var shouldLoad: Bool {
        get async {
            guard !didLoad else { return false }
            didLoad = true
            return true
        }
    }

    func loadTileData() async throws {
        let savedMode = UserDefaults.standard.string(forKey: "tileDatabaseMode")
        let mode = savedMode.flatMap(TileDatabaseMode.init(rawValue:)) ?? .new
        let resourceName = mode.filename

        print("[GameDataLoader] Loading DB: \(resourceName)")

        let loader = TileDefinitionLoader(bundle: .main, resourceName: resourceName)
        let startTileID = "START_01"
        let definitions = try await loader.loadDefinitions()

        guard definitions.first(where: { $0.id == startTileID }) != nil else {
            throw TileDataError.missingStartTile
        }

        let decks = try TileDeckBuilder().makeDecks(
            from: definitions,
            startTileID: startTileID
        )

        cachedDefinitions = definitions
        cachedDecks = decks
    }

    func reloadTileData() async throws {
        cachedDefinitions = nil
        cachedDecks = nil
        try await loadTileData()
    }

    func makeSetup(players: [Player]) async throws -> GameSetup {
        let rules = GameRuleset(rawValue: UserDefaults.standard.string(forKey: GameBoardPreferenceKey.sharedRuleset.rawValue) ?? "") ?? .classic
        guard let definitions = cachedDefinitions, let decks = cachedDecks else {
            try await loadTileData()
            guard let definitions = cachedDefinitions, let decks = cachedDecks else {
                throw TileDataError.missingStartTile
            }
            return GameSetup(
                tileDefinitions: definitions,
                decks: decks,
                players: players, ruleset: rules
            )
        }

        return GameSetup(
            tileDefinitions: definitions,
            decks: decks,
            players: players, ruleset: rules
        )
    }
}
