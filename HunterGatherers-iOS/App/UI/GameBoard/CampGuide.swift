import SwiftUI

struct CampGuide: View {
    @Environment(\.locale) private var locale
    private func t(_ en: String, _ ru: String) -> String { CampStyle.text(locale, en, ru) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 9) {
                    CampMark().frame(width: 33)
                    Text(verbatim: t("Field guide", "Полевой справочник"))
                        .font(.system(.largeTitle, design: .serif, weight: .medium)).accessibilityAddTraits(.isHeader)
                    Text(verbatim: t("Build the valley one square at a time. When the land is complete, the clan with the most points wins.",
                        "Долина растёт с каждым новым тайлом. Когда земли будут освоены, победит клан с наибольшим числом очков."))
                        .foregroundStyle(CampStyle.muted)
                }
                chapter("square.on.square", t("Place a tile", "Положите тайл"),
                        t("Choose a marked square next to the board. Rotate the tile until forests, rivers and meadows meet along every shared edge, then confirm.",
                          "Выберите отмеченную клетку рядом с полем. Поверните тайл так, чтобы на каждом общем краю совпали леса, реки и луга, затем подтвердите ход."))
                chapter("person.crop.circle", t("Send a clan member", "Отправьте члена клана"),
                        t("Choose an available spot on the new tile, or pass. Gatherers work in forests, fishers on rivers and hunters in meadows. A hut claims a water system.",
                          "Выберите доступное место на новом тайле или пропустите действие. Собиратели осваивают леса, рыбаки — реки, охотники — луга. Хижина осваивает целую водную систему."))
                chapter("leaf", t("Score the landscape", "Получайте очки"),
                        t("A completed forest scores two points per tile and three per mushroom. A completed river scores one per tile plus its fish. Completing a forest with a menhir can grant a bonus tile.",
                          "Завершённый лес приносит два очка за тайл и три за гриб. Завершённая река — по очку за тайл и за рыбу. Завершение леса с менгиром может дать дополнительный тайл."))
                chapter("tent", t("At the end", "В конце партии"),
                        t("Hunters score animals in their meadows; huts score fish throughout their water systems. Tied majority clans each receive the full award. In Tundra Clans, your first hut also earns one point per occupied edge-neighbor when the game ends.",
                          "Охотники получают очки за животных на лугах, хижины — за рыбу во всей водной системе. При равном большинстве каждый клан получает все очки. В Tundra Clans первая хижина в конце игры также приносит по очку за соседний по стороне тайл."))
                chapter("globe", t("Play together", "Играйте вместе"),
                        t("Local game works offline on one device. At a shared table, the host creates a room, sends the invitation and starts when everyone joins. Web, Android and Apple players can sit at the same table.",
                          "Локальная партия работает без интернета на одном устройстве. За сетевым столом хозяин создаёт комнату, отправляет приглашение и начинает партию, когда все присоединятся. Вместе могут играть люди на вебе, Android и Apple."))
                chapter("archivebox", t("Keep your table", "Сохраните стол"),
                        t("Local moves are saved on this device. Choose Camp on the board, then Continue saved game when you return. Starting another local game asks before replacing it.",
                          "Ходы локальной партии сохраняются на этом устройстве. На поле выберите «Лагерь», а при возвращении — «Продолжить сохранённую партию». Перед заменой сохранения игра запросит подтверждение."))
                Text(verbatim: t("Game by Ivan Oparin and Alesia Cherniavskaia", "Авторы игры — Ivan Oparin и Alesia Cherniavskaia"))
                    .font(.footnote).foregroundStyle(CampStyle.muted)
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                   let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    Text(verbatim: t("Version \(version) · Build \(build)", "Версия \(version) · Сборка \(build)"))
                        .font(.footnote).foregroundStyle(CampStyle.muted)
                        .accessibilityIdentifier("camp.guide.version")
                }
            }
            .padding(22).frame(maxWidth: 690, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(CampStyle.night.ignoresSafeArea()).foregroundStyle(CampStyle.paper)
        .accessibilityIdentifier("camp.guide.content")
    }

    private func chapter(_ icon: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CampSectionTitle(title: title, icon: icon)
            Text(verbatim: detail).foregroundStyle(CampStyle.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct CampSettings: View {
    let state: UI.GameBoard.GameBoardState?
    @AppStorage("tundra.shared.language") private var language = "system"
    @Environment(\.locale) private var locale
    private func t(_ en: String, _ ru: String) -> String { CampStyle.text(locale, en, ru) }

    var body: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                CampSectionTitle(title: t("Settings", "Настройки"), icon: "slider.horizontal.3")
                Picker(t("Language", "Язык"), selection: $language) {
                    Text(verbatim: t("System", "Системный")).tag("system")
                    Text(verbatim: "English").tag("en")
                    Text(verbatim: "Русский").tag("ru")
                }.pickerStyle(.menu).accessibilityIdentifier("camp.language")
            }.padding(18)
            if let state { UI.GameBoard.BoardPreferencesView(state: state, catalog: state.databaseMode).padding(.horizontal, 18).padding(.bottom, 18) }
          }.frame(maxWidth: 700, alignment: .leading).frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(CampStyle.night.ignoresSafeArea()).foregroundStyle(CampStyle.paper)
        .tint(CampStyle.gold).preferredColorScheme(.dark)
    }
}

