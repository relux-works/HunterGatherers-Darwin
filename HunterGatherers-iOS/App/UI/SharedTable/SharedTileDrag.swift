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
    func cell(at location: CGPoint) -> TablePoint? {
        guard side.isFinite, side > 0, !viewport.isEmpty, !lattice.isEmpty,
              location.x.isFinite, location.y.isFinite, viewport.contains(location),
              lattice.contains(location) else { return nil }
        let column = Int(floor((location.x - lattice.minX) / side))
        let row = Int(floor((location.y - lattice.minY) / side))
        guard (0..<extent.width).contains(column), (0..<extent.height).contains(row) else { return nil }
        return TablePoint(x: extent.x + column, y: extent.y + row)
    }

    /// Slide along the same edge only when doing so frees another playable square's center.
    /// This keeps the original distance and ordering of the buttons during a rotation.
    static func uncover(_ center: CGPoint, horizontally: Bool, tile: CGRect, viewport: CGRect,
                        size: CGSize, targets: [CGPoint]) -> CGPoint {
        let half = (horizontally ? size.width : size.height) / 2
        let start = horizontally ? center.x : center.y
        let low = (horizontally ? viewport.minX : viewport.minY) + half + 4
        let high = (horizontally ? viewport.maxX : viewport.maxY) - half - 4
        guard high > low else { return center }
        let padding = min(18, min(tile.width, tile.height) / 5)
        func covered(_ position: CGFloat) -> Int {
            let x = horizontally ? position : center.x
            let y = horizontally ? center.y : position
            let rect = CGRect(x: x - size.width / 2, y: y - size.height / 2,
                              width: size.width, height: size.height)
            let neighborhood = rect.insetBy(dx: -padding, dy: -padding)
            // Exposing the actual center takes priority even when a full margin cannot fit.
            return targets.reduce(0) { count, target in
                count + (rect.contains(target) ? targets.count + 1 : (neighborhood.contains(target) ? 1 : 0))
            }
        }
        var best = start
        var blocked = covered(start)
        guard blocked > 0 else { return center }
        for target in targets {
            let axis = horizontally ? target.x : target.y
            for proposed in [axis-half-padding-1, axis+half+padding+1] {
                let position = min(high, max(low, proposed))
                let nearest = horizontally ? tile.minX : tile.minY
                let farthest = horizontally ? tile.maxX : tile.maxY
                guard position+half >= nearest+8, position-half <= farthest-8 else { continue }
                let count = covered(position)
                if count < blocked || (count == blocked && abs(position-start) < abs(best-start)) {
                    best = position
                    blocked = count
                }
            }
        }
        return horizontally ? CGPoint(x: best, y: center.y) : CGPoint(x: center.x, y: best)
    }

}

/// Extra scroll range for automatically framing a tile at the physical edge of the map.
/// A room starts with its usual inset. Growing a margin never displaces a manual pan
/// by subsequently shrinking that margin while the same table is open.
struct SharedMapMargins: Equatable {
    private static let normal: CGFloat = 16
    var top = normal, leading = normal, bottom = normal, trailing = normal

    func allowing(_ rect: CGRect, point: TablePoint, extent: SharedMapExtent, in viewport: CGRect) -> Self {
        guard rect.width > 0, rect.height > 0, !viewport.isEmpty else { return self }
        let column = point.x - extent.x
        let row = point.y - extent.y
        guard (0..<extent.width).contains(column), (0..<extent.height).contains(row) else { return self }
        func margin(_ current: CGFloat, need: CGFloat, limit: CGFloat) -> CGFloat {
            guard need > current else { return current }
            // Leave room for the native scroller chrome as well as a subpixel rounding difference.
            return max(current, min(limit + Self.normal, ceil(need) + Self.normal))
        }
        var result = self
        result.leading = margin(leading, need: rect.minX - viewport.minX - CGFloat(column) * rect.width, limit: viewport.width)
        result.trailing = margin(trailing, need: viewport.maxX - rect.maxX - CGFloat(extent.width - column - 1) * rect.width, limit: viewport.width)
        result.top = margin(top, need: rect.minY - viewport.minY - CGFloat(row) * rect.height, limit: viewport.height)
        result.bottom = margin(bottom, need: viewport.maxY - rect.maxY - CGFloat(extent.height - row - 1) * rect.height, limit: viewport.height)
        return result
    }

    func contentSize(extent: SharedMapExtent, side: CGFloat, viewport: CGSize) -> CGSize {
        CGSize(width: max(viewport.width, CGFloat(extent.width) * side + leading + trailing),
               height: max(viewport.height, CGFloat(extent.height) * side + top + bottom))
    }

    /// A ScrollView's initial anchor aligns matching fractional positions of its
    /// entire document and its viewport. Native scroller gutters only affect the
    /// available scrolling distance, and require no matching layout callback.
    func documentAnchor(for tile: CGRect, point: TablePoint, extent: SharedMapExtent,
                        viewport: CGRect) -> CGPoint {
        let content = contentSize(extent: extent, side: tile.width, viewport: viewport.size)
        func fraction(_ desiredOffset: CGFloat, _ distance: CGFloat) -> CGFloat {
            guard distance > 0 else { return 0.5 }
            return min(1, max(0, desiredOffset / distance))
        }
        let x = leading + CGFloat(point.x - extent.x) * tile.width - (tile.minX - viewport.minX)
        let y = top + CGFloat(point.y - extent.y) * tile.height - (tile.minY - viewport.minY)
        return CGPoint(x: fraction(x, content.width - viewport.width),
                       y: fraction(y, content.height - viewport.height))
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
