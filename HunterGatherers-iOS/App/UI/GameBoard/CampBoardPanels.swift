import ActionLog
import HunterGatherersCore
import SwiftUI

extension UI.GameBoard {
    struct BoardPreferencesView: View {
        @ObservedObject var state: GameBoardState
        @Environment(\.locale) private var locale

        @Environment(\.scenePhase) private var scenePhase
        @State private var turnNotificationsAuthorization: TurnFeedbackService.NotificationAuthorization =
            .notDetermined
        @State private var isTurnNotificationsAuthorizationRequestInFlight = false

        private func t(_ en: String, _ ru: String) -> String { CampStyle.text(locale, en, ru) }
        private var artwork: Binding<String> {
            Binding(
                get: { state.renderMode == .skeleton ? "map" : state.tileSkin.rawValue },
                set: { choice in
                    if choice == "map" {
                        state.renderMode = .skeleton
                    } else if let skin = TileSkin(rawValue: choice) {
                        state.tileSkin = skin
                        state.renderMode = .assets
                    }
                })
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Label(t("Table appearance", "Оформление стола"), systemImage: "paintpalette")
                        .font(.headline).foregroundStyle(CampStyle.paper)
                    if state.databaseMode == .new {
                        Picker(t("Tile artwork", "Рисунки тайлов"), selection: artwork) {
                            ForEach(TileSkin.allCases) { skin in Text(skinName(skin)).tag(skin.rawValue) }
                            Text(t("Trail Map", "Карта троп")).tag("map")
                        }.pickerStyle(.menu)
                    } else {
                        Label(
                            t(
                                "Ancient Trails uses the original trail map.",
                                "Для древней колоды используется карта троп."), systemImage: "map"
                        )
                        .font(.subheadline)
                    }
                    Picker(t("Last moves", "Последние ходы"), selection: $state.lastMoveHighlightMode) {
                        Text(t("Hidden", "Скрывать")).tag(LastMoveHighlightMode.off)
                        Text(t("One at a time", "По очереди")).tag(LastMoveHighlightMode.single)
                        Text(t("All clans", "Все кланы")).tag(LastMoveHighlightMode.all)
                    }.pickerStyle(.menu)
                    Toggle(
                        t("Focus on a newly placed tile", "Приближать выложенный тайл"), isOn: $state.autoZoomEnabled)
                }
                Divider().overlay(CampStyle.line)
                VStack(alignment: .leading, spacing: 12) {
                    Label(t("At the table", "Во время игры"), systemImage: "speaker.wave.2")
                        .font(.headline).foregroundStyle(CampStyle.paper)
                    Toggle(t("Turn sounds", "Звук хода"), isOn: $state.turnSoundsEnabled)
                    #if os(iOS)
                        Toggle(t("Turn haptics", "Вибрация при ходе"), isOn: $state.turnHapticsEnabled)
                        Toggle(
                            t("Keep screen awake", "Оставлять экран включённым"), isOn: $state.keepScreenAwakeEnabled)
                        Toggle(
                            t("Online turn alerts", "Сетевые уведомления о ходе"),
                            isOn: turnNotificationsToggleBinding
                        )
                        .disabled(
                            isTurnNotificationsAuthorizationRequestInFlight
                                || turnNotificationsAuthorization == .denied)
                        if turnNotificationsAuthorization == .denied {
                            Button(
                                t("Open notification settings", "Открыть настройки уведомлений"),
                                action: TurnFeedbackService.openNotificationSettings)
                        }
                    #endif
                }
                if CampDeveloperTools.enabled {
                    DisclosureGroup("Developer tools") {
                        Toggle("Connection geometry", isOn: $state.showConnectionIndicators)
                        Toggle("Replicate occupants across features", isOn: $state.replicateOccupantsAcrossFeature)
                        Picker("Feature identifiers", selection: $state.featureOverlayMode) {
                            ForEach(GameBoardState.FeatureOverlayMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                    }
                }
            }
            .foregroundStyle(CampStyle.paper).tint(CampStyle.gold)
            #if os(iOS)
                .onAppear { refreshTurnNotificationsAuthorization() }
                .onChange(of: scenePhase) { _, value in
                    if value == .active { refreshTurnNotificationsAuthorization() }
                }
            #endif
        }

        private var turnNotificationsToggleBinding: Binding<Bool> {
            Binding(
                get: {
                    guard turnNotificationsAuthorization != .denied else { return false }
                    return state.turnBackgroundNotificationsEnabled
                },
                set: { isEnabled in
                    handleTurnNotificationsToggled(isEnabled)
                }
            )
        }

