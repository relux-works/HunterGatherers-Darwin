import Foundation
import HunterGatherersCore

/// Private launch switch for developers inspecting the original diagrams and event stream.
enum CampDeveloperTools {
    static var enabled: Bool {
        #if DEBUG
            ProcessInfo.processInfo.environment["TUNDRA_DEVELOPER_TOOLS"] == "1"
        #else
            false
        #endif
    }
}

/// Player-facing projection. Legal rotations always come from the same validator used by the game.
enum CampTablePresentation {
    struct Cell: Identifiable, Equatable {
        let coordinate: Coordinate
        let rotations: [Rotation]
        var id: Coordinate { coordinate }

    }

    static func nextCell(after current: Coordinate?, in cells: [Cell]) -> Cell? {
        guard !cells.isEmpty else { return nil }
        let index = current.flatMap { coordinate in cells.firstIndex { $0.coordinate == coordinate } } ?? -1
        return cells[(index + 1) % cells.count]
    }

    static func nextLegalCell(after current: Coordinate?, in cells: [Cell], rotation: Rotation) -> Cell? {
        let fitting = cells.filter { $0.rotations.contains(rotation) }
        return nextCell(after: current, in: fitting.isEmpty ? cells.filter { !$0.rotations.isEmpty } : fitting)
    }

    static func cells(for definition: TileDefinition?, on board: BoardSnapshot) -> [Cell] {
        frontier(for: definition, on: board).filter { !$0.rotations.isEmpty }
    }

    static func frontier(for definition: TileDefinition?, on board: BoardSnapshot) -> [Cell] {
        guard let definition else { return [] }
        let validator = PlacementValidator()
        let frontier = board.isEmpty ? [Coordinate(x: 0, y: 0)] : Array(board.openCoordinates)
        return frontier.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.map { coordinate in
            let rotations = Rotation.allCases.filter {
                validator.validate(definition: definition, at: coordinate, rotation: $0, on: board).isValid
            }
            return Cell(coordinate: coordinate, rotations: rotations)
        }
    }

    static let emblems = ["person.fill", "star.fill", "heart.fill", "leaf.fill", "bolt.fill"]

    static func emblem(_ saved: String?) -> String {
        guard let saved, emblems.contains(saved) else { return "person.fill" }
        return saved
    }

    static func name(_ color: PlayerColor, overrides: [PlayerColor: String], locale: Locale) -> String {
        if let value = overrides[color], !value.isEmpty, value != color.rawValue.capitalized { return value }
        switch color {
        case .yellow: return CampLanguage.text(locale, "Yellow", "Жёлтые")
        case .red: return CampLanguage.text(locale, "Red", "Красные")
        case .green: return CampLanguage.text(locale, "Green", "Зелёные")
        case .blue: return CampLanguage.text(locale, "Blue", "Синие")
        case .violet: return CampLanguage.text(locale, "Violet", "Фиолетовые")
        }
    }

    static func landscape(_ tile: TileDefinition, locale: Locale) -> String {
        func t(_ en: String, _ ru: String) -> String { CampLanguage.text(locale, en, ru) }
        switch tile.special {
        case .logboat: return t("Dugout canoe", "Долблёная лодка")
        case .huntingTrap: return t("Hunting trap", "Охотничья ловушка")
        case .shaman: return t("Shaman", "Шаман")
        case .wildfire: return t("Wildfire", "Пожар")
        case .pitTrap: return t("Pit trap", "Ловчая яма")
        case .raft: return t("Raft", "Плот")
        case .mushrooms: return t("Mushroom forest", "Грибной лес")
        case .none: break
        }
        if tile.connections.contains(where: { $0.assets.menhir }) { return t("Standing stone", "Менгир") }
        if tile.hasLake { return t("Lake shore", "Берег озера") }
        let edges = tile.edges.values
        if edges.contains(.river) && edges.contains(.forest) { return t("Forest river", "Лесная река") }
        if edges.contains(.river) { return t("River valley", "Речная долина") }
        if edges.contains(.forest) && edges.contains(.grass) { return t("Woodland edge", "Опушка леса") }
        return edges.contains(.forest) ? t("Forest", "Лес") : t("Open meadow", "Луг")
    }

    static func edges(_ tile: TileDefinition, rotation: Rotation, locale: Locale) -> String {
        let instance = TileInstance(definitionID: tile.id, coordinate: .init(x: 0, y: 0), rotation: rotation)
        let edges = instance.rotatedEdges(from: tile)
        let directions = [
            CampLanguage.text(locale, "Top", "Сверху"), CampLanguage.text(locale, "Right", "Справа"),
            CampLanguage.text(locale, "Bottom", "Снизу"), CampLanguage.text(locale, "Left", "Слева"),
        ]
        return zip(Direction.cardinals, directions).compactMap { direction, label -> String? in
            guard let terrain = edges[direction] else { return nil }
            let name: String
            switch terrain {
            case .grass: name = CampLanguage.text(locale, "meadow", "луг")
            case .forest: name = CampLanguage.text(locale, "forest", "лес")
            case .river: name = CampLanguage.text(locale, "river", "река")
            }
            return "\(label) — \(name)"
        }.joined(separator: ", ")
    }

