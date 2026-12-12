import SwiftUI
import Relux
import HunterGatherersGameLoop
import MultiplayerCore

enum EntryPoint {}

extension EntryPoint {
    struct ContentContainer: View {
        var body: some View {
            ContentView()
        }
    }
}

extension EntryPoint {
    struct ContentView: View {
        @EnvironmentObject private var sharedTable: SharedTablePresentation
        @EnvironmentObject private var multiplayer: MultiplayerState

        var body: some View {
            Group {
                if sharedTable.visible {
                    SharedTableScreen(model:sharedTable)
                } else {
                    UI.GameBoard.Container()
                        .task { await EntryPoint.prepareGameData() }
                }
            }
            .task {
                sharedTable.listenForFaceTime { legacyAvailable }
            }
            .onChange(of:legacyAvailable) { _, available in if !available && sharedTable.visible { sharedTable.hide() } }
            .onOpenURL { url in
                guard ["tundraclans", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
                acceptInvitation(url)
            }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                if let url = activity.webpageURL { acceptInvitation(url) }
            }
        }

        private var legacyAvailable: Bool {
            guard multiplayer.snapshot.manifest == nil else { return false }
            switch multiplayer.snapshot.connection {
            case .connecting, .connected: return false
            case .idle, .disconnected: return true
            }
        }

        private func acceptInvitation(_ url: URL) {
            // Preserve a running SharePlay/legacy match. A shared-room invite never takes over its authority.
            guard legacyAvailable else { return }
            sharedTable.openInvitation(url)
        }
    }
}
