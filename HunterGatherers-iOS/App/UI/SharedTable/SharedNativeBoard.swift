import HunterGatherersCore
import SwiftUI
import TundraRoomKit

/// Uses the original Apple asset catalog and the same clockwise tile/feature coordinates as the room.
struct SharedNativeBoard: View {
    @ObservedObject var model: SharedTablePresentation
    let room: TableRoom
    let game: TableProjection
    let skin: String
    let definitions: [String: TileDefinition]
    @Binding var focus: TablePoint?
    let onPin: (TablePoint) -> Void
    @State private var selected: TablePlacement?
    @State private var action: String?
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var zoom: CGFloat = 72
    @State private var inspected: TableTile?
    private let colors: [Color] = [CampStyle.gold, .pink, .mint, .cyan, .purple]
    private func words(_ en: String, _ ru: String) -> String { CampStyle.text(locale, en, ru) }
    private var canAct: Bool {
        model.connected && !model.busy && room.seat == game.current && game.phase != .finished
    }
    private var places: [TablePoint] {
        var seen = Set<TablePoint>()
        return game.legalPlacements.compactMap { seen.insert($0.point).inserted ? $0.point : nil }
    }
    private var extent: (x: Int, y: Int, width: Int, height: Int) {
        let coords = game.board.map(\.point) + places
        let minX = coords.map(\.x).min() ?? 0
        let minY = coords.map(\.y).min() ?? 0
        return (minX, minY, (coords.map(\.x).max() ?? 0) - minX + 1, (coords.map(\.y).max() ?? 0) - minY + 1)
    }

    var body: some View {
        GeometryReader { geo in
            if geo.size.width >= 720 && !typeSize.isAccessibilitySize {
                HStack(spacing: 0) {
                    board
                    Divider()
                    ScrollView { controls.padding(12) }.frame(width: min(345, geo.size.width * 0.36))
                }
            } else {
                VStack(spacing: 0) {
                    board.frame(height: min(geo.size.height * 0.55, max(130, geo.size.height * 0.43)))
                    Divider()
                    ScrollView { controls.padding(10) }
                }
            }
        }
        .onChange(of: room.gameRevision) { _, _ in
            selected = nil
            action = nil
        }
        .onChange(of: room.epoch) { _, _ in
            selected = nil
            action = nil
            inspected = nil
            focus = nil
        }
        .sheet(item: Binding(get: { inspected.map(TileSelection.init) }, set: { inspected = $0?.tile })) { item in
            VStack(spacing: 16) {
                image(item.tile.id).rotationEffect(.degrees(Double(item.tile.rotation) * 90)).frame(
                    width: 140, height: 140)
                Text(verbatim: words("Map square ", "Клетка поля ") + "(\(item.tile.x), \(-item.tile.y))")
                    .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if let clues = clues(for: item.tile) {
                    Text(verbatim: clues).font(.subheadline)
                }
                if let p = item.tile.occupant, game.players.indices.contains(p.player) {
                    Label {
                        Text(verbatim: game.players[p.player].name) + Text(" · ") + Text(role(p.role))
                    } icon: {
                        Image(systemName: symbol(p.role))
                    }
                }
                Button("Pin this square in chat") {
                    inspected = nil
                    onPin(item.tile.point)
                }
                Button("Done") { inspected = nil }
            }.padding().presentationDetents([.medium])
        }
    }

    private struct TileSelection: Identifiable {
        let tile: TableTile
        var id: TablePoint { tile.point }
        init(_ value: TableTile) { tile = value }
    }

