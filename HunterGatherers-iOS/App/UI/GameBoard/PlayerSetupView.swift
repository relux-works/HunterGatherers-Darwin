import SwiftUI
import Relux
import HunterGatherersCore
import HunterGatherersGameLoop
import MultiplayerCore
import MultiplayerAPI
import MultiplayerSharePlay
import GroupActivities
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
#if canImport(_GroupActivities_UIKit)
import _GroupActivities_UIKit
#endif

// MARK: - Container (Bridge to Relux)

extension UI.GameBoard {
    struct PlayerSetupContainer: View {
        private struct SharePlayConnectionInfo {
            let isConnected: Bool
            let participantCount: Int
        }

        @ObservedObject var state: GameBoardState
        @EnvironmentObject private var multiplayerState: MultiplayerState
        @StateObject private var groupStateObserver = GroupStateObserver()
        @State private var sharePlaySessionID: UUID = UUID()
        @State private var hasSavedHotseatGame: Bool = false
        @State private var resumeFailed = false
        @State private var restoring = false
        @Environment(\.locale) private var locale

        var body: some View {
            let mpSnapshot = multiplayerState.snapshot
            let connectionInfo = multiplayerConnectionInfo
            let isSharePlaySelected = multiplayerState.activeTransport == .sharePlay
            let onlineRoomCode = multiplayerState.activeTransport.onlineRoomCode
            let isOnlineSelected = onlineRoomCode != nil
            let isMultiplayerConnected = connectionInfo.isConnected
            let isSharePlayConnected = isSharePlaySelected && isMultiplayerConnected
            let isOnlineConnected = isOnlineSelected && isMultiplayerConnected
            let isOnlineConnecting: Bool = {
                guard isOnlineSelected else { return false }
                if case .connecting = mpSnapshot.connection { return true }
                return false
            }()
            let participantCount = connectionInfo.participantCount
    
            let isMatchStarted = mpSnapshot.manifest != nil
            let matchPlayers = mpSnapshot.manifest?.players ?? []
            let lobbyPlayers = mpSnapshot.lobby?.players ?? []
            let hostClientID = mpSnapshot.hostClientID

            let hostDisplayName: String? = {
                if let manifest = mpSnapshot.manifest, let hostClientID {
                    return manifest.players.first(where: { $0.clientID == hostClientID })?.displayName
                }
                if let hostClientID {
                    return lobbyPlayers.first(where: { $0.clientID == hostClientID })?.displayName
                }
                return nil
            }()

            let isLocalHost = (hostClientID != nil && hostClientID == mpSnapshot.localClientID)

            let localLobby = lobbyPlayers.first(where: { $0.clientID == mpSnapshot.localClientID })

            let localLobbyName = localLobby?.displayName ?? CampStyle.text(locale, "Player", "Игрок")
            let localLobbyColor = localLobby?.preferredColor
            let localLobbyReady = localLobby?.isReady ?? false

            let connectedLobbyPlayers = lobbyPlayers.filter(\.isConnected)
            let usedColors: Set<PlayerColor> = Set(connectedLobbyPlayers.compactMap(\.preferredColor))
            let availableLobbyColors: [PlayerColor] = PlayerColor.allCases.filter { color in
                if color == localLobbyColor { return true }
                return !usedColors.contains(color)
            }

            let lobbyIsComplete = connectedLobbyPlayers.count == participantCount && participantCount >= 2
            let lobbyHasColors = connectedLobbyPlayers.allSatisfy { $0.preferredColor != nil }
            let lobbyColorsUnique: Bool = {
                let colors = connectedLobbyPlayers.compactMap(\.preferredColor)
                return Set(colors).count == colors.count
            }()
            let lobbyAllReady = connectedLobbyPlayers.allSatisfy(\.isReady)

            let isLocalLobbyHost = mpSnapshot.lobby?.hostClientID == mpSnapshot.localClientID

            let canStartMultiplayerMatch =
                isMultiplayerConnected &&
                !isMatchStarted &&
                isLocalLobbyHost &&
                participantCount <= PlayerColor.allCases.count &&
                lobbyIsComplete &&
                lobbyHasColors &&
                lobbyColorsUnique &&
                lobbyAllReady

            PlayerSetupView(
                players: state.setupPlayers,
                availableColorsProvider: state.availableColors,
                canRemovePlayer: state.canRemovePlayer,
                canAddPlayer: state.canAddPlayer,
                canStartGame: state.canStartGame && canStartLocal,
                hasSavedHotseatGame: hasSavedHotseatGame,
                sharePlayStatusText: sharePlayStatusText(from: mpSnapshot, isSelected: isSharePlaySelected),
                sharePlayParticipantCount: isSharePlaySelected ? participantCount : 0,
                isSharePlayEligible: groupStateObserver.isEligibleForGroupSession,
                isSharePlayConnected: isSharePlayConnected,
                isSharePlayMatchStarted: isMatchStarted,
                canStartSharePlayMatch: isSharePlaySelected && canStartMultiplayerMatch,
                sharePlayErrorText: multiplayerState.lastError,
                sharePlayHostDisplayName: hostDisplayName,
                isLocalSharePlayHost: isLocalHost,
                sharePlayActivity: TundraClansSharePlayActivity(sessionID: sharePlaySessionID),
                multiplayerMatchPlayers: matchPlayers,
                multiplayerLobbyPlayers: lobbyPlayers,
                multiplayerLobbyHostClientID: hostClientID,
                localLobbyClientID: mpSnapshot.localClientID,
                localLobbyDisplayName: localLobbyName,
                localLobbyPreferredColor: localLobbyColor,
                localLobbyIsReady: localLobbyReady,
                availableLobbyColors: availableLobbyColors,
                onAddPlayer: addPlayer,
                onRemovePlayer: removePlayer,
                onUpdateColor: updateColor,
                onUpdateSymbol: updateSymbol,
                onStartGame: startGame,
                onContinueSavedHotseatGame: continueSavedHotseatGame,
                onDiscardSavedHotseatGame: discardSavedHotseatGame,
                onStartSharePlay: startSharePlay,
                onStartSharePlayMatch: startSharePlayMatch,
                onLeaveSharePlay: leaveSharePlay,
                onUpdateLobbyName: { submitLobbyUpdate(displayName: $0) },
                onUpdateLobbyColor: { submitLobbyUpdate(preferredColor: $0) },
                onUpdateLobbyReady: { submitLobbyUpdate(isReady: $0) },
                onStartOnline: startOnline,
                onCopyOnlineRoomCode: copyOnlineRoomCode,
                onlineRoomCode: onlineRoomCode,
                isOnlineConnecting: isOnlineConnecting,
                isInOnlineSession: isOnlineConnected,
                canStartOnlineMatch: isOnlineSelected && canStartMultiplayerMatch,
                state: state
            )
            .task(id: isSharePlayConnected) {
                hasSavedHotseatGame = await EntryPoint.hasSavedHotseatGame()
            }
            .disabled(restoring)
            .alert(CampStyle.text(locale, "Couldn’t open the saved game", "Не удалось открыть сохранение"), isPresented: $resumeFailed) {
                Button(CampStyle.text(locale, "Done", "Готово")) {}
            } message: {
                Text(verbatim: CampStyle.text(locale, "The original save is still on this device.",
                                              "Исходное сохранение осталось на устройстве."))
            }
        }

