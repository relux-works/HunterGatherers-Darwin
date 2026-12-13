#if os(macOS)
    import SwiftUI
    import HunterGatherersCore
    import HunterGatherersGameLoop

    extension UI.GameBoard {
        /// Collapsible left sidebar hosting the in-game HUD (scores, decks, actions) on macOS — the
        /// native replacement for the iOS bottom sheet. It is SOLID/opaque (so it never ripples over the
        /// board) and is laid out beside the board in an `HStack`, so it pushes the board rather than
        /// covering it. Toggled via the header button (and the board's `sidebar.left` button when hidden).
        struct HUDSidebar: View {
            @ObservedObject var state: GameBoardState
            let isInputEnabled: Bool
            let shouldShowMeepleActions: Bool
            let multiplayerHUD: MultiplayerHUDInfo?
            let onEndMatch: () -> Void
            let onLeaveSession: () -> Void
            let onForceResync: () -> Void
            let onReturnMeeple: (ShamanTarget) -> Void
            let onHide: () -> Void

            @Environment(\.locale) private var locale
            var body: some View {
                VStack(spacing: 0) {
                    header
                    Divider()
                    GameHUDView(
                        state: state,
                        isInputEnabled: isInputEnabled,
                        shouldShowMeepleActions: shouldShowMeepleActions,
                        multiplayerHUD: multiplayerHUD,
                        onEndMatch: onEndMatch,
                        onLeaveSession: onLeaveSession,
                        onForceResync: onForceResync,
                        onReturnMeeple: onReturnMeeple,
                        onFoldSheet: onHide,
                        showStandingsHeading: false
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                // Opaque, not a live-blur material: a solid fill can't shimmer over the animated board.
                .background(CampStyle.surface)
            }

            private var header: some View {
                HStack(spacing: 8) {
                    Text(state.phase == .finalScoring ? CampStyle.text(locale, "Final scores", "Итоги партии") : CampStyle.text(locale, "Clans", "Кланы"))
                        .font(CampStyle.heading(25)).foregroundStyle(CampStyle.paper)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button(action: onHide) {
                        Image(systemName: "sidebar.left")
                            .font(.body)
                            .frame(width: 36, height: 40)
                            .foregroundStyle(CampStyle.muted)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("board.players.hide")
                    .help(CampStyle.text(locale, "Hide scores", "Скрыть очки"))
                    .accessibilityLabel(CampStyle.text(locale, "Hide scores", "Скрыть очки"))
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
            }
        }
    }
#endif
