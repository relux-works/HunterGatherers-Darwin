import HunterGatherersCore
import HunterGatherersGameLoop
import SwiftUI

extension UI.GameBoard.BoardView {
    struct MeepleActionMenusOverlay: View {
        let highlights: MeepleHighlights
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
            let highlightsByFeature = Dictionary(grouping: highlights.anchors, by: \.featureID)
            let menuBadges = Self.primaryAnchorHighlights(from: highlights).map { highlight in
                MenuBadge(
                    featureID: highlight.featureID,
                    connectionID: highlight.connectionID,
                    anchor: highlight.anchor,
                    rotation: tile.instance.rotation
                )
            }
            guard !menuBadges.isEmpty else { return AnyView(EmptyView()) }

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

            return AnyView(
                ZStack(alignment: .topLeading) {
                    ForEach(menuBadges) { badge in
                        if let actions = highlightsByFeature[badge.featureID] {
                            let point = resolvedMenuPoint(anchor: badge.anchor, rect: baseRect)
                            FeatureIDMenu(
                                featureID: badge.featureID,
                                actions: actions,
                                rotation: tile.instance.rotation,
                                zoom: zoom,
                                inventory: inventory,
                                coordinate: highlights.tileCoordinate,
                                onPlaceMeeple: onPlaceMeeple,
                                onPlaceHut: onPlaceHut
                            )
                            .position(point)
                        }
                    }
                }
                .id(rotationIdentity)
                .frame(width: boardSize.width, height: boardSize.height, alignment: .topLeading)
            )
        }

        static func primaryAnchorHighlights(from highlights: MeepleHighlights) -> [MeepleHighlights.AnchorHighlight] {
            Dictionary(grouping: highlights.anchors, by: \.featureID)
                .compactMap { _, featureHighlights in
                    featureHighlights.min { lhs, rhs in
                        isPreferredAnchor(lhs: lhs, rhs: rhs)
                    }
                }
                .sorted { lhs, rhs in
                    lhs.featureID.rawValue < rhs.featureID.rawValue
                }
        }

        private static func isPreferredAnchor(
            lhs: MeepleHighlights.AnchorHighlight,
            rhs: MeepleHighlights.AnchorHighlight
        ) -> Bool {
            if lhs.connectionID != rhs.connectionID {
                return lhs.connectionID < rhs.connectionID
            }
            return kindPriority(lhs.kind) < kindPriority(rhs.kind)
        }

        private static func kindPriority(_ kind: MeepleHighlights.AnchorHighlight.Kind) -> Int {
            switch kind {
            case .meeple:
                return 0
            case .hut:
                return 1
            }
        }

        private func resolvedMenuPoint(anchor: VisualAnchor, rect: CGRect) -> CGPoint {
            var point = GameBoardLogic.rotatedAnchorPoint(for: anchor, in: rect, rotation: tile.instance.rotation)

            let hasImportantTileSymbol: Bool = {
                if tile.definition.special != .none { return true }
                return tile.definition.connections.contains(where: { $0.assets.menhir })
            }()

            let isNearCenter = abs(anchor.x - 0.5) < 0.14 && abs(anchor.y - 0.5) < 0.14
            if hasImportantTileSymbol, isNearCenter {
                let scale = max(0.5, min(4.0, zoom))
                let offset = 18 * scale
                // Nudge away from center so badges don't cover Menhirs / special markers.
                point.x += offset
                point.y -= offset
            }

            return point
        }

        private struct MenuBadge: Identifiable {
            let featureID: FeatureID
            let connectionID: Int
            let anchor: VisualAnchor
            let rotation: Rotation

            var id: String {
                "\(featureID.rawValue)-\(connectionID)-r\(rotation.rawValue)"
            }
        }

        private struct FeatureIDMenu: View {
            let featureID: FeatureID
            let actions: [MeepleHighlights.AnchorHighlight]
            let rotation: Rotation
            @Environment(\.locale) private var locale
            let zoom: CGFloat
            let inventory: PlayerInventory?
            let coordinate: Coordinate
            let onPlaceMeeple: (MeeplePlacementRequest) -> Void
            let onPlaceHut: (HutPlacementRequest) -> Void

            var body: some View {
                let preferred =
                    actions.first {
                        if case .meeple = $0.kind { return true }
                        return false
                    } ?? actions.first
                return Menu {
                    ForEach(Array(actions.enumerated()), id: \.offset) { _, choice in
                        Button {
                            switch choice.kind {
                            case .hut:
                                onPlaceHut(
                                    .init(
                                        featureID: featureID, coordinate: coordinate,
                                        connectionID: choice.connectionID))
                            case .meeple(let pose):
                                onPlaceMeeple(
                                    .init(
                                        featureID: featureID, pose: pose, coordinate: coordinate,
                                        connectionID: choice.connectionID))
                            }
                        } label: {
                            Label(
                                CampFollowerMarker.title(choice, rotation: rotation, locale: locale),
                                systemImage: CampFollowerMarker.icon(choice))
                        }.disabled(!CampFollowerMarker.available(choice, inventory: inventory))
                    }
                } label: {
                    if let preferred {
                        let side = min(43, max(24, 21 * zoom))
                        Image(systemName: CampFollowerMarker.icon(preferred)).font(
                            .system(size: side * 0.48, weight: .semibold)
                        )
                        .foregroundStyle(CampStyle.gold).frame(width: side, height: side)
                        .background(CampStyle.night, in: Circle()).overlay(
                            Circle().strokeBorder(CampStyle.gold, lineWidth: 1.5)
                        )
                        .accessibilityLabel(CampFollowerMarker.title(preferred, rotation: rotation, locale: locale))
                    }
                }.buttonStyle(.plain).menuIndicator(.hidden)
            }
        }
    }
}
