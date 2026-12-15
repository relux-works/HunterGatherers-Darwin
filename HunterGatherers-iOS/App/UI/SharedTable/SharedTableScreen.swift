import HunterGatherersCore
import SwiftUI
import TundraRoomKit
#if os(iOS)
import UIKit
#endif

struct SharedTableScreen: View {
    private enum Input: Hashable { case server, clan, code, invitation }
    @FocusState private var input: Input?
    @ObservedObject var model: SharedTablePresentation
    @State private var segment = 0
    @State private var tileDefinitions: [String: TileDefinition] = [:]
    @State private var lastRead = 0
    @State private var replying: TableChatEvent?
    @State private var hiddenMembers = Set<String>()
    @State private var chatDraft = ""
    @State private var joining = false
    @State private var showGuide = false
    @State private var confirmForget = false
    @State private var confirmLeave = false
    @State private var invitationText = ""
    @State private var pinned: TablePoint?
    @State private var focusedPoint: TablePoint?
    @AppStorage("tundra.shared.skin") private var earlierSkin = "automatic"
    @AppStorage("tundra.shared.skin.hg-classic") private var classicSkin: String?
    @AppStorage("tundra.shared.skin.tundra-clans") private var tundraSkin: String?

    private var skin: Binding<String> {
        let tundra = (model.table?.mode ?? model.mode) == .tundra
        return Binding(get: { (tundra ? tundraSkin : classicSkin) ?? earlierSkin },
                       set: { if tundra { tundraSkin = $0 } else { classicSkin = $0 } })
    }
    @AppStorage("tundra.shared.language") private var language = "system"
    @Environment(\.locale) private var systemLocale

    @Environment(\.dynamicTypeSize) private var typeSize

    private var displayLocale: Locale { language == "system" ? systemLocale : Locale(identifier: language) }

