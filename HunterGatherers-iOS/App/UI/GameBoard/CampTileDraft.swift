import Foundation
import HunterGatherersCore

/// The choice on the table is a draft until the player explicitly commits the exact coordinate and angle.
struct CampTileDraft: Equatable {
    private(set) var coordinate: Coordinate?
    var quarterTurns = 0

    var rotation: Rotation {
        Rotation(rawValue: (quarterTurns % 4 + 4) % 4) ?? .degrees0
    }

    enum Fit { case matches, needsRotation, cannotFit }
    static func fit(of rotation: Rotation, among allowed: [Rotation]) -> Fit {
        if allowed.contains(rotation) { return .matches }
        return allowed.isEmpty ? .cannotFit : .needsRotation
    }

    static func canStage(_ point: Coordinate, on board: BoardSnapshot) -> Bool {
        if board.isEmpty { return point == Coordinate(x: 0, y: 0) }
        return board.tile(at: point) == nil && !board.neighbors(of: point).isEmpty
    }

    /// Invalid terrain is a legitimate draft. An occupied, disconnected or canceled drop restores the old draft.
    @discardableResult
    mutating func stage(_ point: Coordinate?, on board: BoardSnapshot, enabled: Bool) -> Bool {
        guard enabled, let point, Self.canStage(point, on: board) else { return false }
        coordinate = point
        return true
    }

    mutating func clearPosition() { coordinate = nil }

    func canConfirm(tile: TileDefinition?, on board: BoardSnapshot, enabled: Bool) -> Bool {
        guard enabled, let tile, let coordinate, Self.canStage(coordinate, on: board) else { return false }
        return PlacementValidator().validate(definition: tile, at: coordinate, rotation: rotation, on: board).isValid
    }
}

/// Pick the nearest free side and keep the whole tool strip reachable along viewport edges.
/// Its position depends on the occupied geometry, not the current tile's rotation or action phase.
enum CampPlacementAnchor {
    enum Side: CaseIterable { case below, above, right, left }
    struct Placement {
        let center: CGPoint
        let side: Side
    }

    static func center(tile: CGRect, in viewport: CGRect, controlSize: CGSize, avoiding occupied: [CGRect]) -> CGPoint
    {
        placement(tile: tile, in: viewport, controlSize: controlSize, avoiding: occupied).center
    }

    static func placement(
        tile: CGRect, in viewport: CGRect, controlSize: CGSize, avoiding occupied: [CGRect], preferred: Side? = nil
    ) -> Placement {
        let gap: CGFloat = 5
        let margin: CGFloat = 4
        let halfWidth = controlSize.width / 2
        let halfHeight = controlSize.height / 2
        func clamp(_ x: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
            lo <= hi ? min(max(x, lo), hi) : (lo + hi) / 2
        }
        func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
        var best = Placement(center: .zero, side: .below)
        var bestCost = CGFloat.infinity
        for side in Side.allCases {
            let p: CGPoint
            switch side {
            case .below: p = .init(x: tile.midX, y: tile.maxY + gap + halfHeight)
            case .above: p = .init(x: tile.midX, y: tile.minY - gap - halfHeight)
            case .right: p = .init(x: tile.maxX + gap + halfWidth, y: tile.midY)
            case .left: p = .init(x: tile.minX - gap - halfWidth, y: tile.midY)
            }
            let q = CGPoint(
                x: clamp(p.x, viewport.minX + margin + halfWidth, viewport.maxX - margin - halfWidth),
                y: clamp(p.y, viewport.minY + margin + halfHeight, viewport.maxY - margin - halfHeight))
            let box = CGRect(
                x: q.x - halfWidth, y: q.y - halfHeight, width: controlSize.width, height: controlSize.height)
            let cost =
                area(box.intersection(tile)) * 1000
                + occupied.reduce(CGFloat.zero) { $0 + area(box.intersection($1)) } + hypot(q.x - p.x, q.y - p.y)
                + (preferred != nil && preferred != side ? 12 : 0)
            if cost < bestCost {
                best = .init(center: q, side: side)
                bestCost = cost
            }
        }
        return best
    }

