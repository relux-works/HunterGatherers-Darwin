import Foundation
import MultiplayerAPI
import Testing

struct TableModeAdmissionTests {
    // At camp a real legacy owner takes precedence. Entering a shared table suppresses
    // pending invitations, including one delivered after a complete leave/reentry cycle.
    @Test func switchingTablesInvalidatesOnlyTheirOwnInvitations() throws {
        let gate = TableModeAdmission()
        let first = try #require(gate.receiveSharePlayOffer())
        let legacy = try #require(gate.claimSharePlay(first, replacing: nil))
        let shared = UUID()
        #expect(!gate.enterSharedTable(shared))
        let nextLegacy = try #require(gate.claimSharePlay(first, replacing: legacy))
        gate.releaseSharePlay(legacy)
        #expect(!gate.enterSharedTable(shared))
        gate.releaseSharePlay(nextLegacy)

        #expect(gate.enterSharedTable(shared))
        #expect(gate.receiveSharePlayOffer() == nil)
        #expect(gate.enterSharedTable(shared))
        #expect(!gate.enterSharedTable(UUID()))
        gate.leaveSharedTable(UUID())
        #expect(gate.claimSharePlay(first, replacing: nil) == nil)
        gate.leaveSharedTable(shared)
        let second = try #require(gate.receiveSharePlayOffer())
        #expect(gate.claimSharePlay(first, replacing: nil) == nil)

        let returned = UUID()
        #expect(gate.enterSharedTable(returned))
        gate.leaveSharedTable(shared)
        #expect(gate.claimSharePlay(second, replacing: nil) == nil)
        gate.leaveSharedTable(returned)
        let third = try #require(gate.receiveSharePlayOffer())
        #expect(gate.claimSharePlay(second, replacing: nil) == nil)
        #expect(gate.claimSharePlay(third, replacing: nil) != nil)
    }

    // Two simultaneous requests cannot both start their transports, irrespective of scheduling.
    @Test func simultaneousLocalSessionAndSharedTableAdmissionHaveOneWinner() async throws {
        for _ in 0..<32 {
            let gate = TableModeAdmission()
            let camp = try #require(gate.receiveSharePlayOffer())
            let shared = UUID()
            let winners = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
                group.addTask { gate.enterSharedTable(shared) }
                group.addTask { gate.claimSharePlay(camp, replacing: nil) != nil }
                var count = 0
                for await won in group where won { count += 1 }
                return count
            }
            #expect(winners == 1)
        }
    }
}
