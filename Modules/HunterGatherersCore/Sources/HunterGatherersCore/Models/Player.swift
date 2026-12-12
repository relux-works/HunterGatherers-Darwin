import Foundation

public enum PlayerType: String, Codable, CaseIterable, Sendable {
    case localHuman = "LOCAL_HUMAN"
    case aiAgent = "AI_AGENT"
    case remoteNetwork = "REMOTE_NETWORK"
}

public enum PlayerColor: String, Codable, CaseIterable, Sendable {
    case yellow = "YELLOW"
    case red = "RED"
    case green = "GREEN"
    case blue = "BLUE"
    case violet = "VIOLET"
}

public struct PlayerInventory: Codable, Sendable {
    public var meepleCount: Int
    public var hutCount: Int

    public init(meepleCount: Int = 5, hutCount: Int = 3) {
        self.meepleCount = meepleCount
        self.hutCount = hutCount
    }
}

public struct Player: Identifiable, Codable, Sendable {
    public typealias ID = PlayerColor

    public let id: ID
    public var controller: PlayerType
    public var score: Int
    public var inventory: PlayerInventory
    public var winterCamp: Coordinate?

    public init(color: PlayerColor, controller: PlayerType = .localHuman, score: Int = 0, inventory: PlayerInventory = .init()) {
        self.id = color
        self.controller = controller
        self.score = score
        self.inventory = inventory
    }
}

public enum MeeplePose: String, Codable, CaseIterable, Sendable {
    case standing
    case lying
}

public enum Piece: Codable, Sendable, Equatable {
    case tribeMember(MeeplePose)
    case hut
}

public struct PiecePlacement: Codable, Sendable {
    public let coordinate: Coordinate
    public let connectionID: Int?

    public init(coordinate: Coordinate, connectionID: Int?) {
        self.coordinate = coordinate
        self.connectionID = connectionID
    }
}

public struct PieceOccupant: Codable, Sendable {
    public let player: PlayerColor
    public let piece: Piece
    public let placement: PiecePlacement?

    public init(player: PlayerColor, piece: Piece, placement: PiecePlacement? = nil) {
        self.player = player
        self.piece = piece
        self.placement = placement
    }
}