    static func tileClues(_ tile: TileDefinition, rotation: Rotation, locale: Locale) -> String {
        let assets = tile.connections.map(\.assets)
        var clues = [edges(tile, rotation: rotation, locale: locale)]
        let animals = assets.flatMap(\.animals)
        for type in AnimalType.allCases {
            let count = animals.filter { $0 == type }.count
            guard count > 0 else { continue }
            let label: String
            switch type {
            case .mammoth: label = CampLanguage.text(locale, "Mammoth", "Мамонт")
            case .aurochs: label = CampLanguage.text(locale, "Aurochs", "Тур")
            case .deer: label = CampLanguage.text(locale, "Deer", "Олень")
            case .tiger: label = CampLanguage.text(locale, "Tiger", "Тигр")
            }
            clues.append("\(label) × \(count)")
        }
        let fish = assets.reduce(0) { $0 + $1.fish }
        if fish > 0 { clues.append(CampLanguage.text(locale, "Fish", "Рыба") + " × \(fish)") }
        return clues.joined(separator: ". ")
    }

    static func role(_ piece: Piece, terrain: FeatureType?, locale: Locale) -> String {
        switch piece {
        case .hut: return CampLanguage.text(locale, "Hut", "Хижина")
        case .tribeMember(.lying): return CampLanguage.text(locale, "Hunter", "Охотник")
        case .tribeMember(.standing):
            return terrain?.isRiver == true
                ? CampLanguage.text(locale, "Fisher", "Рыбак") : CampLanguage.text(locale, "Gatherer", "Собиратель")
        }
    }

    static func featureName(_ type: FeatureType, locale: Locale) -> String {
        switch type {
        case .riverSegment: return CampLanguage.text(locale, "River", "Река")
        case .riverSystem: return CampLanguage.text(locale, "Water system", "Речная система")
        case .grassland: return CampLanguage.text(locale, "Meadow", "Луг")
        case .forest: return CampLanguage.text(locale, "Forest", "Лес")
        case .lake: return CampLanguage.text(locale, "Lake", "Озеро")
        }
    }

    struct TurnAnnouncement {
        let label: String
        let value: String
    }

    static func turnAnnouncement(name: String, phase: GamePhase, locale: Locale) -> TurnAnnouncement {
        func t(_ en: String, _ ru: String) -> String { CampLanguage.text(locale, en, ru) }
        let step: String
        switch phase {
        case .setup: return .init(label: t("Table setup", "Подготовка стола"), value: t("Choose the clans", "Выберите кланы"))
        case .draft: step = t("Draw a tile", "Взять тайл")
        case .placement: step = t("Place a land tile", "Выложить тайл местности")
        case .immediateAction: step = t("Resolve the tile action", "Разыграть действие тайла")
        case .meepleAction: step = t("Choose a role or pass", "Выбрать роль или пропустить")
        case .scoring: step = t("Count points", "Подсчитать очки")
        case .endTurn: step = t("Finish the turn", "Завершить ход")
        case .finalScoring: return .init(label: t("Final scores", "Итоги партии"), value: t("Match finished", "Партия завершена"))
        }
        return .init(label: t("Clan turn", "Ход клана"), value: name + " · " + step)
    }

    struct HistoryRow: Identifiable {
        let id: UUID
        let date: Date
        let title: String
        let detail: String
        let symbol: String

        func accessibilityValue(locale: Locale) -> String {
            let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
            return detail.isEmpty ? time : detail + " · " + time
        }
    }

    /// Old journals contain free-form IDs and diagnostic dumps. Only known player events and parsed values leave this boundary.
    static func history(_ entry: GameLogEvent, names: [PlayerColor: String], locale: Locale) -> HistoryRow? {
        func t(_ en: String, _ ru: String) -> String { CampLanguage.text(locale, en, ru) }
        var players = entry.relatedPlayer.map { name($0, overrides: names, locale: locale) } ?? ""
        let title: String
        let symbol: String
        switch entry.category {
        case .system: return nil
        case .placement:
            symbol = "square.grid.2x2"
            title = t("Placed a land tile", "Выложен тайл местности")
        case .meeple:
            symbol = "person.fill"
            if entry.message.localizedCaseInsensitiveContains("returned") {
                title = t("Recalled a clan member", "Житель вернулся в клан")
            } else if entry.message.localizedCaseInsensitiveContains("hut") {
                title = t("Built a hut", "Построена хижина")
            } else {
                title = t("Sent a clan member", "На тайл отправлен житель")
            }
        case .scoring:
            symbol = "star.circle.fill"
            let words = entry.message.split(separator: " ")
            let signedDetail = entry.detail?.split(separator: " ").first.flatMap { Int($0) }
            if words.count >= 4, words[0] == "Scored", let points = Int(words[1]), words[2] == "on" {
                let tileFeature = FeatureType.allCases.first {
                    String(describing: $0) == words[3] || $0.rawValue == String(words[3])
                }
                let feature = tileFeature.map { featureName($0, locale: locale) } ?? t("Territory", "Территория")
                title = "\(feature) · +\(points)"
                if let detail = entry.detail, detail.hasPrefix("Winners: ") {
                    players = detail.dropFirst(9).split(separator: ",").compactMap {
                        PlayerColor(rawValue: $0.trimmingCharacters(in: .whitespaces)).map {
                            name($0, overrides: names, locale: locale)
                        }
                    }.joined(separator: ", ")
                }
            } else {
                let reason: String
                switch entry.message {
                case "Winter camp": reason = t("Winter camp", "Зимовье")
                case "Hunting Trap Bonus": reason = t("Hunting trap", "Охотничья ловушка")
                case "Logboat Bonus": reason = t("Dugout canoe", "Долблёная лодка")
                case "Undo reverted special tile bonus": reason = t("Bonus undone", "Отмена бонуса")
                default: reason = t("Score", "Очки")
                }
                title = signedDetail.map { "\(reason) · \($0 >= 0 ? "+" : "")\($0)" } ?? reason
            }
        }
        return HistoryRow(id: entry.id, date: entry.timestamp, title: title, detail: players, symbol: symbol)
    }
}
