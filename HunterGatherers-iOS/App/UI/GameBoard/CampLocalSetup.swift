import SwiftUI
import HunterGatherersCore
import HunterGatherersGameLoop

struct CampLocalSetup: View {
    let players: [UI.GameBoard.PlayerConfig]
    let availableColors: (PlayerColor) -> [PlayerColor]
    let canRemove: Bool
    let canAdd: Bool
    let canStart: Bool
    let add: () -> Void
    let remove: (UUID) -> Void
    let changeColor: (UUID, PlayerColor) -> Void
    let changeSymbol: (UUID, String) -> Void
    let begin: @MainActor ([UI.GameBoard.PlayerConfig], GameRuleset, TileDatabaseMode, Bool) async throws -> Void

    @Binding var ruleset: String
    @Binding var ancientStyle: AncientTileStyle
    @State var edition: TileDatabaseMode
    @State private var names: [UUID: String] = [:]
    @State private var starting = false
    @State private var confirmReplace = false
    @State private var loadFailed = false
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focusedName: UUID?
    private func t(_ en: String, _ ru: String) -> String { CampStyle.text(locale, en, ru) }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 810 && !typeSize.isAccessibilitySize
            ScrollView {
                VStack(alignment: .leading, spacing: wide ? 20 : 16) {
                    intro(wide: wide, height: geo.size.height)
                    if wide {
                        HStack(alignment: .top, spacing: 24) { rules; clans }
                        startBar(inline: true)
                    } else {
                        clans
                        rules
                    }
                }
                .padding(wide ? 26 : 16).frame(maxWidth: 1050)
                .frame(maxWidth: .infinity, minHeight: wide ? min(geo.size.height, 780) : 0,
                       alignment: wide ? .center : .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !wide { startBar(inline: false) }
            }
        }
        .foregroundStyle(CampStyle.paper).background(CampStyle.night.ignoresSafeArea())
        .navigationTitle(t("Local game", "Локальная партия")).platformNavigationBarTitleDisplayMode(.inline)
        .confirmationDialog(t("Replace the saved game?", "Заменить сохранённую партию?"),
                            isPresented: $confirmReplace, titleVisibility: .visible) {
            Button(t("Start a new game", "Начать новую партию"), role: .destructive) { start(replace: true) }
            Button(t("Keep saved game", "Оставить сохранение"), role: .cancel) {}
        } message: { Text(verbatim: t("The current local table will be replaced.", "Новый стол займёт место прежней локальной партии.")) }
        .alert(t("Couldn’t open this table", "Не удалось открыть стол"), isPresented: $loadFailed) {
            Button(t("Done", "Готово")) {}
        } message: { Text(verbatim: t("Check the selected tile edition and try again. Your saved game is safe.",
            "Проверьте выбранное издание и попробуйте снова. Ваша партия сохранена.")) }
    }

    private func intro(wide: Bool, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: t("Gather your clans", "Соберите кланы"))
                .font(.system(wide ? .largeTitle : .title, design: .serif, weight: .medium)).accessibilityAddTraits(.isHeader)
            Text(verbatim: t("Name the clans in turn order and choose your rules.",
                             "Назовите кланы в порядке хода и выберите правила."))
                .font(.subheadline).foregroundStyle(CampStyle.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(wide ? 20 : 0)
        .frame(maxWidth: .infinity, minHeight: wide ? min(138, max(84, height * 0.21)) : 0, alignment: .leading)
        .background {
            if wide {
                GeometryReader { geo in
                    ZStack(alignment: .trailing) {
                        CampStyle.surface
                        CampPanorama().frame(width: geo.size.width * 0.43)
                            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.36)],
                                                 startPoint: .leading, endPoint: .trailing))
                    }.clipShape(RoundedRectangle(cornerRadius: 13))
                }
            }
        }
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: 9) {
            CampSectionTitle(title: t("Rules & tiles", "Правила и тайлы"), icon: "square.3.layers.3d")
            CampRulesetCards(selection: $ruleset, compact: true)
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(verbatim: t("Tile edition", "Издание тайлов")).font(.subheadline)
                    Spacer(minLength: 4)
                    if ruleset == GameRuleset.classic.rawValue {
                        Picker(t("Tile edition", "Издание тайлов"), selection: $edition) {
                            Text(verbatim: t("New Horizons · 97", "Новые горизонты · 97")).tag(TileDatabaseMode.new)
                            Text(verbatim: t("Ancient Trails · 95", "Древние тропы · 95")).tag(TileDatabaseMode.legacy)
                        }.labelsHidden().pickerStyle(.menu).accessibilityIdentifier("local.edition")
                    } else {
                        Text(verbatim: t("New Horizons · 97", "Новые горизонты · 97"))
                            .foregroundStyle(CampStyle.muted).accessibilityIdentifier("local.tundra.edition")
                    }
                }
                if ruleset == GameRuleset.classic.rawValue, edition == .legacy {
                    HStack {
                        Text(verbatim: t("Tile artwork", "Оформление тайлов")).font(.subheadline)
                        Spacer(minLength: 4)
                        CampAncientStylePicker(style: $ancientStyle, identifier: "local.ancient.art")
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(CampStyle.surface, in: RoundedRectangle(cornerRadius: 9))
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var clans: some View {
        VStack(alignment: .leading, spacing: 9) {
            let heading = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
            heading {
                CampSectionTitle(title: t("Your clans", "Ваши кланы"), icon: "person.2")
                if canAdd {
                    Button(action: add) { Label(t("Add a clan", "Добавить клан"), systemImage: "plus") }
                        .buttonStyle(CampButtonStyle()).accessibilityIdentifier("local.add")
                }
            }
            ForEach(Array(players.enumerated()), id: \.element.id) { index, clan in
                playerRow(clan, index: index)
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func startBar(inline: Bool) -> some View {
        let count = players.count
        let summary = t("\(count) clans", count == 5 ? "\(count) кланов" : "\(count) клана")
        return HStack(spacing: 12) {
            Label(summary, systemImage: "person.2").foregroundStyle(CampStyle.muted).monospacedDigit()
            Spacer(minLength: 4)
            Button { start(replace: false) } label: {
                Label(t("Start game", "Начать партию"), systemImage: "play.fill")
            }.buttonStyle(CampButtonStyle(primary: true)).disabled(!canStart || starting)
                .accessibilityIdentifier("local.start").keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, inline ? 16 : 20).padding(.vertical, inline ? 12 : 8)
        .background(CampStyle.surface, in: RoundedRectangle(cornerRadius: inline ? 11 : 0))
        .overlay(alignment: .top) { if !inline { Rectangle().fill(CampStyle.line).frame(height: 1) } }
    }

    private func playerRow(_ player: UI.GameBoard.PlayerConfig, index: Int) -> some View {
        let name = Binding(get: { names[player.id] ?? displayName(player) }, set: { names[player.id] = $0 })
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    nameField(name, id: player.id, index: index)
                    HStack { colorMenu(player); emblemMenu(player); removeButton(player, name: name.wrappedValue) }
                }
            } else {
                HStack(spacing: 6) {
                    colorMenu(player)
                    nameField(name, id: player.id, index: index)
                    emblemMenu(player)
                    removeButton(player, name: name.wrappedValue)
                }
            }
        }
        .padding(6).background(CampStyle.surface, in: RoundedRectangle(cornerRadius: 11))
    }

    private func nameField(_ name: Binding<String>, id: UUID, index: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "pencil").font(.caption).foregroundStyle(CampStyle.muted).accessibilityHidden(true)
            TextField(t("Clan name", "Название клана"), text: name)
                .textFieldStyle(.plain).font(.body.weight(.medium)).focused($focusedName, equals: id)
                .accessibilityLabel(Text(verbatim: t("Clan name", "Название клана")))
                .accessibilityIdentifier("local.clan.\(index)")
                .onSubmit { focusedName = nil }
        }
        .padding(.horizontal, 9).frame(minHeight: 44)
        .background(CampStyle.night, in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(focusedName == id ? CampStyle.gold : CampStyle.controlEdge,
                                                                lineWidth: focusedName == id ? 2 : 1).allowsHitTesting(false) }
    }

    private func colorMenu(_ player: UI.GameBoard.PlayerConfig) -> some View {
        Menu {
            ForEach(availableColors(player.color), id: \.self) { color in
                Button(CampStyle.colorName(color, locale: locale)) { changeColor(player.id, color) }
            }
        } label: {
            menuToken { Circle().fill(player.color.tint).frame(width: 17, height: 17)
                .overlay { Circle().strokeBorder(CampStyle.paper.opacity(0.65)) } }
        }.menuStyle(.button).buttonStyle(.plain)
            .help(t("Choose clan color", "Выберите цвет клана"))
            .accessibilityLabel(Text(verbatim: t("Clan color", "Цвет клана")))
            .accessibilityValue(Text(verbatim: CampStyle.colorName(player.color, locale: locale)))
    }

    private func emblemMenu(_ player: UI.GameBoard.PlayerConfig) -> some View {
        Menu {
            ForEach(UI.GameBoard.PlayerConfig.symbols, id: \.self) { symbol in
                Button { changeSymbol(player.id, symbol) } label: {
                    Label(CampStyle.symbolName(symbol, locale: locale), systemImage: symbol)
                }
            }
        } label: {
            menuToken { Image(systemName: player.symbol).foregroundStyle(player.color.tint) }
        }.menuStyle(.button).buttonStyle(.plain)
            .help(t("Choose clan emblem", "Выберите знак клана"))
            .accessibilityLabel(Text(verbatim: t("Clan emblem", "Знак клана")))
            .accessibilityValue(Text(verbatim: CampStyle.symbolName(player.symbol, locale: locale)))
    }

    private func menuToken<Content: View>(@ViewBuilder symbol: () -> Content) -> some View {
        HStack(spacing: 4) {
            symbol()
            Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(CampStyle.muted)
        }
        .padding(.horizontal, 6).frame(minWidth: 44, minHeight: 44)
        .background(CampStyle.raised, in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(CampStyle.controlEdge) }
    }

    @ViewBuilder private func removeButton(_ player: UI.GameBoard.PlayerConfig, name: String) -> some View {
        if canRemove {
            Button { remove(player.id) } label: { Image(systemName: "minus.circle").frame(minWidth: 44, minHeight: 44) }
                .buttonStyle(.plain).foregroundStyle(CampStyle.muted)
                .accessibilityLabel(Text(verbatim: t("Remove clan", "Убрать клан") + " " + name))
        }
    }

    private func displayName(_ player: UI.GameBoard.PlayerConfig) -> String {
        guard player.name == player.color.defaultName else { return player.name }
        switch player.color {
        case .yellow: return t("Cedar", "Кедр")
        case .red: return t("Ember", "Искра")
        case .blue: return t("River", "Река")
        case .green: return t("Willow", "Ива")
        case .violet: return t("Twilight", "Сумерки")
        }
    }

    private func start(replace: Bool) {
        guard !starting, canStart else { return }
        focusedName = nil
        let configs = players.map { original in
            var clan = original
            let name = (names[original.id] ?? displayName(original)).trimmingCharacters(in: .whitespacesAndNewlines)
            clan.name = name.isEmpty ? CampStyle.colorName(original.color, locale: locale) : name
            return clan
        }
        let rules = GameRuleset(rawValue: ruleset) ?? .tundra
        let chosenEdition = rules == .classic ? edition : .new
        let beginTable = begin
        starting = true
        Task { @MainActor in
            defer { starting = false }
            do { try await beginTable(configs, rules, chosenEdition, replace) }
            catch CampSaveError.existingTable { confirmReplace = true }
            catch { loadFailed = true }
        }
    }
}

extension CampStyle {
    static func colorName(_ color: PlayerColor, locale: Locale) -> String {
        switch color {
        case .yellow: text(locale, "Yellow", "Жёлтый")
        case .red: text(locale, "Red", "Красный")
        case .green: text(locale, "Green", "Зелёный")
        case .blue: text(locale, "Blue", "Синий")
        case .violet: text(locale, "Violet", "Фиолетовый")
        }
    }

    static func symbolName(_ symbol: String, locale: Locale) -> String {
        switch symbol {
        case "star.fill": text(locale, "Star", "Звезда")
        case "heart.fill": text(locale, "Heart", "Сердце")
        case "leaf.fill": text(locale, "Leaf", "Лист")
        case "bolt.fill": text(locale, "Lightning", "Молния")
        default: text(locale, "Person", "Человек")
        }
    }
}
