import Foundation

public enum TableRules: String, Codable, CaseIterable, Sendable {
    case classic = "hg-classic"
    case tundra = "tundra-clans"
}

public struct TablePoint: Codable, Hashable, Sendable {
    public let x, y: Int
    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }
}

public struct TableAnchor: Codable, Hashable, Sendable { public let x, y: Double }

public struct TablePlacement: Codable, Hashable, Sendable {
    public let x, y, rotation: Int
    public var point: TablePoint { .init(x: x, y: y) }
}

public struct TableOccupant: Codable, Hashable, Sendable {
    public let player, connection: Int
    public let role: String
    public let anchor: TableAnchor
}

public struct TableTile: Codable, Hashable, Sendable {
    public let id: String
    public let x, y, rotation: Int
    public let occupant: TableOccupant?
    public let winterCamp: Bool?
    public var point: TablePoint { .init(x: x, y: y) }
}

public struct TablePlayer: Codable, Equatable, Sendable {
    public let name: String
    public let score, meeples, huts: Int
    public let camp: TablePoint?
}

public struct TableAction: Codable, Identifiable, Equatable, Sendable {
    public let id, role: String
    public let connection, x, y: Int?
    public let anchor: TableAnchor?
}

/// The confirmed board against which a player began a draft. Presence and chat updates do not advance it.
public struct TableMoveContext: Codable, Hashable, Sendable {
    public let tableID, epoch, memberID: String
    public let gameRevision: Int

    public init(_ room: TableRoom) {
        tableID = room.tableId
        epoch = room.epoch
        memberID = room.memberId
        gameRevision = room.gameRevision
    }
}

public struct TableMove: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case place, action }
    public let type: Kind
    public let x, y, rotation: Int?
    public let id: String?
    public init(placement: TablePlacement) {
        type = .place
        x = placement.x
        y = placement.y
        rotation = placement.rotation
        id = nil
    }
    public init(action: String) {
        type = .action
        x = nil
        y = nil
        rotation = nil
        id = action
    }
}

public struct TableRecord: Codable, Equatable, Sendable {
    public let format, version, seed: Int
    public let catalog: String
    public let mode: TableRules
    public let players: [String]
    public let moves: [TableMove]
}

public struct TableScoreEvent: Codable, Equatable, Sendable {
    public let players: [Int]
    public let points: Int
    public let reason: String
}

public struct TableProjection: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable { case place, action, finished }
    public let version, rulesetVersion, current, remaining: Int
    public let mode: TableRules
    public let phase: Phase
    public let hand: String?
    public let board: [TableTile]
    public let players: [TablePlayer]
    public let winners: [Int]
    public let events: [TableScoreEvent]
    public let legalPlacements: [TablePlacement]
    public let legalActions: [TableAction]
}

public struct RoomMember: Codable, Equatable, Identifiable, Sendable {
    public let id, name: String
    public let connected: Bool
}

public struct TableRoom: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable { case lobby, playing, finished }
    public let code, epoch, tableId, memberId: String
    public let mode: TableRules
    public let phase: Phase
    public let revision, gameRevision, seat: Int
    public let host, voiceAvailable: Bool
    public let players: [RoomMember]
    public let record: TableRecord?
    public let projection: TableProjection?
}

public enum TableChatKind: String, Codable, Sendable { case text, pin, reaction }

public struct TableChatEvent: Codable, Equatable, Identifiable, Sendable {
    public let seq, at: Int
    public let replyTo: Int?
    public let id, memberId, name: String
    public let type: TableChatKind
    public let text, reaction: String?
    public let x, y: Int?
}

public struct TableChatHistory: Codable, Equatable, Sendable {
    public let version, head, first: Int
    public let reset: Bool
    public let events: [TableChatEvent]
}

public struct TableChatDraft: Codable, Equatable, Sendable {
    public let version, base: Int
    public let replyTo: Int?
    public let id: String
    public let type: TableChatKind
    public let text, reaction: String?
    public let x, y: Int?
    public init(
        type: TableChatKind, text: String? = nil, pin: TablePoint? = nil, reaction: String? = nil,
        replyTo: Int? = nil, base: Int
    ) {
        self.version = 1
        self.id = UUID().uuidString.lowercased()
        self.type = type
        self.text = text
        self.replyTo = replyTo
        self.x = pin?.x
        self.y = pin?.y
        self.reaction = reaction
        self.base = base
    }
}

public struct TableVoiceGrant: Decodable, Sendable {
    public let version, expiresAt: Int
    public let url, token, room, identity: String
}

public enum TableRoomError: Error, LocalizedError, Equatable {
    case endpoint, roomCode, unsupported, invalidResponse, noSeat, busy, offline, seatExists, invalidMove,
        invalidName
    case server(Int, String)
    public var errorDescription: String? {
        switch self {
        case .endpoint: "Enter an HTTPS game server address."
        case .roomCode: "Enter the six-character room code."
        case .unsupported: "Update the game to use this room or ruleset."
        case .invalidResponse: "The game server returned an invalid response."
        case .noSeat: "No room is open."
        case .busy: "Wait for the current request."
        case .offline: "Reconnect before changing the room."
        case .seatExists: "Leave the current room first."
        case .invalidName: "Use a clan name of 1–32 Unicode characters without control characters."
        case .invalidMove: "Choose an available move on the current board."
        case .server(_, let message): message
        }
    }
}
