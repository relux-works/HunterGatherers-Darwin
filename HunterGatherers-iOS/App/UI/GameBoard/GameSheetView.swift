import SwiftUI
import HunterGatherersCore
import HunterGatherersGameLoop

extension UI.GameBoard {
    struct GameSheetView: View {
        @ObservedObject var state: GameBoardState
        let isInputEnabled: Bool
        let shouldShowMeepleActions: Bool
        let multiplayerHUD: MultiplayerHUDInfo?
        let onEndMatch: () -> Void
        let onLeaveSession: () -> Void
        let onForceResync: () -> Void
        let onReturnMeeple: (ShamanTarget) -> Void
        let onFoldSheet: () -> Void

        var body: some View {
            GameHUDView(state: state, isInputEnabled: isInputEnabled,
                shouldShowMeepleActions: shouldShowMeepleActions, multiplayerHUD: multiplayerHUD,
                onEndMatch: onEndMatch, onLeaveSession: onLeaveSession, onForceResync: onForceResync,
                onReturnMeeple: onReturnMeeple, onFoldSheet: onFoldSheet)
                .background(CampStyle.surface.ignoresSafeArea())
        }
    }
}