    private func words(_ en: String, _ ru: String) -> String {
        CampStyle.text(displayLocale, en, ru)
    }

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
                        roomBar(room)
                        if segment == 1 {
                            TableCampfire(
                                model: model, pinned: $pinned, replying: $replying, hiddenMembers: $hiddenMembers, text: $chatDraft,
                                readThrough: { lastRead = $0 },
                                locate: { point in
                                    focusedPoint = point
                                    segment = 0
                                })
                        } else if let game = room.projection {
                            SharedNativeBoard(
                                model: model, room: room, game: game, skin: skin.wrappedValue, definitions: tileDefinitions, focus: $focusedPoint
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
            .background(CampStyle.night)
            .foregroundStyle(CampStyle.paper)
            .navigationTitle(model.table == nil ? "Shared table" : model.table?.mode == .classic ? "HG Classic" : "Tundra Clans")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        model.hide()
                    } label: {
                        Label("Return to camp", systemImage: "chevron.backward")
                    }
                }
                ToolbarItem { SharedVoiceMute(voice: model.voice) }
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
        .tint(CampStyle.gold)
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 940, minHeight: 500, idealHeight: 680)
        #endif
        .onChange(of: model.table?.tableId) { _, _ in
            lastRead = 0
            pinned = nil
            focusedPoint = nil
            replying = nil
            chatDraft = ""
            hiddenMembers.removeAll()
        }
        .task(id: model.table?.record?.catalog) {
            tileDefinitions = [:]
            // v1 move records identify the rules catalog by the portable engine's fingerprint.
            let name: String
            switch model.table?.record?.catalog {
            case "06388854": name = "tile_db_new"
            case "e9e09bda": name = "tile_db"
            default: return
            }
            guard let tiles = try? await TileDefinitionLoader(bundle: .main, resourceName: name).loadDefinitions(),
                  !Task.isCancelled else { return }
            tileDefinitions = Dictionary(tiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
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

    private func roomBar(_ room: TableRoom) -> some View {
        let unread = model.messages.filter { $0.seq > lastRead && $0.memberId != room.memberId }.count
        return HStack(spacing: 6) {
            roomTab(0, title: "Table", symbol: "square.grid.2x2", count: 0, id: "shared.table.tab")
                .keyboardShortcut("1", modifiers: [.command])
            roomTab(1, title: "Campfire", symbol: "flame", count: unread, id: "shared.campfire.tab")
                .keyboardShortcut("2", modifiers: [.command])
            Spacer(minLength: 0)
            #if os(macOS)
            if room.phase != .lobby {
                Text(verbatim: room.code).font(.caption.monospaced().weight(.medium))
                    .foregroundStyle(CampStyle.muted).textSelection(.enabled)
            }
            #endif
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .overlay(alignment: .bottom) { Rectangle().fill(CampStyle.line).frame(height: 1) }
    }

    private func roomTab(_ index: Int, title: LocalizedStringKey, symbol: String, count: Int, id: String) -> some View {
        Button {
            segment = index
        } label: {
            HStack(spacing: 7) {
                Label(title, systemImage: symbol)
                if count > 0 {
                    Text(verbatim: String(count)).font(.caption2.weight(.bold)).monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .foregroundStyle(CampStyle.night).background(CampStyle.gold, in: Capsule())
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(segment == index ? CampStyle.paper : CampStyle.muted)
            .padding(.horizontal, 9).frame(minHeight: 44)
            .overlay(alignment: .bottom) {
                if segment == index { Rectangle().fill(CampStyle.gold).frame(height: 2) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(segment == index ? [.isSelected] : [])
        .accessibilityIdentifier(id)
    }

    private func invite(_ room: TableRoom) -> URL? { try? model.joinedAddress?.invitation(room.code) }

    private var admission: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 760 && !typeSize.isAccessibilitySize
            ScrollView {
                let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
                                  : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                layout {
                    AppleCampBanner(
                        message: words("Invite friends on Apple, Android or the web.",
                                       "Пригласите друзей с Apple, Android или из браузера."),
                        tall: wide
                    )
                    .frame(maxWidth: wide ? .infinity : nil)
                    TablePanel {
                        if model.pendingAdmission {
                            Label("Recovering your seat", systemImage: "person.crop.circle.badge.clock")
                                .font(.headline)
                            Button("Reconnect") { model.reconnect() }
                                .buttonStyle(CampButtonStyle(primary: true))
                        } else {
                            admissionFields
                        }
                    }
                    .frame(maxWidth: wide ? min(430, geo.size.width * 0.48) : .infinity)
                }
                .padding(wide ? 24 : 14)
                .frame(maxWidth: 1050)
                .frame(maxWidth: .infinity)
            }
        }
        .submitLabel(.done).onSubmit { input = nil }
        .onAppear { if !model.code.isEmpty { joining = true } }
        .onChange(of: model.code) { _, value in if !value.isEmpty { joining = true } }
    }

    @ViewBuilder private var admissionFields: some View {
        Picker("Connection", selection: $joining) {
            Text("Create room").tag(false)
            Text("Join room").tag(true)
        }.pickerStyle(.segmented)

        if joining {
            DisclosureGroup("Paste an invitation") {
                VStack(alignment: .leading, spacing: 8) {
                    TableField(title: "Invitation link") {
                        TextField("Invitation link", text: $invitationText).focused($input, equals: .invitation)
                            .autocorrectionDisabled().textContentType(.URL)
                    }
                    Button("Read invitation") {
                        if let url = URL(string: invitationText.trimmingCharacters(in: .whitespacesAndNewlines)) {
                            model.openInvitation(url)
                            input = nil
                        }
                    }.disabled(invitationText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.padding(.top, 6)
            }
        }
        TableField(title: "HTTPS game server") {
            TextField("HTTPS game server", text: $model.server).accessibilityIdentifier("shared.server")
                .focused($input, equals: .server).autocorrectionDisabled().textContentType(.URL)
                #if os(iOS)
                .keyboardType(.URL).textInputAutocapitalization(.never)
                #endif
        }
        TableField(title: "Clan name") {
            TextField("Clan name", text: $model.name).accessibilityIdentifier("shared.clan")
                .focused($input, equals: .clan)
        }
        if joining {
            TableField(title: "Six-character room code") {
                TextField("Six-character room code", text: $model.code)
                    .accessibilityIdentifier("shared.code").focused($input, equals: .code)
                    .font(.body.monospaced()).autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    #endif
            }
        } else {
            LabeledContent {
                Picker("Ruleset", selection: $model.mode) {
                    Text("Tundra Clans").tag(TableRules.tundra)
                    Text("HG Classic").tag(TableRules.classic)
                }.labelsHidden().pickerStyle(.menu).accessibilityLabel("Ruleset")
            } label: { Text("Ruleset").font(.subheadline.weight(.semibold)) }
        }
        Button {
            input = nil
            model.admit(joining: joining)
        } label: {
            Label(joining ? "Join room" : "Create room", systemImage: joining ? "arrow.right" : "plus")
                .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("shared.admit")
        .buttonStyle(CampButtonStyle(primary: true))
        .disabled(model.busy || model.archiveError || model.server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  || model.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  || (joining && model.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        Button { showGuide = true } label: {
            Label("Field guide & settings", systemImage: "book").font(.subheadline)
        }.buttonStyle(.plain).foregroundStyle(CampStyle.muted)
    }

    private func lobby(_ room: TableRoom) -> some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 700 && !typeSize.isAccessibilitySize
            ScrollView {
                let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                                  : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                layout {
                    TablePanel {
                        Label("Invitation", systemImage: "envelope.open").font(.headline)
                        Text(verbatim: room.code)
                            .font(.system(.largeTitle, design: .monospaced, weight: .semibold))
                            .tracking(3).foregroundStyle(CampStyle.gold).textSelection(.enabled)
                            .accessibilityIdentifier("shared.lobby.code")
                        if let url = invite(room) {
                            ShareLink(item: url) { Label("Share invitation", systemImage: "square.and.arrow.up") }
                                .accessibilityLabel("Share invitation").accessibilityIdentifier("shared.invite.link")
                                .buttonStyle(CampButtonStyle())
                        }
                    }
                    TablePanel {
                        Label("Clans at the table", systemImage: "person.2").font(.headline)
                        ForEach(Array(room.players.enumerated()), id: \.element.id) { index, member in
                            HStack {
                                Image(systemName: member.connected ? "person.crop.circle.fill" : "person.crop.circle.badge.clock")
                                    .foregroundStyle(member.connected ? CampStyle.gold : CampStyle.muted)
                                    .accessibilityLabel(member.connected ? Text(verbatim: words("Connected", "В сети"))
                                                                        : Text(verbatim: words("Offline", "Не в сети")))
                                Text(verbatim: member.name).fontWeight(.medium)
                                Spacer()
                                if index == room.seat { Text("You").font(.caption).foregroundStyle(CampStyle.muted) }
                            }
                            .accessibilityElement(children: .combine)
                        }
                        if room.host {
                            Button { model.start() } label: {
                                Label("Start match", systemImage: "play.fill").frame(maxWidth: .infinity)
                            }
                            .accessibilityIdentifier("shared.start").buttonStyle(CampButtonStyle(primary: true))
                            .disabled(!model.connected || room.players.count < 2 || model.busy)
                            if room.players.count < 2 {
                                Text(verbatim: words("Invite one more clan to start.", "Пригласите ещё один клан, чтобы начать."))
                                    .font(.footnote).foregroundStyle(CampStyle.muted)
                            }
                        } else { Text("The host starts once everyone has joined.").font(.subheadline) }
                    }
                }
                .padding(wide ? 24 : 14)
                .frame(maxWidth: 970)
                .frame(maxWidth: .infinity)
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
                    Picker("Tile artwork", selection: skin) {
                        Text("Match theme").tag("automatic")
                        Text("Northern paintings").tag("tundra")
                        ForEach(TileSkin.allCases.filter { $0 != .northern }) { x in
                            Text(verbatim: x.title(displayLocale)).tag(x.rawValue)
                        }
                    }
                    .accessibilityIdentifier("shared.settings.art")
                    if let chosen = TileSkin(rawValue: skin.wrappedValue), chosen.isAtelier {
                        HStack(spacing: 14) {
                            if let artwork = CampTileAppearance.modern(chosen).image(for: "START_01") {
                                artwork.resizable().scaledToFit().frame(width: 64, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 7)).accessibilityHidden(true)
                            }
                            AtelierWildlifeKey(skin: chosen)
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
                        LabeledContent("Ruleset", value: room.mode == .tundra ? "Tundra Clans" : "HG Classic")
                    }
                }
            }.scrollContentBackground(.hidden).background(CampStyle.night)
               .navigationTitle("Field guide & settings")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showGuide = false } } }
        }
    }
}

private struct TableCampfire: View {
    @ObservedObject var model: SharedTablePresentation
    @Binding var pinned: TablePoint?
    @Binding var replying: TableChatEvent?
    @Binding var hiddenMembers: Set<String>
    @Binding var text: String
    let readThrough: (Int) -> Void
    let locate: (TablePoint) -> Void
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var voiceConsent = false
    @State private var voicePanel = false
    @FocusState private var composing: Bool
    #if os(iOS)
    @State private var keyboardVisible = false
    #endif
    private var cannotSend: Bool { !model.conversationReady || model.sendingMessage || model.pendingMessage != nil }
    private func words(_ en: String, _ ru: String) -> String { CampStyle.text(locale, en, ru) }
    private var visibleMessages: [TableChatEvent] { model.messages.filter { !hiddenMembers.contains($0.memberId) } }

    var body: some View {
        GeometryReader { geo in
            if geo.size.width >= 780 && !typeSize.isAccessibilitySize {
                HStack(alignment: .top, spacing: 14) {
                    conversation
                    ScrollView { voiceControls }.frame(width: min(295, geo.size.width * 0.34))
                }.padding(14)
            } else {
                VStack(spacing: 8) {
                    Picker("Campfire", selection: $voicePanel) {
                        Text("Conversation").tag(false)
                        Text(verbatim: words("Voice", "Голос")).tag(true)
                    }
                    .pickerStyle(.segmented).padding(.horizontal, 12)
                    .accessibilityIdentifier("shared.campfire.panels")
                    if voicePanel {
                        ScrollView { voiceControls.padding(12) }
                    } else { conversation.padding(.horizontal, 10) }
                }
            }
        }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
            keyboardVisible = false
        }
        #endif
        .onChange(of: pinned) { _, value in if value != nil { voicePanel = false } }
        .confirmationDialog("Join voice in listen-only mode?", isPresented: $voiceConsent) {
            Button("Join voice") { model.joinVoice() }
        } message: { Text("Other players cannot hear you until you turn on your microphone.") }
    }

    private var voiceControls: some View {
        TablePanel {
            Label { Text(verbatim: words("Voice", "Голос")).font(.system(.title2, design: .serif)) }
                  icon: { Image(systemName: "headphones").foregroundStyle(CampStyle.gold) }
                .accessibilityAddTraits(.isHeader)
            TableVoiceControls(model: model, voice: model.voice, consent: $voiceConsent)
        }
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            if !model.conversationReady {
                Label("Waiting for conversation history. Confirmed messages are available offline.",
                      systemImage: "clock.arrow.circlepath")
                    .font(.footnote).foregroundStyle(CampStyle.muted).padding(10)
            }
            if !hiddenMembers.isEmpty {
                Button("Show hidden messages") { hiddenMembers.removeAll() }.padding(6)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if visibleMessages.isEmpty {
                        Text("Start the conversation.").foregroundStyle(CampStyle.muted).padding(.vertical, 16)
                    }
                    ForEach(visibleMessages) { event in message(event) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
            .defaultScrollAnchor(.bottom)
            Divider()
            composer.padding(12)
        }
        .background(CampStyle.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(CampStyle.line).allowsHitTesting(false) }
        .padding(.bottom, 6)
        .onAppear { readThrough(model.messages.last?.seq ?? 0) }
        .onChange(of: model.messages.last?.seq) { _, seq in readThrough(seq ?? 0) }
    }

    private func message(_ event: TableChatEvent) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: event.name).font(.subheadline.weight(.bold))
                    .foregroundStyle(event.memberId == model.table?.memberId ? CampStyle.gold : CampStyle.paper)
                Spacer()
                Text(Date(timeIntervalSince1970: Double(event.at) / 1000), style: .time)
                    .font(.caption.monospacedDigit()).foregroundStyle(CampStyle.muted)
            }
            if let seq = event.replyTo {
                let prior = model.messages.first { $0.seq == seq && !hiddenMembers.contains($0.memberId) }
                HStack(spacing: 5) {
                    Image(systemName: "arrowshape.turn.up.left")
                    Text(verbatim: prior.map { $0.name + ($0.text.map { " · " + $0 } ?? "") }
                         ?? words("Earlier message", "Предыдущее сообщение"))
                        .lineLimit(1)
                }.font(.caption).foregroundStyle(CampStyle.muted)
            }
            if event.type == .pin, let x = event.x, let y = event.y {
                Button { locate(.init(x: x, y: y)) } label: {
                    Label { Text(verbatim: words("Map square ", "Клетка поля ") + "(\(x), \(-y))") }
                          icon: { Image(systemName: "mappin.circle.fill") }
                }.buttonStyle(.borderless)
            }
            if let text = event.text {
                Text(verbatim: text).textSelection(.enabled).accessibilityIdentifier("shared.chat.body")
            }
            if let reaction = event.reaction { Text(reactionName(reaction)).italic() }
            HStack {
                Button("Reply") { replying = event }.disabled(!model.conversationReady)
                if event.memberId != model.table?.memberId {
                    Menu {
                        Button("Hide messages from this clan") { hiddenMembers.insert(event.memberId) }
                    } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("Message options")
                }
            }.font(.caption).buttonStyle(.borderless)
            Divider()
        }
    }

    @ViewBuilder private var composer: some View {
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
                Label { Text(verbatim: replying.name) } icon: { Image(systemName: "arrowshape.turn.up.left") }
                Spacer()
                Button("Cancel reply") { self.replying = nil }
            }.font(.footnote)
        }
        if let pinned {
            HStack {
                Label { Text(verbatim: "(\(pinned.x), \(-pinned.y))") } icon: { Image(systemName: "mappin") }
                Spacer()
                Button("Remove pin") { self.pinned = nil }
            }.font(.footnote)
        }
        HStack(alignment: .bottom, spacing: 6) {
            Menu {
                ForEach(["hello", "nice", "thanks", "wait"], id: \.self) { code in
                    Button(reactionName(code)) { model.send(type: .reaction, reaction: code) }
                }
            } label: { Image(systemName: "hand.wave").frame(minWidth: 44, minHeight: 44) }
            .accessibilityLabel("Quick reactions").disabled(cannotSend)
            TextField("Message", text: $text, prompt: Text("Message").foregroundColor(CampStyle.muted), axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...4).focused($composing)
                .padding(.horizontal, 12).padding(.vertical, 7).frame(minHeight: 44)
                .foregroundStyle(CampStyle.paper)
                .background(CampStyle.night, in: RoundedRectangle(cornerRadius: 9))
                .overlay {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(composing ? CampStyle.gold : CampStyle.line)
                        .allowsHitTesting(false)
                }
                .accessibilityIdentifier("shared.message").disabled(cannotSend)
            #if os(iOS)
            if composing || keyboardVisible {
                Button {
                    composing = false
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: words("Hide keyboard", "Скрыть клавиатуру")))
                .accessibilityIdentifier("shared.keyboard.done")
            }
            #endif
            Button { send() } label: { Label("Send", systemImage: "paperplane.fill").labelStyle(.iconOnly) }
                .buttonStyle(CampButtonStyle(primary: true)).accessibilityLabel("Send")
                .accessibilityIdentifier("shared.send")
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(cannotSend || (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pinned == nil)
                          || text.unicodeScalars.count > 280)
        }
    }

    private func send() {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let originalPin = pinned
        let originalReply = replying?.id
        model.send(type: pinned == nil ? .text : .pin, text: clean.isEmpty ? nil : clean,
                   pin: pinned, replyTo: replying?.seq) {
            if text.trimmingCharacters(in: .whitespacesAndNewlines) == clean { text = "" }
            if pinned == originalPin { pinned = nil }
            if replying?.id == originalReply { replying = nil }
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

private struct SharedVoiceMute: View {
    @ObservedObject var voice: AppleTableVoice

    var body: some View {
        if voice.status == .speaking && !voice.changing {
            Button { voice.requestMicrophone(false) } label: {
                Label("Mute microphone", systemImage: "mic.fill")
            }
            .accessibilityIdentifier("shared.voice.quickMute")
        }
    }
}

private struct TableVoiceControls: View {
    @ObservedObject var model: SharedTablePresentation
    @ObservedObject var voice: AppleTableVoice
    @Binding var consent: Bool
    @Environment(\.scenePhase) private var scenePhase
    @GestureState private var pressed = false
    @State private var hold = AppleVoiceHold()
    private var microphoneAccessHint: LocalizedStringKey {
        #if os(macOS)
        "Microphone access granted. Click “Turn on microphone” or hold the talk button."
        #else
        "Microphone access granted. Tap or hold again to speak."
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.table?.voiceAvailable != true {
                Label("Voice is unavailable on this server.", systemImage: "mic.slash")
                    .foregroundStyle(.secondary).accessibilityIdentifier("shared.voice.unavailable")
            } else {
                switch voice.status {
                case .disconnected, .failed:
                    if voice.status == .failed {
                        if voice.microphoneState == .failed {
                            Text("Voice disconnected because the microphone could not be verified. Join again to listen.")
                                .font(.footnote).accessibilityIdentifier("shared.voice.captureFailed")
                        } else {
                            Text("Voice is disconnected. Check your connection and try joining again.").font(.footnote)
                        }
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
                        Text(microphoneAccessHint)
                            .font(.footnote).accessibilityIdentifier("shared.voice.permissionReady")
                    }
                    if voice.microphoneDenied {
                        Text(
                            "Microphone access was denied. You can keep listening. Allow microphone access in Settings to speak."
                        )
                        .font(.footnote).accessibilityIdentifier("shared.voice.permission")
                    }
                    microphoneStatus
                    HStack {
                        Button(voice.status == .speaking ? "Mute microphone" : "Turn on microphone") {
                            voice.toggleMicrophone()
                        }
                        .disabled(voice.changing || hold.down || !model.connected)
                        Button("Leave voice", role: .destructive) { voice.leave() }
                    }
                    if hold.offered(listening: voice.status == .listening, changing: voice.changing) {
                        holdToTalk
                    }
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
                            if voice.reception.isUnavailable(member.id) {
                                Label("Audio from \(member.name) is unavailable.", systemImage: "speaker.slash")
                                    .font(.footnote).accessibilityIdentifier("shared.voice.memberAudioUnavailable")
                            }
                        }
                    }
                }
            }
        }
    }

    private var holdToTalk: some View {
        Text(hold.down && voice.microphoneState == .on ? "Release to mute" : "Hold to talk")
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(.teal.opacity(0.15), in: Capsule())
            .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, down, _ in down = true })
            .onChange(of: pressed) { _, down in
                if down {
                    guard scenePhase == .active, model.connected,
                          hold.begin(listening: voice.status == .listening, changing: voice.changing) else { return }
                    voice.requestMicrophone(true)
                } else { endHold() }
            }
            .onChange(of: scenePhase) { _, phase in if phase != .active { endHold() } }
            .onDisappear(perform: endHold)
            // VoiceOver and Switch Control use the adjacent explicit microphone toggle.
            .accessibilityHidden(true)
    }

    private func endHold() {
        if hold.end() { voice.requestMicrophone(false) }
    }

    @ViewBuilder private var microphoneStatus: some View {
        switch voice.microphoneState {
        case .enabling: Label("Turning on microphone…", systemImage: "mic")
        case .muting, .securing: Label("Turning off microphone…", systemImage: "mic.slash")
        case .on: Label("Microphone on", systemImage: "mic.fill")
        default: Label("Listening · microphone off", systemImage: "mic.slash")
        }
        if voice.microphoneState == .interrupted {
            Text("Your microphone was interrupted. You can keep listening or turn it on again.")
                .font(.footnote).accessibilityIdentifier("shared.voice.microphoneInterrupted")
        }
    }

}
