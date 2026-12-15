import HunterGatherersCore
import SwiftUI

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

@MainActor
extension CampTileAppearance {
    private final class CachedPainting: NSObject {
        let image: Image?
        init(_ image: Image?) { self.image = image }
    }

    private static let paintings: NSCache<NSString, CachedPainting> = {
        let cache = NSCache<NSString, CachedPainting>()
        cache.countLimit = 256
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    func image(for id: String, pixelSize: Double = 384) -> Image? {
        guard let name = assetName(for: id, pixelSize: pixelSize) else { return nil }
        if self == .modern(.northern) {
            return TileSkin.northernPainting(for: id, pixelSize: pixelSize, load: Self.bundledPainting)
        }
        return self == .firstLight || atelier != nil ? Self.bundledPainting(name) : Image(name)
    }

    static func bundledPainting(_ name: String) -> Image? {
        let key = name as NSString
        if let stored = paintings.object(forKey: key) { return stored.image }
        let image: Image?
        let cost: Int
        let directory = TileSkin.northernPreviewDirectory
        let preview = name.hasPrefix(directory + "/")
        let previewURL = preview ? Bundle.main.url(
            forResource: String(name.dropFirst(directory.count + 1)), withExtension: "png", subdirectory: directory
        ) : nil
        #if os(macOS)
        let source = preview ? previewURL.flatMap { NSImage(contentsOf: $0) } : NSImage(named: NSImage.Name(name))
        if let found = source, found.isValid {
            image = Image(nsImage: found)
            cost = found.representations.map { $0.pixelsWide * $0.pixelsHigh * 4 }.max() ?? 0
        } else { image = nil; cost = 0 }
        #else
        let source = preview
            ? previewURL.flatMap { UIImage(contentsOfFile: $0.path) }
            : UIImage(named: name, in: .main, compatibleWith: nil)
        if let found = source {
            image = Image(uiImage: found)
            cost = found.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        } else { image = nil; cost = 0 }
        #endif
        paintings.setObject(CachedPainting(image), forKey: key, cost: cost)
        return image
    }

    func image(for tile: TileDefinition, pixelSize: Double = 384) -> Image? {
        // A missing painted connection should use the same truthful geometry as a missing painting.
        guard self != .firstLight || FirstLightAtlas.bundled?.covers(tile) == true else { return nil }
        guard atelier == nil || AtelierAnchors.bundled?.sites(for: tile) != nil else { return nil }
        return image(for: tile.id, pixelSize: pixelSize)
    }

    func atelierSites(for tile: TileDefinition) -> [Int: AtelierAnchors.Site]? {
        guard atelier != nil, image(for: tile.id) != nil else { return nil }
        return AtelierAnchors.bundled?.sites(for: tile)
    }

    func figure(role: String, color: PlayerColor) -> Image? {
        atelier?.token(role, color: color).flatMap(Self.bundledPainting)
    }

    func campOverlay(for tile: TileDefinition) -> Image? {
        guard atelier?.isWinterAtelier == true, atelierSites(for: tile) != nil else { return nil }
        return Self.bundledPainting("Atelier/overlays/winter-camp")
    }

    func anchors(for tile: TileDefinition) -> [Int: VisualAnchor] {
        if let sites = atelierSites(for: tile) { return sites.mapValues(\.visual) }
        let painted = self == .firstLight && image(for: tile) != nil
        return displayAnchors(for: tile, atlas: painted ? FirstLightAtlas.bundled : nil, painted: painted)
    }
}

struct CampAncientStylePicker: View {
    @Binding var style: AncientTileStyle
    let identifier: String
    @Environment(\.locale) private var locale

    var body: some View {
        let title = CampStyle.text(locale, "Tile artwork", "Оформление тайлов")
        Picker(title, selection: $style) {
            ForEach(AncientTileStyle.allCases) { option in Text(verbatim: option.title(locale)).tag(option) }
        }.labelsHidden().pickerStyle(.menu).accessibilityLabel(title).accessibilityValue(
            Text(verbatim: style.title(locale))
        ).accessibilityIdentifier(identifier)
    }
}

struct CampArtworkRoleGlyph: View {
    let skin: TileSkin?
    let role: String
    let color: PlayerColor?
    var body: some View {
        if let skin, let color, let image = CampTileAppearance.modern(skin).figure(role: role, color: color) {
            image.resizable().scaledToFit()
        } else {
            CampRoleGlyph(role: role)
        }
    }
}

/// The same rule animal and fish take on the regional appearance shown on the tiles.
struct AtelierWildlifeKey: View {
    let skin: TileSkin
    @Environment(\.locale) private var locale

    private var names: [String] {
        let labels: [(String, String)]
        switch skin {
        case .summer: labels = [("Tiger", "Тигр"), ("Crucian carp", "Карась"), ("Brown trout", "Ручьевая форель")]
        case .ochre: labels = [("Leopard", "Леопард"), ("Tilapia", "Тиляпия"), ("Barbel", "Усач")]
        case .snow: labels = [("Snow leopard", "Ирбис"), ("Whitefish", "Сиг"), ("Salmon", "Лосось")]
        case .aurora: labels = [("Lynx", "Рысь"), ("Arctic char", "Голец"), ("Taimen", "Таймень")]
        default: labels = []
        }
        return labels.map { CampStyle.text(locale, $0.0, $0.1) }
    }

    var body: some View {
        let keys = ["tiger", "fish", "riverfish"]
        let captions = names
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { entries(keys, captions) }
            VStack(alignment: .leading, spacing: 6) { entries(keys, captions) }
        }.accessibilityElement(children: .combine)
    }

    @ViewBuilder private func entries(_ keys: [String], _ captions: [String]) -> some View {
        ForEach(captions.indices, id: \.self) { i in
            HStack(spacing: 5) {
                if let picture = CampTileAppearance.bundledPainting("Atelier/wildlife/" + skin.rawValue + "-" + keys[i]) {
                    picture.resizable().scaledToFit().frame(width: 26, height: 26).accessibilityHidden(true)
                }
                Text(verbatim: captions[i]).font(.caption).fixedSize(horizontal: false, vertical: true)
            }.fixedSize(horizontal: true, vertical: false)
        }
    }
}