        private func handleTurnNotificationsToggled(_ isEnabled: Bool) {
            guard isEnabled else {
                state.turnBackgroundNotificationsEnabled = false
                return
            }

            guard turnNotificationsAuthorization != .denied else {
                state.turnBackgroundNotificationsEnabled = false
                return
            }

            state.turnBackgroundNotificationsEnabled = true
            isTurnNotificationsAuthorizationRequestInFlight = true
            Task { @MainActor in
                defer { isTurnNotificationsAuthorizationRequestInFlight = false }

                let authorization = await TurnFeedbackService.requestNotificationAuthorizationIfNeeded()
                turnNotificationsAuthorization = authorization

                let canEnable: Bool = {
                    switch authorization {
                    case .authorized, .provisional, .ephemeral:
                        return true
                    case .notSupported, .notDetermined, .denied:
                        return false
                    }
                }()

                state.turnBackgroundNotificationsEnabled = canEnable
            }
        }

        private func refreshTurnNotificationsAuthorization() {
            Task { @MainActor in
                let authorization = await TurnFeedbackService.notificationAuthorization()
                turnNotificationsAuthorization = authorization

                if authorization == .denied || authorization == .notSupported {
                    state.turnBackgroundNotificationsEnabled = false
                }
            }
        }

        private func skinName(_ skin: TileSkin) -> String {
            switch skin {
            case .raster: return t("Woodcut", "Гравюра")
            case .illustrated: return t("Living Ink", "Живые чернила")
            case .schematic: return t("Scout Marks", "Знаки разведчика")
            case .northern: return t("Northern paintings", "Северная живопись")
            }
        }
    }

    struct BoardHistoryView: View {
        let entries: [LogEntry]
        let names: [PlayerColor: String]
        @Environment(\.locale) private var locale

        var body: some View {
            let rows = entries.reversed().compactMap { entry -> CampTablePresentation.HistoryRow? in
                guard let category = GameLogCategory(rawValue: entry.category.rawValue) else { return nil }
                let event = GameLogEvent(
                    id: entry.id, timestamp: entry.timestamp, category: category, message: entry.message,
                    detail: entry.detail, relatedPlayer: entry.relatedPlayer.flatMap(PlayerColor.init(rawValue:)))
                return CampTablePresentation.history(event, names: names, locale: locale)
            }
            if rows.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "book.pages").font(.title2).foregroundStyle(CampStyle.gold)
                    Text(CampStyle.text(locale, "The first page is yours", "Первую страницу напишете вы"))
                        .font(CampStyle.heading(25)).foregroundStyle(CampStyle.paper)
                    Text(
                        CampStyle.text(
                            locale, "Placed tiles, clan members and points will appear here as you play.",
                            "Здесь будут записаны выложенные тайлы, отправленные жители и заработанные очки.")
                    )
                    .font(.subheadline).foregroundStyle(CampStyle.muted)
                }.padding(.vertical, 16)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: row.symbol).frame(width: 20).foregroundStyle(CampStyle.gold).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: row.title).font(.body.weight(.medium)).foregroundStyle(CampStyle.paper)
                                    .accessibilityLabel(Text(verbatim: row.title))
                                    .accessibilityValue(Text(verbatim: row.accessibilityValue(locale: locale)))
                                    .accessibilityIdentifier("board.history.event")
                                if !row.detail.isEmpty {
                                    Text(row.detail).font(.subheadline).foregroundStyle(CampStyle.muted).accessibilityHidden(true)
                                }
                            }
                            Spacer(minLength: 4)
                            Text(row.date, style: .time).font(.caption.monospacedDigit()).foregroundStyle(
                                CampStyle.muted).accessibilityHidden(true)
                        }.padding(.vertical, 13)
                        Divider().overlay(CampStyle.line)
                    }
                }
            }
        }
    }
}

/// Shared board controls retain generous hit regions, with solid contrast independent of wallpaper.
struct CampTableButton: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.callout.weight(.semibold))
            .padding(.horizontal, 12).frame(minHeight: 44)
            .foregroundStyle(primary && enabled ? CampStyle.night : CampStyle.paper)
            .background(
                (primary && enabled ? CampStyle.gold : CampStyle.raised).opacity(configuration.isPressed ? 0.72 : 1),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(CampStyle.line, lineWidth: 1))
            .opacity(enabled ? 1 : 0.52)
    }
}
