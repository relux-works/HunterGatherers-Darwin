import HunterGatherersCore
import HunterGatherersGameLoop
import SwiftUI

enum CampFollowerMarker {
    typealias Choice = MeepleHighlights.AnchorHighlight

    static func icon(_ choice: Choice) -> String {
        switch choice.kind {
        case .hut: return "tent.fill"
        case .meeple(.lying): return "pawprint.fill"
        case .meeple(.standing): return choice.featureType.isRiver ? "fish.fill" : "leaf.fill"
        }
    }

    static func available(_ choice: Choice, inventory: PlayerInventory?) -> Bool {
        guard let inventory else { return false }
        switch choice.kind {
        case .hut: return inventory.hutCount > 0
        case .meeple: return inventory.meepleCount > 0
        }
    }

    static func title(_ choice: Choice, rotation: Rotation, locale: Locale) -> String {
        func t(_ en: String, _ ru: String) -> String { CampStyle.text(locale, en, ru) }
        let piece: Piece
        switch choice.kind {
        case .hut: piece = .hut
        case .meeple(let pose): piece = .tribeMember(pose)
        }
        let role = CampTablePresentation.role(piece, terrain: choice.featureType, locale: locale)
        let point = GameBoardLogic.rotatedAnchorPoint(
            for: choice.anchor, in: CGRect(x: 0, y: 0, width: 1, height: 1), rotation: rotation)
        let x = point.x - 0.5
        let y = point.y - 0.5
        let region: String
        if max(abs(x), abs(y)) < 0.13 {
            region = t("center", "центр")
        } else if abs(x) > abs(y) {
            region = x > 0 ? t("east", "восток") : t("west", "запад")
        } else {
            region = y > 0 ? t("south", "юг") : t("north", "север")
        }
        return "\(role) · \(region)"
    }
}
