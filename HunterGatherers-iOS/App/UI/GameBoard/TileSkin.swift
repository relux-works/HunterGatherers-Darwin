import Foundation

/// A visual style for the tile artwork.
///
/// Skins are purely cosmetic: rules, topology, and tile definition IDs are identical
/// across them. Each skin has its own asset-catalog namespace; the raster comparison
/// skin ships three resolution levels per definition. Switching skins never affects gameplay or persisted matches.
///
/// Note: this is deliberately *not* called a "deck" — in this codebase `TileDeckSet`
/// and `TileDefinition.deck` already mean the regular/menhir draw piles.
public enum TileSkin: String, CaseIterable, Identifiable, Sendable {
    case raster = "Raster"
    case northern = "Northern"
    case illustrated = "Illustrated"
    case schematic = "Schematic"

    case summer, ochre, snow, aurora

    public static let fallback: TileSkin = .raster

    public var id: String { rawValue }

    /// Menu copy is independent of the stable values saved in preferences.
    public var displayName: String {
        switch self {
        case .raster: return "Woodcut"
        case .northern: return "Northern paintings"
        case .illustrated: return "Living Ink"
        case .schematic: return "Scout Marks"
        case .summer: return "Amber Valley"
        case .ochre: return "Red Ochre"
        case .snow: return "First Snow"
        case .aurora: return "Polar Night"
        }
    }

    /// Asset-catalog namespace group holding this skin's imagesets.
    public var assetNamespace: String {
        switch self {
        case .northern: return "TILES_TUNDRA"
        case .illustrated: return "TILES_ILLUSTRATED"
        case .raster: return "TILES_RASTER"
        case .schematic: return "TILES_DEBUG_SVG1"
        case .summer, .ochre, .snow, .aurora: return "Atelier/" + rawValue
        }
    }

    /// Choose a discrete raster level covering the displayed pixel extent.
    /// The largest level covers a 96-point tile at 4x zoom on a 3x display.
    public func imageName(for definitionID: String, pixelSize: Double = 384) -> String {
        if self == .raster {
            let resolution = pixelSize > 768 ? 1152 : (pixelSize > 384 ? 768 : 384)
            return "\(assetNamespace)/\(definitionID)_\(resolution)"
        }
        return "\(assetNamespace)/\(definitionID)"
    }
    /// Small tiles use a build-time downsample of the same painting, without loading its detailed pixels.
    /// A missing rendition in either size falls back to the original tile from the same catalog.
    static let northernPreviewDirectory = "NorthernPreviews"

    static func northernPainting<Value>(for id: String, pixelSize: Double, load: (String) -> Value?) -> Value? {
        let rendition = pixelSize.isFinite && pixelSize > 144 ? "TILES_TUNDRA_DETAIL" : northernPreviewDirectory
        return load(rendition + "/" + id) ?? load(TileSkin.northern.imageName(for: id))
    }

}