    struct RoleFrame {
        let tile: CGRect
        let tools: Placement
    }

    /// Keep a full-size role tile when it fits near the control the player just clicked. At compact edges,
    /// compare the other sides and smaller readable zoom levels before moving that control out of reach.
    static func roleFrame(
        from old: CGRect, holding prior: Placement, desired: CGFloat, viewport: CGRect,
        controlSize: CGSize, relativeNeighbors: [CGSize]
    ) -> RoleFrame {
        let available = min(viewport.width, viewport.height) - 8
        guard available > 0 else { return RoleFrame(tile: old, tools: prior) }
        let largest = min(available, old.width > available ? desired : max(old.width, desired))
        let smallest = min(old.width, largest, max(44, available * 0.40))
        var sizes = Array(stride(from: largest, through: smallest + 0.1, by: -16))
        sizes.append(smallest)
        let maxTravel = min(58, max(28, old.width * 0.50))
        var best = RoleFrame(tile: old, tools: prior)
        var bestCost = CGFloat.infinity
        for width in sizes where width <= viewport.width - 8 && width <= viewport.height - 8 {
            let half = width / 2
            for side in Side.allCases {
                let proposed: CGPoint
                switch side {
                case .below: proposed = CGPoint(x: old.midX, y: prior.center.y - controlSize.height / 2 - 5 - half)
                case .above: proposed = CGPoint(x: old.midX, y: prior.center.y + controlSize.height / 2 + 5 + half)
                case .right: proposed = CGPoint(x: prior.center.x - controlSize.width / 2 - 5 - half, y: old.midY)
                case .left: proposed = CGPoint(x: prior.center.x + controlSize.width / 2 + 5 + half, y: old.midY)
                }
                let x = min(max(proposed.x, viewport.minX + half + 4), viewport.maxX - half - 4)
                let y = min(max(proposed.y, viewport.minY + half + 4), viewport.maxY - half - 4)
                let frame = CGRect(x: x - half, y: y - half, width: width, height: width)
                let occupied = relativeNeighbors.map { frame.offsetBy(dx: $0.width * width, dy: $0.height * width) }
                let tools = placement(
                    tile: frame, in: viewport, controlSize: controlSize, avoiding: occupied, preferred: side)
                let buttonBounds = bounds(center: tools.center, size: controlSize)
                guard !buttonBounds.intersects(frame) else { continue }
                let travel = hypot(tools.center.x - prior.center.x, tools.center.y - prior.center.y)
                let cost =
                    max(0, travel - maxTravel) * 1000 + (largest - width) * 0.42 + travel * 0.68
                    + (tools.side == prior.side ? 0 : 6)
                if cost < bestCost {
                    bestCost = cost
                    best = RoleFrame(tile: frame, tools: tools)
                    if cost == 0 { return best }
                }
            }
        }
        return best
    }

