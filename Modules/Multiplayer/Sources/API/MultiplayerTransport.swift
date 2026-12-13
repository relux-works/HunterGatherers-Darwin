import Foundation

/// Connection lifecycle events emitted by a `MultiplayerTransport`.
///
/// These events describe transport connectivity only. They do not imply multiplayer session state (lobby/match),
/// which is managed by `MultiplayerEngine`.
public enum MultiplayerTransportEvent: Sendable, Equatable {
    /// The transport is beginning connection and/or discovery.
    case connecting
    /// The transport is connected and has established the local peer identity.
    case connected(localPeer: PeerID, peers: Set<PeerID>)
    /// A peer joined the transport session.
    case peerJoined(PeerID)
    /// A peer left the transport session.
    case peerLeft(PeerID)
    /// The transport disconnected.
    ///
    /// A non-`nil` reason is treated by the engine as a terminal session end (e.g. SharePlay invalidated).
    case disconnected(reason: DisconnectReason?)
}

/// A user-visible reason for a transport-level disconnect.
public struct DisconnectReason: Sendable, Equatable, Codable {
    /// A short, user-visible message describing the disconnect reason.
    public let message: String

    /// Creates a disconnect reason with a user-visible message.
    public init(message: String) {
        self.message = message
    }
}

/// Errors thrown by `MultiplayerTransport` implementations.
public enum MultiplayerTransportError: Error, Sendable, Equatable {
    /// The operation requires an active connection, but the transport is not connected.
    case notConnected
    /// The transport cannot send to a strict subset of peers.
    case targetedSendUnsupported
    /// The requested peer is unknown or no longer connected.
    case peerNotFound(PeerID)
    /// The message exceeds transport payload limits.
    case messageTooLarge
    /// A transport-specific error represented as a string.
    case underlying(String)
}

/// Abstract transport used by the multiplayer engine to exchange `MultiplayerEnvelope` messages.
///
/// Transport implementations must not contain game logic. They are responsible only for:
/// - joining/leaving the underlying connectivity session
/// - translating transport-native participant identifiers into `PeerID`
/// - streaming incoming envelopes and connection events
public protocol MultiplayerTransport: Actor {
    /// A stable identifier for diagnostics and UI (e.g. `"shareplay"`, `"multipeer"`).
    nonisolated var id: String { get }
    /// Capabilities and limits of this transport.
    nonisolated var capabilities: TransportCapabilities { get }

    /// A stream of transport lifecycle events.
    nonisolated var events: AsyncStream<MultiplayerTransportEvent> { get }
    /// A stream of incoming envelopes received from peers.
    nonisolated var incomingEnvelopes: AsyncStream<MultiplayerEnvelope> { get }

    /// Connects to the underlying transport session.
    func connect() async throws
    /// Disconnects from the underlying transport session and releases resources.
    func disconnect() async

    /// Leaves the active match while keeping an invitation-capable engine available at camp.
    func leaveSession() async

    /// Sends an envelope to a strict subset of peers.
    ///
    /// Implementations should throw `MultiplayerTransportError.targetedSendUnsupported` if unsupported.
    func send(_ envelope: MultiplayerEnvelope, to peers: Set<PeerID>) async throws
    /// Broadcasts an envelope to all connected peers.
    func broadcast(_ envelope: MultiplayerEnvelope) async throws
}

public extension MultiplayerTransport {
    func leaveSession() async { await disconnect() }
}

/// Optional transport capability for terminating the underlying session for all participants.
///
/// For SharePlay, this corresponds to calling `GroupSession.end()`. Not all transports can support this
/// operation directly.
public protocol MultiplayerTransportSessionEnding: MultiplayerTransport {
    /// Ends the underlying transport session for all participants, if supported.
    ///
    /// - Parameter reason: Optional user-visible reason to surface to peers.
    func endSessionForAll(reason: DisconnectReason?) async
}
