import Foundation

/// Visual envelopes are stored once in the unrotated painting's coordinate system.
/// A diagram, an older bundle or an unknown tile can keep the ordinary terrain-anchor fallback.
struct CampPaintedClues: Sendable {
  enum Family: String, CaseIterable { case north, ink, scout, dawn, summer, ochre, snow, aurora }
  private let families: [String: [String: [CGRect]]]

  private struct Resource: Decodable {
    let version: Int
    let families: [String: [String: [[Int]]]]
  }

  init?(data: Data) {
    guard let source = try? JSONDecoder().decode(Resource.self, from: data), source.version == 1
    else { return nil }
    var result: [String: [String: [CGRect]]] = [:]
    for (family, tiles) in source.families {
      var rectangles: [String: [CGRect]] = [:]
      for (id, boxes) in tiles {
        var normalized: [CGRect] = []
        for b in boxes {
          guard b.count == 4, b.allSatisfy({ (0...256).contains($0) }),
            b[0] < b[2], b[1] < b[3]
          else { return nil }
          normalized.append(
            CGRect(
              x: CGFloat(b[0]) / 256, y: CGFloat(b[1]) / 256,
              width: CGFloat(b[2] - b[0]) / 256, height: CGFloat(b[3] - b[1]) / 256))
        }
        rectangles[id] = normalized
      }
      result[family] = rectangles
    }
    families = result
  }

  static let bundled: Self? = {
    func load(_ name: String) -> Self? {
      guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
            let data = try? Data(contentsOf: url) else { return nil }
      return Self(data: data)
    }
    let original = load("painted-clues")
    guard let atelier = load("atelier-clues") else { return original }
    return Self(families: (original?.families ?? [:]).merging(atelier.families) { existing, _ in existing })
  }()

  private init(families: [String: [String: [CGRect]]]) { self.families = families }

  func regions(_ family: Family?, tile id: String, rotation: Int, in tile: CGRect) -> [CGRect] {
    guard let family, let boxes = families[family.rawValue]?[id] else { return [] }
    return boxes.map { b in
      let rect: CGRect
      switch rotation {
      case 1: rect = CGRect(x: 1 - b.maxY, y: b.minX, width: b.height, height: b.width)
      case 2: rect = CGRect(x: 1 - b.maxX, y: 1 - b.maxY, width: b.width, height: b.height)
      case 3: rect = CGRect(x: b.minY, y: 1 - b.maxX, width: b.height, height: b.width)
      default: rect = b
      }
      return CGRect(
        x: tile.minX + rect.minX * tile.width, y: tile.minY + rect.minY * tile.height,
        width: rect.width * tile.width, height: rect.height * tile.height)
    }
  }
}

extension CampTileAppearance {
  var clueFamily: CampPaintedClues.Family? {
    switch self {
    case .modern(.northern): return .north
    case .modern(.illustrated), .modern(.raster): return .ink
    case .modern(.schematic): return .scout
    case .modern(let skin): return CampPaintedClues.Family(rawValue: skin.rawValue)
    case .firstLight: return .dawn
    case .trailMap: return nil
    }
  }
}
