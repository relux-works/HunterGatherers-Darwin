import Foundation

/// Arbitrates the two real admission sites: opening the shared screen and joining an
/// Apple GroupSession. A passive observer at camp takes no ownership by itself.
public final class TableModeAdmission: @unchecked Sendable {
    public static let application = TableModeAdmission()

    public struct Offer: Sendable {
        fileprivate let window: UUID
    }

    private let lock = NSLock()
    private var window = UUID()
    private var sharedTable: UUID?
    private var sharePlay: UUID?

    public init() {}

    public func enterSharedTable(_ ticket: UUID) -> Bool {
        lock.withLock {
            if let sharedTable { return sharedTable == ticket }
            guard sharePlay == nil else { return false }
            sharedTable = ticket
            window = UUID()
            return true
        }
    }

    public func leaveSharedTable(_ ticket: UUID) {
        lock.withLock {
            guard sharedTable == ticket else { return }
            sharedTable = nil
        }
    }

    /// Take this snapshot when the system delivers an offer. Offers observed while a
    /// shared table is open are discarded without touching the user's FaceTime call.
    public func receiveSharePlayOffer() -> Offer? {
        lock.withLock { sharedTable == nil ? Offer(window: window) : nil }
    }

    public func claimSharePlay(_ offer: Offer, replacing current: UUID?) -> UUID? {
        lock.withLock {
            guard sharedTable == nil, window == offer.window, sharePlay == current else { return nil }
            let ticket = UUID()
            sharePlay = ticket
            return ticket
        }
    }

    public func releaseSharePlay(_ ticket: UUID) {
        lock.withLock { if sharePlay == ticket { sharePlay = nil } }
    }
}
