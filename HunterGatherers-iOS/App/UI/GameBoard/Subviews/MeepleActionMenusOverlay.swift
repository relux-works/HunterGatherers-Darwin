import HunterGatherersCore
import HunterGatherersGameLoop
import SwiftUI

extension UI.GameBoard.BoardView {
    struct MeepleActionMenusOverlay: View {
        let highlights: MeepleHighlights
        let highlightedRole: String?
        let displayAnchors: [Int:VisualAnchor]
        let obstacles: [CGRect]
        @State private var hoveredSite: Int?
        @AccessibilityFocusState private var focusedSite: Int?
        @Environment(\.locale) private var locale
        let tile: BoardTile
        let zoom: CGFloat
        let boardOffset: CGSize
        let boardSize: CGSize
        let tileSize: CGFloat
        let inventory: PlayerInventory?
        let onPlaceMeeple: (MeeplePlacementRequest) -> Void
        let onPlaceHut: (HutPlacementRequest) -> Void

        var body: some View {
            let rotationIdentity =
                "\(highlights.tileCoordinate.x),\(highlights.tileCoordinate.y),r\(tile.instance.rotation.rawValue)"
            let sites = CampFollowerMarker.sites(in: highlights, role: highlightedRole)
            guard !sites.isEmpty else { return AnyView(EmptyView()) }

            let origin = GameBoardLogic.boardOrigin(size: boardSize, offset: boardOffset)
            let center = GameBoardLogic.point(
                for: highlights.tileCoordinate, origin: origin, tileSize: tileSize, zoom: zoom)
            let scaledTileSize = tileSize * zoom
            let baseRect = CGRect(
                x: center.x - scaledTileSize / 2,
                y: center.y - scaledTileSize / 2,
                width: scaledTileSize,
                height: scaledTileSize
            )

            let diameter = min(53, max(32, 24 * zoom))
            let geometry: [CampRoleLayout.Site] = sites.map { site in
                let point = GameBoardLogic.rotatedAnchorPoint(
                    for: displayAnchors[site.id] ?? site.anchor, in: baseRect, rotation: tile.instance.rotation)
                let connection = tile.definition.connections.first { $0.id == site.id }
                let art =
                    connection.map {
                        !$0.assets.animals.isEmpty || $0.assets.fish > 0 || $0.assets.menhir
                            || $0.assets.mushrooms > 0
                    } ?? false
                return CampRoleLayout.Site(id: site.id, anchor: point, protectsArtwork: art)
            }
            let viewport = CGRect(origin: .zero, size: boardSize)
            guard viewport.intersects(baseRect) else { return AnyView(EmptyView()) }
            let locations = CampRoleLayout.centers(
                for: geometry, tile: baseRect, viewport: viewport, hit: max(44, diameter), avoiding: obstacles)
            return AnyView(
                ZStack(alignment: .topLeading) {
                    ForEach(Array(sites.enumerated()), id: \.element.id) { index, site in
                        if let marker = locations[site.id] {
                            let anchor = geometry[index].anchor
                            let connections = tile.definition.connections.filter { $0.id == site.id }
                            featureSpotlight(
                                anchor: anchor, marker: marker, rect: baseRect, connections: connections,
                                active: hoveredSite == site.id || focusedSite == site.id || highlightedRole != nil)
                            FeatureMenu(
                                actions: site.choices, diameter: diameter, inventory: inventory,
                                coordinate: highlights.tileCoordinate,
                                index: index, total: sites.count, onPlaceMeeple: onPlaceMeeple, onPlaceHut: onPlaceHut
                            )
                            .accessibilityFocused($focusedSite, equals: site.id)
                            .onHover { inside in
                                if inside {
                                    hoveredSite = site.id
                                } else if hoveredSite == site.id {
                                    hoveredSite = nil
                                }
                            }.simultaneousGesture(TapGesture().onEnded { hoveredSite = site.id }).position(marker)
                        }
                    }
                }
                .id(rotationIdentity)
                .frame(width: boardSize.width, height: boardSize.height, alignment: .topLeading)
            )
        }

