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
        return self == .firstLight ? Self.bundledPainting(name) : Image(name)
    }

    private static func bundledPainting(_ name: String) -> Image? {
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
        return image(for: tile.id, pixelSize: pixelSize)
    }

    func anchors(for tile: TileDefinition) -> [Int: VisualAnchor] {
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