    static func bounds(center: CGPoint, size: CGSize) -> CGRect {
        CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    /// Camera controls yield to the larger direct-manipulation target. The tray provides the same commands if all corners are occupied.
    static func cameraDock(in viewport: CGRect, avoiding protected: [CGRect]) -> CGRect? {
        let size = CGSize(width: 132, height: 44)
        let inset: CGFloat = 9
        guard viewport.width >= size.width + 2 * inset, viewport.height >= size.height + 2 * inset else { return nil }
        let left = viewport.minX + inset
        let right = viewport.maxX - inset - size.width
        let top = viewport.minY + inset
        let bottom = viewport.maxY - inset - size.height
        for origin in [
            CGPoint(x: left, y: bottom), CGPoint(x: left, y: top), CGPoint(x: right, y: bottom),
            CGPoint(x: right, y: top),
        ] {
            let rect = CGRect(origin: origin, size: size)
            if !protected.contains(where: { rect.insetBy(dx: -4, dy: -4).intersects($0) }) { return rect }
        }
        return nil
    }

    /// Keep the clicked edge and its action strip stationary when there is room. At a screen edge, move only enough to fit.
    static func enlargedTileCenter(from tile: CGRect, targetSide: CGFloat, viewport: CGRect, preserving side: Side)
        -> CGPoint
    {
        let half = targetSide / 2
        let change = (targetSide - tile.width) / 2
        var p = CGPoint(x: tile.midX, y: tile.midY)
        switch side {
        case .below: p.y -= change
        case .above: p.y += change
        case .right: p.x -= change
        case .left: p.x += change
        }
        return CGPoint(
            x: min(max(p.x, viewport.minX + half + 4), viewport.maxX - half - 4),
            y: min(max(p.y, viewport.minY + half + 4), viewport.maxY - half - 4))
    }
}

enum CampFeatureMarker {
    /// An opaque circular site must clear the nearest point of each painted rectangle.
    /// Settled figures use the square envelope as huts have painted corners.
    static func inkCost(_ point: CGPoint, radius: CGFloat, boxes: [CGRect], square: Bool = false) -> CGFloat {
        var total: CGFloat = 0
        let edge = radius + 1.5
        for box in boxes {
            let dx = max(0, box.minX - point.x, point.x - box.maxX)
            let dy = max(0, box.minY - point.y, point.y - box.maxY)
            if dx >= edge || dy >= edge { continue }
            let distance = square ? max(dx, dy) : hypot(dx, dy)
            if distance < edge { total += edge - distance }
        }
        return total == 0 ? 0 : 1_000_000 + total * 1000
    }

    static func settled(for anchor: CGPoint, in tile: CGRect, diameter: CGFloat, containsArtwork: Bool,
                        painted boxes: [CGRect]) -> CGPoint {
        let usual = center(for: anchor, in: tile, diameter: diameter, containsArtwork: containsArtwork)
        let radius = diameter / 2
        guard !boxes.isEmpty, tile.width > diameter + 4, tile.height > diameter + 4 else { return usual }
        let bounds = tile.insetBy(dx: radius + 2, dy: radius + 2)
        let initial = CGPoint(x: min(max(usual.x, bounds.minX), bounds.maxX),
                              y: min(max(usual.y, bounds.minY), bounds.maxY))
        if inkCost(initial, radius: radius, boxes: boxes, square: true) == 0 { return initial }
        var best = initial, bestCost = CGFloat.infinity
        func consider(_ x: CGFloat, _ y: CGFloat) {
            let p = CGPoint(x: min(max(x, bounds.minX), bounds.maxX), y: min(max(y, bounds.minY), bounds.maxY))
            let score = inkCost(p, radius: radius, boxes: boxes, square: true) + hypot(p.x-anchor.x, p.y-anchor.y)
            if score < bestCost { best = p; bestCost = score }
        }
        consider(initial.x, initial.y)
        consider(anchor.x, anchor.y)
        let gap = radius + 2
        for box in boxes {
            consider(box.minX-gap, anchor.y); consider(box.maxX+gap, anchor.y)
            consider(anchor.x, box.minY-gap); consider(anchor.x, box.maxY+gap)
        }
        if bestCost >= 1_000_000 {
            for y in 0...4 {
                for x in 0...4 {
                    consider(bounds.minX + CGFloat(x)*bounds.width/4, bounds.minY + CGFloat(y)*bounds.height/4)
                }
            }
        }
        return best
    }

