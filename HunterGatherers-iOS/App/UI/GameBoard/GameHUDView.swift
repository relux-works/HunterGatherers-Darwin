import HunterGatherersCore
import HunterGatherersGameLoop
import SwiftUI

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
        var showStandingsHeading = true

        @State private var leaveConfirmation = false
        @State private var endConfirmation = false
        @Environment(\.locale) private var locale
        private func t(_ en: String, _ ru: String) -> String { CampStyle.text(locale, en, ru) }
        private var names: [PlayerColor: String] {
            if let multiplayerHUD { return multiplayerHUD.playerDisplayNames }
            return state.setupPlayers.reduce(into: [:]) { result, config in
                if result[config.color] == nil { result[config.color] = config.name }
            }
        }
        private func name(_ color: PlayerColor) -> String {
            CampTablePresentation.name(color, overrides: names, locale: locale)
        }

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let overlay = multiplayerHUD?.pauseOverlay {
                        Label(overlay.title, systemImage: "pause.circle").font(.headline)
                        Text(overlay.detail).font(.subheadline)
                    }
                    if state.phase == .finalScoring {
                        CampFinalStandings(ranking: .local(state.players, names: names, locale: locale)) { seat in
                            state.players.indices.contains(seat) ? state.players[seat].id.tint : CampStyle.muted
                        }
                    } else {
                        if !state.players.isEmpty { standings }
                        if state.phase != .setup { decks }
                    }
                    if state.phase != .finalScoring, let event = state.lastScoreEvent, !event.winners.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(t("Last score", "Последние очки"), systemImage: "sparkles").foregroundStyle(
                                CampStyle.gold)
                            Text(
                                "\(CampTablePresentation.featureName(event.featureType, locale: locale)) · +\(event.totalPoints)"
                            ).font(.headline)
                            Text(event.winners.map(name).joined(separator: ", ")).foregroundStyle(CampStyle.muted)
                        }.font(.subheadline)
                    }
                    if shouldShowMeepleActions, state.phase == .meepleAction, let options = state.meepleOptions,
                        !options.shamanTargets.isEmpty
                    {
                        Button {
                            state.isShamanSelectionActive.toggle()
                            if state.isShamanSelectionActive { onFoldSheet() }
                        } label: {
                            Label(
                                state.isShamanSelectionActive
                                    ? t("Cancel recall", "Отменить возврат")
                                    : t("Recall a clan member", "Вернуть жителя"), systemImage: "arrow.uturn.backward"
                            )
                        }
                        .buttonStyle(CampTableButton()).disabled(!isInputEnabled)
                    }
                    if let hud = multiplayerHUD {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(t("Shared Apple table", "Общий стол Apple")).font(CampStyle.heading(21))
                            Button(t("Reconnect to table", "Обновить стол"), action: onForceResync)
                            Button(
                                hud.isLocalHost
                                    ? t("Close shared session", "Завершить сеанс")
                                    : t("Leave shared session", "Выйти из сеанса")
                            ) { leaveConfirmation = true }
                            if hud.isLocalHost {
                                Button(t("End this match", "Завершить партию"), role: .destructive) {
                                    endConfirmation = true
                                }
                            }
                        }.buttonStyle(CampTableButton())
                    }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }.foregroundStyle(CampStyle.paper).background(CampStyle.surface)
                .confirmationDialog(
                    t("End this match for all clans?", "Завершить партию для всех кланов?"),
                    isPresented: $endConfirmation, titleVisibility: .visible
                ) {
                    Button(t("End match", "Завершить партию"), role: .destructive, action: onEndMatch)
                    Button(t("Cancel", "Отмена"), role: .cancel) {}
                }
                .confirmationDialog(
                    t("Leave the shared session?", "Выйти из общего сеанса?"), isPresented: $leaveConfirmation,
                    titleVisibility: .visible
                ) {
                    Button(t("Leave session", "Выйти"), role: .destructive, action: onLeaveSession)
                    Button(t("Cancel", "Отмена"), role: .cancel) {}
                } message: {
                    Text(
                        multiplayerHUD?.isLocalHost == true
                            ? t(
                                "Closing the host session affects every player.",
                                "Закрытие сеанса ведущего затронет всех игроков.")
                            : t(
                                "The match pauses until you return or the host ends it.",
                                "Партия приостановится, пока вы не вернётесь или ведущий не завершит её."))
                }
        }

        private var standings: some View {
            VStack(alignment: .leading, spacing: 10) {
                if showStandingsHeading {
                    Text(t("Clans", "Кланы"))
                        .font(CampStyle.heading(27)).accessibilityAddTraits(.isHeader)
                }
                ForEach(Array(state.players.enumerated()), id: \.element.id) { index, player in
                    let active = index == state.activePlayerIndex && state.phase != .finalScoring
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            let emblem =
                                multiplayerHUD == nil
                                ? state.setupPlayers.first { $0.color == player.id }?.symbol : nil
                            Image(systemName: CampTablePresentation.emblem(emblem))
                                .font(.caption.weight(.bold)).foregroundStyle(CampStyle.night)
                                .frame(width: 24, height: 24).background(player.id.tint, in: Circle())
                                .accessibilityHidden(true)
                            Text(name(player.id)).font(.headline).foregroundStyle(CampStyle.paper)
                            Spacer(minLength: 4)
                            Text("\(player.score)").font(CampStyle.heading(26)).monospacedDigit().foregroundStyle(
                                CampStyle.gold
                            )
                            .accessibilityLabel(t("\(player.score) points", "Очки: \(player.score)"))
                        }
                        HStack(spacing: 12) {
                            if active { Text(t("Playing", "Ходит")).foregroundStyle(CampStyle.gold) }
                            Label("\(player.inventory.meepleCount)", systemImage: "person.fill").accessibilityLabel(
                                t(
                                    "Clan members: \(player.inventory.meepleCount)",
                                    "Жители: \(player.inventory.meepleCount)"))
                            Label("\(player.inventory.hutCount)", systemImage: "tent.fill").accessibilityLabel(
                                t("Huts: \(player.inventory.hutCount)", "Хижины: \(player.inventory.hutCount)"))
                        }.font(.callout).foregroundStyle(CampStyle.muted)
                    }.padding(10).background(
                        active ? CampStyle.raised : CampStyle.night.opacity(0.48),
                        in: RoundedRectangle(cornerRadius: 9)
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(t("Seat \(index + 1)", "Место \(index + 1)"))
                }
            }
        }

        private var decks: some View {
            let info = GameBoardLogic.deckDisplay(
                deckState: state.deckState, currentTile: state.currentTile, activePlayerColor: nil)
            return VStack(alignment: .leading, spacing: 9) {
                Text(t("Draw piles", "Колоды")).font(CampStyle.heading(21)).accessibilityAddTraits(.isHeader)
                HStack(alignment: .top, spacing: 8) {
                    DeckStackView(
                        type: .regular, remaining: info.remainingRegular, total: info.totalRegular,
                        inHand: info.inHandRegular, isActive: !info.isBonus)
                    DeckStackView(
                        type: .menhir, remaining: info.remainingMenhir, total: info.totalMenhir,
                        inHand: info.inHandMenhir, isActive: info.isBonus)
                }.fixedSize(horizontal: false, vertical: true)
                if info.isBonus {
                    Text(t("Menhir bonus turn", "Дополнительный ход за менгир")).font(.caption.weight(.medium))
                        .foregroundStyle(CampStyle.gold)
                }
            }
        }
    }
}