#if os(macOS)
struct CampBoardCommands {
    var nextCell: (() -> Void)? = nil
    var rotate: (() -> Void)? = nil
    var rotateLeft: (() -> Void)? = nil
    var confirm: (() -> Void)? = nil
    var zoomIn: (() -> Void)?
    var zoomOut: (() -> Void)?
    var resetCamera: (() -> Void)?
    var pan: ((MoveCommandDirection) -> Void)?
    var history: (() -> Void)? = nil
    var settings: (() -> Void)? = nil
}

private struct CampBoardCommandsKey: FocusedValueKey { typealias Value = CampBoardCommands }
private struct CampNewGameKey: FocusedValueKey { typealias Value = () -> Void }
extension FocusedValues {
    var campBoardCommands: CampBoardCommands? {
        get { self[CampBoardCommandsKey.self] }
        set { self[CampBoardCommandsKey.self] = newValue }
    }
    var campNewGame: (() -> Void)? {
        get { self[CampNewGameKey.self] }
        set { self[CampNewGameKey.self] = newValue }
    }
}

struct CampMacCommands: Commands {
    @FocusedValue(\.campNewGame) private var newGame
    @FocusedValue(\.campBoardCommands) private var board
    @Environment(\.openWindow) private var openWindow
    @AppStorage("macSidebarVisible") private var sidebarVisible = true
    @AppStorage("tundra.shared.language") private var language = "system"
    @Environment(\.locale) private var systemLocale
    private func t(_ en: String, _ ru: String) -> String {
        CampStyle.text(language == "system" ? systemLocale : Locale(identifier: language), en, ru)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(t("New local game", "Новая локальная партия")) { newGame?() }
                .keyboardShortcut("n").disabled(newGame == nil)
        }
        CommandMenu(t("Table", "Стол")) {
            Button(t("Next legal square", "Следующая доступная клетка")) { board?.nextCell?() }
                .keyboardShortcut(.rightArrow, modifiers: [.option, .command]).disabled(board?.nextCell == nil)
            Button(t("Rotate tile right", "Повернуть тайл вправо")) { board?.rotate?() }
                .keyboardShortcut("r", modifiers: [.option, .command]).disabled(board?.rotate == nil)
            Button(t("Rotate tile left", "Повернуть тайл влево")) { board?.rotateLeft?() }
                .keyboardShortcut("r", modifiers: [.shift, .option, .command]).disabled(board?.rotateLeft == nil)
            Button(t("Confirm placement", "Подтвердить размещение")) { board?.confirm?() }
                .keyboardShortcut(.return, modifiers: .command).disabled(board?.confirm == nil)
            Divider()
            Button(t("Game history", "История партии")) { board?.history?() }
                .keyboardShortcut("y").disabled(board?.history == nil)
            Button(t("Table settings", "Настройки стола")) { board?.settings?() }.disabled(board?.settings == nil)
        }
        CommandGroup(after: .sidebar) {
            Button(sidebarVisible ? t("Hide clans sidebar", "Скрыть панель кланов") : t("Show clans sidebar", "Показать панель кланов")) {
                sidebarVisible.toggle()
            }.keyboardShortcut("s", modifiers: [.command, .option]).disabled(board == nil)
            Divider()
            Button(t("Zoom in", "Приблизить")) { board?.zoomIn?() }
                .keyboardShortcut("+", modifiers: .command).disabled(board?.zoomIn == nil)
            Button(t("Zoom out", "Отдалить")) { board?.zoomOut?() }
                .keyboardShortcut("-", modifiers: .command).disabled(board?.zoomOut == nil)
            Button(t("Reset map view", "Вернуть исходный вид карты")) { board?.resetCamera?() }
                .keyboardShortcut("0", modifiers: .command).disabled(board?.resetCamera == nil)
            Menu(t("Pan map", "Переместиться по карте")) {
                Button(t("Up", "Вверх")) { board?.pan?(.up) }
                Button(t("Right", "Вправо")) { board?.pan?(.right) }
                Button(t("Down", "Вниз")) { board?.pan?(.down) }
                Button(t("Left", "Влево")) { board?.pan?(.left) }
            }.disabled(board?.pan == nil)
        }
        CommandGroup(replacing: .help) {
            Button(t("Tundra Clans field guide", "Полевой справочник Tundra Clans")) { openWindow(id: "camp.guide") }
                .keyboardShortcut("?", modifiers: .command)
        }
    }
}
#endif