        // MARK: - Actions

        private func addPlayer() {
            Task {
                await actions { UI.GameBoard.Action.addPlayer }
            }
        }

        private func removePlayer(id: UUID) {
            Task {
                await actions { UI.GameBoard.Action.removePlayer(id: id) }
            }
        }

        private func updateColor(id: UUID, color: PlayerColor) {
            Task { await actions { UI.GameBoard.Action.updatePlayerColor(id: id, color: color) } }
        }

        private func updateSymbol(id: UUID, symbol: String) {
            Task { await actions { UI.GameBoard.Action.updatePlayerSymbol(id: id, symbol: symbol) } }
        }

        private func startGame(_ clans: [PlayerConfig], _ rules: GameRuleset, _ edition: TileDatabaseMode, _ replace: Bool) async throws {
            guard state.isSetupPhase, state.canStartGame, canStartLocal else { throw CampSaveError.sessionChanged }
            try await EntryPoint.startGame(with: clans, rules: rules, resourceName: edition.filename,
                                           replacing: replace, beforeStart: {
                state.setupPlayers = clans
                state.databaseMode = edition
                state.prepareArtwork(for: rules)
            })
        }

        private func continueSavedHotseatGame() {
            guard !restoring else { return }
            restoring = true
            Task { @MainActor in
                defer { restoring = false }
                guard state.isSetupPhase, canStartLocal else { return }
                do {
                    try await EntryPoint.continueSavedHotseatGame { save, profiles, edition in
                        state.setupPlayers = profiles ?? save.setup.players.map { PlayerConfig(color: $0.id) }
                        if let edition { state.databaseMode = edition }
                        state.prepareArtwork(for: save.setup.ruleset)
                    }
                } catch {
                    resumeFailed = true
                }
                hasSavedHotseatGame = await EntryPoint.hasSavedHotseatGame()
            }
        }

        private var canStartLocal: Bool {
            guard multiplayerState.snapshot.manifest == nil else { return false }
            switch multiplayerState.snapshot.connection {
            case .idle, .disconnected: return true
            case .connecting, .connected: return false
            }
        }

        private func discardSavedHotseatGame() {
            Task { @MainActor in
                await EntryPoint.discardSavedHotseatGame()
                hasSavedHotseatGame = await EntryPoint.hasSavedHotseatGame()
            }
        }

        private func startOnline(_ room: String) {
            Task { await actions { MultiplayerEffect.startRelaySession(room: room) } }
        }

        private func copyOnlineRoomCode(_ roomCode: String) {
            #if canImport(UIKit)
            UIPasteboard.general.string = roomCode
            #elseif canImport(AppKit)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(roomCode, forType: .string)
            #endif
        }

        private func startSharePlay() {
            let activity = TundraClansSharePlayActivity(sessionID: sharePlaySessionID)
            Task { @MainActor in
                await actions { MultiplayerEffect.startSharePlayListening }
                let result = await activity.prepareForActivation()
                switch result {
                case .activationPreferred:
                    do {
                        _ = try await activity.activate()
                    } catch {
                        let message = CampStyle.text(locale, "Couldn’t start SharePlay. Try again during a FaceTime call.", "Не удалось начать SharePlay. Повторите во время звонка FaceTime.")
                        await actions { MultiplayerAction.setLastError(message) }
                    }
                case .activationDisabled:
                    let message = CampStyle.text(locale, "SharePlay is unavailable. Invite a player to FaceTime and try again.", "SharePlay недоступен. Пригласите игрока в FaceTime и попробуйте снова.")
                    await actions { MultiplayerAction.setLastError(message) }
                case .cancelled:
                    break
                @unknown default:
                    break
                }
            }
        }

        private func startSharePlayMatch() {
            guard multiplayerState.isInSession else { return }
            let sessionID = UUID()
            Task {
                await actions { MultiplayerEffect.hostMultiplayerMatch(sessionID: sessionID) }
            }
        }

