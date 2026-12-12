import Foundation
import GroupActivities
import SwiftUI
import TundraRoomKit

/// SharePlay carries only a public invitation. Every move and message still goes to the room service.
/// The original Apple-to-Apple activity has a separate identifier and wire protocol.
struct SharedTableInvitationActivity: GroupActivity {
    static let activityIdentifier = "org.tundraclans.shared-table-invitation.v1"
    let invitation: URL
    var metadata: GroupActivityMetadata {
        var item = GroupActivityMetadata()
        item.title = "Tundra Clans"
        item.type = .generic
        return item
    }
}

@MainActor
final class AppleTableHandoff: ObservableObject {
    @Published private(set) var offered: URL?
    @Published private(set) var linked = false
    private var session: GroupSession<SharedTableInvitationActivity>?
    private var observer: Task<Void, Never>?

    func listen(offer: @escaping @MainActor (URL) async -> Bool) async {
        for await candidate in SharedTableInvitationActivity.sessions() {
            if Task.isCancelled { break }
            let url = candidate.activity.invitation
            guard (try? TableAddress.parseInvitation(url)) != nil, await offer(url) else { continue }
            leave()
            session = candidate
            offered = url
            observer = Task { [weak self] in
                for await state in candidate.$state.values {
                    if Task.isCancelled { return }
                    if case .invalidated = state {
                        self?.leave()
                        return
                    }
                }
            }
        }
    }

    func share(_ url: URL) async throws {
        let activity = SharedTableInvitationActivity(invitation: url)
        switch await activity.prepareForActivation() {
        case .activationPreferred: _ = try await activity.activate()
        case .cancelled: break
        default: throw TableRoomError.unsupported
        }
    }

    func accept(address: TableAddress, code: String) {
        guard let session, let url = offered, let invite = try? TableAddress.parseInvitation(url),
            invite.address == address, invite.code == code
        else { return }
        session.join()
        linked = true
    }

    func leave() {
        observer?.cancel()
        observer = nil
        let previous = session
        session = nil
        linked = false
        offered = nil
        previous?.leave()
    }
}
