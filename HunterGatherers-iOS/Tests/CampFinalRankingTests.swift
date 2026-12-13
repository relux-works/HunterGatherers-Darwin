import Foundation
import XCTest

#if canImport(TundraClans)
    @testable import TundraClans
#endif
#if canImport(UIKit) && canImport(SwiftUI)
    import UIKit
    import SwiftUI
#endif

final class CampFinalRankingTests: XCTestCase {
    private let en = Locale(identifier: "en"), ru = Locale(identifier: "ru")

    // A tie shares first place, retains seat color/order for equal points, and leaves third place occupied.
    func testSharedVictoryAndStableCompetitionRanking() {
        let input = [
            CampFinalRanking.Clan(id: 0, name: "Birch", points: 20), .init(id: 1, name: "Cedar", points: 28),
            .init(id: 2, name: "Alder", points: 28),
        ]
        let local = CampFinalRanking(clans: input)
        let confirmed = CampFinalRanking(clans: Array(input.reversed()), confirmedWinners: [2, 1])
        XCTAssertEqual(local.rows, confirmed.rows)
        XCTAssertEqual(local.rows.map(\.rank), [1, 1, 3])
        XCTAssertEqual(local.rows.map(\.id), [1, 2, 0])
        XCTAssertEqual(local.title(locale: en), "Tie · Cedar, Alder")
        XCTAssertEqual(confirmed.compactTitle(locale: ru), "Ничья · Очки: 28")
        XCTAssertEqual(input.map(\.points), [20, 28, 28])
    }

    // A sole winner, ties below first place, zero scores, duplicate names, and a contradictory server result have distinct semantics.
    func testSingleWinnerAndIncompleteConfirmation() {
        let long = String(repeating: "Северные олени ", count: 6)
        let input = [
            CampFinalRanking.Clan(id: 0, name: "Иней", points: 0), .init(id: 1, name: long, points: 1),
            .init(id: 2, name: "Иней", points: 0),
        ]
        let table = CampFinalRanking(clans: input, confirmedWinners: [1])
        XCTAssertEqual(table.rows.map(\.rank), [1, 2, 2])
        XCTAssertEqual(table.rows.map(\.id), [1, 0, 2])
        XCTAssertEqual(table.rows.first?.clan.name, long)
        XCTAssertEqual(table.title(locale: ru), "Победа · " + long)
        XCTAssertEqual(table.compactTitle(locale: en), "Victory · 1 point")
        let inconsistent = CampFinalRanking(clans: input, confirmedWinners: [0])
        XCTAssertTrue(inconsistent.winners.isEmpty)
        XCTAssertEqual(inconsistent.rows, table.rows)
        XCTAssertEqual(inconsistent.title(locale: en), "Final scores")
        XCTAssertTrue(CampFinalRanking(clans: []).rows.isEmpty)
        let zero = CampFinalRanking(clans: [
            .init(id: 0, name: "Oak", points: 0), .init(id: 1, name: "Ash", points: 0),
        ])
        XCTAssertEqual(zero.rows.map(\.rank), [1, 1])
        XCTAssertEqual(zero.winners.count, 2)
    }

    #if canImport(UIKit) && canImport(SwiftUI)
        // The full names and a long Cyrillic tie are laid out by SwiftUI using the actual iPhone font metrics, including accessibility type.
        @MainActor func testStandingsAtNarrowAccessibleWidths() {
            let tie = CampFinalRanking(clans: [
                .init(id: 0, name: String(repeating: "Северные олени ", count: 5), points: 28),
                .init(id: 1, name: String(repeating: "Горная долина ", count: 5), points: 28),
                .init(id: 2, name: "Берёза", points: 20),
            ])
            for width in [CGFloat(292), 347, 362] {
                for type in [DynamicTypeSize.large, .accessibility3] {
                    let content = CampFinalStandings(ranking: tie, tint: { _ in .orange }).environment(\.locale, ru)
                        .dynamicTypeSize(type)
                    let size = UIHostingController(rootView: content).sizeThatFits(
                        in: .init(width: width, height: 2000))
                    XCTAssertLessThanOrEqual(size.width, width + 1)
                    XCTAssertGreaterThan(size.height, 128)
                }
            }
        }
    #endif
}