        private func leaveSharePlay() {
            Task { await actions { MultiplayerEffect.leaveSession } }
        }

        private func submitLobbyUpdate(displayName: String? = nil, preferredColor: PlayerColor? = nil, isReady: Bool? = nil) {
            guard multiplayerState.isInSession else { return }
            let snapshot = multiplayerState.snapshot
            let localPlayer = snapshot.lobby?.players.first(where: { $0.clientID == snapshot.localClientID })

            #if canImport(UIKit)
            let defaultName = UIDevice.current.name
            #else
            let defaultName = CampStyle.text(locale, "Player", "Игрок")
            #endif

            let mergedName = (displayName?.isEmpty == false ? displayName : nil) ?? localPlayer?.displayName ?? defaultName
            let mergedColor = preferredColor ?? localPlayer?.preferredColor
            let mergedReady = isReady ?? localPlayer?.isReady ?? false

            Task { @MainActor in
                await actions {
                    MultiplayerEffect.updateLobby(displayName: mergedName, preferredColor: mergedColor, isReady: mergedReady)
                }
            }
        }

        private func sharePlayStatusText(from snapshot: MultiplayerSnapshot, isSelected: Bool) -> String {
            guard isSelected else { return CampStyle.text(locale, "Not connected", "Нет подключения") }
            if snapshot.manifest != nil {
                return CampStyle.text(locale, "Match started", "Партия началась")
            }

            switch snapshot.connection {
            case .idle:
                return CampStyle.text(locale, "Not connected", "Нет подключения")
            case .connecting:
                return CampStyle.text(locale, "Waiting for SharePlay session…", "Ожидание SharePlay…")
            case let .connected(_, peers):
                return peers.isEmpty ? CampStyle.text(locale, "Connected (waiting for players…)", "Подключено, ждём игроков…") : CampStyle.text(locale, "Connected", "Подключено")
            case .disconnected:
                return CampStyle.text(locale, "Disconnected", "Нет связи")
            }
        }

        private var multiplayerConnectionInfo: SharePlayConnectionInfo {
            switch multiplayerState.snapshot.connection {
            case let .connected(localPeer, peerSet):
                let ordered = ([localPeer] + Array(peerSet)).sorted(by: { $0.rawValue < $1.rawValue })
                return SharePlayConnectionInfo(
                    isConnected: true,
                    participantCount: ordered.count
                )
            case .idle, .connecting, .disconnected:
                return SharePlayConnectionInfo(isConnected: false, participantCount: 0)
            }
        }
    }
}

// MARK: - View (Pure Presentation)

extension UI.GameBoard {
    enum SetupRoute: Hashable {
        case hotseat
        case sharePlay
        case online
        case savedGames
        case guide
        case settings
    }

    struct PlayerSetupView: View {
        let players: [PlayerConfig]
        let availableColorsProvider: (PlayerColor) -> [PlayerColor]
        let canRemovePlayer: Bool
        let canAddPlayer: Bool
        let canStartGame: Bool
        let hasSavedHotseatGame: Bool
        let sharePlayStatusText: String
        let sharePlayParticipantCount: Int
        let isSharePlayEligible: Bool
        let isSharePlayConnected: Bool
        let isSharePlayMatchStarted: Bool
        let canStartSharePlayMatch: Bool
        let sharePlayErrorText: String?
        let sharePlayHostDisplayName: String?
        let isLocalSharePlayHost: Bool
        let sharePlayActivity: TundraClansSharePlayActivity
        let multiplayerMatchPlayers: [PlayerAssignment]
        let multiplayerLobbyPlayers: [LobbyPlayerInfo]
        let multiplayerLobbyHostClientID: ClientID?
        let localLobbyClientID: ClientID
        let localLobbyDisplayName: String
        let localLobbyPreferredColor: PlayerColor?
        let localLobbyIsReady: Bool
        let availableLobbyColors: [PlayerColor]
        let onAddPlayer: () -> Void
        let onRemovePlayer: (UUID) -> Void
        let onUpdateColor: (UUID, PlayerColor) -> Void
        let onUpdateSymbol: (UUID, String) -> Void
        let onStartGame: @MainActor ([PlayerConfig], GameRuleset, TileDatabaseMode, Bool) async throws -> Void
        let onContinueSavedHotseatGame: () -> Void
        let onDiscardSavedHotseatGame: () -> Void
        let onStartSharePlay: () -> Void
        let onStartSharePlayMatch: () -> Void
        let onLeaveSharePlay: () -> Void
        let onUpdateLobbyName: (String) -> Void
        let onUpdateLobbyColor: (PlayerColor) -> Void
        let onUpdateLobbyReady: (Bool) -> Void
        let onStartOnline: (String) -> Void
        let onCopyOnlineRoomCode: (String) -> Void
        let onlineRoomCode: String?
        let isOnlineConnecting: Bool
        let isInOnlineSession: Bool
        let canStartOnlineMatch: Bool

        @ObservedObject var state: GameBoardState
        @EnvironmentObject private var sharedTable: SharedTablePresentation
        @EnvironmentObject private var multiplayer: MultiplayerState
        @Environment(\.locale) private var locale
        @AppStorage(GameBoardPreferenceKey.sharedRuleset.rawValue) private var ruleset = GameRuleset.tundra.rawValue
        @State private var navigationPath: [SetupRoute] = []
        #if os(macOS)
        @Environment(\.openSettings) private var openMacSettings
        @Environment(\.openWindow) private var openWindow
        #endif

        private var appleTransportIsActive: Bool {
            if multiplayer.snapshot.manifest != nil { return true }
            switch multiplayer.snapshot.connection {
            case .connecting, .connected: return true
            case .idle, .disconnected: return false
            }
        }