    private var board: some View {
        ScrollViewReader { reader in
            let e = extent
            VStack(alignment: .leading, spacing: 0) {
                GeometryReader { geo in
                    ScrollView([.horizontal, .vertical]) {
                        ZStack(alignment: .topLeading) {
                            ForEach(game.board, id: \.point) { tile in
                                Button {
                                    inspected = tile
                                } label: {
                                    ZStack(alignment: .topLeading) {
                                        image(tile.id).rotationEffect(.degrees(Double(tile.rotation) * 90))
                                        if let o = tile.occupant {
                                            let anchor = rotate(o.anchor, tile.rotation)
                                            Image(systemName: symbol(o.role)).font(
                                                .system(size: zoom * 0.17, weight: .bold)
                                            )
                                            .foregroundStyle(CampStyle.night).padding(3).background(
                                                colors.indices.contains(o.player) ? colors[o.player] : .gray,
                                                in: Circle()
                                            )
                                            .position(x: zoom * anchor.x, y: zoom * anchor.y)
                                        }
                                        if tile.winterCamp == true {
                                            Image(systemName: "tent.2.fill").font(.caption2).foregroundStyle(
                                                .yellow
                                            ).padding(2)
                                        }
                                    }.frame(width: zoom - 1, height: zoom - 1)
                                }.buttonStyle(.plain)
                                    .accessibilityLabel(Text(verbatim: tileLabel(tile)))
                                    .id(tile.point).offset(
                                        x: CGFloat(tile.x - e.x) * zoom, y: CGFloat(tile.y - e.y) * zoom)
                            }
                            ForEach(Array(game.legalActions.enumerated()), id: \.element.id) { index, a in
                                if canAct, a.role != "pass", let x = a.x, let y = a.y, let anchor = a.anchor,
                                    let tile = game.board.first(where: { $0.x == x && $0.y == y })
                                {
                                    let position = rotate(anchor, tile.rotation)
                                    let offset = a.role == "hut" ? zoom * 0.11 : 0
                                    Button {
                                        action = a.id
                                    } label: {
                                        Text(verbatim: String(index + 1)).font(.caption2.weight(.bold))
                                            .foregroundStyle(action == a.id ? CampStyle.night : CampStyle.paper)
                                            .padding(3).background(
                                                action == a.id ? CampStyle.gold : CampStyle.raised, in: Circle())
                                    }.buttonStyle(.plain)
                                        .position(
                                            x: (CGFloat(x - e.x) + position.x) * zoom + offset,
                                            y: (CGFloat(y - e.y) + position.y) * zoom
                                        )
                                        .accessibilityLabel(Text(role(a.role)) + Text(verbatim: " (\(x), \(-y))"))
                                }
                            }
                            ForEach(canAct ? places : [], id: \.self) { p in
                                Button {
                                    select(p)
                                } label: {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 5).strokeBorder(
                                            selected?.point == p ? CampStyle.gold : CampStyle.muted, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                                        if let hand = game.hand, selected?.point == p {
                                            image(hand).rotationEffect(
                                                .degrees(Double(selected?.rotation ?? 0) * 90)
                                            ).opacity(0.82)
                                        } else {
                                            Image(systemName: "plus").foregroundStyle(CampStyle.muted)
                                        }
                                    }.frame(width: zoom - 2, height: zoom - 2)
                                }.buttonStyle(.plain).disabled(!canAct)
                                    .accessibilityLabel(
                                        Text("Choose square") + Text(verbatim: " (\(p.x), \(-p.y))")
                                    )
                                    .id(p).offset(x: CGFloat(p.x - e.x) * zoom, y: CGFloat(p.y - e.y) * zoom)
                            }
                        }.frame(
                            width: CGFloat(e.width) * zoom, height: CGFloat(e.height) * zoom,
                            alignment: .topLeading
                        )
                        .anchorPreference(key: TileLatticeBounds.self, value: .bounds) { $0 }
                        .padding(16).frame(minWidth: geo.size.width, minHeight: geo.size.height)
                    }
                    .backgroundPreferenceValue(TileLatticeBounds.self) { bounds in
                        GeometryReader { viewport in
                            let origin = bounds.map { viewport[$0].origin } ?? .zero
                            tileGrid(origin: origin)
                        }
                    }
                }
                HStack(spacing: 0) {
                    cameraButton("Zoom out", symbol: "minus") { zoom = max(44, zoom - 12) }
                        .disabled(zoom <= 44)
                    cameraButton("Zoom in", symbol: "plus") { zoom = min(136, zoom + 12) }
                        .disabled(zoom >= 136)
                    cameraButton("Last tile", symbol: "scope") {
                        reader.scrollTo(game.board.last?.point ?? .init(x: 0, y: 0), anchor: .center)
                    }
                }
                .background(CampStyle.surface, in: Capsule())
                .overlay { Capsule().strokeBorder(CampStyle.line).allowsHitTesting(false) }
                .padding(.horizontal, 8).padding(.vertical, 3)
            }
            .background(CampStyle.raised)
                .onChange(of: selected) { _, p in if let p { reader.scrollTo(p.point, anchor: .center) } }
                .onAppear {
                    reader.scrollTo(focus ?? game.board.last?.point ?? .init(x: 0, y: 0), anchor: .center)
                    focus = nil
                }
        }
    }

    private struct TileLatticeBounds: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
            if let next = nextValue() { value = next }
        }
    }

    private func tileGrid(origin: CGPoint) -> some View {
        Canvas { context, size in
            var lines = Path()
            let left = origin.x.truncatingRemainder(dividingBy: zoom)
            let top = origin.y.truncatingRemainder(dividingBy: zoom)
            for x in stride(from: left, through: size.width, by: zoom) {
                lines.move(to: .init(x: x, y: 0))
                lines.addLine(to: .init(x: x, y: size.height))
            }
            for y in stride(from: top, through: size.height, by: zoom) {
                lines.move(to: .init(x: 0, y: y))
                lines.addLine(to: .init(x: size.width, y: y))
            }
            context.stroke(lines, with: .color(CampStyle.line.opacity(0.55)), lineWidth: 0.7)
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }

    private func cameraButton(_ label: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(CampStyle.gold).accessibilityLabel(Text(label)).help(Text(label))
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            TablePanel {
                if game.phase == .finished {
                    Label("Final scores", systemImage: "trophy").font(.title2.weight(.medium))
                    ForEach(game.winners, id: \.self) { i in
                        if game.players.indices.contains(i) {
                            Label(game.players[i].name, systemImage: "trophy.fill").foregroundStyle(CampStyle.gold)
                        }
                    }
                } else if game.players.indices.contains(game.current) {
                    if room.seat == game.current {
                        Text(verbatim: words("Your turn", "Ваш ход")).font(.caption.weight(.semibold))
                            .foregroundStyle(CampStyle.muted)
                    } else {
                        Text("Waiting for the other clan.").font(.caption).foregroundStyle(CampStyle.muted)
                            .accessibilityIdentifier("shared.turn.waiting")
                    }
                    Text(verbatim: game.players[game.current].name)
                        .font(.system(.title2, design: .serif, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("shared.turn.name")
                    if game.phase == .place, let hand = game.hand {
                        HStack(spacing: 12) {
                            image(hand).rotationEffect(.degrees(Double(selected?.rotation ?? 0) * 90))
                                .frame(width: 56, height: 56)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: words("Land tile", "Тайл местности")).font(.headline)
                                Text(verbatim: words("Tiles left: ", "Осталось тайлов: ") + String(game.remaining))
                                    .font(.footnote).foregroundStyle(CampStyle.muted)
                            }
                        }
                        if canAct { placementControls }
                    }
                    if game.phase == .action, canAct { roleControls }
                }
            }
            TablePanel {
                Text("Clans at the table").font(.system(.title3, design: .serif, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                ForEach(game.players.indices, id: \.self) { i in
                    HStack {
                        Image(systemName: i == game.current && game.phase != .finished ? "chevron.right.circle.fill" : "circle.fill")
                            .font(.footnote).foregroundStyle(colors[i % colors.count]).accessibilityHidden(true)
                        Text(verbatim: game.players[i].name)
                        if game.players[i].camp != nil {
                            Image(systemName: "tent.2.fill").accessibilityLabel("Winter camp")
                        }
                        Spacer()
                        Text(verbatim: String(game.players[i].score)).font(.headline.monospacedDigit())
                            .foregroundStyle(CampStyle.gold)
                    }.accessibilityElement(children: .combine)
                }
                ForEach(Array(game.events.enumerated()), id: \.offset) { _, event in
                    ForEach(event.players, id: \.self) { seat in
                        if game.players.indices.contains(seat) {
                            Label(game.players[seat].name + " +" + String(event.points), systemImage: "sparkle")
                                .font(.footnote.weight(.semibold)).foregroundStyle(CampStyle.muted)
                        }
                    }
                }
            }
        }
        .foregroundStyle(CampStyle.paper)
    }

    private var placementControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose a highlighted square, then confirm.").font(.subheadline).foregroundStyle(CampStyle.muted)
            ViewThatFits(in: .horizontal) {
                HStack { nextSquare; rotateTile }
                VStack(alignment: .leading) { nextSquare; rotateTile }
            }
            Button {
                if let selected { model.play(.init(placement: selected)) }
            } label: { Label("Place tile", systemImage: "square.on.square").frame(maxWidth: .infinity) }
            .accessibilityIdentifier("shared.place").buttonStyle(CampButtonStyle(primary: true))
            .disabled(selected == nil)
        }
    }

    private var nextSquare: some View {
        Button {
            guard !places.isEmpty else { return }
            let i = selected.flatMap { places.firstIndex(of: $0.point) } ?? -1
            select(places[(i + 1) % places.count])
        } label: { Label("Next square", systemImage: "scope") }
        .accessibilityIdentifier("shared.next").buttonStyle(CampButtonStyle())
        .keyboardShortcut("n", modifiers: [.command, .shift])
    }
    private var rotateTile: some View {
        Button {
            guard let s = selected else { return }
            let options = game.legalPlacements.filter { $0.point == s.point }
            if let i = options.firstIndex(of: s) { selected = options[(i + 1) % options.count] }
        } label: { Label("Rotate", systemImage: "arrow.clockwise") }
        .buttonStyle(CampButtonStyle()).disabled(selected == nil)
        .keyboardShortcut("r", modifiers: [.command, .shift])
    }

    @ViewBuilder private var roleControls: some View {
        Text("Choose a role or pass.").font(.subheadline).foregroundStyle(CampStyle.muted)
        ForEach(Array(game.legalActions.enumerated()), id: \.element.id) { index, a in
            Button {
                action = a.id
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: symbol(a.role))
                    Text(role(a.role))
                    if a.anchor != nil { Text(verbatim: "· \(index + 1)").font(.caption) }
                    if a.role == "recall", let x = a.x, let y = a.y {
                        Text(verbatim: "(\(x), \(-y))").font(.caption)
                    }
                    Spacer()
                    if action == a.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(CampStyle.gold) }
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(CampStyle.raised, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(action == a.id ? CampStyle.gold : CampStyle.line) }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(action == a.id ? [.isSelected] : [])
            .accessibilityIdentifier("shared.action." + a.id)
        }
        Button {
            if let action { model.play(.init(action: action)) }
        } label: { Text("Confirm action").frame(maxWidth: .infinity) }
        .buttonStyle(CampButtonStyle(primary: true)).disabled(action == nil)
        .accessibilityIdentifier("shared.confirm")
    }

    private func clues(for tile: TableTile) -> String? {
        guard let definition = definitions[tile.id], let rotation = Rotation(rawValue: tile.rotation) else { return nil }
        return CampTablePresentation.tileClues(definition, rotation: rotation, locale: locale)
    }

    private func tileLabel(_ tile: TableTile) -> String {
        let terrain = definitions[tile.id].map { CampTablePresentation.landscape($0, locale: locale) }
            ?? words("Map square", "Клетка поля")
        var parts = [terrain + " (\(tile.x), \(-tile.y))"]
        if let clues = clues(for: tile) { parts.append(clues) }
        if let occupant = tile.occupant, game.players.indices.contains(occupant.player) {
            let occupantRole: String
            switch occupant.role {
            case "hut": occupantRole = words("hut", "хижина")
            case "fisher": occupantRole = words("fisher", "рыбак")
            case "hunter": occupantRole = words("hunter", "охотник")
            default: occupantRole = words("gatherer", "собиратель")
            }
            parts.append(game.players[occupant.player].name + " · " + occupantRole)
        }
        if tile.winterCamp == true { parts.append(words("Winter camp", "Зимовье")) }
        return parts.joined(separator: ". ")
    }

    private func select(_ p: TablePoint) {
        let possible = game.legalPlacements.filter { $0.point == p }
        selected = possible.first(where: { $0.rotation == selected?.rotation }) ?? possible.first
    }
    private func image(_ id: String) -> some View {
        let n: String
        if skin == "tundra" || (skin == "automatic" && room.mode == .tundra) {
            n = "TILES_TUNDRA/" + id
        } else {
            n = (TileSkin(rawValue: skin) ?? .raster).imageName(for: id, pixelSize: Double(zoom) * 3)
        }
        return Image(n).resizable().aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
    private func rotate(_ p: TableAnchor, _ r: Int) -> CGPoint {
        switch r {
        case 1: return CGPoint(x: 1 - p.y, y: p.x)
        case 2: return CGPoint(x: 1 - p.x, y: 1 - p.y)
        case 3: return CGPoint(x: p.y, y: 1 - p.x)
        default: return CGPoint(x: p.x, y: p.y)
        }
    }
    private func role(_ r: String) -> LocalizedStringKey {
        switch r {
        case "gatherer": return "Gatherer"
        case "hunter": return "Hunter"
        case "fisher": return "Fisher"
        case "hut": return "Hut"
        case "recall": return "Recall a clan member"
        default: return "Pass"
        }
    }
    private func symbol(_ r: String) -> String {
        switch r {
        case "hunter": return "pawprint.fill"
        case "fisher": return "fish.fill"
        case "hut": return "house.fill"
        case "recall": return "arrow.uturn.backward"
        case "pass": return "forward.end"
        default: return "leaf.fill"
        }
    }
}
