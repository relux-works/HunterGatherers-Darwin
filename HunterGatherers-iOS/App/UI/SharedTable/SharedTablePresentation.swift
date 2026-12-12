import Foundation
import LiveKit
import Network
import SwiftUI
import TundraRoomKit

/// The portable room has one server authority. The Apple-only relay and SharePlay retain their own sessions.
@MainActor
final class SharedTablePresentation: ObservableObject {
    @Published var visible = false
    @Published var server = UserDefaults.standard.string(forKey: "tundra.shared.server") ?? ""
    @Published var code = ""
    @Published var name = UserDefaults.standard.string(forKey: "tundra.shared.name") ?? ""
    @Published var mode: TableRules = .tundra
    @Published private(set) var table: TableRoom?
    @Published private(set) var joinedAddress: TableAddress?
    @Published private(set) var connected = false
    @Published private(set) var pendingAdmission = false
    @Published private(set) var messages: [TableChatEvent] = []
    @Published private(set) var pendingMessage: TableChatDraft?
    @Published private(set) var busy = false
    @Published private(set) var sendingMessage = false
    @Published private(set) var terminal = false
    @Published var notice: String?
    @Published private(set) var archiveError = false
    let voice = AppleTableVoice()
    let handoff = AppleTableHandoff()
    private var service: TableSession?
    private let file: URL
    private var boardTask: Task<Void, Never>?
    private var chatTask: Task<Void, Never>?
    private var monitor: NWPathMonitor?
    private var chatHead = 0
    private var groupListener: Task<Void, Never>?
    private var foreground = true
    private var networkAvailable = true
    private var generation = 0

    init() {
        file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TundraClans/SharedTable/seat.json")
        do { service = try TableSession(file: file) } catch { archiveError = true }
    }

    func show() {
        visible = true
        if archiveError {
            notice = "The saved room cannot be read. You can remove this device’s room record in settings."
        }
        reconnect()
    }

    func openInvitation(_ url: URL) {
        Task { _ = await receiveInvitation(url) }
    }

    private func receiveInvitation(_ url: URL) async -> Bool {
        do {
            let invite = try TableAddress.parseInvitation(url)
            guard let service else {
                show()
                return false
            }
            let existing = await service.state
            guard existing.permitsInvitation(address: invite.address, code: invite.code) else {
                await refresh(service)
                show()
                notice = "Return to your current room or forget its seat before joining another table."
                return false
            }
            if existing.endpoint == nil {
                server = invite.address.url.absoluteString
                code = invite.code
            }
            show()
            return true
        } catch {
            show()
            notice = "This room invitation is invalid."
            return false
        }
    }

    func hide() {
        visible = false
        handoff.leave()
        pause()
    }

    func scene(active: Bool) {
        guard foreground != active else { return }
        foreground = active
        if active && visible { reconnect() } else { pause() }
    }

    private func pause() {
        generation += 1
        boardTask?.cancel()
        chatTask?.cancel()
        monitor?.cancel()
        boardTask = nil
        chatTask = nil
        monitor = nil
        voice.leave()
        connected = false
        if let service { Task { await service.markOffline() } }
    }

    private func observeNetwork() {
        guard monitor == nil else { return }
        let watch = NWPathMonitor()
        watch.pathUpdateHandler = { [weak self] path in
            let reachable = path.status != .unsatisfied
            Task { @MainActor in
                guard let self, self.visible, self.networkAvailable != reachable else { return }
                self.networkAvailable = reachable
                if reachable {
                    self.reconnect()
                } else {
                    self.connected = false
                    self.voice.leave()
                    if let service = self.service { await service.markOffline() }
                }
            }
        }
        monitor = watch
        watch.start(queue: DispatchQueue(label: "tundra.room.reachability"))
    }

