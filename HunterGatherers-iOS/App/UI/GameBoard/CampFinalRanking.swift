import Foundation

/// Competition ranks use the final points as banked. Original seat order breaks presentation ties only.
struct CampFinalRanking {
    struct Clan: Identifiable, Equatable {
        let id: Int
        let name: String
        let points: Int
    }

    struct Row: Identifiable, Equatable {
        let clan: Clan
        let rank: Int
        var id: Int { clan.id }
    }

    let rows: [Row]
    let winners: [Clan]

    init(clans: [Clan], confirmedWinners: [Int]? = nil) {
        let sorted = clans.sorted { $0.points == $1.points ? $0.id < $1.id : $0.points > $1.points }
        var previous: Int?
        var rank = 0
        rows = sorted.enumerated().map { index, clan in
            if clan.points != previous {
                rank = index + 1
                previous = clan.points
            }
            return Row(clan: clan, rank: rank)
        }
        let leaders = rows.filter { $0.rank == 1 }.map(\.clan)
        // If a server projection does not confirm the leaders, keep its points visible without declaring a winner.
        if let confirmedWinners, Set(confirmedWinners) != Set(leaders.map(\.id)) {
            winners = []
        } else {
            winners = leaders
        }
    }

    func title(locale: Locale) -> String {
        guard !winners.isEmpty else { return CampLanguage.text(locale, "Final scores", "Итоги партии") }
        let outcome =
            winners.count == 1
            ? CampLanguage.text(locale, "Victory", "Победа") : CampLanguage.text(locale, "Tie", "Ничья")
        return outcome + " · " + winners.map(\.name).joined(separator: ", ")
    }

    func compactTitle(locale: Locale) -> String {
        guard let first = winners.first else { return CampLanguage.text(locale, "Final scores", "Итоги партии") }
        let kind =
            winners.count == 1
            ? CampLanguage.text(locale, "Victory", "Победа") : CampLanguage.text(locale, "Tie", "Ничья")
        return kind + " · " + points(first.points, locale: locale)
    }

    func points(_ value: Int, locale: Locale) -> String {
        CampLanguage.text(locale, "\(value) \(value == 1 ? "point" : "points")", "Очки: \(value)")
    }
}
