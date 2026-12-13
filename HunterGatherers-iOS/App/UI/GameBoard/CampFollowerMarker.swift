import Foundation
import HunterGatherersCore
import HunterGatherersGameLoop

enum CampFollowerMarker {
    typealias Choice = MeepleHighlights.AnchorHighlight

    struct Site: Identifiable {
        let id: Int
        let anchor: VisualAnchor
        let choices: [Choice]
    }

    /// Connections are physical sites. Two arms can already belong to one linked feature and still offer distinct locations.
    static func sites(in highlights: MeepleHighlights, role: String? = nil) -> [Site] {
        let eligible = highlights.anchors.filter { role == nil || code($0) == role }
        let byConnection = Dictionary(grouping: eligible, by: \.connectionID)
        return byConnection.keys.sorted().compactMap { connection in
            guard let choices = byConnection[connection], let first = choices.first else { return nil }
            return Site(id: connection, anchor: first.anchor, choices: choices)
        }
    }

    static func code(_ choice: Choice) -> String {
        switch choice.kind {
        case .hut: return "hut"
        case .meeple(.lying): return "hunter"
        case .meeple(.standing): return choice.featureType.isRiver ? "fisher" : "gatherer"
        }
    }

    static func distinctChoices(_ choices: [Choice]) -> [Choice] {
        var seen = Set<String>()
        return choices.filter { seen.insert(code($0)).inserted }
    }

    static func available(_ choice: Choice, inventory: PlayerInventory?) -> Bool {
        guard let inventory else { return false }
        switch choice.kind {
        case .hut: return inventory.hutCount > 0
        case .meeple: return inventory.meepleCount > 0
        }
    }

    static func title(_ choice: Choice, locale: Locale) -> String {
        let piece: Piece
        switch choice.kind {
        case .hut: piece = .hut
        case .meeple(let pose): piece = .tribeMember(pose)
        }
        return CampTablePresentation.role(piece, terrain: choice.featureType, locale: locale)
    }
}
