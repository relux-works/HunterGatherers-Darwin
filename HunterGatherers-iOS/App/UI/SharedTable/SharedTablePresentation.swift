import AVFoundation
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
    @Published private(set) var conversationReady = false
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
    private var observation: TableObservation?
    private var lastChange: UInt64?
    private var monitor: NWPathMonitor?
    private var monitorID: UUID?
    private var chatHead = 0
    private var groupListener: Task<Void, Never>?
    private var foreground = true
    private var networkAvailable = true
    init() {
        file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TundraClans/SharedTable/seat.json")
        do { install(try TableSession(file: file)) } catch { archiveError = true }
    }

    private func install(_ session: TableSession) {
        observation?.stop()
        service = session
        observation = TableObservation(session: session)
        lastChange = nil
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

    func scene(_ phase: ScenePhase) {
        // The system permission sheet may briefly make the scene inactive. It was opened
        // while listening, before capture. A fresh gesture is required after it returns.
        if phase == .inactive, voice.requestingPermission, voice.status == .listening { return }
        let active = phase == .active
        guard foreground != active else { return }
        foreground = active
        if active && visible { reconnect() } else { pause() }
    }

    private func stopObservation() {
        observation?.stop()
        connected = false
        conversationReady = false
        voice.leave()
    }

    private func pause() {
        stopObservation()
        monitorID = nil
        monitor?.cancel()
        monitor = nil
    }

    private func observeNetwork() {
        guard monitor == nil else { return }
        let watch = NWPathMonitor()
        let id = UUID()
        monitorID = id
        watch.pathUpdateHandler = { [weak self] path in
            let reachable = path.status != .unsatisfied
            Task { @MainActor in
                guard let self, self.monitorID == id, self.visible, self.foreground,
                    self.networkAvailable != reachable
                else { return }
                self.networkAvailable = reachable
                if reachable { self.reconnect() } else { self.stopObservation() }
            }
        }
        monitor = watch
        watch.start(queue: DispatchQueue(label: "tundra.room.reachability"))
    }

    func reconnect() {
        guard visible, foreground, let observation, let service else { return }
        observeNetwork()
        connected = false
        conversationReady = false
        voice.leave()
        terminal = false
        guard networkAvailable else {
            observation.stop()
            Task { [weak self] in await self?.refresh(service) }
            return
        }
        observation.restart { [weak self] state in
            self?.apply(state)
        } failure: { [weak self] failure in
            guard let self else { return }
            self.connected = false
            self.voice.leave()
            switch failure {
            case .lostSeat:
                self.terminal = true
                self.notice = "This room or seat no longer exists on the server."
            case .incompatible:
                self.terminal = true
                self.notice = "Update Tundra Clans to open this version of the table."
            case .offline: break
            }
        }
    }

    private func refresh(_ service: TableSession) async {
        let state = await service.state
        guard self.service === service else { return }
        apply(state)
    }

    private func apply(_ state: TableState) {
        if let lastChange, state.change < lastChange { return }
        lastChange = state.change
        if state.room != table {
            if let previous = table,
                state.room?.epoch != previous.epoch || state.room?.memberId != previous.memberId
            {
                voice.leave()
            }
            table = state.room
            voice.setRoster(Set(state.room?.players.map(\.id) ?? []))
        }
        let live =
            observation?.authenticated == true && state.connected && !terminal && foreground && visible
            && networkAvailable
        if !live, voice.status != .disconnected { voice.leave() }
        if connected != live { connected = live }
        let chatReady = live && observation?.conversationReady == true
        if conversationReady != chatReady { conversationReady = chatReady }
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

    private func report(_ error: any Error) {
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
    func play(_ move: TableMove, expecting context: TableMoveContext) {
        operation { try await $0.play(move, expecting: context) }
    }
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
                install(try TableSession(file: file))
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
        guard let service, conversationReady, !sendingMessage else { return }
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
    @Published private(set) var requestingPermission = false
    @Published private(set) var permissionReady = false
    @Published private(set) var reception = AppleVoiceReception()
    @Published private(set) var microphoneState = AppleMicrophoneState.off
    private var microphone: AppleMicrophoneSession<LiveKitMicrophoneDriver>?
    private var activeRoom: LiveKit.Room?
    private var generation = 0

    private var allowedMembers = Set<String>()
    private var policyRevision = 0
    private var policyTask: Task<Void, Never>?

    func setRoster(_ ids: Set<String>) {
        guard ids != allowedMembers else { return }
        allowedMembers = ids
        reception.retain(ids)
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
        let epoch = generation
        policyTask = Task {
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
        Task { @MainActor [weak self] in
            guard let self, let member = self.currentMember(participant, in: room) else { return }
            self.reception.arrived(member, participant: ObjectIdentifier(participant))
            self.schedulePolicy()
        }
    }

    private func currentMember(_ participant: RemoteParticipant, in room: LiveKit.Room) -> String? {
        guard activeRoom === room, let identity = participant.identity,
              allowedMembers.contains(identity.stringValue), room.remoteParticipants[identity] === participant
        else { return nil }
        return identity.stringValue
    }

    nonisolated func room(_ room: LiveKit.Room, participantDidDisconnect participant: RemoteParticipant) {
        Task { @MainActor [weak self] in
            guard let self, self.activeRoom === room else { return }
            self.reception.departed(ObjectIdentifier(participant))
            self.schedulePolicy()
        }
    }

    func join(_ grant: @escaping () async throws -> TableVoiceGrant) {
        guard activeRoom == nil, !changing else { return }
        reception = AppleVoiceReception()
        microphoneState = .off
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
                microphone = AppleMicrophoneSession(LiveKitMicrophoneDriver(room)) { [weak self] value in
                    guard let self, self.generation == epoch, self.activeRoom === room else { return }
                    self.displayMicrophone(value)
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
            guard let self, let member = self.currentMember(participant, in: room),
                participant.trackPublications[publication.sid] === publication,
                let audio = publication.track as? RemoteAudioTrack
            else { return }
            audio.volume = self.volume(for: member)
            self.reception.heard(member, participant: ObjectIdentifier(participant), track: publication.sid.stringValue)
        }
    }

    nonisolated func room(
        _ room: LiveKit.Room, participant: RemoteParticipant, didFailToSubscribeTrackWithSid trackSid: Track.Sid,
        error: LiveKitError
    ) {
        Task { @MainActor [weak self] in
            guard let self, let member = self.currentMember(participant, in: room) else { return }
            // The SDK may report a missing publication. This table grants microphone-only media.
            if let publication = participant.trackPublications[trackSid], publication.kind != .audio { return }
            let hearing = participant.audioTracks.contains { $0.track is RemoteAudioTrack }
            self.reception.failed(member, participant: ObjectIdentifier(participant), track: trackSid.stringValue,
                                  hearingAudio: hearing)
        }
    }

    nonisolated func room(
        _ room: LiveKit.Room, participant: RemoteParticipant, didUnpublishTrack publication: RemoteTrackPublication
    ) {
        Task { @MainActor [weak self] in
            guard let self, let member = self.currentMember(participant, in: room) else { return }
            self.reception.withdrew(member, participant: ObjectIdentifier(participant), track: publication.sid.stringValue)
        }
    }

    func toggleMicrophone() { requestMicrophone(!(microphone?.wantsMicrophone ?? false)) }

    /// The release edge can arrive while the asynchronous publication is still being set up.
    func requestMicrophone(_ enabled: Bool) {
        guard let room = activeRoom, let microphone, microphone.state != .securing,
              status == .speaking || status == .listening else { return }
        if enabled {
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .notDetermined:
                // The first press requests consent only. In particular PTT must not start
                // recording asynchronously after that physical press has already ended.
                guard !requestingPermission else { return }
                requestingPermission = true
                changing = true
                let epoch = generation
                Task {
                    let allowed = await AVCaptureDevice.requestAccess(for: .audio)
                    guard generation == epoch, activeRoom === room else { return }
                    requestingPermission = false
                    changing = false
                    microphoneDenied = !allowed
                    permissionReady = allowed
                }
                return
            case .authorized: permissionReady = false
            default:
                microphoneDenied = true
                return
            }
        }
        if enabled { microphoneDenied = false }
        microphone.request(enabled)
    }

    private func displayMicrophone(_ value: AppleMicrophoneState) {
        microphoneState = value
        switch value {
        case .enabling, .muting, .securing: changing = true
        case .on:
            changing = false
            status = .speaking
        case .off, .interrupted, .denied:
            changing = false
            microphoneDenied = value == .denied
            status = .listening
        case .failed:
            leave()
            microphoneState = .failed
            status = .failed
        }
    }

    private func publisher(in room: LiveKit.Room, participant: LiveKit.Participant,
                           source: Track.Source) -> AppleMicrophoneSession<LiveKitMicrophoneDriver>? {
        LiveKitMicrophoneDriver.owns(activeRoom, eventRoom: room, participant: participant, source: source)
            ? microphone : nil
    }

    nonisolated func room(_ room: LiveKit.Room, participant: LocalParticipant, didPublishTrack publication: LocalTrackPublication) {
        Task { @MainActor [weak self] in
            self?.publisher(in: room, participant: participant, source: publication.source)?.published(publication)
        }
    }

    nonisolated func room(_ room: LiveKit.Room, participant: LocalParticipant, didUnpublishTrack publication: LocalTrackPublication) {
        Task { @MainActor [weak self] in
            self?.publisher(in: room, participant: participant, source: publication.source)?.unpublished(publication)
        }
    }

    nonisolated func room(_ room: LiveKit.Room, participant: LiveKit.Participant, trackPublication: TrackPublication,
                          didUpdateIsMuted isMuted: Bool) {
        Task { @MainActor [weak self] in
            guard let publication = trackPublication as? LocalTrackPublication,
                  publication.isMuted == isMuted else { return }
            self?.publisher(in: room, participant: participant, source: publication.source)?.changedMute(publication, muted: isMuted)
        }
    }

    func leave() {
        generation += 1
        policyTask?.cancel()
        policyTask = nil
        let old = activeRoom
        activeRoom = nil
        changing = false
        requestingPermission = false
        permissionReady = false
        microphoneDenied = false
        reception = AppleVoiceReception()
        let oldMicrophone = microphone
        microphone = nil
        microphoneState = .off
        gains = [:]
        status = .disconnected
        if let oldMicrophone { oldMicrophone.disconnect() }
        else if let old { Task { await old.disconnect() } }
    }

    nonisolated func room(
        _ room: LiveKit.Room, didUpdateConnectionState connectionState: ConnectionState,
        from oldConnectionState: ConnectionState
    ) {
        if connectionState == .disconnected {
            Task { @MainActor [weak self] in
                // The initial connect task owns its failure. An explicit leave already detached this room.
                guard let self, self.activeRoom === room, room.connectionState == .disconnected,
                      self.status != .connecting else { return }
                self.leave()
                self.status = .failed
            }
        }
    }
}

/// Uses the exact local microphone publication. Room grants allow no other capture source.
@MainActor struct LiveKitMicrophoneDriver: AppleMicrophoneDriver {
    enum Failure: Error { case unexpectedCapture, stillPublished }
    let room: LiveKit.Room
    init(_ room: LiveKit.Room) { self.room = room }
    static func owns(_ active: LiveKit.Room?, eventRoom: LiveKit.Room,
                     participant: LiveKit.Participant, source: Track.Source) -> Bool {
        active === eventRoom && participant === eventRoom.localParticipant && source == .microphone
    }
    var connected: Bool { room.connectionState == .connected }
    var current: LocalTrackPublication? { room.localParticipant.localAudioTracks.first { $0.source == .microphone } }
    func transmitting(_ publication: LocalTrackPublication) -> Bool {
        guard let track = publication.track as? LocalAudioTrack else { return false }
        return !publication.isMuted && track.trackState == .started
    }
    func setEnabled(_ enabled: Bool) async throws -> LocalTrackPublication? {
        try await room.localParticipant.setMicrophone(enabled: enabled)
    }
    func stopCapture(_ publication: LocalTrackPublication) async throws {
        guard publication.source == .microphone else { throw Failure.unexpectedCapture }
        let capture = publication.track as? LocalAudioTrack
        guard publication.track == nil || capture != nil else { throw Failure.unexpectedCapture }
        if room.localParticipant.trackPublications[publication.sid] === publication {
            // Unpublish removes the entry before it stops its track. Always check the retained
            // capture as well, even if an intermediate SDK operation threw after removal.
            try? await room.localParticipant.unpublish(publication: publication)
        }
        if let capture, capture.trackState != .stopped { try await capture.stop() }
        guard room.localParticipant.trackPublications[publication.sid] !== publication,
              capture == nil || capture?.trackState == .stopped else { throw Failure.stillPublished }
    }
    func disconnect() async { await room.disconnect() }
    func denied(_ error: any Error) -> Bool { (error as? LiveKitError)?.type == .deviceAccessDenied }
}
