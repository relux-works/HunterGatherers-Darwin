import SwiftUI
import HunterGatherersCore
import HunterGatherersGameLoop

extension UI.GameBoard {
    struct MultiplayerPauseOverlayInfo: Equatable {
        let title: String
        let detail: String
        let isHostDisconnected: Bool
    }

    struct MultiplayerHUDInfo: Equatable {
        let hostPlayerColor: PlayerColor?
        let hostDisplayName: String?
        let isLocalHost: Bool
        let localPlayerColor: PlayerColor?
        let playerDisplayNames: [PlayerColor: String]
        let pauseOverlay: MultiplayerPauseOverlayInfo?
    }

	    struct GameHUDView: View {
	        @ObservedObject var state: GameBoardState
	        let isInputEnabled: Bool
	        let shouldShowMeepleActions: Bool
	        let multiplayerHUD: MultiplayerHUDInfo?
	        let onEndMatch: () -> Void
	        let onLeaveSession: () -> Void
	        let onForceResync: () -> Void
	        let onReturnMeeple: (ShamanTarget) -> Void
	        let onFoldSheet: () -> Void

        @Environment(\.locale) private var locale
        private func t(_ en: String, _ ru: String) -> String { CampStyle.text(locale, en, ru) }
        private var names: [PlayerColor: String] {
            state.setupPlayers.reduce(into: multiplayerHUD?.playerDisplayNames ?? [:]) { result, config in
                if result[config.color] == nil { result[config.color] = config.name }
            }
        }
        private func name(_ color: PlayerColor) -> String { CampTablePresentation.name(color, overrides: names, locale: locale) }

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let overlay = multiplayerHUD?.pauseOverlay {
                        Label(overlay.title, systemImage: "pause.circle").font(.headline)
                        Text(overlay.detail).font(.subheadline)
                    }
                    if !state.players.isEmpty { standings }
                    if state.phase != .setup { decks }
                    if let event = state.lastScoreEvent, !event.winners.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(t("Last score", "Последние очки"), systemImage: "sparkles").foregroundStyle(CampStyle.gold)
                            Text("\(CampTablePresentation.featureName(event.featureType, locale: locale)) · +\(event.totalPoints)").font(.headline)
                            Text(event.winners.map(name).joined(separator: ", ")).foregroundStyle(CampStyle.muted)
                        }.font(.subheadline)
                    }
                    if shouldShowMeepleActions, state.phase == .meepleAction, let options = state.meepleOptions, !options.shamanTargets.isEmpty {
                        Button {
                            state.isShamanSelectionActive.toggle()
                            if state.isShamanSelectionActive { onFoldSheet() }
                        } label: { Label(state.isShamanSelectionActive ? t("Cancel recall", "Отменить возврат") : t("Recall a clan member", "Вернуть жителя"), systemImage: "arrow.uturn.backward") }
                        .buttonStyle(CampTableButton()).disabled(!isInputEnabled)
                    }
                    if let hud = multiplayerHUD {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("SharePlay").font(CampStyle.heading(21))
                            Button(t("Reconnect to table", "Обновить стол"), action: onForceResync)
                            Button(hud.isLocalHost ? t("End SharePlay", "Завершить SharePlay") : t("Leave SharePlay", "Выйти из SharePlay"), action: onLeaveSession)
                            if hud.isLocalHost { Button(t("End this match", "Завершить партию"), role: .destructive, action: onEndMatch) }
                        }.buttonStyle(CampTableButton())
                    }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }.foregroundStyle(CampStyle.paper).background(CampStyle.surface)
        }

        private var standings: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(state.phase == .finalScoring ? t("Final scores", "Итоги партии") : t("Clans", "Кланы"))
                    .font(CampStyle.heading(27)).accessibilityAddTraits(.isHeader)
                ForEach(Array(state.players.enumerated()), id: \.element.id) { index, player in
                    let active = index == state.activePlayerIndex && state.phase != .finalScoring
                    let winner = state.phase == .finalScoring && player.score == state.players.map(\.score).max()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: winner ? "crown.fill" : active ? "location.north.fill" : "diamond.fill")
                                .font(.caption).foregroundStyle(player.id.tint).accessibilityHidden(true)
                            Text(name(player.id)).font(.headline).foregroundStyle(CampStyle.paper)
                            Spacer(minLength: 4)
                            Text("\(player.score)").font(CampStyle.heading(26)).monospacedDigit().foregroundStyle(CampStyle.gold)
                                .accessibilityLabel(t("\(player.score) points", "Очки: \(player.score)"))
                        }
                        HStack(spacing: 12) {
                            if active { Text(t("Playing", "Ходит")).foregroundStyle(CampStyle.gold) }
                            if winner { Text(t("Winner", "Победа")).foregroundStyle(CampStyle.gold) }
                            Label("\(player.inventory.meepleCount)", systemImage: "person.fill").accessibilityLabel(t("Clan members: \(player.inventory.meepleCount)", "Жители: \(player.inventory.meepleCount)"))
                            Label("\(player.inventory.hutCount)", systemImage: "tent.fill").accessibilityLabel(t("Huts: \(player.inventory.hutCount)", "Хижины: \(player.inventory.hutCount)"))
                        }.font(.caption).foregroundStyle(CampStyle.muted)
                    }.padding(10).background(active ? CampStyle.raised : CampStyle.night.opacity(0.48), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityElement(children: .combine)
                }
            }
        }

        private var decks: some View {
            let info = GameBoardLogic.deckDisplay(deckState: state.deckState, currentTile: state.currentTile, activePlayerColor: nil)
            return VStack(alignment: .leading, spacing: 9) {
                Text(t("Draw piles", "Колоды")).font(CampStyle.heading(21)).accessibilityAddTraits(.isHeader)
                HStack(alignment: .top, spacing: 8) {
                    DeckStackView(type: .regular, remaining: info.remainingRegular, total: info.totalRegular, inHand: info.inHandRegular, isActive: !info.isBonus)
                    DeckStackView(type: .menhir, remaining: info.remainingMenhir, total: info.totalMenhir, inHand: info.inHandMenhir, isActive: info.isBonus)
                }
                if info.isBonus { Text(t("Menhir bonus turn", "Дополнительный ход за менгир")).font(.caption.weight(.medium)).foregroundStyle(CampStyle.gold) }
            }
        }
    }
}
