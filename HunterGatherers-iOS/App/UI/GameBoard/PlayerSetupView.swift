import SwiftUI
import Relux
import HunterGatherersCore
import HunterGatherersGameLoop
import DeviceOrientationAPI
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
        let orientation: DeviceOrientation
        let onRequestSheetDetent: (PresentationDetent) -> Void
        @EnvironmentObject private var multiplayerState: MultiplayerState
        @StateObject private var groupStateObserver = GroupStateObserver()
        @State private var sharePlaySessionID: UUID = UUID()
        @State private var hasSavedHotseatGame: Bool = false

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

            let localLobbyName = localLobby?.displayName ?? "Player"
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
                canStartGame: state.canStartGame && !isMultiplayerConnected,
                orientation: orientation,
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
                onUpdateName: updateName,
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
                canStartOnlineMatch: isOnlineSelected && canStartMultiplayerMatch
            )
            .task(id: isSharePlayConnected) {
                hasSavedHotseatGame = await EntryPoint.hasSavedHotseatGame()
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

        private func updateName(id: UUID, name: String) {
            Task { await actions { UI.GameBoard.Action.updatePlayerName(id: id, name: name) } }
        }

        private func updateColor(id: UUID, color: PlayerColor) {
            Task { await actions { UI.GameBoard.Action.updatePlayerColor(id: id, color: color) } }
        }

        private func updateSymbol(id: UUID, symbol: String) {
            Task { await actions { UI.GameBoard.Action.updatePlayerSymbol(id: id, symbol: symbol) } }
        }

        private func startGame() {
            guard state.canStartGame else { return }
            let ruleset = UserDefaults.standard.string(forKey:GameBoardPreferenceKey.sharedRuleset.rawValue).flatMap(GameRuleset.init(rawValue:)) ?? .classic
            state.prepareArtwork(for:ruleset)
            let configs = state.setupPlayers
            Task {
                await EntryPoint.startGame(with: configs)
            }
        }

        private func continueSavedHotseatGame() {
            Task { @MainActor in
                await EntryPoint.continueSavedHotseatGame()
                hasSavedHotseatGame = await EntryPoint.hasSavedHotseatGame()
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
                        await actions { MultiplayerAction.setLastError("SharePlay activation failed: \(error)") }
                    }
                case .activationDisabled:
                    await actions { MultiplayerAction.setLastError("SharePlay isn’t available yet. Invite others to start a session.") }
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
            let defaultName = "Player"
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
            guard isSelected else { return "Not connected" }
            if snapshot.manifest != nil {
                return "Match started"
            }

            switch snapshot.connection {
            case .idle:
                return "Not connected"
            case .connecting:
                return "Waiting for SharePlay session…"
            case let .connected(_, peers):
                return peers.isEmpty ? "Connected (waiting for players…)" : "Connected"
            case .disconnected:
                return "Disconnected"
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
    }

    struct PlayerSetupView: View {
        let players: [PlayerConfig]
        let availableColorsProvider: (PlayerColor) -> [PlayerColor]
        let canRemovePlayer: Bool
        let canAddPlayer: Bool
        let canStartGame: Bool
        let orientation: DeviceOrientation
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
        let onUpdateName: (UUID, String) -> Void
        let onUpdateColor: (UUID, PlayerColor) -> Void
        let onUpdateSymbol: (UUID, String) -> Void
        let onStartGame: () -> Void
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

        @State private var navigationPath: [SetupRoute] = []

        var body: some View {
            NavigationStack(path: $navigationPath) {
                ModeSelectionView(
                    playerCount: players.count,
                    sharePlayStatusText: sharePlayStatusText,
                    sharePlayParticipantCount: sharePlayParticipantCount,
                    isSharePlayConnected: isSharePlayConnected,
                    hasSavedHotseatGame: hasSavedHotseatGame
                )
                .navigationTitle("Game Setup")
                .platformNavigationBarTitleDisplayMode(.large)
                .navigationDestination(for: SetupRoute.self) { route in
                    switch route {
                    case .hotseat:
                        HotseatSetupView(
                            players: players,
                            availableColorsProvider: availableColorsProvider,
                            canRemovePlayer: canRemovePlayer,
                            canAddPlayer: canAddPlayer,
                            canStartGame: canStartGame,
                            onAddPlayer: onAddPlayer,
                            onRemovePlayer: onRemovePlayer,
                            onUpdateName: onUpdateName,
                            onUpdateColor: onUpdateColor,
                            onUpdateSymbol: onUpdateSymbol,
                            onStartGame: onStartGame
                        )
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
        }
    }
}

// MARK: - Setup Flow Views

extension UI.GameBoard.PlayerSetupView {
    struct ModeSelectionView: View {
        @EnvironmentObject private var multiplayer: MultiplayerState
        private var appleTransportIsActive: Bool {
            switch multiplayer.snapshot.connection {
            case .connecting, .connected: return true
            case .idle, .disconnected: return false
            }
        }
        @EnvironmentObject private var sharedTable: SharedTablePresentation
        let playerCount: Int
        let sharePlayStatusText: String
        let sharePlayParticipantCount: Int
        let isSharePlayConnected: Bool
        let hasSavedHotseatGame: Bool

        var body: some View {
            let appVersionText = Self.appVersionText()
            ScrollView {
                VStack(spacing: 16) {
                    AppleCampBanner()
                    Button {
                        sharedTable.show()
                    } label: {
                        Label("Shared table · Web, Android & Apple", systemImage: "person.3.sequence.fill")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(appleTransportIsActive)
                    .accessibilityIdentifier("shared.entry")
                    ModeCard(
                        title: "Hot-seat",
                        subtitle: "Pass & play on one device • \(playerCount) players",
                        systemImage: "person.2.fill",
                        tint: .blue,
                        route: .hotseat
                    )

                    ModeCard(
                        title: "SharePlay",
                        subtitle: sharePlaySubtitle,
                        systemImage: "shareplay",
                        tint: .indigo,
                        route: .sharePlay
                    )

                    ModeCard(
                        title: "Classic Apple relay",
                        subtitle: "Join an earlier Apple-only relay table",
                        systemImage: "network",
                        tint: .teal,
                        route: .online
                    )

                    SavedGamesEntry(isEnabled: hasSavedHotseatGame)
                }
                .padding()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 8) {
                    Divider()
                    Footer(
                        appVersionText: appVersionText,
                        protocolVersion: MultiplayerProtocolVersion.current,
                        authorCreditText: Self.authorCreditText
                    )
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .background(.ultraThinMaterial)
            }
        }

        private var sharePlaySubtitle: String {
            if isSharePlayConnected {
                return "\(sharePlayStatusText) • \(sharePlayParticipantCount) players"
            }
            return "Play online with friends in FaceTime"
        }

	        private static var authorCreditText: String {
	            "Game by Ivan Oparin and Alesia Cherniavskaia"
	        }

        private static func appVersionText(bundle: Bundle = .main) -> String {
            let shortVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String

            let versionText = shortVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
            let buildText = build?.trimmingCharacters(in: .whitespacesAndNewlines)

            let resolvedVersion = (versionText?.isEmpty == false) ? (versionText ?? "") : "0"
            guard let buildText, buildText.isEmpty == false else { return resolvedVersion }
            return "\(resolvedVersion) (\(buildText))"
        }

        private struct Footer: View {
            let appVersionText: String
            let protocolVersion: Int
            let authorCreditText: String

            var body: some View {
                VStack(spacing: 2) {
                    Text("v\(appVersionText) • Multiplayer protocol \(protocolVersion)")
                    // Author credit hidden for now (kept plumbed for easy restore).
                    // Text(authorCreditText)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            }
        }
    }

    struct ModeCard: View {
        let title: String
        let subtitle: String
        let systemImage: String
        let tint: Color
        let route: UI.GameBoard.SetupRoute

        var body: some View {
            NavigationLink(value: route) {
                HStack(spacing: 14) {
                    Image(systemName: systemImage)
                        .font(.title2)
                        .foregroundColor(.white)
                        .frame(width: 44, height: 44)
                        .background(tint)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(LocalizedStringKey(title))
                            .font(.headline)
                        Text(LocalizedStringKey(subtitle))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.body.weight(.semibold))
                        .foregroundColor(.secondary)
                }
                .padding(16)
                .background(Color.appSecondarySystemBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(tint.opacity(0.18), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        }
    }

    struct SavedGamesEntry: View {
        let isEnabled: Bool

        var body: some View {
            NavigationLink(value: UI.GameBoard.SetupRoute.savedGames) {
                HStack(spacing: 12) {
                    Image(systemName: "tray.full.fill")
                        .font(.title3)
                        .foregroundColor(.secondary)
                        .frame(width: 44, height: 44)
                        .background(Color.secondary.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Saved Games")
                            .font(.headline)
                        Text(isEnabled ? "Continue where you left off" : "No unfinished games")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.body.weight(.semibold))
                        .foregroundColor(.secondary.opacity(isEnabled ? 1 : 0.2))
                }
                .padding(16)
                .background(Color.appSecondarySystemBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.4)
        }
    }

    struct HotseatSetupView: View {
        let players: [UI.GameBoard.PlayerConfig]
        let availableColorsProvider: (PlayerColor) -> [PlayerColor]
        let canRemovePlayer: Bool
        let canAddPlayer: Bool
        let canStartGame: Bool
        let onAddPlayer: () -> Void
        let onRemovePlayer: (UUID) -> Void
        let onUpdateName: (UUID, String) -> Void
        let onUpdateColor: (UUID, PlayerColor) -> Void
        let onUpdateSymbol: (UUID, String) -> Void
        let onStartGame: () -> Void

        @AppStorage(GameBoardPreferenceKey.sharedRuleset.rawValue) private var ruleset = GameRuleset.classic.rawValue

        var body: some View {
            ScrollView {
                VStack(spacing: 20) {
                    Picker("Ruleset", selection: $ruleset) {
                        Text("HG Classic").tag(GameRuleset.classic.rawValue)
                        Text("Tundra Clans").tag(GameRuleset.tundra.rawValue)
                    }
                    .pickerStyle(.segmented)
                    if ruleset == GameRuleset.tundra.rawValue {
                        Text("Your first hut becomes a winter camp. Each neighboring tile scores one extra point at the end.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    PlayerListSection(
                        players: players,
                        availableColorsProvider: availableColorsProvider,
                        canRemovePlayer: canRemovePlayer,
                        canAddPlayer: canAddPlayer,
                        onAddPlayer: onAddPlayer,
                        onRemovePlayer: onRemovePlayer,
                        onUpdateName: onUpdateName,
                        onUpdateColor: onUpdateColor,
                        onUpdateSymbol: onUpdateSymbol
                    )
                }
                .padding()
            }
            .navigationTitle("Hot-seat")
            .platformNavigationBarTitleDisplayMode(.inline)
            #if os(iOS)
            .toolbar {
                ToolbarItem(placement: .bottomBar) {
                    StartGameButton(
                        canStartGame: canStartGame,
                        playerCount: players.count,
                        onStart: onStartGame
                    )
                }
            }
            #else
            // macOS has no bottom toolbar; pin the Start CTA to the bottom of the content.
            .safeAreaInset(edge: .bottom) {
                StartGameButton(
                    canStartGame: canStartGame,
                    playerCount: players.count,
                    onStart: onStartGame
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(.bar)
            }
            #endif
        }
    }

    struct OnlineSetupView: View {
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
            .navigationTitle("Online")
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
        @Binding var roomCode: String
        let errorText: String?
        let onStartOnline: (String) -> Void

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Create a room and share its code, or enter a code from another player.")
                        .foregroundColor(.secondary)

                    Button {
                        let generatedCode = OnlineRoomCode.generate()
                        roomCode = generatedCode
                        onStartOnline(generatedCode)
                    } label: {
                        Label("Create Room", systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)

                    HStack {
                        Divider()
                        Text("or join")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Divider()
                    }

                    TextField(
                        "Room code",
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
                        Label("Join Room", systemImage: "rectangle.portrait.and.arrow.right")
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
        let roomCode: String
        let errorText: String?
        let onCancel: () -> Void
        let onCopyRoomCode: (String) -> Void

        var body: some View {
            ScrollView {
                VStack(spacing: 20) {
                    RoomCodeSection(roomCode: roomCode, onCopy: onCopyRoomCode)
                    ProgressView()
                    Text("Connecting to the online lobby…")
                        .foregroundColor(.secondary)
                    if let errorText {
                        Text(errorText)
                            .foregroundColor(.red)
                            .font(.footnote)
                    }
                    Button("Cancel", role: .cancel, action: onCancel)
                }
                .padding()
            }
        }
    }

    struct LobbyView: View {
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
                        Button("Leave", role: .destructive, action: onLeave)
                        Spacer()
                        if isLocalHost && !isMatchStarted {
                            Button("Start Match", action: onStartMatch)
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
        let roomCode: String
        let onCopy: (String) -> Void

        var body: some View {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Room code")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(roomCode)
                        .font(.title2.monospaced().weight(.semibold))
                        .textSelection(.enabled)
                }
                Spacer()
                Button { onCopy(roomCode) } label: {
                    Label("Copy", systemImage: "doc.on.doc")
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
        let players: [PlayerAssignment]
        let hostClientID: ClientID?
        let localClientID: ClientID

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Starting match…")
                            .font(.headline)
                        Text("Syncing with the host.")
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
                                    Text(assignment.displayName ?? assignment.playerColor.defaultName)
                                        .font(.body.weight(.medium))
                                    Text(assignment.playerColor.defaultName)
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
                    Label("Lobby", systemImage: "person.3.fill")
                        .font(.headline)
                    Spacer()
                    Text("\(readyCount)/\(max(players.filter(\.isConnected).count, 1)) ready")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                if let hostClientID, let hostName = players.first(where: { $0.clientID == hostClientID })?.displayName {
                    Label(
                        localClientID == hostClientID ? "You are the host" : "Host: \(hostName)",
                        systemImage: "crown.fill"
                    )
                    .font(.caption)
                    .foregroundColor(.yellow)
                }

                Text("Pick a color and mark Ready. The host starts the match once everyone is ready.")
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

                UI.GameBoard.PlayerSetupView.PlayerConfigRow.NameField(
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
        let player: LobbyPlayerInfo
        let isHost: Bool

        var body: some View {
            let statusText: String = {
                if !player.isConnected { return "Disconnected" }
                return player.preferredColor?.defaultName ?? "Picking a color…"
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
        let selectedColor: PlayerColor?
        let availableColors: [PlayerColor]
        let onSelect: (PlayerColor) -> Void

        var body: some View {
            Menu {
                ForEach(availableColors, id: \.self) { color in
                    Button { onSelect(color) } label: {
                        Label(color.defaultName, systemImage: "circle.fill")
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
            .accessibilityLabel(isReady ? "Ready" : "Not ready")
        }
    }
}

// MARK: - SharePlay Section

extension UI.GameBoard.PlayerSetupView {
    struct SharePlaySection: View {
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
                    Text("\(participantCount) participants")
                        .font(.subheadline)
                        .foregroundColor(.secondary)

                    if let hostDisplayName {
                        Label(isLocalHost ? "Host: You" : "Host: \(hostDisplayName)", systemImage: "crown.fill")
                            .font(.caption)
                            .foregroundColor(.yellow)
                    }
                } else {
                    Text("Play online with friends using FaceTime SharePlay.")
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
                        Text("Waiting for game…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else if canStartMatch {
                        Button {
                            onStartMatch()
                        } label: {
                            Label("Start SharePlay Match", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                    } else {
                        Text("Waiting for the host to start the match.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Button(role: .destructive) {
                        onLeave()
                    } label: {
                        Label(isLocalHost ? "End SharePlay" : "Leave SharePlay", systemImage: "xmark.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                } else {
                    if isEligible {
                        Button {
                            onStartSharePlay()
                        } label: {
                            Label("Start SharePlay", systemImage: "shareplay")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                    } else {
                        Button {
                            isInvitePresented = true
                        } label: {
                            Label("Invite to SharePlay", systemImage: "person.2.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                        .sheet(isPresented: $isInvitePresented) {
                            SharePlayInviteSheet(activity: activity)
                        }
                    }

                    Text(isEligible ? "Requires a FaceTime call." : "Invite others to start a FaceTime SharePlay session.")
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
    let activity: TundraClansSharePlayActivity

    var body: some View {
        Text("SharePlay sharing UI is unavailable on this platform.")
            .padding()
    }
}
#endif

// MARK: - Player List Section

extension UI.GameBoard.PlayerSetupView {
    struct PlayerListSection: View {
        let players: [UI.GameBoard.PlayerConfig]
        let availableColorsProvider: (PlayerColor) -> [PlayerColor]
        let canRemovePlayer: Bool
        let canAddPlayer: Bool
        let onAddPlayer: () -> Void
        let onRemovePlayer: (UUID) -> Void
        let onUpdateName: (UUID, String) -> Void
        let onUpdateColor: (UUID, PlayerColor) -> Void
        let onUpdateSymbol: (UUID, String) -> Void

        var body: some View {
            VStack(spacing: 12) {
                ForEach(players) { config in
                    PlayerConfigRow(
                        config: config,
                        availableColors: availableColorsProvider(config.color),
                        canRemove: canRemovePlayer,
                        onRemove: { onRemovePlayer(config.id) },
                        onUpdateName: { onUpdateName(config.id, $0) },
                        onUpdateColor: { onUpdateColor(config.id, $0) },
                        onUpdateSymbol: { onUpdateSymbol(config.id, $0) }
                    )
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.8).combined(with: .opacity),
                        removal: .scale(scale: 0.8).combined(with: .opacity)
                    ))
                }

                if canAddPlayer {
                    AddPlayerButton(onAdd: onAddPlayer)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
        }
    }

    struct AddPlayerButton: View {
        let onAdd: () -> Void

        var body: some View {
            Button(action: onAdd) {
                HStack {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                    Text("Add Player")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.green.opacity(0.15))
                .foregroundColor(.green)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.green.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [6]))
                )
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Start Game Button

extension UI.GameBoard.PlayerSetupView {
    struct StartGameButton: View {
        let canStartGame: Bool
        let playerCount: Int
        let onStart: () -> Void

        var body: some View {
            Button(action: onStart) {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                    Text("Start Local Game")
                    Text("(\(playerCount) players)")
                        .foregroundColor(.white.opacity(0.7))
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)
            .disabled(!canStartGame)
        }
    }
}

// MARK: - Player Config Row

extension UI.GameBoard.PlayerSetupView {
    struct PlayerConfigRow: View {
        let config: UI.GameBoard.PlayerConfig
        let availableColors: [PlayerColor]
        let canRemove: Bool
        let onRemove: () -> Void
        let onUpdateName: (String) -> Void
        let onUpdateColor: (PlayerColor) -> Void
        let onUpdateSymbol: (String) -> Void

        var body: some View {
            HStack(spacing: 12) {
                ColorPicker(
                    selectedColor: config.color,
                    availableColors: availableColors,
                    onSelect: onUpdateColor
                )

                NameField(
                    name: config.name,
                    accentColor: config.color.tint,
                    onCommit: onUpdateName
                )

                SymbolPicker(
                    selectedSymbol: config.symbol,
                    tintColor: config.color.tint,
                    onSelect: onUpdateSymbol
                )

                if canRemove {
                    RemoveButton(onRemove: onRemove)
                }
            }
            .padding(14)
            .background(config.color.tint.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(config.color.tint.opacity(0.25), lineWidth: 1)
            )
        }
    }
}

// MARK: - Player Config Row Components

extension UI.GameBoard.PlayerSetupView.PlayerConfigRow {
    struct ColorPicker: View {
        let selectedColor: PlayerColor
        let availableColors: [PlayerColor]
        let onSelect: (PlayerColor) -> Void

        var body: some View {
            Menu {
                ForEach(availableColors, id: \.self) { color in
                    Button { onSelect(color) } label: {
                        Label(color.defaultName, systemImage: "circle.fill")
                            .foregroundColor(color.tint)
                    }
                }
            } label: {
                Circle()
                    .fill(selectedColor.tint)
                    .frame(width: 40, height: 40)
                    .overlay(Circle().stroke(Color.white.opacity(0.6), lineWidth: 2))
                    .shadow(color: selectedColor.tint.opacity(0.4), radius: 4, y: 2)
            }
        }
    }

    struct NameField: View {
        let name: String
        let accentColor: Color
        let onCommit: (String) -> Void

        @State private var editingName: String = ""
        @FocusState private var isFocused: Bool

        var body: some View {
            TextField("Player Name", text: $editingName)
                .font(.body.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.appSystemBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isFocused ? accentColor : Color.secondary.opacity(0.2), lineWidth: isFocused ? 2 : 1)
                )
                .focused($isFocused)
                .onAppear { editingName = name }
                .onChange(of: name) { _, newValue in editingName = newValue }
                .onChange(of: isFocused) { _, focused in
                    if !focused && editingName != name {
                        onCommit(editingName)
                    }
                }
                .onSubmit {
                    if editingName != name {
                        onCommit(editingName)
                    }
                }
                .animation(.easeInOut(duration: 0.15), value: isFocused)
        }
    }

    struct SymbolPicker: View {
        let selectedSymbol: String
        let tintColor: Color
        let onSelect: (String) -> Void

        var body: some View {
            Menu {
                ForEach(UI.GameBoard.PlayerConfig.symbols, id: \.self) { symbol in
                    Button { onSelect(symbol) } label: {
                        Label(symbol, systemImage: symbol)
                    }
                }
            } label: {
                Image(systemName: selectedSymbol)
                    .font(.title2)
                    .foregroundColor(tintColor)
                    .frame(width: 40, height: 40)
                    .background(Color.appSystemBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    struct RemoveButton: View {
        let onRemove: () -> Void

        var body: some View {
            Button(action: onRemove) {
                Image(systemName: "trash.fill")
                    .font(.body)
                    .foregroundColor(.red.opacity(0.8))
                    .frame(width: 40, height: 40)
                    .background(Color.red.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
        }
    }
}