        var body: some View {
            NavigationStack(path: $navigationPath) {
                CampHome(ruleset: $ruleset, hasSave: hasSavedHotseatGame,
                         canOpenShared: !appleTransportIsActive,
                         openActiveAppleTable: { navigationPath.append(isInOnlineSession || isOnlineConnecting ? .online : .sharePlay) },
                         startLocal: { navigationPath.append(.hotseat) }, openShared: sharedTable.show,
                         resume: onContinueSavedHotseatGame, savedGames: { navigationPath.append(.savedGames) },
                         openGuide: showGuide, openSettings: showSettings,
                         openSharePlay: { navigationPath.append(.sharePlay) }, openRelay: { navigationPath.append(.online) })
                .navigationTitle("Tundra Clans")
                #if os(iOS)
                .toolbar(navigationPath.isEmpty ? .hidden : .visible, for: .navigationBar)
                #endif
                .navigationDestination(for: SetupRoute.self) { route in
                    switch route {
                    case .guide: CampGuide().platformNavigationBarTitleDisplayMode(.inline)
                    case .settings: CampSettings(state: state).platformNavigationBarTitleDisplayMode(.inline)
                    case .hotseat:
                        CampLocalSetup(players: players, availableColors: availableColorsProvider,
                            canRemove: canRemovePlayer, canAdd: canAddPlayer, canStart: canStartGame,
                            add: onAddPlayer, remove: onRemovePlayer, changeColor: onUpdateColor,
                            changeSymbol: onUpdateSymbol, begin: onStartGame, ruleset: $ruleset, edition: state.databaseMode)
                    case .sharePlay:
                        SharePlaySetupView(
                            sharePlayStatusText: sharePlayStatusText,
                            sharePlayParticipantCount: sharePlayParticipantCount,
                            isSharePlayEligible: isSharePlayEligible,
                            isSharePlayConnected: isSharePlayConnected,
                            isSharePlayMatchStarted: isSharePlayMatchStarted,
                            canStartSharePlayMatch: canStartSharePlayMatch,
                            sharePlayErrorText: sharePlayErrorText,
                            sharePlayHostDisplayName: sharePlayHostDisplayName,
                            isLocalSharePlayHost: isLocalSharePlayHost,
                            sharePlayActivity: sharePlayActivity,
                            multiplayerMatchPlayers: multiplayerMatchPlayers,
                            multiplayerLobbyPlayers: multiplayerLobbyPlayers,
                            multiplayerLobbyHostClientID: multiplayerLobbyHostClientID,
                            localLobbyClientID: localLobbyClientID,
                            localLobbyDisplayName: localLobbyDisplayName,
                            localLobbyPreferredColor: localLobbyPreferredColor,
                            localLobbyIsReady: localLobbyIsReady,
                            availableLobbyColors: availableLobbyColors,
                            onStartSharePlay: onStartSharePlay,
                            onStartSharePlayMatch: onStartSharePlayMatch,
                            onLeaveSharePlay: onLeaveSharePlay,
                            onUpdateLobbyName: onUpdateLobbyName,
                            onUpdateLobbyColor: onUpdateLobbyColor,
                            onUpdateLobbyReady: onUpdateLobbyReady
                        )
                    case .online:
                        OnlineSetupView(
                            isInSession: isInOnlineSession,
                            isConnecting: isOnlineConnecting,
                            activeRoomCode: onlineRoomCode,
                            lobbyPlayers: multiplayerLobbyPlayers,
                            matchPlayers: multiplayerMatchPlayers,
                            isMatchStarted: isSharePlayMatchStarted,
                            canStartMatch: canStartOnlineMatch,
                            isLocalHost: isLocalSharePlayHost,
                            hostClientID: multiplayerLobbyHostClientID,
                            localClientID: localLobbyClientID,
                            localDisplayName: localLobbyDisplayName,
                            localPreferredColor: localLobbyPreferredColor,
                            localIsReady: localLobbyIsReady,
                            availableColors: availableLobbyColors,
                            errorText: sharePlayErrorText,
                            onStartOnline: onStartOnline,
                            onStartMatch: onStartSharePlayMatch,
                            onLeave: onLeaveSharePlay,
                            onCopyRoomCode: onCopyOnlineRoomCode,
                            onUpdateName: onUpdateLobbyName,
                            onUpdateColor: onUpdateLobbyColor,
                            onUpdateReady: onUpdateLobbyReady
                        )
                    case .savedGames:
                        SavedGamesView(
                            hasSavedHotseatGame: hasSavedHotseatGame,
                            onContinueHotseat: onContinueSavedHotseatGame,
                            onDiscardHotseat: onDiscardSavedHotseatGame
                        )
                    }
                }
            }
            .tint(CampStyle.gold).preferredColorScheme(.dark)
            #if os(macOS)
            .focusedSceneValue(\.campNewGame, navigationPath.isEmpty && !appleTransportIsActive ? { navigationPath.append(.hotseat) } : nil)
            #endif
        }

        private func showGuide() {
            #if os(macOS)
            openWindow(id: "camp.guide")
            #else
            navigationPath.append(.guide)
            #endif
        }

        private func showSettings() {
            #if os(macOS)
            openMacSettings()
            #else
            navigationPath.append(.settings)
            #endif
        }
    }
}

