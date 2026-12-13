import CoreGraphics

enum GameBoardCameraHUDLogic {
    static let defaultZoom: CGFloat = 1.0

    struct CameraTarget: Equatable {
        let zoom: CGFloat
        let offset: CGSize
    }

    static func openingZoom(viewport: CGSize, tileSize: CGFloat) -> CGFloat {
        guard tileSize > 0, viewport.width > 0, viewport.height > 0 else { return defaultZoom }
        return min(1.35, max(0.80, min(viewport.width, viewport.height) / (tileSize * 3.2)))
    }

    static func resetTarget(viewport: CGSize, tileSize: CGFloat) -> CameraTarget {
        CameraTarget(zoom: openingZoom(viewport: viewport, tileSize: tileSize), offset: .zero)
    }

    static func resetTarget() -> CameraTarget {
        CameraTarget(zoom: defaultZoom, offset: .zero)
    }
}