    func reconnect() {
        guard visible, foreground, let service else { return }
        observeNetwork()
        boardTask?.cancel()
        chatTask?.cancel()
        generation += 1
        let tick = generation
        boardTask = Task { [weak self] in
            guard let self else { return }
            await refresh(service)
            guard table != nil || pendingAdmission else { return }
            var backoff = 1
            var first = true
            while !Task.isCancelled, tick == generation, !terminal {
                guard networkAvailable else {
                    first = true
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    continue
                }
                do {
                    if first { try await service.resume() } else { try await service.poll() }
                    guard !Task.isCancelled, tick == generation else { return }
                    await refresh(service)
                    if chatTask == nil, table != nil { watchChat(service, tick: tick) }
                    first = false
                    backoff = 1
                } catch {
                    guard !Task.isCancelled, tick == generation else { return }
                    connected = false
                    voice.leave()
                    if case TableRoomError.server(let status, _) = error, [401, 404].contains(status) {
                        terminal = true
                        notice = "This room or seat no longer exists on the server."
                        return
                    }
                    if case TableRoomError.unsupported = error {
                        terminal = true
                        notice = "Update Tundra Clans to open this version of the table."
                        return
                    }
                    first = true
                    try? await Task.sleep(nanoseconds: UInt64(backoff) * 1_000_000_000)
                    backoff = min(backoff * 2, 8)
                }
            }
        }
    }

    private func watchChat(_ service: TableSession, tick: Int) {
        chatTask = Task { [weak self] in
            guard let self else { return }
            var first = true
            while !Task.isCancelled, generation == tick, !terminal {
                guard connected else {
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    continue
                }
                do {
                    try await service.pollChat(immediate: first)
                    guard !Task.isCancelled, generation == tick else { return }
                    let snapshot = await service.state
                    chatHead = snapshot.chatHead
                    if messages != snapshot.chat { messages = snapshot.chat }
                    first = false
                } catch {
                    first = true
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
            }
        }
    }

    private func refresh(_ service: TableSession) async {
        let state = await service.state
        if state.room != table {
            table = state.room
            voice.setRoster(Set(state.room?.players.map(\.id) ?? []))
        }
        let live = state.connected && foreground && visible && networkAvailable
        if !live, voice.status != .disconnected { voice.leave() }
        if connected != live { connected = live }
        if joinedAddress != state.endpoint { joinedAddress = state.endpoint }
        if pendingAdmission != state.pendingAdmission { pendingAdmission = state.pendingAdmission }
        chatHead = state.chatHead
        if state.chat != messages { messages = state.chat }
        if state.pendingChat != pendingMessage { pendingMessage = state.pendingChat }
        if let endpoint = state.endpoint, state.room != nil { server = endpoint.url.absoluteString }
    }

    func admit(joining: Bool) {
        guard let service, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let address = try TableAddress(server)
                try await service.open(address: address, code: joining ? code : nil, mode: mode, name: name)
                UserDefaults.standard.set(address.url.absoluteString, forKey: "tundra.shared.server")
                UserDefaults.standard.set(name, forKey: "tundra.shared.name")
                terminal = false
                notice = nil
            } catch { report(error) }
            await refresh(service)
            reconnect()
        }
    }

    private func report(_ error: Error) {
        if error is CancellationError { return }
        if error is URLError {
            notice = "The server is unreachable. The last confirmed table is available offline."
            return
        }
        switch error {
        case TableRoomError.offline: notice = "Reconnect before changing the room."
        case TableRoomError.invalidName:
            notice = "Use a clan name of 1–32 Unicode characters without control characters."
        case TableRoomError.invalidMove: notice = "Choose an available move on the current board."
        case TableRoomError.roomCode: notice = "Enter the six-character room code."
        case TableRoomError.endpoint: notice = "Enter an HTTPS game server address."
        case TableRoomError.server(409, _): notice = "The table has changed. Check the latest board and try again."
        case TableRoomError.server(503, _): notice = "This service is currently unavailable."
        case TableRoomError.server(429, _): notice = "Please wait a moment before trying again."
        default: notice = "This operation could not be completed. Your last saved table is retained."
        }
    }

    func start() { operation { try await $0.start() } }
    func play(_ move: TableMove) { operation { try await $0.play(move) } }
    private func operation(_ work: @escaping @MainActor (TableSession) async throws -> Void) {
        guard let service, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await work(service)
                notice = nil
            } catch { report(error) }
            await refresh(service)
        }
    }

    func leaveLobby() {
        operation { [weak self] service in
            try await service.leaveLobby()
            self?.afterLeaving()
        }
    }
    func forget() {
        if archiveError {
            do {
                let fm = FileManager.default
                if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
                service = try TableSession(file: file)
                archiveError = false
                notice = nil
            } catch { report(error) }
        } else {
            operation { [weak self] service in
                try await service.forget()
                self?.afterLeaving()
            }
        }
    }
    private func afterLeaving() {
        handoff.leave()
        pause()
        terminal = false
        notice = nil
        table = nil
        messages = []
        pendingMessage = nil
        pendingAdmission = false
        code = ""
        networkAvailable = true
        if visible { observeNetwork() }
    }

    func send(
        type: TableChatKind = .text, text: String? = nil, pin: TablePoint? = nil, reaction: String? = nil,
        replyTo: Int? = nil, acknowledged: @escaping @MainActor () -> Void = {}
    ) {
        guard let service, connected, !sendingMessage else { return }
        let draft =
            pendingMessage
            ?? TableChatDraft(
                type: type, text: text, pin: pin, reaction: reaction, replyTo: replyTo, base: chatHead)
        sendingMessage = true
        Task {
            defer { sendingMessage = false }
            do {
                try await service.send(draft)
                notice = nil
                acknowledged()
            } catch { report(error) }
            await refresh(service)
        }
    }

    func listenForFaceTime(ifAllowed: @escaping @MainActor () -> Bool) {
        guard groupListener == nil else { return }
        groupListener = Task { [weak self] in
            guard let self else { return }
            await handoff.listen { [weak self] url in
                guard let self, ifAllowed() else { return false }
                return await self.receiveInvitation(url)
            }
            groupListener = nil
        }
    }

    func shareWithFaceTime() {
        guard let table, let url = try? joinedAddress?.invitation(table.code) else { return }
        Task {
            do { try await handoff.share(url) } catch { notice = "Start a FaceTime call to share this table." }
        }
    }

    func acceptFaceTime() {
        guard let table, let address = joinedAddress else { return }
        voice.leave()
        handoff.accept(address: address, code: table.code)
    }

    func joinVoice() {
        guard let service, connected, table?.voiceAvailable == true, !handoff.linked else { return }
        voice.join { try await service.voice() }
    }
}