extension UI.GameBoard.PlayerSetupView {
    struct OnlineSetupView: View {
        @Environment(\.locale) private var locale
        let isInSession: Bool
        let isConnecting: Bool
        let activeRoomCode: String?
        let lobbyPlayers: [LobbyPlayerInfo]
        let matchPlayers: [PlayerAssignment]
        let isMatchStarted: Bool
        let canStartMatch: Bool
        let isLocalHost: Bool
        let hostClientID: ClientID?
        let localClientID: ClientID
        let localDisplayName: String
        let localPreferredColor: PlayerColor?
        let localIsReady: Bool
        let availableColors: [PlayerColor]
        let errorText: String?
        let onStartOnline: (String) -> Void
        let onStartMatch: () -> Void
        let onLeave: () -> Void
        let onCopyRoomCode: (String) -> Void
        let onUpdateName: (String) -> Void
        let onUpdateColor: (PlayerColor) -> Void
        let onUpdateReady: (Bool) -> Void

        @State private var roomCode: String = ""

        var body: some View {
            Group {
                if isInSession {
                    LobbyView(
                        roomCode: activeRoomCode ?? roomCode,
                        players: lobbyPlayers,
                        matchPlayers: matchPlayers,
                        isMatchStarted: isMatchStarted,
                        canStartMatch: canStartMatch,
                        isLocalHost: isLocalHost,
                        hostClientID: hostClientID,
                        localClientID: localClientID,
                        localDisplayName: localDisplayName,
                        localPreferredColor: localPreferredColor,
                        localIsReady: localIsReady,
                        availableColors: availableColors,
                        errorText: errorText,
                        onStartMatch: onStartMatch,
                        onLeave: onLeave,
                        onCopyRoomCode: onCopyRoomCode,
                        onUpdateName: onUpdateName,
                        onUpdateColor: onUpdateColor,
                        onUpdateReady: onUpdateReady
                    )
                } else if isConnecting {
                    ConnectingView(
                        roomCode: activeRoomCode ?? roomCode,
                        errorText: errorText,
                        onCancel: onLeave,
                        onCopyRoomCode: onCopyRoomCode
                    )
                } else {
                    JoinForm(
                        roomCode: $roomCode,
                        errorText: errorText,
                        onStartOnline: onStartOnline
                    )
                }
            }
            .navigationTitle(CampStyle.text(locale, "Online", "Классический сервер Apple"))
            .platformNavigationBarTitleDisplayMode(.inline)
            .task(id: activeRoomCode) {
                if let activeRoomCode { roomCode = activeRoomCode }
            }
        }
    }

    struct SharePlaySetupView: View {
        let sharePlayStatusText: String
        let sharePlayParticipantCount: Int
        let isSharePlayEligible: Bool
        let isSharePlayConnected: Bool
        let isSharePlayMatchStarted: Bool
        let canStartSharePlayMatch: Bool
        let sharePlayErrorText: String?
        let sharePlayHostDisplayName: String?
        let isLocalSharePlayHost: Bool
        let sharePlayActivity: TundraClansSharePlayActivity
        let multiplayerMatchPlayers: [PlayerAssignment]
        let multiplayerLobbyPlayers: [LobbyPlayerInfo]
        let multiplayerLobbyHostClientID: ClientID?
        let localLobbyClientID: ClientID
        let localLobbyDisplayName: String
        let localLobbyPreferredColor: PlayerColor?
        let localLobbyIsReady: Bool
        let availableLobbyColors: [PlayerColor]
        let onStartSharePlay: () -> Void
        let onStartSharePlayMatch: () -> Void
        let onLeaveSharePlay: () -> Void
        let onUpdateLobbyName: (String) -> Void
        let onUpdateLobbyColor: (PlayerColor) -> Void
        let onUpdateLobbyReady: (Bool) -> Void

