import SwiftUI

struct DeckStackView: View {
    enum DeckType { case regular, menhir }
    let type: DeckType
    let remaining: Int
    let total: Int
    let inHand: Int
    let isActive: Bool
    @Environment(\.locale) private var locale

    var body: some View {
        let name =
            type == .regular ? CampStyle.text(locale, "Land", "Земли") : CampStyle.text(locale, "Menhirs", "Менгиры")
        VStack(alignment: .leading, spacing: 7) {
            Label(name, systemImage: type == .regular ? "square.3.layers.3d" : "mountain.2")
                .font(.callout.weight(.medium)).foregroundStyle(CampStyle.muted)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(remaining)").font(CampStyle.heading(27)).foregroundStyle(CampStyle.paper)
                Text("/ \(total)").font(.caption).foregroundStyle(CampStyle.muted)
            }
            if inHand > 0 {
                Text(CampStyle.text(locale, "One in hand", "Один в руке")).font(.caption).foregroundStyle(
                    CampStyle.gold)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(11)
            .background(CampStyle.raised, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10).strokeBorder(
                    isActive ? CampStyle.gold.opacity(0.55) : CampStyle.line)
            )
            .accessibilityElement(children: .combine)
    }
}
