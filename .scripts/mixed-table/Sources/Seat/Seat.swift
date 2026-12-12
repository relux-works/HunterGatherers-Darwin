import Foundation
import TundraRoomKit

enum CheckError: String, Error {
    case usage, loopbackRequired, occupiedJournal, wrongRoster, wrongTurn, messageMissing, noPlacement, journalMismatch
}

@main
struct Seat {
    static func main() async {
        do {
            try await run()
            print("Swift seat restored its fifth operation, passed, and pinned its tile.")
        } catch {
            // A transport error may contain request metadata. Print only a bounded local verdict.
            let reason = (error as? CheckError)?.rawValue ?? "roomOperation"
            FileHandle.standardError.write(Data("Swift seat check failed (\(reason)).\n".utf8))
            exit(1)
        }
    }

    static func run() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 3 else { throw CheckError.usage }
        guard let url = URLComponents(string: args[0]), url.scheme == "http", url.host == "127.0.0.1",
              let port = url.port, (1...65535).contains(port), url.path == "/",
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
        else { throw CheckError.loopbackRequired }
        let code = try TableAddress.code(args[1])
        let file = URL(fileURLWithPath: args[2], isDirectory: false)
        guard !FileManager.default.fileExists(atPath: file.path) else { throw CheckError.occupiedJournal }
        let client = try TableSession(file: file)
        try await client.open(address: TableAddress(args[0]), code: code, name: "Swift Snow")
        let arrival = await client.state
        guard let lobby = arrival.room, lobby.seat == 2,
              lobby.players.map(\.name) == ["Web Pine", "Android Birch", "Swift Snow"]
        else { throw CheckError.wrongRoster }

        try await client.pollChat(immediate: true)
        let chat = await client.state
        guard let android = chat.chat.first(where: { $0.text == "Greetings from Android" && $0.memberId == lobby.players[1].id })
        else { throw CheckError.messageMissing }
        let greeting = TableChatDraft(type: .text, text: "Greetings from Swift", replyTo: android.seq, base: chat.chatHead)
        try await client.send(greeting)
        try await client.send(greeting)

        let deadline = ContinuousClock.now.advanced(by: .seconds(250))
        while ContinuousClock.now < deadline {
            try await client.poll()
            let current = await client.state
            if current.room?.projection?.current == 2, current.room?.record?.moves.count == 4 { break }
        }
        let before = await client.state
        guard let table = before.room, table.projection?.current == 2, table.record?.moves.count == 4
        else { throw CheckError.wrongTurn }
        guard let choice = table.projection?.legalPlacements.first else { throw CheckError.noPlacement }
        try await client.play(.init(placement: choice))
        await client.markOffline()
        let restored = try TableSession(file: file)
        let cached = await restored.state
        guard !cached.connected, cached.room?.record?.moves.count == 5,
              cached.room?.projection?.phase == .action, cached.room?.memberId == lobby.memberId
        else { throw CheckError.journalMismatch }
        try await restored.resume()
        try await restored.play(.init(action: "pass"))
        let complete = await restored.state
        guard complete.room?.record?.moves.count == 6, complete.room?.projection?.board.count == 4
        else { throw CheckError.wrongTurn }
        try await restored.pollChat(immediate: true)
        let transcript = await restored.state
        guard transcript.chat.filter({ $0.id == greeting.id && $0.memberId == lobby.memberId && $0.replyTo == android.seq }).count == 1,
              transcript.chat.contains(where: { $0.text == "Greetings from browser" && $0.memberId == lobby.players[0].id })
        else { throw CheckError.messageMissing }
        try await restored.send(.init(type: .pin, text: "Swift marker", pin: choice.point, base: transcript.chatHead))
        try await restored.forget()
    }
}