        var body: some View {
            ScrollView {
                VStack(spacing: 20) {
                    SharePlaySection(
                        statusText: sharePlayStatusText,
                        participantCount: sharePlayParticipantCount,
                        isEligible: isSharePlayEligible,
                        isConnected: isSharePlayConnected,
                        isMatchStarted: isSharePlayMatchStarted,
                        canStartMatch: canStartSharePlayMatch,
                        errorText: sharePlayErrorText,
                        hostDisplayName: sharePlayHostDisplayName,
                        isLocalHost: isLocalSharePlayHost,
                        activity: sharePlayActivity,
                        onStartSharePlay: onStartSharePlay,
                        onStartMatch: onStartSharePlayMatch,
                        onLeave: onLeaveSharePlay
                    )

                    if isSharePlayConnected {
                        if isSharePlayMatchStarted {
                            SharePlayMatchStartingSection(
                                players: multiplayerMatchPlayers,
                                hostClientID: multiplayerLobbyHostClientID,
                                localClientID: localLobbyClientID
                            )
                        } else {
                            SharePlayLobbySection(
                                players: multiplayerLobbyPlayers,
                                hostClientID: multiplayerLobbyHostClientID,
                                localClientID: localLobbyClientID,
                                localDisplayName: localLobbyDisplayName,
                                localPreferredColor: localLobbyPreferredColor,
                                localIsReady: localLobbyIsReady,
                                availableColors: availableLobbyColors,
                                onUpdateName: onUpdateLobbyName,
                                onUpdateColor: onUpdateLobbyColor,
                                onUpdateReady: onUpdateLobbyReady
                            )
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("SharePlay")
            .platformNavigationBarTitleDisplayMode(.inline)
        }
    }

}

extension UI.GameBoard.PlayerSetupView.OnlineSetupView {
    struct JoinForm: View {
        @Environment(\.locale) private var locale
        @Binding var roomCode: String
        let errorText: String?
        let onStartOnline: (String) -> Void

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(CampStyle.text(locale, "Create a room and share its code, or enter a code from another player.", "Создайте комнату и отправьте код друзьям или введите код другого игрока."))
                        .foregroundColor(.secondary)

                    Button {
                        let generatedCode = OnlineRoomCode.generate()
                        roomCode = generatedCode
                        onStartOnline(generatedCode)
                    } label: {
                        Label(CampStyle.text(locale, "Create Room", "Создать комнату"), systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)

                    HStack {
                        Divider()
                        Text(CampStyle.text(locale, "or join", "или присоединитесь"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Divider()
                    }

                    TextField(
                        CampStyle.text(locale, "Room code", "Код комнаты"),
                        text: Binding(
                            get: { roomCode },
                            set: { roomCode = OnlineRoomCode.normalize($0) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    #endif

                    Button {
                        let normalizedCode = OnlineRoomCode.normalize(roomCode)
                        roomCode = normalizedCode
                        onStartOnline(normalizedCode)
                    } label: {
                        Label(CampStyle.text(locale, "Join Room", "Войти в комнату"), systemImage: "rectangle.portrait.and.arrow.right")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                    .disabled(OnlineRoomCode.normalize(roomCode).isEmpty)

                    if let errorText {
                        Text(errorText)
                            .foregroundColor(.red)
                            .font(.footnote)
                    }
                }
                .padding()
            }
        }
    }

    struct ConnectingView: View {
        @Environment(\.locale) private var locale
        let roomCode: String
        let errorText: String?
        let onCancel: () -> Void
        let onCopyRoomCode: (String) -> Void

        var body: some View {
            ScrollView {
                VStack(spacing: 20) {
                    RoomCodeSection(roomCode: roomCode, onCopy: onCopyRoomCode)
                    ProgressView()
                    Text(CampStyle.text(locale, "Connecting to the online lobby…", "Подключение к комнате…"))
                        .foregroundColor(.secondary)
                    if let errorText {
                        Text(errorText)
                            .foregroundColor(.red)
                            .font(.footnote)
                    }
                    Button(CampStyle.text(locale, "Cancel", "Отмена"), role: .cancel, action: onCancel)
                }
                .padding()
            }
        }
    }

    struct LobbyView: View {
        @Environment(\.locale) private var locale
        let roomCode: String
        let players: [LobbyPlayerInfo]
        let matchPlayers: [PlayerAssignment]
        let isMatchStarted: Bool
        let canStartMatch: Bool
        let isLocalHost: Bool
        let hostClientID: ClientID?
        let localClientID: ClientID
        let localDisplayName: String
        let localPreferredColor: PlayerColor?
        let localIsReady: Bool
        let availableColors: [PlayerColor]
        let errorText: String?
        let onStartMatch: () -> Void
        let onLeave: () -> Void
        let onCopyRoomCode: (String) -> Void
        let onUpdateName: (String) -> Void
        let onUpdateColor: (PlayerColor) -> Void
        let onUpdateReady: (Bool) -> Void

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    RoomCodeSection(roomCode: roomCode, onCopy: onCopyRoomCode)
                    if isMatchStarted {
                        UI.GameBoard.PlayerSetupView.SharePlayMatchStartingSection(
                            players: matchPlayers,
                            hostClientID: hostClientID,
                            localClientID: localClientID
                        )
                    } else {
                        UI.GameBoard.PlayerSetupView.SharePlayLobbySection(
                            players: players,
                            hostClientID: hostClientID,
                            localClientID: localClientID,
                            localDisplayName: localDisplayName,
                            localPreferredColor: localPreferredColor,
                            localIsReady: localIsReady,
                            availableColors: availableColors,
                            onUpdateName: onUpdateName,
                            onUpdateColor: onUpdateColor,
                            onUpdateReady: onUpdateReady
                        )
                    }
                    if let errorText {
                        Text(errorText)
                            .foregroundColor(.red)
                            .font(.footnote)
                    }
                }
                .padding()
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Divider()
                    HStack {
                        Button(CampStyle.text(locale, "Leave", "Выйти"), role: .destructive, action: onLeave)
                        Spacer()
                        if isLocalHost && !isMatchStarted {
                            Button(CampStyle.text(locale, "Start Match", "Начать партию"), action: onStartMatch)
                                .buttonStyle(.borderedProminent)
                                .disabled(!canStartMatch)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
            }
        }
    }

    struct RoomCodeSection: View {
        @Environment(\.locale) private var locale
        let roomCode: String
        let onCopy: (String) -> Void

        var body: some View {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(CampStyle.text(locale, "Room code", "Код комнаты"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(roomCode)
                        .font(.title2.monospaced().weight(.semibold))
                        .textSelection(.enabled)
                }
                Spacer()
                Button { onCopy(roomCode) } label: {
                    Label(CampStyle.text(locale, "Copy", "Скопировать"), systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
            }
            .padding(14)
            .background(Color.appSecondarySystemBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}

// MARK: - SharePlay Lobby Section

extension UI.GameBoard.PlayerSetupView {
    struct SharePlayMatchStartingSection: View {
        @Environment(\.locale) private var locale
        let players: [PlayerAssignment]
        let hostClientID: ClientID?
        let localClientID: ClientID

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CampStyle.text(locale, "Starting match…", "Партия начинается…"))
                            .font(.headline)
                        Text(CampStyle.text(locale, "Syncing with the host.", "Синхронизация с хозяином комнаты."))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                if !players.isEmpty {
                    VStack(spacing: 12) {
                        ForEach(players, id: \.clientID) { assignment in
                            let isHost = assignment.clientID == hostClientID
                            HStack(spacing: 12) {
                                SharePlayLobbySection.LobbyColorBadge(color: assignment.playerColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(assignment.displayName ?? CampStyle.colorName(assignment.playerColor, locale: locale))
                                        .font(.body.weight(.medium))
                                    Text(CampStyle.colorName(assignment.playerColor, locale: locale))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if isHost {
                                    Image(systemName: "crown.fill")
                                        .font(.title3)
                                        .foregroundColor(.yellow)
                                }
                                if assignment.clientID == localClientID {
                                    Image(systemName: "person.fill")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            .padding(14)
                            .background(assignment.playerColor.tint.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(assignment.playerColor.tint.opacity(0.20), lineWidth: 1)
                            )
                        }
                    }
                }
            }
            .padding(14)
            .background(Color.appSecondarySystemBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    struct SharePlayLobbySection: View {
        @Environment(\.locale) private var locale
        let players: [LobbyPlayerInfo]
        let hostClientID: ClientID?
        let localClientID: ClientID
        let localDisplayName: String
        let localPreferredColor: PlayerColor?
        let localIsReady: Bool
        let availableColors: [PlayerColor]
        let onUpdateName: (String) -> Void
        let onUpdateColor: (PlayerColor) -> Void
        let onUpdateReady: (Bool) -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(CampStyle.text(locale, "Lobby", "Комната"), systemImage: "person.3.fill")
                        .font(.headline)
                    Spacer()
                    Text(CampStyle.text(locale, "\(readyCount)/\(max(players.filter(\.isConnected).count, 1)) ready", "Готовы \(readyCount) из \(max(players.filter(\.isConnected).count, 1))"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                if let hostClientID, let hostName = players.first(where: { $0.clientID == hostClientID })?.displayName {
                    Label(
                        localClientID == hostClientID ? CampStyle.text(locale, "You are the host", "Вы — хозяин комнаты") : CampStyle.text(locale, "Host: \(hostName)", "Хозяин — \(hostName)"),
                        systemImage: "crown.fill"
                    )
                    .font(.caption)
                    .foregroundColor(.yellow)
                }

                Text(CampStyle.text(locale, "Pick a color and mark Ready. The host starts the match once everyone is ready.", "Выберите цвет и отметьте готовность. Хозяин начнёт партию, когда все будут готовы."))
                    .font(.caption)
                    .foregroundColor(.secondary)

                VStack(spacing: 12) {
                    ForEach(players) { player in
                        let isHost = (player.clientID == hostClientID)
                        if player.clientID == localClientID {
                            EditableLobbyPlayerRow(
                                displayName: localDisplayName,
                                preferredColor: localPreferredColor,
                                isReady: localIsReady,
                                isHost: isHost,
                                availableColors: availableColors,
                                onUpdateName: onUpdateName,
                                onUpdateColor: onUpdateColor,
                                onUpdateReady: onUpdateReady
                            )
                        } else {
                            ReadOnlyLobbyPlayerRow(player: player, isHost: isHost)
                        }
                    }
                }
            }
            .padding(14)
            .background(Color.appSecondarySystemBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }

        private var readyCount: Int {
            players.filter { $0.isConnected && $0.isReady }.count
        }
    }
}

extension UI.GameBoard.PlayerSetupView.SharePlayLobbySection {
    struct EditableLobbyPlayerRow: View {
        let displayName: String
        let preferredColor: PlayerColor?
        let isReady: Bool
        let isHost: Bool
        let availableColors: [PlayerColor]
        let onUpdateName: (String) -> Void
        let onUpdateColor: (PlayerColor) -> Void
        let onUpdateReady: (Bool) -> Void

        var body: some View {
            HStack(spacing: 12) {
                LobbyColorPicker(
                    selectedColor: preferredColor,
                    availableColors: availableColors,
                    onSelect: onUpdateColor
                )

                CampLobbyNameField(
                    name: displayName,
                    accentColor: (preferredColor?.tint ?? .indigo),
                    onCommit: onUpdateName
                )

                if isHost {
                    Image(systemName: "crown.fill")
                        .font(.title3)
                        .foregroundColor(.yellow)
                }

                ReadyToggleButton(
                    isReady: isReady,
                    onToggle: { onUpdateReady(!isReady) }
                )
            }
            .padding(14)
            .background((preferredColor?.tint ?? Color.secondary).opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder((preferredColor?.tint ?? Color.secondary).opacity(0.25), lineWidth: 1)
            )
        }
    }

    struct ReadOnlyLobbyPlayerRow: View {
        @Environment(\.locale) private var locale
        let player: LobbyPlayerInfo
        let isHost: Bool

        var body: some View {
            let statusText: String = {
                if !player.isConnected { return CampStyle.text(locale, "Disconnected", "Нет связи") }
                return player.preferredColor.map { CampStyle.colorName($0, locale: locale) } ?? CampStyle.text(locale, "Picking a color…", "Выбирает цвет…")
            }()

            let statusIcon: String = {
                if !player.isConnected { return "wifi.slash" }
                return player.isReady ? "checkmark.circle.fill" : "hourglass"
            }()

            let statusTint: Color = {
                if !player.isConnected { return .red }
                return player.isReady ? .green : .secondary
            }()

            HStack(spacing: 12) {
                LobbyColorBadge(color: player.preferredColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(player.displayName)
                        .font(.body.weight(.medium))
                    Text(statusText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                if isHost {
                    Image(systemName: "crown.fill")
                        .font(.title3)
                        .foregroundColor(.yellow)
                }

                Image(systemName: statusIcon)
                    .font(.title3)
                    .foregroundColor(statusTint)
            }
            .padding(14)
            .background((player.preferredColor?.tint ?? Color.secondary).opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder((player.preferredColor?.tint ?? Color.secondary).opacity(0.20), lineWidth: 1)
            )
        }
    }

    struct LobbyColorPicker: View {
        @Environment(\.locale) private var locale
        let selectedColor: PlayerColor?
        let availableColors: [PlayerColor]
        let onSelect: (PlayerColor) -> Void

        var body: some View {
            Menu {
                ForEach(availableColors, id: \.self) { color in
                    Button { onSelect(color) } label: {
                        Label(CampStyle.colorName(color, locale: locale), systemImage: "circle.fill")
                            .foregroundColor(color.tint)
                    }
                }
            } label: {
                LobbyColorBadge(color: selectedColor)
            }
        }
    }

    struct LobbyColorBadge: View {
        let color: PlayerColor?

        var body: some View {
            let tint = color?.tint ?? Color.secondary.opacity(0.35)
            return Circle()
                .fill(tint)
                .frame(width: 40, height: 40)
                .overlay(Circle().stroke(Color.white.opacity(0.6), lineWidth: 2))
                .overlay {
                    if color == nil {
                        Image(systemName: "questionmark")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white.opacity(0.8))
                    }
                }
                .shadow(color: tint.opacity(0.35), radius: 4, y: 2)
        }
    }

    struct ReadyToggleButton: View {
        @Environment(\.locale) private var locale
        let isReady: Bool
        let onToggle: () -> Void

        var body: some View {
            Button(action: onToggle) {
                Image(systemName: isReady ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(isReady ? .green : .secondary)
                    .frame(width: 40, height: 40)
                    .background(Color.appSystemBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isReady ? CampStyle.text(locale, "Ready", "Готов") : CampStyle.text(locale, "Not ready", "Не готов"))
        }
    }
}

// MARK: - SharePlay Section

extension UI.GameBoard.PlayerSetupView {
    struct SharePlaySection: View {
        @Environment(\.locale) private var locale
        let statusText: String
        let participantCount: Int
        let isEligible: Bool
        let isConnected: Bool
        let isMatchStarted: Bool
        let canStartMatch: Bool
        let errorText: String?
        let hostDisplayName: String?
        let isLocalHost: Bool
        let activity: TundraClansSharePlayActivity
        let onStartSharePlay: () -> Void
        let onStartMatch: () -> Void
        let onLeave: () -> Void

        @State private var isInvitePresented: Bool = false

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("SharePlay", systemImage: "shareplay")
                        .font(.headline)
                    Spacer()
                    Text(statusText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                if isConnected {
                    Text(CampStyle.text(locale, "\(participantCount) participants", "Участников: \(participantCount)"))
                        .font(.subheadline)
                        .foregroundColor(.secondary)

                    if let hostDisplayName {
                        Label(isLocalHost ? CampStyle.text(locale, "Host: You", "Вы — хозяин") : CampStyle.text(locale, "Host: \(hostDisplayName)", "Хозяин — \(hostDisplayName)"), systemImage: "crown.fill")
                            .font(.caption)
                            .foregroundColor(.yellow)
                    }
                } else {
                    Text(CampStyle.text(locale, "Play online with friends using FaceTime SharePlay.", "Играйте с друзьями во время звонка FaceTime."))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }

                if let errorText, !errorText.isEmpty {
                    Text(errorText)
                        .font(.caption)
                        .foregroundColor(.red)
                }

                if isConnected {
                    if isMatchStarted {
                        Text(CampStyle.text(locale, "Waiting for game…", "Ожидание партии…"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else if canStartMatch {
                        Button {
                            onStartMatch()
                        } label: {
                            Label(CampStyle.text(locale, "Start SharePlay Match", "Начать партию SharePlay"), systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                    } else {
                        Text(CampStyle.text(locale, "Waiting for the host to start the match.", "Ожидаем, когда хозяин начнёт партию."))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Button(role: .destructive) {
                        onLeave()
                    } label: {
                        Label(isLocalHost ? CampStyle.text(locale, "End SharePlay", "Завершить SharePlay") : CampStyle.text(locale, "Leave SharePlay", "Выйти из SharePlay"), systemImage: "xmark.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                } else {
                    if isEligible {
                        Button {
                            onStartSharePlay()
                        } label: {
                            Label(CampStyle.text(locale, "Start SharePlay", "Начать SharePlay"), systemImage: "shareplay")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                    } else {
                        Button {
                            isInvitePresented = true
                        } label: {
                            Label(CampStyle.text(locale, "Invite to SharePlay", "Пригласить в SharePlay"), systemImage: "person.2.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                        .sheet(isPresented: $isInvitePresented) {
                            SharePlayInviteSheet(activity: activity)
                        }
                    }

                    Text(isEligible ? CampStyle.text(locale, "Requires a FaceTime call.", "Требуется звонок FaceTime.") : CampStyle.text(locale, "Invite others to start a FaceTime SharePlay session.", "Пригласите друзей начать звонок FaceTime с SharePlay."))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .padding(14)
            .background(Color.appSecondarySystemBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}

#if canImport(_GroupActivities_UIKit)
private struct SharePlayInviteSheet: UIViewControllerRepresentable {
    let activity: TundraClansSharePlayActivity

    func makeUIViewController(context: Context) -> GroupActivitySharingController {
        GroupActivitySharingController(preparationHandler: { activity })
    }

    func updateUIViewController(_ uiViewController: GroupActivitySharingController, context: Context) {}
}
#else
private struct SharePlayInviteSheet: View {
    @Environment(\.locale) private var locale
    let activity: TundraClansSharePlayActivity

    var body: some View {
        Text(CampStyle.text(locale, "SharePlay sharing UI is unavailable on this platform.", "Приглашения через системный экран SharePlay недоступны на этом устройстве."))
            .padding()
    }
}
#endif
