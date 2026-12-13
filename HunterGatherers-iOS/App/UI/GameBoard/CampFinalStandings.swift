import HunterGatherersCore
import SwiftUI

struct CampFinalStandings: View {
    let ranking: CampFinalRanking
    let tint: (Int) -> Color
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 26
    private func t(_ en: String, _ ru: String) -> String { CampLanguage.text(locale, en, ru) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(t("The valley is complete", "Долина собрана")).font(.subheadline).foregroundStyle(CampStyle.muted)
            let title = ranking.title(locale: locale)
            let score = ranking.winners.first.map { ranking.points($0.points, locale: locale) } ?? ""
            ViewThatFits(in: .horizontal) {
                titleText(score.isEmpty ? title : title + " · " + score, label: title, value: score)
                    .fixedSize(horizontal: true, vertical: false)
                titleText(ranking.compactTitle(locale: locale), label: title, value: score)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !ranking.rows.isEmpty {
                if !type.isAccessibilitySize {
                    HStack {
                        Text(t("Rank", "Место")).frame(minWidth: 42, alignment: .leading)
                        Text(t("Clan", "Клан"))
                        Spacer()
                        Text(t("Points", "Очки"))
                    }.font(.caption.weight(.medium)).foregroundStyle(CampStyle.muted).accessibilityHidden(true)
                }
                ForEach(ranking.rows) { row in
                    Divider().overlay(CampStyle.line)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: String(row.rank)).font(.body.monospacedDigit())
                            .frame(minWidth: type.isAccessibilitySize ? 22 : 42, alignment: .leading)
                            .accessibilityHidden(true)
                        Image(systemName: row.rank == 1 ? "crown.fill" : "circle.fill")
                            .font(.caption).foregroundStyle(tint(row.id)).accessibilityHidden(true)
                        Text(verbatim: row.clan.name).font(.body.weight(row.rank == 1 ? .semibold : .regular))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(Text(verbatim: row.clan.name))
                            .accessibilityValue(
                                Text(
                                    verbatim: t("Rank \(row.rank)", "Место \(row.rank)") + ", "
                                        + ranking.points(row.clan.points, locale: locale))
                            )
                            .accessibilityIdentifier("finish.rank.\(row.id)")
                        Spacer(minLength: 3)
                        Text(verbatim: String(row.clan.points)).font(.body.monospacedDigit().weight(.semibold))
                            .fixedSize().accessibilityHidden(true)
                    }.padding(.vertical, 2).foregroundStyle(CampStyle.paper)

                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func titleText(_ displayed: String, label: String, value: String) -> some View {
        Text(verbatim: displayed).font(CampStyle.heading(titleSize)).foregroundStyle(CampStyle.gold)
            .accessibilityAddTraits(.isHeader).accessibilityLabel(Text(verbatim: label)).accessibilityValue(
                Text(verbatim: value)
            )
            .accessibilityIdentifier("finish.outcome")
    }

}

/// The finished table keeps the ranking and the playable camera visible at the same time.
struct CampFinishedTable<Map: View, Results: View>: View {
    let size: CGSize
    @ViewBuilder let map: () -> Map
    @ViewBuilder let results: () -> Results
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if size.width >= 720, !type.isAccessibilitySize {
            HStack(spacing: 0) {
                map()
                Divider().overlay(CampStyle.line)
                ScrollView { results().padding(15) }
                    .frame(width: min(390, max(280, size.width * 0.34))).background(CampStyle.surface)
            }
        } else {
            VStack(spacing: 0) {
                ViewThatFits(in: .vertical) {
                    results().padding(14).fixedSize(horizontal: false, vertical: true)
                    ScrollView { results().padding(14) }
                }.frame(maxHeight: size.height * 0.53, alignment: .topLeading).background(CampStyle.surface)
                Divider().overlay(CampStyle.line)
                map()
            }
        }
    }
}

extension CampFinalRanking {
    @MainActor static func local(_ players: [Player], names: [PlayerColor: String], locale: Locale) -> Self {
        Self(
            clans: players.enumerated().map { seat, player in
                Clan(
                    id: seat, name: CampTablePresentation.name(player.id, overrides: names, locale: locale),
                    points: player.score)
            })
    }
}
