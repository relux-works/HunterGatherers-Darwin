import Foundation
import HunterGatherersCore

public enum GameRuleset: String, Codable, CaseIterable, Sendable {
    case classic = "hg-classic"
    case tundra = "tundra-clans"

    public func campPoints(at location: Coordinate?, on board: BoardSnapshot) -> Int {
        guard self == .tundra, let location else { return 0 }
        return board.neighbors(of: location).count
    }
}

public struct GameSetup: Codable, Sendable {
    public let tileDefinitions: [TileDefinition]
    public let decks: TileDeckSet
    public let players: [Player]
    public let ruleset: GameRuleset
    public let rulesetVersion: Int
    public let startCoordinate: Coordinate

    public init(
        tileDefinitions: [TileDefinition],
        decks: TileDeckSet,
        players: [Player],
        startCoordinate: Coordinate = .init(x: 0, y: 0),
        ruleset: GameRuleset = .classic
    ) {
        self.tileDefinitions = tileDefinitions
        self.decks = decks
        self.players = players
        self.startCoordinate = startCoordinate
        self.ruleset = ruleset
        self.rulesetVersion = 1
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decodeIfPresent(Int.self, forKey: .rulesetVersion) ?? 1
        guard version == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .rulesetVersion, in: c, debugDescription: "Unsupported ruleset version")
        }
        try self.init(tileDefinitions: c.decode([TileDefinition].self, forKey: .tileDefinitions),
                      decks: c.decode(TileDeckSet.self, forKey: .decks),
                      players: c.decode([Player].self, forKey: .players),
                      startCoordinate: c.decode(Coordinate.self, forKey: .startCoordinate),
                      ruleset: c.decodeIfPresent(GameRuleset.self, forKey: .ruleset) ?? .classic)
    }
}

extension GameSetup: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String {
        prettyDescription
    }

    public var debugDescription: String {
        prettyDescription
    }

    private var prettyDescription: String {
        let totals = tileTotals()
        let playersText = players.map(\.id.rawValue).joined(separator: ", ")
        let regularList = decks.regularDeck.joined(separator: ", ")
        let menhirList = decks.menhirDeck.joined(separator: ", ")
        return "GameSetup totals total \(totals.total) | start \(totals.start) | regular \(totals.regular) | menhir \(totals.menhir) ; start \(decks.startTileID) @ \(startCoordinate) ; decks regular (\(decks.regularDeck.count)): [\(regularList)] ; menhir (\(decks.menhirDeck.count)): [\(menhirList)] ; players [\(playersText)]"
    }

    private func tileTotals() -> (total: Int, regular: Int, menhir: Int, start: Int) {
        let regular = tileDefinitions.filter { $0.deck == .regular }.count
        let menhir = tileDefinitions.filter { $0.deck == .menhir }.count
        let start = tileDefinitions.filter { $0.deck == .start }.count
        return (tileDefinitions.count, regular, menhir, start)
    }

    private func summarize(_ ids: [TileDefinition.ID], limit: Int = 6) -> String {
        guard ids.count > limit else { return ids.joined(separator: ", ") }
        let shown = ids.prefix(limit).joined(separator: ", ")
        return "\(shown), …(+\(ids.count - limit))"
    }
}

public struct TilePlacementRequest: Sendable {
    public let coordinate: Coordinate
    public let rotation: Rotation

    public init(coordinate: Coordinate, rotation: Rotation) {
        self.coordinate = coordinate
        self.rotation = rotation
    }
}

public struct MeeplePlacementRequest: Sendable {
    public let featureID: FeatureID
    public let pose: MeeplePose
    public let coordinate: Coordinate
    public let connectionID: Int

    public init(featureID: FeatureID, pose: MeeplePose, coordinate: Coordinate, connectionID: Int) {
        self.featureID = featureID
        self.pose = pose
        self.coordinate = coordinate
        self.connectionID = connectionID
    }
}

public struct HutPlacementRequest: Sendable {
    public let featureID: FeatureID
    public let coordinate: Coordinate
    public let connectionID: Int

    public init(featureID: FeatureID, coordinate: Coordinate, connectionID: Int) {
        self.featureID = featureID
        self.coordinate = coordinate
        self.connectionID = connectionID
    }
}

public struct DeckState: Codable, Equatable, Sendable {
    public var regularDeckCount: Int
    public var menhirDeckCount: Int
    public var regularTotalCount: Int
    public var menhirTotalCount: Int
    public var isBonusTurn: Bool

    public init(
        regularDeckCount: Int = 0,
        menhirDeckCount: Int = 0,
        regularTotalCount: Int = 0,
        menhirTotalCount: Int = 0,
        isBonusTurn: Bool = false
    ) {
        self.regularDeckCount = regularDeckCount
        self.menhirDeckCount = menhirDeckCount
        self.regularTotalCount = regularTotalCount
        self.menhirTotalCount = menhirTotalCount
        self.isBonusTurn = isBonusTurn
    }
}
