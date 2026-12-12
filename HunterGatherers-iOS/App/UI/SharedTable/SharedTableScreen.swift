import SwiftUI
import TundraRoomKit

struct SharedTableScreen: View {
    private enum Input: Hashable { case server, clan, code, invitation }
    @FocusState private var input: Input?
    @ObservedObject var model: SharedTablePresentation
    @State private var segment = 0
    @State private var lastRead = 0
    @State private var joining = false
    @State private var showGuide = false
    @State private var confirmForget = false
    @State private var confirmLeave = false
    @State private var invitationText = ""
    @State private var pinned: TablePoint?
    @State private var focusedPoint: TablePoint?
    @AppStorage("tundra.shared.skin") private var skin = "automatic"
    @AppStorage("tundra.shared.language") private var language = "system"
    @Environment(\.locale) private var systemLocale

    var body: some View {
        NavigationStack {
            Group {
                if let room = model.table {
                    VStack(spacing: 0) {
                        if !model.connected {
                            HStack {
                                Label(
                                    model.terminal
                                        ? "Room unavailable · saved board" : "Offline · last confirmed table",
                                    systemImage: "wifi.slash")
                                Spacer()
                                Button("Reconnect") { model.reconnect() }
                                    .disabled(model.busy).accessibilityIdentifier("shared.reconnect")
                            }
                            .font(.footnote.weight(.semibold)).padding(8)
                            .background(.orange.opacity(0.18))
                        }
                        Picker("View", selection: $segment) {
                            Text("Table").tag(0)
                            let unread = model.messages.filter {
                                $0.seq > lastRead && $0.memberId != room.memberId
                            }.count
                            (Text("Campfire") + Text(verbatim: unread > 0 ? " · \(unread)" : "")).tag(1)
                        }.pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 6)
                        if segment == 1 {
                            TableCampfire(
                                model: model, pinned: $pinned,
                                locate: { point in
                                    focusedPoint = point
                                    segment = 0
                                })
                        } else if let game = room.projection {
                            SharedNativeBoard(
                                model: model, room: room, game: game, skin: skin, focus: $focusedPoint
                            ) { point in
                                pinned = point
                                segment = 1
                            }
                        } else {
                            lobby(room)
                        }
                    }
                } else {
                    admission
                }
            }
            .navigationTitle(model.table?.mode == .classic ? "HG Classic" : "Tundra Clans")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        model.hide()
                    } label: {
                        Label("Return to camp", systemImage: "chevron.backward")
                    }
                }
                ToolbarItem {
                    Menu {
                        Button {
                            showGuide = true
                        } label: {
                            Label("Field guide & settings", systemImage: "book")
                        }
                        if let room = model.table, let url = invite(room) {
                            ShareLink(item: url) { Label("Share invitation", systemImage: "square.and.arrow.up") }
                        }
                        if model.table?.phase == .lobby, !model.terminal {
                            Button("Leave lobby", role: .destructive) { confirmLeave = true }
                        } else if model.table != nil || model.pendingAdmission || model.archiveError {
                            Button("Forget this seat on this device", role: .destructive) { confirmForget = true }
                        }
                    } label: {
                        Label("Table menu", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .onChange(of: segment) { _, value in if value == 1 { lastRead = model.messages.last?.seq ?? 0 } }
        .onChange(of: model.messages.last?.seq) { _, seq in if segment == 1 { lastRead = seq ?? 0 } }
        .onChange(of: model.table?.tableId) { _, _ in
            lastRead = 0
            pinned = nil
            focusedPoint = nil
        }
        .sheet(isPresented: $showGuide) { settings }
        .alert(
            "Table notice",
            isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })
        ) {
            Button("OK") { model.notice = nil }
        } message: {
            Text(LocalizedStringKey(model.notice ?? ""))
        }
        .confirmationDialog("Leave the lobby?", isPresented: $confirmLeave) {
            Button("Leave lobby", role: .destructive) { model.leaveLobby() }
        } message: {
            Text("Wait for the server to confirm your departure. Other players keep their seats.")
        }
        .confirmationDialog("Forget this seat on this device?", isPresented: $confirmForget) {
            Button("Forget seat", role: .destructive) { model.forget() }
        } message: {
            Text(
                "You may be unable to rejoin this match. The server game and games played on this device stay intact."
            )
        }
        .environment(\.locale, language == "system" ? systemLocale : Locale(identifier: language))
    }

    private func invite(_ room: TableRoom) -> URL? { try? model.joinedAddress?.invitation(room.code) }

    private var admission: some View {
        Form {
            Section {
                AppleCampBanner()
                Label("One shared table", systemImage: "mountain.2.fill").font(.title2.bold())
                Text("Play with friends on Apple, Android or the web. Invite them to the same server and room.")
                    .foregroundStyle(.secondary)
            }
            if model.pendingAdmission {
                Section {
                    Label("Recovering your seat", systemImage: "arrow.triangle.2.circlepath")
                    Button("Reconnect") { model.reconnect() }
                }
            } else {
                Section("Your table") {
                    Picker("Connection", selection: $joining) {
                        Text("Create room").tag(false)
                        Text("Join room").tag(true)
                    }.pickerStyle(.segmented)
                    TextField("HTTPS game server", text: $model.server).accessibilityIdentifier("shared.server")
                        .focused($input, equals: .server)
                        .autocorrectionDisabled().textContentType(.URL)
                    TextField("Clan name", text: $model.name).accessibilityIdentifier("shared.clan").focused(
                        $input, equals: .clan)
                    if joining {
                        TextField("Six-character room code", text: $model.code).accessibilityIdentifier(
                            "shared.code"
                        ).autocorrectionDisabled()
                        DisclosureGroup("Paste an invitation") {
                            TextField("Invitation link", text: $invitationText).autocorrectionDisabled().focused(
                                $input, equals: .invitation)
                            Button("Read invitation") {
                                if let url = URL(string: invitationText) { model.openInvitation(url) }
                            }
                        }
                    } else {
                        Picker("Ruleset", selection: $model.mode) {
                            Text("Tundra Clans").tag(TableRules.tundra)
                            Text("HG Classic").tag(TableRules.classic)
                        }
                    }
                    Button(joining ? "Join room" : "Create room") { model.admit(joining: joining) }
                        .accessibilityIdentifier("shared.admit")
                        .buttonStyle(.borderedProminent)
                        .disabled(
                            model.busy || model.archiveError || model.server.isEmpty
                                || model.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Section { Button("Field guide & settings") { showGuide = true } }
            }
        }.submitLabel(.done).onSubmit { input = nil }.onAppear { if !model.code.isEmpty { joining = true } }
            .onChange(of: model.code) { _, value in if !value.isEmpty { joining = true } }
    }

    private func lobby(_ room: TableRoom) -> some View {
        List {
            Section("Invitation") {
                Text(verbatim: room.code).accessibilityIdentifier("shared.lobby.code").font(
                    .system(.largeTitle, design: .monospaced).bold()
                ).textSelection(.enabled)
                if let url = invite(room) {
                    ShareLink(item: url) { Label("Share invitation", systemImage: "square.and.arrow.up") }
                }
            }
            Section("Clans at the table") {
                ForEach(Array(room.players.enumerated()), id: \.element.id) { index, member in
                    HStack {
                        Image(systemName: member.connected ? "circle.fill" : "circle").foregroundStyle(.teal)
                        Text(verbatim: member.name)
                        if index == room.seat { Text("You").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            Section {
                if room.host {
                    Button("Start match") { model.start() }.accessibilityIdentifier("shared.start").buttonStyle(
                        .borderedProminent
                    )
                    .disabled(!model.connected || room.players.count < 2 || model.busy)
                } else {
                    Text("The host starts once everyone has joined.")
                }
            }
        }
    }

    private var settings: some View {
        NavigationStack {
            Form {
                Section("How to play") {
                    Text(
                        "Choose a highlighted square. Rotate the landscape until every adjoining side matches, then confirm."
                    )
                    Text(
                        "Place a hunter on grass, a gatherer in a forest, a fisher on a river or a hut on a water system. You can also pass."
                    )
                    Text(
                        "Completed forests and rivers score during the match. Hunters and huts score at the end. Tied majorities share the full award."
                    )
                    Text(
                        "Your first hut becomes a winter camp. Each neighboring tile scores one extra point at the end."
                    )
                    Text("Winter camps apply only to Tundra Clans. HG Classic preserves the original rules.")
                }
                Section("Appearance") {
                    Picker("Tile artwork", selection: $skin) {
                        Text("Match theme").tag("automatic")
                        Text("Northern paintings").tag("tundra")
                        ForEach(TileSkin.allCases.filter { $0 != .northern }) { x in
                            Text(verbatim: x.displayName).tag(x.rawValue)
                        }
                    }
                    Picker("Language", selection: $language) {
                        Text("System").tag("system")
                        Text("English").tag("en")
                        Text("Русский").tag("ru")
                    }
                }
                Section("Shared table") {
                    Text(
                        "Rooms keep the last confirmed board. You can read it offline; your next move needs the server."
                    )
                    Text(
                        "Campfire messages can include a board square. Voice is optional. Joining voice starts in listen-only mode."
                    )
                    if let room = model.table {
                        LabeledContent("Confirmed revision", value: String(room.revision))
                        LabeledContent(
                            "Ruleset", value: room.mode.rawValue + " · v" + String(room.record?.version ?? 1))
                    }
                }
            }.navigationTitle("Field guide & settings")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showGuide = false } } }
        }
    }
}

private struct TableCampfire: View {
    @ObservedObject var model: SharedTablePresentation
    @Binding var pinned: TablePoint?
    let locate: (TablePoint) -> Void
    @State private var replying: TableChatEvent?
    @State private var hiddenMembers = Set<String>()
    @State private var text = ""
    @State private var voiceConsent = false

    var body: some View {
        VStack {
            List {
                Section {
                    TableVoiceControls(
                        model: model, voice: model.voice, handoff: model.handoff, consent: $voiceConsent)
                }
                Section("Conversation") {
                    if !model.conversationReady {
                        Text("Waiting for conversation history. Confirmed messages are available offline.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if model.messages.isEmpty { Text("Start the conversation.").foregroundStyle(.secondary) }
                    if !hiddenMembers.isEmpty {
                        Button("Show hidden messages") { hiddenMembers.removeAll() }
                    }
                    ForEach(model.messages.filter { !hiddenMembers.contains($0.memberId) }) { event in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(verbatim: event.name).font(.headline)
                                Spacer()
                                Text(Date(timeIntervalSince1970: Double(event.at) / 1000), style: .time).font(
                                    .caption
                                ).foregroundStyle(.secondary)
                            }
                            if let parent = event.replyTo {
                                Text(verbatim: model.messages.first(where: { $0.seq == parent })?.name ?? "↩")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if event.type == .pin, let x = event.x, let y = event.y {
                                Button {
                                    locate(.init(x: x, y: y))
                                } label: {
                                    Label("(\(x), \(-y))", systemImage: "mappin.circle.fill")
                                }
                            }
                            if let text = event.text { Text(verbatim: text).textSelection(.enabled) }
                            if let reaction = event.reaction { Text(reactionName(reaction)) }
                            HStack {
                                Button("Reply") { replying = event }.font(.caption).disabled(
                                    !model.conversationReady)
                                if event.memberId != model.table?.memberId {
                                    Menu {
                                        Button("Hide messages from this clan") {
                                            hiddenMembers.insert(event.memberId)
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                    }.accessibilityLabel("Message options")
                                }
                            }.buttonStyle(.borderless)
                        }
                    }
                }
            }
            if let draft = model.pendingMessage {
                Button("Retry last message") {
                    model.send {
                        if text.trimmingCharacters(in: .whitespacesAndNewlines) == (draft.text ?? "") { text = "" }
                        if pinned?.x == draft.x && pinned?.y == draft.y { pinned = nil }
                        if replying?.seq == draft.replyTo { replying = nil }
                    }
                }.disabled(!model.conversationReady || model.sendingMessage)
            }
            if let replying {
                HStack {
                    Text("Reply to") + Text(verbatim: " " + replying.name)
                    Button("Cancel reply") { self.replying = nil }
                }
            }
            if let point = pinned {
                HStack {
                    Label("(\(point.x), \(-point.y))", systemImage: "mappin")
                    Button("Remove pin") { pinned = nil }
                }
            }
            HStack {
                Menu {
                    ForEach(["hello", "nice", "thanks", "wait"], id: \.self) { code in
                        Button(reactionName(code)) { model.send(type: .reaction, reaction: code) }
                    }
                } label: {
                    Image(systemName: "hand.wave")
                }.accessibilityLabel("Quick reactions")
                TextField("Message", text: $text, axis: .vertical).accessibilityIdentifier("shared.message")
                    .textFieldStyle(.roundedBorder).lineLimit(1...4)
                Button {
                    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let originalPin = pinned
                    let originalReply = replying?.id
                    model.send(
                        type: pinned == nil ? .text : .pin, text: clean.isEmpty ? nil : clean, pin: pinned,
                        replyTo: replying?.seq
                    ) {
                        if text.trimmingCharacters(in: .whitespacesAndNewlines) == clean { text = "" }
                        if pinned == originalPin { pinned = nil }
                        if replying?.id == originalReply { replying = nil }
                    }
                } label: {
                    Label("Send", systemImage: "paperplane.fill")
                }
                .disabled(
                    (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pinned == nil)
                        || text.unicodeScalars.count > 280)
            }.disabled(!model.conversationReady || model.sendingMessage || model.pendingMessage != nil).padding(
                .horizontal)
        }
        .confirmationDialog("Join voice in listen-only mode?", isPresented: $voiceConsent) {
            Button("Join voice") { model.joinVoice() }
        } message: {
            Text("Other players cannot hear you until you turn on your microphone.")
        }
    }

    private func reactionName(_ key: String) -> LocalizedStringKey {
        switch key {
        case "hello": return "Hello"
        case "nice": return "Nice move"
        case "thanks": return "Thanks"
        default: return "One moment"
        }
    }
}

private struct TableVoiceControls: View {
    @ObservedObject var model: SharedTablePresentation
    @ObservedObject var voice: AppleTableVoice
    @ObservedObject var handoff: AppleTableHandoff
    @Binding var consent: Bool
    @Environment(\.scenePhase) private var scenePhase
    @GestureState private var pressed = false
    @State private var holding = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if handoff.linked {
                Label("FaceTime is handling the call", systemImage: "shareplay")
                Button("Leave FaceTime table invitation") { handoff.leave() }
            } else if handoff.offered != nil {
                Button("Use the FaceTime invitation for this table") { model.acceptFaceTime() }
            } else {
                Button("Invite through SharePlay") { model.shareWithFaceTime() }
            }
            if handoff.linked {
                Text("Game moves and chat still use the shared table.").font(.footnote)
            } else if model.table?.voiceAvailable != true {
                Label("Voice is unavailable on this server.", systemImage: "mic.slash").foregroundStyle(.secondary)
            } else {
                switch voice.status {
                case .disconnected, .failed:
                    if voice.status == .failed {
                        Text("Voice connection failed. Check your connection and microphone permission.").font(
                            .footnote)
                    }
                    Button {
                        consent = true
                    } label: {
                        Label("Join voice", systemImage: "headphones")
                    }
                    .disabled(!model.connected || voice.changing)
                case .connecting: ProgressView("Connecting voice…")
                case .listening, .speaking:
                    if voice.permissionReady {
                        Text("Microphone access granted. Tap or hold again to speak.")
                            .font(.footnote).accessibilityIdentifier("shared.voice.permissionReady")
                    }
                    if voice.microphoneDenied {
                        Text(
                            "Microphone access was denied. You can keep listening. Allow microphone access in Settings to speak."
                        )
                        .font(.footnote).accessibilityIdentifier("shared.voice.permission")
                    }
                    Label(
                        voice.status == .speaking ? "Microphone on" : "Listening · microphone off",
                        systemImage: voice.status == .speaking ? "mic.fill" : "mic.slash")
                    HStack {
                        Button(voice.status == .speaking ? "Mute microphone" : "Turn on microphone") {
                            voice.toggleMicrophone()
                        }
                        .disabled(voice.changing || !model.connected)
                        Button("Leave voice", role: .destructive) { voice.leave() }
                    }
                    Text("Hold to talk").padding(8).background(.teal.opacity(0.15), in: Capsule())
                        .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, down, _ in down = true })
                        // Respond to touch edges, not repeated drag updates. A cancelled gesture also
                        // resets GestureState, so neither the permission sheet nor a lost pointer can latch PTT.
                        .onChange(of: pressed) { _, down in
                            if down {
                                guard scenePhase == .active, model.connected, voice.status == .listening else {
                                    return
                                }
                                holding = true
                                voice.requestMicrophone(true)
                            } else if holding {
                                holding = false
                                voice.requestMicrophone(false)
                            }
                        }
                        .onChange(of: scenePhase) { _, phase in
                            if phase != .active, holding {
                                holding = false
                                voice.requestMicrophone(false)
                            }
                        }
                        .onDisappear {
                            if holding {
                                holding = false
                                voice.requestMicrophone(false)
                            }
                        }
                        .accessibilityHidden(true)
                    if let table = model.table {
                        ForEach(table.players.filter { $0.id != table.memberId }) { member in
                            Menu {
                                Button("Mute this clan") { voice.setVolume(0, for: member.id) }
                                Button("Half volume") { voice.setVolume(0.5, for: member.id) }
                                Button("Full volume") { voice.setVolume(1, for: member.id) }
                            } label: {
                                Label(
                                    member.name,
                                    systemImage: voice.volume(for: member.id) == 0
                                        ? "speaker.slash" : "speaker.wave.2")
                            }
                        }

                    }
                }
            }
        }
    }
}
