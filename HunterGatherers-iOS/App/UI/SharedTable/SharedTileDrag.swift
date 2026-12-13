import Foundation
import TundraRoomKit

/// A direct in-window gesture is tied to the seat that picked up this exact hand.
struct SharedHandDrag {
    let source: UUID
    let context: TableMoveContext
    let rotation: Int
    let hand: String
}

struct SharedDropGrid {
    let viewport: CGRect
    let lattice: CGRect
    let extent: SharedMapExtent
    let side: CGFloat

    /// Viewport and lattice are measured in the gesture's global coordinate space.
    /// The caller checks the resulting square against the confirmed free frontier.
    func cell(at location: CGPoint, excluding controls: CGRect?) -> TablePoint? {
        guard side.isFinite, side > 0, !viewport.isEmpty, !lattice.isEmpty,
              location.x.isFinite, location.y.isFinite, viewport.contains(location),
              lattice.contains(location), controls?.contains(location) != true else { return nil }
        let column = Int(floor((location.x - lattice.minX) / side))
        let row = Int(floor((location.y - lattice.minY) / side))
        guard (0..<extent.width).contains(column), (0..<extent.height).contains(row) else { return nil }
        return TablePoint(x: extent.x + column, y: extent.y + row)
    }
}

struct SharedMapExtent {
    let x, y, width, height: Int

    init(points: [TablePoint]) {
        x = min(-1, points.map(\.x).min() ?? 0)
        y = min(-1, points.map(\.y).min() ?? 0)
        width = max(1, points.map(\.x).max() ?? 0) - x + 1
        height = max(1, points.map(\.y).max() ?? 0) - y + 1
    }
}
