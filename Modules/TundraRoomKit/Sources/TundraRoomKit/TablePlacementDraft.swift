import Foundation

/// An unconfirmed player choice. Staging and rotation never modify the room or choose a different cell.
public struct TablePlacementDraft: Equatable, Sendable {
    public init() {}
    public private(set) var point: TablePoint?
    public private(set) var rotation = 0
    public private(set) var context: TableMoveContext?

    public static func frontier(_ board: [TableTile]) -> [TablePoint] {
        let occupied = Set(board.map(\.point))
        var result = Set<TablePoint>()
        for p in occupied {
            for (dx, dy) in [(0, -1), (1, 0), (0, 1), (-1, 0)] {
                let next = TablePoint(x: p.x + dx, y: p.y + dy)
                if !occupied.contains(next) { result.insert(next) }
            }
        }
        return result.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
    }

    public mutating func rotate(_ delta: Int, at current: TableMoveContext) {
        if let context, context != current { self = Self() }
        rotation = (rotation + delta + 4) % 4
        context = current
    }

    public mutating func stage(_ p: TablePoint, angle: Int, at current: TableMoveContext, frontier: [TablePoint]) {
        guard (0..<4).contains(angle), frontier.contains(p) else { return }
        point = p
        rotation = angle
        context = current
    }

    public mutating func returnToHand() { point = nil }

    public func legal(in game: TableProjection, at current: TableMoveContext) -> TablePlacement? {
        guard context == current, let point else { return nil }
        return game.legalPlacements.first { $0.point == point && $0.rotation == rotation }
    }
}