    /// A short leader still points to the exact board anchor. Keep the token inside the tile and clear of central artwork.
    static func center(for anchor: CGPoint, in tile: CGRect, diameter: CGFloat, containsArtwork: Bool) -> CGPoint {
        guard containsArtwork, tile.width > diameter + 5 else { return anchor }
        let inset = diameter / 2 + 2
        let bounds = tile.insetBy(dx: inset, dy: inset)
        let distance = min(tile.width * 0.19, max(10, diameter * 0.9))
        let proposed = [
            CGPoint(x: anchor.x + distance * 0.65, y: anchor.y - distance),
            CGPoint(x: anchor.x - distance * 0.65, y: anchor.y - distance),
            CGPoint(x: anchor.x + distance * 0.65, y: anchor.y + distance),
            CGPoint(x: anchor.x - distance * 0.65, y: anchor.y + distance),
        ]
        if let result = proposed.first(where: bounds.contains) { return result }
        let first = proposed[0]
        return CGPoint(x: min(max(first.x, bounds.minX), bounds.maxX), y: min(max(first.y, bounds.minY), bounds.maxY))
    }
}

enum CampMoveHighlight {
    static func opacity(elapsed: TimeInterval, reduceMotion: Bool) -> Double {
        guard elapsed >= 0, elapsed < 1.8 else { return 0 }
        if reduceMotion { return 0.55 }
        let progress = min(1, max(0, (elapsed - 0.35) / 1.45))
        return 0.80 * (1 - progress) * (1 - progress)
    }
}

enum CampHandSize {
    /// Measure the whole play area (before subtracting the tray) so a larger hand cannot resize itself in a loop.
    static func side(in viewport: CGSize, desktop: Bool) -> CGFloat {
        guard viewport.width > 0, viewport.height > 0 else { return 100 }
        if viewport.height < 330 { return min(96, max(76, viewport.height * 0.24)) }
        if desktop || viewport.width >= 700 {
            let shortSideCap = viewport.height < 510 ? viewport.height * 0.25 : CGFloat(154)
            return max(84, min(154, shortSideCap, max(104, viewport.width * 0.174)))
        }
        return min(119, max(93, viewport.width * 0.286))
    }
}
/// Both active phases share one compact tray. Its space comes from the full play area,
/// so a hidden hand, a longer role label or a camera adjustment cannot move the map.
enum CampCompactTray {
    static func height(in area: CGSize, handSide: CGFloat, textLine: CGFloat, accessibility: Bool) -> CGFloat {
        guard area.width > 0, area.height > 0 else { return 0 }
        let limit = floor(area.height * 0.52)
        if accessibility { return limit }
        let touch: CGFloat = 44
        let playRow = handSide + 8 + touch
        let summary = max(24, textLine) + 3 + textLine
        let twoRoleRows = touch * 2 + 4
        return min(limit, ceil(20 + max(playRow, summary + 8 + twoRoleRows)))
    }
}
/// Places the visible touch targets near their real feature anchors. The caller draws a leader whenever a badge moves.
enum CampRoleLayout {
    struct Site {
        let id: Int
        let anchor: CGPoint
        let protectsArtwork: Bool
    }

    /// Before role options are dispatched, use the same authored / legacy endpoint positions as the game loop.
    static func catalogSites(_ tile: TileDefinition) -> [Site] {
        tile.connections.map { connection in
            let anchor: CGPoint
            if let painted = tile.visualAnchors?.features.first(where: { $0.connectionID == connection.id }) {
                anchor = CGPoint(x: painted.x, y: painted.y)
            } else {
                switch connection.from.direction {
                case .north: anchor = CGPoint(x: 0.5, y: 0.1)
                case .east: anchor = CGPoint(x: 0.9, y: 0.5)
                case .south: anchor = CGPoint(x: 0.5, y: 0.9)
                case .west: anchor = CGPoint(x: 0.1, y: 0.5)
                case .center, .none: anchor = CGPoint(x: 0.5, y: 0.5)
                }
            }
            let artwork =
                !connection.assets.animals.isEmpty || connection.assets.menhir || connection.assets.fish > 0
                || connection.assets.mushrooms > 0
            return Site(id: connection.id, anchor: anchor, protectsArtwork: artwork)
        }
    }

    static func comfortableSide(anchors: [CGPoint], viewport: CGSize) -> CGFloat {
        let count = anchors.count
        let minimum: CGFloat = count <= 2 ? 172 : (count <= 4 ? 205 : 235)
        var desired = minimum
        for i in anchors.indices {
            for j in anchors.indices where j < i {
                let gap = hypot(anchors[i].x - anchors[j].x, anchors[i].y - anchors[j].y)
                if gap > 0.025 { desired = max(desired, 54 / gap) }
            }
        }
        // Reserve room for the neighboring controls and the rest of the landscape.
        let available = max(60, min(viewport.width * 0.78, viewport.height - 65))
        return min(285, desired, available)
    }