        private func featureSpotlight(
            anchor: CGPoint, marker: CGPoint, rect: CGRect, connections: [TileConnection], active: Bool
        ) -> some View {
            Canvas { context, _ in
                if active {
                    var waterways = Path()
                    for connection in connections {
                        for slot in connection.slots {
                            let end = GameBoardLogic.rotate(
                                GameBoardLogic.slotPoint(slot, in: rect), around: CGPoint(x: rect.midX, y: rect.midY),
                                rotation: tile.instance.rotation)
                            waterways.move(to: anchor)
                            waterways.addLine(to: end)
                        }
                    }
                    context.stroke(
                        waterways, with: .color(CampStyle.gold.opacity(0.52)),
                        style: StrokeStyle(lineWidth: max(4, rect.width * 0.045), lineCap: .round))
                    let radius = max(6, rect.width * 0.09)
                    context.fill(
                        Path(
                            ellipseIn: CGRect(
                                x: anchor.x - radius, y: anchor.y - radius, width: radius * 2, height: radius * 2)),
                        with: .color(CampStyle.gold.opacity(0.32)))
                }
                if marker != anchor {
                    var leader = Path()
                    leader.move(to: marker)
                    leader.addLine(to: anchor)
                    context.stroke(
                        leader, with: .color(CampStyle.night.opacity(0.80)),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    context.stroke(leader, with: .color(CampStyle.gold), lineWidth: 1)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }

        private struct FeatureMenu: View {
            let actions: [MeepleHighlights.AnchorHighlight]
            let diameter: CGFloat
            let inventory: PlayerInventory?
            let coordinate: Coordinate
            let index: Int
            let total: Int
            let onPlaceMeeple: (MeeplePlacementRequest) -> Void
            let onPlaceHut: (HutPlacementRequest) -> Void
            @Environment(\.locale) private var locale

            private var choices: [MeepleHighlights.AnchorHighlight] {
                var seen = Set<String>()
                return actions.filter { seen.insert(CampFollowerMarker.code($0)).inserted }
            }
            private func apply(_ choice: MeepleHighlights.AnchorHighlight) {
                guard CampFollowerMarker.available(choice, inventory: inventory) else { return }
                switch choice.kind {
                case .hut:
                    onPlaceHut(
                        .init(featureID: choice.featureID, coordinate: coordinate, connectionID: choice.connectionID))
                case .meeple(let pose):
                    onPlaceMeeple(
                        .init(
                            featureID: choice.featureID, pose: pose, coordinate: coordinate,
                            connectionID: choice.connectionID))
                }
            }
            var body: some View {
                let options = choices
                let title = options.map { CampFollowerMarker.title($0, locale: locale) }.joined(separator: " / ")
                Group {
                    if options.count == 1, let choice = options.first {
                        Button {
                            apply(choice)
                        } label: {
                            badge(choice)
                        }
                        .disabled(!CampFollowerMarker.available(choice, inventory: inventory))
                    } else if let primary = options.first {
                        Menu {
                            ForEach(Array(options.enumerated()), id: \.offset) { _, choice in
                                Button(CampFollowerMarker.title(choice, locale: locale)) { apply(choice) }
                                    .disabled(!CampFollowerMarker.available(choice, inventory: inventory))
                            }
                        } label: {
                            badge(primary)
                        }.menuIndicator(.hidden)
                    }
                }.buttonStyle(CampTilePressStyle()).help(title).accessibilityLabel(title)
                    .accessibilityValue(
                        CampStyle.text(locale, "Site \(index+1) of \(total)", "Участок \(index+1) из \(total)"))
            }
            private func badge(_ choice: MeepleHighlights.AnchorHighlight) -> some View {
                CampRoleGlyph(role: CampFollowerMarker.code(choice)).foregroundStyle(CampStyle.gold)
                    .frame(width: diameter * 0.62, height: diameter * 0.62)
                    .frame(width: diameter, height: diameter).background(CampStyle.night, in: Circle())
                    .overlay(Circle().strokeBorder(CampStyle.gold, lineWidth: 1.6))
                    .frame(minWidth: 44, minHeight: 44).contentShape(Circle())
            }
        }
    }
}
