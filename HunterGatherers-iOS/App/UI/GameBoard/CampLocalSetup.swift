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
                VStack(alignment: .leading, spacing: wide ? 26 : 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(t("Pass & play", "За одним экраном"), systemImage: "person.2")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(CampStyle.gold)
                        Text(verbatim: t("Gather your clans", "Соберите кланы"))
                            .font(.system(.largeTitle, design: .serif, weight: .medium)).accessibilityAddTraits(.isHeader)
                        Text(verbatim: t("Choose your rules, then name the clans in turn order.",
                            "Выберите правила и назовите кланы в порядке хода."))
                            .foregroundStyle(CampStyle.muted)
                    }
                    let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 22))
                                      : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
                    layout {
                        VStack(alignment: .leading, spacing: 12) {
                            CampSectionTitle(title: t("Rules & tiles", "Правила и тайлы"), icon: "square.3.layers.3d")
                            CampRulesetCards(selection: $ruleset, compact: true)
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
                            .padding(12).background(CampStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                        }.frame(maxWidth: .infinity, alignment: .topLeading)
                        VStack(alignment: .leading, spacing: 12) {
                            CampSectionTitle(title: t("Your clans", "Ваши кланы"), icon: "person.2")
                            ForEach(players) { player in playerRow(player) }
                            if canAdd {
                                Button(action: add) { Label(t("Add a clan", "Добавить клан"), systemImage: "plus") }
                                    .buttonStyle(CampButtonStyle()).accessibilityIdentifier("local.add")
                            }
                        }.frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                .padding(wide ? 26 : 16).frame(maxWidth: 1050).frame(maxWidth: .infinity)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 12) {
                Label("\(players.count) / 5", systemImage: "person.2").foregroundStyle(CampStyle.muted).monospacedDigit()
                Spacer()
                Button { start(replace: false) } label: {
                    Label(t("Start game", "Начать партию"), systemImage: "play.fill")
                }.buttonStyle(CampButtonStyle(primary: true)).disabled(!canStart || starting)
                    .accessibilityIdentifier("local.start")
                    .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(.horizontal, 22).padding(.vertical, 10)
            .frame(maxWidth: 1050).frame(maxWidth: .infinity)
            .background(CampStyle.surface).overlay(alignment: .top) { Rectangle().fill(CampStyle.line).frame(height: 1) }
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

    private func playerRow(_ player: UI.GameBoard.PlayerConfig) -> some View {
        let name = Binding(get: { names[player.id] ?? displayName(player) }, set: { names[player.id] = $0 })
        return HStack(spacing: 9) {
            Menu {
                ForEach(availableColors(player.color), id: \.self) { color in
                    Button(CampStyle.colorName(color, locale: locale)) { changeColor(player.id, color) }
                }
            } label: {
                Circle().fill(player.color.tint).frame(width: 20, height: 20)
                    .overlay { Circle().strokeBorder(CampStyle.paper.opacity(0.65)) }
                    .frame(minWidth: 40, minHeight: 44)
            }.menuStyle(.button).buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: t("Clan color", "Цвет клана")))
                .accessibilityValue(Text(verbatim: CampStyle.colorName(player.color, locale: locale)))
            TextField(t("Clan name", "Название клана"), text: name)
                .textFieldStyle(.plain).font(.body.weight(.medium)).focused($focusedName, equals: player.id)
                .accessibilityLabel(Text(verbatim: t("Clan name", "Название клана")))
                .onSubmit { focusedName = nil }
            Menu {
                ForEach(UI.GameBoard.PlayerConfig.symbols, id: \.self) { symbol in
                    Button { changeSymbol(player.id, symbol) } label: {
                        Label(CampStyle.symbolName(symbol, locale: locale), systemImage: symbol)
                    }
                }
            } label: {
                Image(systemName: player.symbol).foregroundStyle(player.color.tint).frame(minWidth: 36, minHeight: 44)
            }.menuStyle(.button).buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: t("Clan emblem", "Знак клана")))
                .accessibilityValue(Text(verbatim: CampStyle.symbolName(player.symbol, locale: locale)))
            if canRemove {
                Button { remove(player.id) } label: { Image(systemName: "minus.circle").frame(minWidth: 34, minHeight: 44) }
                    .buttonStyle(.plain).foregroundStyle(CampStyle.muted)
                    .accessibilityLabel(Text(verbatim: t("Remove clan", "Убрать клан") + " " + name.wrappedValue))
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(CampStyle.raised, in: RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(focusedName == player.id ? CampStyle.gold : CampStyle.controlEdge) }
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