    static func centers(for sites: [Site], tile: CGRect, viewport: CGRect, hit: CGFloat, avoiding obstacles: [CGRect],
                        painted boxes: [CGRect] = [])
        -> [Int: CGPoint]
    {
        guard hit > 0, viewport.width >= hit + 4, viewport.height >= hit + 4, !sites.isEmpty else { return [:] }
        let radius = hit / 2
        let margin = radius + 2
        let step = hit + 3
        let bounds = viewport.insetBy(dx: margin, dy: margin)
        func clamp(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
        }
        func freeOfControls(_ p: CGPoint) -> Bool {
            !obstacles.contains { $0.insetBy(dx: -radius - 1, dy: -radius - 1).contains(p) }
        }
        var grid: [CGPoint] = []
        for y in stride(from: bounds.minY, through: bounds.maxY + 0.001, by: step) {
            for x in stride(from: bounds.minX, through: bounds.maxX + 0.001, by: step) {
                let p = CGPoint(x: x, y: y)
                if freeOfControls(p) { grid.append(p) }
            }
        }
        let artwork = sites.filter(\.protectsArtwork).map(\.anchor)
        func cost(_ p: CGPoint, near site: Site) -> CGFloat {
            let distance = hypot(site.anchor.x - p.x, site.anchor.y - p.y)
            let coversArt = artwork.reduce(CGFloat.zero) { $0 + max(0, radius + 4 - hypot(p.x - $1.x, p.y - $1.y)) }
            return CampFeatureMarker.inkCost(p, radius: radius, boxes: boxes) + distance + 6 * coversArt
                + (tile.contains(p) ? 0 : radius * 0.55)
        }
        func nearest(_ choices: [CGPoint], to site: Site, keeping occupied: [CGPoint]) -> CGPoint? {
            var best: CGPoint?
            var score = CGFloat.infinity
            for p in choices where freeOfControls(p) {
                guard !occupied.contains(where: { hypot(p.x - $0.x, p.y - $0.y) < hit + 1 }) else { continue }
                let value = cost(p, near: site)
                if value < score {
                    best = p
                    score = value
                }
            }
            return best
        }
        var result: [Int: CGPoint] = [:]
        var occupied: [CGPoint] = []
        for site in sites {
            let preferred = clamp(
                CampFeatureMarker.center(
                    for: site.anchor, in: tile, diameter: hit, containsArtwork: site.protectsArtwork))
            var near = [preferred, clamp(site.anchor)]
            for ring in [0.55, 1.0, 1.5] {
                for i in 0..<8 {
                    let angle = Double(i) * .pi / 4
                    near.append(
                        clamp(
                            CGPoint(
                                x: site.anchor.x + cos(angle) * step * ring,
                                y: site.anchor.y + sin(angle) * step * ring)))
                }
            }
            var candidate = nearest(near, to: site, keeping: occupied)
            if candidate.map({ CampFeatureMarker.inkCost($0, radius: radius, boxes: boxes) > 0 }) ?? true,
               let alternate = nearest(grid, to: site, keeping: occupied),
               candidate.map({ cost(alternate, near: site) < cost($0, near: site) }) ?? true {
                candidate = alternate
            }
            guard let p = candidate else { break }
            result[site.id] = p
            occupied.append(p)
        }
        if result.count == sites.count { return result }
        // An early free-form choice can consume several grid slots. Reassign onto a guaranteed separated lattice.
        result.removeAll(keepingCapacity: true)
        var remaining = grid
        for site in sites {
            guard
                let index = remaining.indices.min(by: {
                    cost(remaining[$0], near: site) < cost(remaining[$1], near: site)
                })
            else { break }
            result[site.id] = remaining.remove(at: index)
        }
        return result
    }
}