@MainActor
final class AppleTableVoice: NSObject, ObservableObject, RoomDelegate {
    enum Status { case disconnected, connecting, listening, speaking, failed }
    @Published private(set) var status = Status.disconnected
    @Published private(set) var changing = false
    @Published private(set) var microphoneDenied = false
    private var activeRoom: LiveKit.Room?
    private var generation = 0

    private var allowedMembers = Set<String>()
    private var policyRevision = 0
    private var policyTask: Task<Void, Never>?

    func setRoster(_ ids: Set<String>) {
        guard ids != allowedMembers else { return }
        allowedMembers = ids
        schedulePolicy()
    }

    private func applyPolicy(to room: LiveKit.Room) async throws {
        // LiveKit's Apple API uses participant SIDs. Translate only authenticated room member IDs.
        let permissions = room.remoteParticipants.values.compactMap { participant -> ParticipantTrackPermission? in
            guard let identity = participant.identity?.stringValue, allowedMembers.contains(identity),
                let sid = participant.sid?.stringValue
            else { return nil }
            return ParticipantTrackPermission(participantSid: sid, allTracksAllowed: true)
        }
        try await room.localParticipant.setTrackSubscriptionPermissions(
            allParticipantsAllowed: false, trackPermissions: permissions)
    }

    private func schedulePolicy() {
        policyRevision += 1
        guard let room = activeRoom, status == .speaking || status == .listening, policyTask == nil else { return }
        policyTask = Task {
            let epoch = generation
            do {
                while generation == epoch {
                    let before = policyRevision
                    try await applyPolicy(to: room)
                    if before == policyRevision { break }
                }
            } catch {
                if generation == epoch {
                    leave()
                    status = .failed
                }
            }
            if generation == epoch { policyTask = nil }
        }
    }

