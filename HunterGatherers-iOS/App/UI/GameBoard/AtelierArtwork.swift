import Foundation
import HunterGatherersCore

/// The artist's sites are illustration geometry. Game commands always keep their original connection ID.
struct AtelierAnchors: Sendable {
    struct Site: Decodable, Equatable, Sendable {
        let connectionID: Int
        let type: FeatureType
        let x, y, size: Double

        enum CodingKeys: String, CodingKey { case connectionID = "connection_id", type, x, y, size }

        var visual: VisualAnchor { .init(connectionID: connectionID, type: type.rawValue, x: x, y: y) }

        func frame(in tile: CGRect, rotation: Int) -> CGRect {
            let pt: CGPoint
            switch rotation {
            case 1: pt = CGPoint(x: 1-y, y: x)
            case 2: pt = CGPoint(x: 1-x, y: 1-y)
            case 3: pt = CGPoint(x: y, y: 1-x)
            default: pt = CGPoint(x: x, y: y)
            }
            return CGRect(x: tile.minX + (pt.x-size/2)*tile.width, y: tile.minY + (pt.y-size/2)*tile.height,
                          width: size*tile.width, height: size*tile.height)
        }
    }

    private struct Entry: Decodable { let features: [Site] }
    private var tiles: [String: [Int: Site]] = [:]

    init?(data: Data) {
        guard let source = try? JSONDecoder().decode([String: Entry].self, from: data) else { return nil }
        for (id, tile) in source {
            var sites: [Int: Site] = [:]
            for site in tile.features {
                guard site.connectionID >= 0, (0...1).contains(site.x), (0...1).contains(site.y),
                      (0.20...0.34).contains(site.size),
                      sites.updateValue(site, forKey: site.connectionID) == nil else { return nil }
            }
            tiles[id] = sites
        }
    }

    static let bundled: Self? = {
        guard let url = Bundle.main.url(forResource: "anchors", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return Self(data: data)
    }()

    func sites(for tile: TileDefinition) -> [Int: Site]? {
        // Lake centers join the water system but never offer an independent follower site.
        guard let sites = tiles[tile.id] else { return nil }
        var count = 0
        for connection in tile.connections where connection.featureType != .lake && connection.featureType != .riverSystem {
            guard sites[connection.id]?.type == connection.featureType else { return nil }
            count += 1
        }
        return sites.count == count ? sites : nil
    }
}

extension TileSkin {
    var isAtelier: Bool {
        switch self {
        case .summer, .ochre, .snow, .aurora: return true
        default: return false
        }
    }
    var isWinterAtelier: Bool { self == .snow || self == .aurora }

    func title(_ locale: Locale) -> String {
        let ru: String
        switch self {
        case .raster: ru = "Гравюра"
        case .northern: ru = "Северная живопись"
        case .illustrated: ru = "Живые чернила"
        case .schematic: ru = "Знаки разведчика"
        case .summer: ru = "Янтарная долина"
        case .ochre: ru = "Красная охра"
        case .snow: ru = "Первый снег"
        case .aurora: ru = "Полярная ночь"
        }
        return CampLanguage.text(locale, displayName, ru)
    }

    func token(_ role: String, color: PlayerColor) -> String? {
        guard isAtelier, ["hunter", "gatherer", "fisher", "hut"].contains(role) else { return nil }
        return "Atelier/tokens/" + rawValue + "-" + role + "-" + color.rawValue.lowercased()
    }

    static func sharedSkin(_ stored: String, tundra: Bool) -> Self {
        if stored == "tundra" || (stored == "automatic" && tundra) { return .northern }
        return TileSkin(rawValue: stored) ?? .raster
    }
}

extension CampTileAppearance {
    var atelier: TileSkin? {
        guard case .modern(let skin) = self, skin.isAtelier else { return nil }
        return skin
    }
}
