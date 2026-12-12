import Foundation
import Testing

@testable import TundraRoomKit

@Test func invitationsKeepTheOriginAndNeverAdmitAutomatically() throws {
    let host = try TableAddress("https://play.example/games/index.html?unused=true")
    let invite = try host.invitation("abc234")
    #expect(invite.absoluteString == "https://play.example/games/?room=ABC234")
    #expect(try TableAddress.parseInvitation(invite).address == host)
    #expect(
        try TableAddress.parseInvitation(
            URL(string: "tundraclans://join?server=https%3A%2F%2Fplay.example&room=ABC234")!
        ).code == "ABC234")
    #expect(throws: TableRoomError.endpoint) { try TableAddress("http://play.example") }
    #expect(throws: TableRoomError.endpoint) { try TableAddress("https://user:pass@play.example") }
    #expect(throws: TableRoomError.roomCode) { try TableAddress.code("ABC/DE") }
}

#if os(macOS) || os(Linux)
    private final class Fixture {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "tundra-native-" + UUID().uuidString)
        let process = Process(), input = Pipe(), output = Pipe()
        init(voice: Bool = true) throws {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<5 { root.deleteLastPathComponent() }
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [
                "node", root.appendingPathComponent(".scripts/apple/room-fixture.mjs").path, dir.path,
            ]
            if !voice { process.arguments?.append("no-voice") }
            process.standardInput = input
            process.standardOutput = output
            try process.run()
        }
        func line() throws -> [String: Any] {
            var line = Data()
            while let byte = try output.fileHandleForReading.read(upToCount: 1), !byte.isEmpty, byte[0] != 10 {
                line.append(byte)
            }
            guard let value = try JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                throw TableRoomError.invalidResponse
            }
            return value
        }
        func tell(_ op: String, code: String = "") throws {
            var data = try JSONSerialization.data(withJSONObject: ["op": op, "code": code])
            data.append(10)
            try input.fileHandleForWriting.write(contentsOf: data)
            if op != "stop" {
                let reply = try line()
                guard reply["ok"] as? Bool == true else { throw TableRoomError.invalidResponse }
            }
        }
        func close() {
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            try? FileManager.default.removeItem(at: dir)
        }
    }

    // Exercise the shipping Swift transport and a JavaScript player against the production Node room service.
    @Test func mixedTablePersistsConfirmedPlayChatAndVoiceGrant() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let endpoint = try TableAddress(try #require(fixture.line()["endpoint"] as? String))
        let file = fixture.dir.appendingPathComponent("native/seat.json")
        let swift = try TableSession(file: file)
        try await swift.open(address: endpoint, mode: .tundra, name: "Swift")
        let lobby = try #require(await swift.state.room)
        #expect(lobby.host && lobby.players.count == 1 && lobby.projection == nil)
        try fixture.tell("join", code: lobby.code)
        try await swift.poll(immediate: true)
        try await swift.start()
        let started = try #require(await swift.state.room)
        #expect(started.mode == .tundra && started.projection?.players.map(\.name) == ["Swift", "Browser"])
        let place = try #require(started.projection?.legalPlacements.first)
        try await swift.play(.init(placement: place))
        try await swift.play(.init(action: "pass"))
        let before = try #require(await swift.state.room)
        #expect(before.record?.moves.count == 2 && before.projection?.legalPlacements.isEmpty == true)
        await swift.markOffline()
        await #expect(throws: TableRoomError.offline) { try await swift.start() }
        try fixture.tell("turn")
        let restored = try TableSession(file: file)
        let offlineState = await restored.state
        let otherServer = try TableAddress("https://other.invalid/")
        #expect(offlineState.permitsInvitation(address: endpoint, code: before.code))
        #expect(!offlineState.permitsInvitation(address: otherServer, code: before.code))
        #expect(
            !offlineState.permitsInvitation(address: endpoint, code: before.code == "ABC234" ? "BCD234" : "ABC234")
        )
        #expect(offlineState.room == before && !offlineState.connected)
        try await restored.resume()
        let after = try #require(await restored.state.room)
        #expect(
            after.record?.moves.count == 4 && after.projection?.current == 0 && after.projection?.board.count == 3)
        let chat = TableChatDraft(type: .text, text: "From Swift", base: 0)
        try await restored.send(chat)
        try await restored.send(chat)
        // The successful POST is already confirmed offline, even if polling never returned.
        let firstCheckpoint = try TableSession(file: file)
        #expect(await firstCheckpoint.state.chat.map(\.text) == ["From Swift"])
        try fixture.tell("chat")
        try await restored.send(.init(type: .text, text: "One more", base: 1))
        let gapped = try TableSession(file: file)
        let gappedState = await gapped.state
        #expect(gappedState.chat.map(\.seq) == [1, 3] && gappedState.chatHead == 1)
        try await restored.pollChat()
        #expect(await restored.state.chat.map(\.text) == ["From Swift", "From the browser", "One more"])
        #expect(await restored.state.chatHead == 3)
        let rootMessage = try #require(await restored.state.chat.first)
        try await restored.send(
            .init(type: .pin, text: "Look here", pin: .init(x: 0, y: 0), replyTo: rootMessage.seq, base: 3))
        try await restored.pollChat(immediate: true)
        #expect(await restored.state.chat.last?.replyTo == rootMessage.seq)
        #expect(await restored.state.chat.last?.x == 0)
        try await restored.send(.init(type: .reaction, reaction: "thanks", base: 4))
        try await restored.pollChat(immediate: true)
        #expect(await restored.state.chat.last?.reaction == "thanks")
        do {
            try await restored.send(.init(type: .pin, pin: .init(x: 114, y: 114), base: 5))
            Issue.record("An unoccupied board pin was accepted")
        } catch let TableRoomError.server(status, _) { #expect([400, 422].contains(status)) }
        #expect(await restored.state.pendingChat == nil)
        #expect(await restored.state.room?.record?.moves == after.record?.moves)
        await #expect(throws: TableRoomError.invalidMove) { try await restored.play(.init(action: "invalid")) }
        let grant = try await restored.voice()
        #expect(grant.version == 1 && grant.room.contains(after.tableId) && !grant.token.isEmpty)
        let saved = try Data(contentsOf: file)
        #expect(!String(decoding: saved, as: UTF8.self).contains(grant.token))
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        try fixture.tell("offline")
        do {
            try await restored.poll(immediate: true)
            Issue.record("A stopped local server returned a board")
        } catch is URLError {}
        #expect(await restored.state.connected == false)
        #expect(try Data(contentsOf: file) == saved)
        try fixture.tell("online")
        try await restored.resume()
        #expect(await restored.state.room?.record == after.record)

        // Preserve a syntactically valid credential when a local projection became inconsistent.
        var document = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var last = try #require(document["last"] as? [String: Any])
        var projection = try #require(last["projection"] as? [String: Any])
        projection["current"] = 999
        last["projection"] = projection
        document["last"] = last
        try JSONSerialization.data(withJSONObject: document).write(to: file)
        let recovered = try TableSession(file: file)
        #expect(await recovered.state.room == nil)
        try await recovered.resume()
        #expect(await recovered.state.room?.record == after.record)
        try await recovered.forget()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
    // A prepared admission survives an actual transport outage without reserving two seats.
    // Optional media and host-only start must be unavailable when the real service cannot provide them.
    @Test func pendingAdmissionRecoversFromColdStartAndUnconfiguredMediaStaysOff() async throws {
        let fixture = try Fixture(voice: false)
        defer { fixture.close() }
        let endpoint = try TableAddress(try #require(fixture.line()["endpoint"] as? String))
        let file = fixture.dir.appendingPathComponent("retry/seat.json")
        let original = try TableSession(file: file)
        let clanName = String(repeating: "🦌", count: 32)
        await #expect(throws: TableRoomError.invalidName) {
            try await original.open(address: endpoint, name: clanName + "🦌")
        }
        await #expect(throws: TableRoomError.invalidName) {
            try await original.open(address: endpoint, name: "A\u{200B}B")
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try fixture.tell("offline")
        do {
            try await original.open(address: endpoint, mode: .classic, name: clanName)
            Issue.record("An unreachable service accepted an admission")
        } catch is URLError {}
        let pending = await original.state
        #expect(pending.pendingAdmission && !pending.connected && pending.room == nil)
        try fixture.tell("online")
        let recovered = try TableSession(file: file)
        try await recovered.resume()
        let room = try #require(await recovered.state.room)
        #expect(room.players.first?.name == clanName)
        #expect(room.host && room.players.count == 1 && room.voiceAvailable == false && room.mode == .classic)
        await #expect(throws: TableRoomError.offline) { try await recovered.voice() }
        do {
            try await recovered.start()
            Issue.record("A one-player lobby started")
        } catch let TableRoomError.server(status, _) { #expect(status == 409) }
        #expect(await recovered.state.room?.phase == .lobby)
        try await recovered.leaveLobby()
        #expect(await recovered.state.room == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
#endif
