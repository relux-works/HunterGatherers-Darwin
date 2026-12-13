import HunterGatherersCore
import HunterGatherersGameLoop
import SwiftUI

extension UI.GameBoard.BoardView {
    struct ShamanSelectionMenusOverlay: View {
        let targets: [ShamanTarget]
        let topology: TopologySnapshot
        let board: BoardSnapshot
        let zoom: CGFloat
        let boardOffset: CGSize
        let boardSize: CGSize
        let tileSize: CGFloat
        let onReturnMeeple: (ShamanTarget) -> Void

        @Environment(\.locale) private var locale
        var body: some View {
            let origin = GameBoardLogic.boardOrigin(size: boardSize, offset: boardOffset)
            let scale = max(0.5, min(3.0, zoom))

            return ZStack(alignment: .topLeading) {
                ForEach(targets) { target in
                    if let point = menuPoint(for: target, origin: origin) {
                        Menu {
                            Button(CampStyle.text(locale, "Recall clan member", "Вернуть жителя")) {
                                onReturnMeeple(target)
                            }
                        } label: {
                            ShamanTargetBadge(scale: scale)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(CampStyle.text(locale, "Recall clan member", "Вернуть жителя"))
                        .position(point)
                    }
                }
            }
            .frame(width: boardSize.width, height: boardSize.height, alignment: .topLeading)
        }

        private func menuPoint(for target: ShamanTarget, origin: CGPoint) -> CGPoint? {
            guard let feature = topology.features[target.featureID] else { return nil }
            guard feature.occupants.indices.contains(target.occupantIndex) else { return nil }

            let occupant = feature.occupants[target.occupantIndex]
            guard let coordinate = occupant.placement?.coordinate ?? deterministicFallbackCoordinate(for: feature)
            else { return nil }
            guard let tile = board.tile(at: coordinate) else { return nil }

            let scaledTileSize = tileSize * zoom
            let center = GameBoardLogic.point(for: coordinate, origin: origin, tileSize: tileSize, zoom: zoom)
            let rect = CGRect(
                x: center.x - scaledTileSize / 2,
                y: center.y - scaledTileSize / 2,
                width: scaledTileSize,
                height: scaledTileSize
            )

            let anchor = resolvedAnchor(
                for: occupant, featureID: target.featureID, coordinate: coordinate, tile: tile)
            return GameBoardLogic.rotatedAnchorPoint(for: anchor, in: rect, rotation: tile.instance.rotation)
        }

        private func deterministicFallbackCoordinate(for feature: Feature) -> Coordinate? {
            feature.memberTiles.min { lhs, rhs in
                if lhs.y != rhs.y {
                    return lhs.y < rhs.y
                }
                return lhs.x < rhs.x
            }
        }

        private func resolvedAnchor(
            for occupant: PieceOccupant,
            featureID: FeatureID,
            coordinate: Coordinate,
            tile: BoardTile
        ) -> VisualAnchor {
            let anchorLookup = Dictionary(
                uniqueKeysWithValues: tile.definition.visualAnchors?.features.map { ($0.connectionID, $0) } ?? []
            )

            let fallbackConnectionID: Int? = {
                guard let mapping = topology.tileFeatures[coordinate] else { return nil }
                return
                    mapping
                    .compactMap { connectionID, mappedFeatureID in
                        mappedFeatureID == featureID ? connectionID : nil
                    }
                    .sorted()
                    .first
            }()

            if let connectionID = occupant.placement?.connectionID {
                if let anchor = anchorLookup[connectionID] {
                    return anchor
                }
                if let connection = tile.definition.connections.first(where: { $0.id == connectionID }) {
                    return GameBoardLogic.fallbackVisualAnchor(for: connection)
                }
            }

            if let fallbackConnectionID,
                let connection = tile.definition.connections.first(where: { $0.id == fallbackConnectionID })
            {
                return anchorLookup[fallbackConnectionID] ?? GameBoardLogic.fallbackVisualAnchor(for: connection)
            }

            if let connection = tile.definition.connections.first {
                return anchorLookup[connection.id] ?? GameBoardLogic.fallbackVisualAnchor(for: connection)
            }

            return VisualAnchor(connectionID: -1, type: FeatureType.grassland.rawValue, x: 0.5, y: 0.5)
        }

        private struct ShamanTargetBadge: View {
            let scale: CGFloat

            var body: some View {
                let size = 26 * scale

                return Circle()
                    .fill(CampStyle.night)
                    .frame(width: size, height: size)
                    .overlay(Circle().stroke(CampStyle.gold, lineWidth: 2 * scale))
                    .overlay(
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10 * scale, weight: .bold))
                            .foregroundStyle(CampStyle.gold)
                    )
                    .contentShape(Circle())
            }
        }
    }
}
