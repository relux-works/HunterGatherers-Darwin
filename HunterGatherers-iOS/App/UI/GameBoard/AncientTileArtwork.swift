import Foundation
import HunterGatherersCore

/// Stored independently of the 97-tile artwork and its earlier stable preference keys.
enum AncientTileStyle: String, CaseIterable, Identifiable, Sendable {
    case firstLight = "first-light"
    case trailMap = "trail-map"
    var id: String { rawValue }

    func title(_ locale: Locale) -> String {
        switch self {
        case .firstLight: return CampLanguage.text(locale, "First Light", "Первый свет")
        case .trailMap: return CampLanguage.text(locale, "Trail Map", "Карта троп")
        }
    }
}

enum CampTileAppearance: Equatable, Sendable {
    case modern(TileSkin)
    case firstLight
    case trailMap

    init(catalog: TileDatabaseMode?, modern: TileSkin, mode: RenderMode, ancient: AncientTileStyle) {
        guard let catalog else {
            self = .trailMap
            return
        }
        if catalog == .legacy {
            self = ancient == .firstLight ? .firstLight : .trailMap
        } else {
            self = mode == .assets ? .modern(modern) : .trailMap
        }
    }

    func assetName(for id: String, pixelSize: Double = 384) -> String? {
        switch self {
        case .modern(let skin): return skin.imageName(for: id, pixelSize: pixelSize)
        case .firstLight: return "TILES_DAWN/" + id
        case .trailMap: return nil
        }
    }

    func displayAnchors(for tile: TileDefinition, atlas: FirstLightAtlas?, painted: Bool) -> [Int: VisualAnchor] {
        var result: [Int: VisualAnchor] = [:]
        for anchor in tile.visualAnchors?.features ?? [] { result[anchor.connectionID] = anchor }
        guard self == .firstLight, painted, let atlas, atlas.version == 1, let points = atlas.tiles[tile.id] else {
            return result
        }
        // Only a connection belonging to the actual catalog tile may receive an artwork-specific position.
        for connection in tile.connections {
            guard let p = points[String(connection.id)], p.x.isFinite, p.y.isFinite, (0...1).contains(p.x),
                (0...1).contains(p.y)
            else { continue }
            result[connection.id] = VisualAnchor(
                connectionID: connection.id, type: result[connection.id]?.type ?? connection.featureType.rawValue,
                x: p.x, y: p.y)
        }
        return result
    }
}

/// Purely visual positions in the unrotated original tile. The replay and topology keep their own anchors.
struct FirstLightAtlas: Decodable, Sendable {
    struct Point: Decodable, Sendable { let x, y: Double }
    let version: Int
    let tiles: [String: [String: Point]]

    func covers(_ definition: TileDefinition) -> Bool {
        guard version == 1, let points = tiles[definition.id], points.count == definition.connections.count else {
            return false
        }
        return definition.connections.allSatisfy { connection in
            guard let p = points[String(connection.id)] else { return false }
            return p.x.isFinite && p.y.isFinite && (0...1).contains(p.x) && (0...1).contains(p.y)
        }
    }

    static let bundled: FirstLightAtlas? = {
        guard let url = Bundle.main.url(forResource: "first_light_anchors", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }()
}