    nonisolated func room(_ room: LiveKit.Room, participantDidConnect participant: RemoteParticipant) {
        Task { @MainActor [weak self] in if self?.activeRoom === room { self?.schedulePolicy() } }
    }

    func join(_ grant: @escaping () async throws -> TableVoiceGrant) {
        guard activeRoom == nil, !changing else { return }
        generation += 1
        let epoch = generation
        let room = LiveKit.Room(delegate: self)
        activeRoom = room
        status = .connecting
        changing = true
        Task {
            do {
                let ticket = try await grant()
                guard generation == epoch else { return }
                try await room.connect(url: ticket.url, token: ticket.token)
                guard generation == epoch else {
                    await room.disconnect()
                    return
                }
                try await applyPolicy(to: room)
                guard generation == epoch else {
                    await room.disconnect()
                    return
                }
                status = .listening
                changing = false
                schedulePolicy()
            } catch {
                await room.disconnect()
                if generation == epoch {
                    activeRoom = nil
                    status = .failed
                    changing = false
                }
            }
        }
    }

    private var wantsMicrophone = false
    private var gains: [String: Double] = [:]
    func volume(for member: String) -> Double { gains[member] ?? 1 }

    func setVolume(_ value: Double, for member: String) {
        let volume = min(1, max(0, value))
        gains[member] = volume
        objectWillChange.send()
        guard
            let participant = activeRoom?.remoteParticipants.values.first(where: {
                $0.identity?.stringValue == member
            })
        else { return }
        for publication in participant.audioTracks {
            (publication.track as? RemoteAudioTrack)?.volume = volume
        }
    }

    nonisolated func room(
        _ room: LiveKit.Room, participant: RemoteParticipant, didSubscribeTrack publication: RemoteTrackPublication
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.activeRoom === room, let member = participant.identity?.stringValue,
                let audio = publication.track as? RemoteAudioTrack
            else { return }
            audio.volume = self.volume(for: member)
        }
    }

    func toggleMicrophone() { requestMicrophone(!wantsMicrophone) }

    /// The release edge can arrive while the asynchronous publication is still being set up.
    func requestMicrophone(_ enabled: Bool) {
        guard let room = activeRoom, status == .speaking || status == .listening else { return }
        wantsMicrophone = enabled
        if enabled { microphoneDenied = false }
        guard !changing else { return }
        let epoch = generation
        changing = true
        Task {
            do {
                while epoch == generation && (status == .speaking) != wantsMicrophone {
                    let enabling = wantsMicrophone
                    try await room.localParticipant.setMicrophone(enabled: enabling)
                    guard epoch == generation else {
                        await room.disconnect()
                        return
                    }
                    status = enabling ? .speaking : .listening
                }
            } catch {
                if epoch == generation {
                    if status == .listening, (error as? LiveKitError)?.type == .deviceAccessDenied {
                        // The SDK refuses capture before publishing. Remote playback remains useful.
                        wantsMicrophone = false
                        microphoneDenied = true
                    } else {
                        // An ambiguous mute/publication failure must not leave a potentially live track.
                        leave()
                        status = .failed
                    }
                }
            }
            if epoch == generation { changing = false }
        }
    }

    func leave() {
        generation += 1
        policyTask?.cancel()
        policyTask = nil
        let old = activeRoom
        activeRoom = nil
        changing = false
        microphoneDenied = false
        wantsMicrophone = false
        gains = [:]
        status = .disconnected
        if let old { Task { await old.disconnect() } }
    }

    nonisolated func room(
        _ room: LiveKit.Room, didUpdateConnectionState connectionState: ConnectionState,
        from oldConnectionState: ConnectionState
    ) {
        if connectionState == .disconnected {
            Task { @MainActor [weak self] in
                guard let self, self.activeRoom === room else { return }
                self.leave()
            }
        }
    }
}
