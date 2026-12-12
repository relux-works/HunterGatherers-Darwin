import Foundation

private struct TableSeat: Codable, Sendable {
    let endpoint: TableAddress
    let token: String
    var pending: AdmissionBody?
    var requestedCode: String?
    var last: TableRoom?
    var chat: [TableChatEvent] = []
    var chatHead = 0
    var chatEpoch: String?
    var outgoing: TableChatDraft?
}

public struct TableState: Sendable {
    public let chatHead: Int
    public let room: TableRoom?
    public let endpoint: TableAddress?
    public let requestedCode: String?
    public let pendingAdmission, connected: Bool
    public let chat: [TableChatEvent]
    public let pendingChat: TableChatDraft?
    /// A public invitation cannot redirect an existing or pending private seat to another authority.
    public func permitsInvitation(address: TableAddress, code: String) -> Bool {
        guard let endpoint else { return true }
        return endpoint == address && (room?.code ?? requestedCode) == code
    }
}

public actor TableSession {
    private let file: URL
    private let api: TableService
    private var seat: TableSeat?
    private var connected = false
    private var sending = false
    private var connectionGeneration: UInt64 = 0
    public init(file: URL, api: TableService = TableService()) throws {
        self.file = file
        self.api = api
        if FileManager.default.fileExists(atPath: file.path) {
            let data = try Data(contentsOf: file)
            var recovered = try JSONDecoder().decode(TableSeat.self, from: data)
            guard recovered.token.utf8.count == 43,
                recovered.token.utf8.allSatisfy({
                    (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45
                        || $0 == 95
                }),
                recovered.pending != nil || recovered.requestedCode.flatMap({ try? TableAddress.code($0) }) != nil
            else { throw TableRoomError.invalidResponse }
            // An unreadable display snapshot must never disable the underlying authenticated seat.
            if let last = recovered.last, (try? Self.verify(last)) == nil {
                recovered.last = nil
                recovered.chat = []
                recovered.chatHead = 0
            }
            if Set(recovered.chat.map(\.seq)).count != recovered.chat.count {
                recovered.chat = []
                recovered.chatHead = 0
            }
            seat = recovered
        }
    }

    public var state: TableState {
        .init(
            chatHead: seat?.chatHead ?? 0, room: seat?.last, endpoint: seat?.endpoint,
            requestedCode: seat?.requestedCode,
            pendingAdmission: seat != nil && seat?.last == nil,
            connected: connected, chat: seat?.chat ?? [], pendingChat: seat?.outgoing)
    }

    private func persist(_ next: TableSeat?) throws {
        let fm = FileManager.default
        if let next {
            let folder = file.deletingLastPathComponent()
            try fm.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var options: Data.WritingOptions = [.atomic]
            #if os(iOS)
                options.insert(.completeFileProtectionUntilFirstUserAuthentication)
            #endif
            try JSONEncoder().encode(next).write(to: file, options: options)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            #if canImport(Darwin)
                var target = file
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try target.setResourceValues(values)
            #endif
        } else if fm.fileExists(atPath: file.path) {
            try fm.removeItem(at: file)
        }
        seat = next
    }

    private func requireSeat() throws -> TableSeat {
        guard let seat else { throw TableRoomError.noSeat }
        return seat
    }

    private static func verify(_ view: TableRoom) throws {
        guard (1...5).contains(view.players.count), view.players.indices.contains(view.seat),
            view.players[view.seat].id == view.memberId,
            !view.tableId.isEmpty
        else { throw TableRoomError.invalidResponse }
        if view.phase != .lobby {
            guard let p = view.projection, p.version == 1, let record = view.record,
                record.format == 1, record.version == 1, record.mode == view.mode,
                p.mode == view.mode, p.rulesetVersion == record.version,
                p.players.indices.contains(p.current), p.players.count == view.players.count,
                (1...128).contains(p.board.count),
                p.board.allSatisfy({
                    (-128...128).contains($0.x) && (-128...128).contains($0.y) && (0...3).contains($0.rotation)
                }),
                Set(p.board.map(\.point)).count == p.board.count,
                p.legalPlacements.allSatisfy({
                    (-129...129).contains($0.x) && (-129...129).contains($0.y) && (0...3).contains($0.rotation)
                })
            else { throw TableRoomError.unsupported }
        }
    }

    private func accept(_ view: TableRoom, token: String, fresh: Bool = false, observedGeneration: UInt64) throws {
        guard var current = seat, current.token == token else { throw CancellationError() }
        try Self.verify(view)
        if let old = current.last {
            guard old.tableId == view.tableId else { throw TableRoomError.invalidResponse }
            if old.epoch == view.epoch && view.revision < old.revision { return }
            if !fresh && old.epoch != view.epoch { return }
        }
        if view != current.last || current.pending != nil {
            current.pending = nil
            current.requestedCode = view.code
            current.last = view
            try persist(current)
        }
        if observedGeneration == connectionGeneration { connected = true }
    }

    public func open(address: TableAddress, code: String? = nil, mode: TableRules = .tundra, name: String)
        async throws
    {
        guard seat == nil else { throw TableRoomError.seatExists }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, cleanName.unicodeScalars.count <= 32,
            !name.unicodeScalars.contains(where: {
                $0.properties.generalCategory == .control || $0.properties.generalCategory == .format
            })
        else { throw TableRoomError.invalidName }
        let target = try code.map(TableAddress.code)
        var rng = SystemRandomNumberGenerator()
        let token = Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &rng) })
            .base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(
                of: "/", with: "_"
            ).replacingOccurrences(of: "=", with: "")
        try persist(
            .init(
                endpoint: address, token: token, pending: .init(name: cleanName, mode: target == nil ? mode : nil),
                requestedCode: target))
        try await resume()
    }

    public func resume() async throws {
        let observed = connectionGeneration
        let current = try requireSeat()
        if let admission = current.pending {
            let path = current.requestedCode.map { "rooms/\($0)/join" } ?? "rooms"
            do {
                let response = try await api.request(
                    RoomEnvelope.self, at: current.endpoint, path: path, token: current.token, body: admission,
                    query: projection)
                try accept(response.view, token: current.token, fresh: true, observedGeneration: observed)
            } catch let TableRoomError.server(status, message)
                where [400, 401, 403, 404, 409, 422].contains(status)
            {
                if seat?.token == current.token { try persist(nil) }
                throw TableRoomError.server(status, message)
            }
        } else if current.last == nil, let code = current.requestedCode {
            let response = try await api.request(
                RoomEnvelope.self, at: current.endpoint, path: "rooms/\(try TableAddress.code(code))",
                token: current.token,
                body: Optional<EmptyBody>.none, query: projection)
            try accept(response.view, token: current.token, fresh: true, observedGeneration: observed)
        } else {
            try await poll(immediate: true)
        }
    }

    private var projection: [URLQueryItem] { [.init(name: "projection", value: "1")] }

    public func poll(immediate: Bool = false) async throws {
        let observed = connectionGeneration
        let current = try requireSeat()
        guard let last = current.last else { throw TableRoomError.noSeat }
        let after = immediate || !connected ? -1 : last.revision
        do {
            let result = try await api.request(
                RoomEnvelope.self, at: current.endpoint, path: "rooms/\(last.code)", token: current.token,
                body: Optional<EmptyBody>.none, query: projection + [.init(name: "after", value: String(after))])
            // An epoch change during a long poll can follow a restart from backup; fetch the authority again.
            if !immediate && seat?.last?.epoch != result.view.epoch && seat?.last?.epoch != last.epoch { return }
            try accept(
                result.view, token: current.token, fresh: immediate || seat?.last?.epoch == last.epoch,
                observedGeneration: observed)
        } catch {
            if !Task.isCancelled, seat?.token == current.token { connected = false }
            throw error
        }
    }

    public func markOffline() {
        connectionGeneration &+= 1
        connected = false
    }

    public func start() async throws { try await command("start", move: nil) }
    public func play(_ move: TableMove) async throws {
        guard let p = seat?.last?.projection, seat?.last?.seat == p.current,
            move.type == .action
                ? p.legalActions.contains(where: { $0.id == move.id })
                : p.legalPlacements.contains(where: {
                    $0.x == move.x && $0.y == move.y && $0.rotation == move.rotation
                })
        else { throw TableRoomError.invalidMove }
        try await command("move", move: move)
    }

    private func command(_ op: String, move: TableMove?) async throws {
        let observed = connectionGeneration
        let current = try requireSeat()
        guard let last = current.last, connected else { throw TableRoomError.offline }
        guard !sending else { throw TableRoomError.busy }
        sending = true
        defer { sending = false }
        do {
            let result = try await api.request(
                RoomEnvelope.self, at: current.endpoint, path: "rooms/\(last.code)/\(op)", token: current.token,
                body: CommandBody(revision: last.revision, move: move), query: projection)
            try accept(result.view, token: current.token, observedGeneration: observed)
        } catch let error as URLError {
            if seat?.token == current.token { connected = false }
            throw error
        }
    }

    /// Departure from a live lobby is committed before the sole seat capability can be removed.
    public func leaveLobby() async throws {
        let current = try requireSeat()
        guard let last = current.last, last.phase == .lobby, connected else { throw TableRoomError.offline }
        let result = try await api.request(
            LeftEnvelope.self, at: current.endpoint, path: "rooms/\(last.code)/leave", token: current.token,
            body: EmptyBody())
        guard result.left, seat?.token == current.token else { throw TableRoomError.invalidResponse }
        try persist(nil)
        connected = false
    }

    /// Explicit confirmation in the UI is required to forget a seat on this device.
    public func forget() throws {
        try persist(nil)
        connected = false
    }

    public func pollChat(immediate: Bool = false) async throws {
        let current = try requireSeat()
        guard let last = current.last else { throw TableRoomError.noSeat }
        let fresh = immediate || current.chatEpoch != last.epoch
        let response = try await api.request(
            ChatEnvelope.self, at: current.endpoint, path: "rooms/\(last.code)/chat", token: current.token,
            body: Optional<EmptyBody>.none,
            query: [.init(name: "after", value: String(fresh ? -1 : current.chatHead))])
        guard response.chat.version == 1 else { throw TableRoomError.unsupported }
        guard var next = seat, next.token == current.token else { throw CancellationError() }
        guard next.last?.epoch == last.epoch else { return }
        if !response.chat.reset && !fresh && response.chat.head < current.chatHead { return }
        // A POST receipt may have arrived after the server prepared this GET. Preserve later
        // acknowledgements within the same epoch without skipping intervening messages.
        let newer = next.chatEpoch == last.epoch ? next.chat.filter { $0.seq > response.chat.head } : []

        if response.chat.reset || fresh { next.chat = newer }
        var bySeq = Dictionary(uniqueKeysWithValues: next.chat.map { ($0.seq, $0) })
        for event in response.chat.events { bySeq[event.seq] = event }
        next.chat = Array(bySeq.values.sorted(by: { $0.seq < $1.seq }).suffix(160))
        next.chatHead = response.chat.head
        while bySeq[next.chatHead + 1] != nil { next.chatHead += 1 }
        next.chatEpoch = last.epoch
        if next.chat == seat?.chat, next.chatHead == seat?.chatHead, next.chatEpoch == seat?.chatEpoch { return }
        try persist(next)
    }

    public func send(_ draft: TableChatDraft) async throws {
        let current = try requireSeat()
        guard connected, let last = current.last else { throw TableRoomError.offline }
        guard current.outgoing == nil || current.outgoing?.id == draft.id else { throw TableRoomError.busy }
        var pending = current
        pending.outgoing = draft
        try persist(pending)
        do {
            let receipt = try await api.request(
                ChatReceipt.self, at: current.endpoint, path: "rooms/\(last.code)/chat", token: current.token,
                body: draft)
            guard var next = seat, next.token == current.token, next.outgoing?.id == receipt.event.id else {
                throw CancellationError()
            }
            guard receipt.event.memberId == last.memberId, receipt.event.seq > 0, receipt.head >= receipt.event.seq
            else {
                throw TableRoomError.invalidResponse
            }
            if next.last?.epoch == last.epoch {
                if let epoch = next.chatEpoch, epoch != last.epoch {
                    next.chat = []
                    next.chatHead = 0
                }
                var bySeq = Dictionary(uniqueKeysWithValues: next.chat.map { ($0.seq, $0) })
                bySeq[receipt.event.seq] = receipt.event
                next.chat = Array(bySeq.values.sorted { $0.seq < $1.seq }.suffix(160))
                while bySeq[next.chatHead + 1] != nil { next.chatHead += 1 }
                next.chatEpoch = last.epoch
            }
            next.outgoing = nil
            try persist(next)
        } catch let TableRoomError.server(status, message) where [400, 401, 403, 404, 409, 422].contains(status) {
            if var next = seat, next.token == current.token {
                next.outgoing = nil
                try persist(next)
            }
            throw TableRoomError.server(status, message)
        }
    }

    public func voice() async throws -> TableVoiceGrant {
        let current = try requireSeat()
        guard let room = current.last, room.voiceAvailable, connected else { throw TableRoomError.offline }
        let result = try await api.request(
            VoiceEnvelope.self, at: current.endpoint, path: "rooms/\(room.code)/voice", token: current.token,
            body: VersionBody())
        guard result.voice.version == 1, seat?.token == current.token, result.voice.identity == room.memberId,
            result.voice.room == "tc-" + room.tableId,
            result.voice.expiresAt > Int(Date().timeIntervalSince1970 * 1000),
            let target = URLComponents(string: result.voice.url), target.user == nil, target.password == nil,
            target.host != nil,
            target.scheme == "wss"
                || (target.scheme == "ws"
                    && ["127.0.0.1", "localhost", "[::1]", "::1"].contains(target.host ?? ""))
        else {
            throw TableRoomError.invalidResponse
        }
        return result.voice
    }
}
