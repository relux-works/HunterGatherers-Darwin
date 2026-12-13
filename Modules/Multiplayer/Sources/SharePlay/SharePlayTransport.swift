import Foundation
import Combine
import GroupActivities
import MultiplayerAPI

/// SharePlay transport adapter backed by `GroupActivities`.
///
/// This transport listens for `TundraClansSharePlayActivity` sessions and, when a session is active, uses
/// `GroupSessionMessenger` to exchange `MultiplayerEnvelope` messages.
///
/// Notes:
/// - SharePlay participants can join late; higher layers must perform explicit lobby/match sync.
/// - `PeerID` values are derived from `GroupSession.Participant.id.uuidString` and are ephemeral.
public actor SharePlayTransport: MultiplayerTransport, MultiplayerTransportSessionEnding {
    /// Transport identifier.
    public let id: String = "shareplay"
    /// Transport capabilities (SharePlay messaging is ordered/reliable and supports targeted sends).
    public let capabilities: TransportCapabilities = .init(
        isOrderedReliable: true,
        supportsTargetedSend: true,
        maxPayloadBytes: nil
    )

    private let eventsStream: AsyncStream<MultiplayerTransportEvent>
    private let eventContinuation: AsyncStream<MultiplayerTransportEvent>.Continuation
    /// Stream of transport connectivity events.
    public nonisolated var events: AsyncStream<MultiplayerTransportEvent> { eventsStream }

    private let incomingStream: AsyncStream<MultiplayerEnvelope>
    private let incomingContinuation: AsyncStream<MultiplayerEnvelope>.Continuation
    /// Stream of incoming multiplayer envelopes received from the SharePlay session.
    public nonisolated var incomingEnvelopes: AsyncStream<MultiplayerEnvelope> { incomingStream }

    private var session: GroupSession<TundraClansSharePlayActivity>?
    private var messenger: GroupSessionMessenger?

    private var participantByPeerID: [PeerID: Participant] = [:]
    private var localPeerID: PeerID?

    private let admission: TableModeAdmission
    private var listenerID: UUID?
    private var sessionTicket: UUID?
    private var sessionListenerTask: Task<Void, Never>?
    private var sessionTasks: [Task<Void, Never>] = []

    /// Creates a SharePlay transport.
    public init(admission: TableModeAdmission = .application) {
        self.admission = admission
        let (events, eventContinuation) = AsyncStream<MultiplayerTransportEvent>.makeStream()
        self.eventsStream = events
        self.eventContinuation = eventContinuation

        let (incoming, incomingContinuation) = AsyncStream<MultiplayerEnvelope>.makeStream()
        self.incomingStream = incoming
        self.incomingContinuation = incomingContinuation
    }

    deinit {
        eventContinuation.finish()
        incomingContinuation.finish()
        sessionListenerTask?.cancel()
        if let sessionTicket { admission.releaseSharePlay(sessionTicket) }
        sessionTasks.forEach { $0.cancel() }
    }

    /// Starts listening for SharePlay sessions.
    ///
    /// When a `GroupSession` becomes available, the transport joins it and begins emitting events/envelopes.
    public func connect() async throws {
        guard sessionListenerTask == nil else { return }
        let id = UUID()
        listenerID = id
        sessionListenerTask = Task { [weak self] in await self?.observeInvitations(id) }
    }

    private func observeInvitations(_ observer: UUID) async {
        for await session in TundraClansSharePlayActivity.sessions() {
            guard !Task.isCancelled, listenerID == observer else { return }
            guard let offer = admission.receiveSharePlayOffer() else { continue }
            configure(session: session, offer: offer)
        }
    }

    /// A stopped or replaced engine must no longer receive invitations.
    public func disconnect() async {
        listenerID = nil
        sessionListenerTask?.cancel()
        sessionListenerTask = nil
        endCurrentSession(emitDisconnected: true, reason: .init(message: "Stopped SharePlay."))
    }

    /// The standalone player left the session and can receive fresh invitations at camp.
    public func leaveSession() async {
        endCurrentSession(emitDisconnected: true, reason: .init(message: "Left SharePlay session."))
    }

    public func endSessionForAll(reason: DisconnectReason?) async {
        let message = reason?.message ?? "SharePlay session ended."
        guard let session else {
            endCurrentSession(emitDisconnected: true, reason: .init(message: message))
            return
        }

        session.end()
        endCurrentSession(emitDisconnected: true, reason: .init(message: message), shouldLeave: false)
    }

    /// Sends an envelope to a strict set of peers.
    public func send(_ envelope: MultiplayerEnvelope, to peers: Set<PeerID>) async throws {
        guard let messenger else { throw MultiplayerTransportError.notConnected }
        guard !peers.isEmpty else { return }

        let participants = try peers.map { peerID -> Participant in
            guard let participant = participantByPeerID[peerID] else {
                throw MultiplayerTransportError.peerNotFound(peerID)
            }
            return participant
        }

        try await messenger.send(envelope, to: .only(Set(participants)))
    }

    /// Broadcasts an envelope to all connected SharePlay participants.
    public func broadcast(_ envelope: MultiplayerEnvelope) async throws {
        guard let messenger else { throw MultiplayerTransportError.notConnected }
        try await messenger.send(envelope)
    }

    // MARK: - Session handling

    private func configure(session: GroupSession<TundraClansSharePlayActivity>, offer: TableModeAdmission.Offer) {
        guard let ticket = admission.claimSharePlay(offer, replacing: sessionTicket) else { return }
        let hadSession = self.session != nil || messenger != nil || localPeerID != nil
        endCurrentSession(
            emitDisconnected: hadSession,
            reason: hadSession ? .init(message: "SharePlay session changed.") : nil
        )

        sessionTicket = ticket
        self.session = session
        eventContinuation.yield(.connecting)
        session.join()

        let messenger = GroupSessionMessenger(session: session)
        self.messenger = messenger

        rebuildParticipants(from: session.activeParticipants, local: session.localParticipant)
        emitConnected(peers: session.activeParticipants, local: session.localParticipant)

        sessionTasks.append(Task {
            for await (message, _) in messenger.messages(of: MultiplayerEnvelope.self) {
                guard !Task.isCancelled, self.sessionTicket == ticket else { return }
                self.handleIncoming(message)
            }
        })

        sessionTasks.append(Task {
            for await active in session.$activeParticipants.values {
                guard !Task.isCancelled, self.sessionTicket == ticket else { return }
                self.handleParticipantsUpdate(active)
            }
        })

        sessionTasks.append(Task {
            for await state in session.$state.values {
                guard !Task.isCancelled, self.sessionTicket == ticket else { return }
                switch state {
                case .waiting:
                    // SharePlay can enter a transient "waiting" state during network transitions.
                    // Treat it as a degraded connection so higher layers pause input.
                    self.eventContinuation.yield(.connecting)
                case .joined:
                    self.rebuildParticipants(from: session.activeParticipants, local: session.localParticipant)
                    self.emitConnected(peers: session.activeParticipants, local: session.localParticipant)
                case .invalidated:
                    self.endCurrentSession(emitDisconnected: true, reason: .init(message: "SharePlay session ended."))
                @unknown default:
                    break
                }
            }
        })
    }

    private func endCurrentSession(emitDisconnected: Bool, reason: DisconnectReason? = nil, shouldLeave: Bool = true) {
        sessionTasks.forEach { $0.cancel() }
        sessionTasks.removeAll()

        messenger = nil
        participantByPeerID.removeAll()
        localPeerID = nil

        if let session {
            if shouldLeave {
                session.leave()
            }
        }
        session = nil
        if let sessionTicket { admission.releaseSharePlay(sessionTicket) }
        sessionTicket = nil

        if emitDisconnected {
            eventContinuation.yield(.disconnected(reason: reason))
        }
    }

    private func handleIncoming(_ envelope: MultiplayerEnvelope) {
        incomingContinuation.yield(envelope)
    }

    private func handleParticipantsUpdate(_ active: Set<Participant>) {
        guard let session else { return }
        let local = session.localParticipant

        let previous = Set(participantByPeerID.keys)
        rebuildParticipants(from: active, local: local)
        let current = Set(participantByPeerID.keys)

        for joined in current.subtracting(previous) {
            eventContinuation.yield(.peerJoined(joined))
        }
        for left in previous.subtracting(current) {
            eventContinuation.yield(.peerLeft(left))
        }
    }

    private func rebuildParticipants(from active: Set<Participant>, local: Participant) {
        participantByPeerID.removeAll()
        for participant in active where participant != local {
            let peer = PeerID(participant.id.uuidString)
            participantByPeerID[peer] = participant
        }
        localPeerID = PeerID(local.id.uuidString)
    }

    private func emitConnected(peers: Set<Participant>, local: Participant) {
        let localPeer = PeerID(local.id.uuidString)
        let otherPeers: Set<PeerID> = Set(peers.compactMap { participant in
            guard participant != local else { return nil }
            return PeerID(participant.id.uuidString)
        })
        eventContinuation.yield(.connected(localPeer: localPeer, peers: otherPeers))
    }
}
