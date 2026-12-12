import SwiftUI
import TundraRoomKit

/// Uses the original Apple asset catalog and the same clockwise tile/feature coordinates as the room.
struct SharedNativeBoard: View {
    @ObservedObject var model: SharedTablePresentation
    let room: TableRoom
    let game: TableProjection
    let skin: String
    @Binding var focus: TablePoint?
    let onPin: (TablePoint) -> Void
    @State private var selected: TablePlacement?
    @State private var action: String?
    @State private var zoom: CGFloat = 66
    @State private var inspected: TableTile?
    private let colors: [Color] = [.orange, .red, .green, .blue, .purple]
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
            if geo.size.width > 720 {
                HStack(spacing: 0) {
                    board
                    Divider()
                    ScrollView { controls.padding() }.frame(width: min(300, geo.size.width * 0.32))
                }
            } else {
                VStack(spacing: 0) {
                    board.frame(height: max(160, geo.size.height * 0.52))
                    Divider()
                    ScrollView { controls.padding() }
                }
            }
        }
        .onChange(of: room.gameRevision) { _, _ in
            selected = nil
            action = nil
        }
        .sheet(item: Binding(get: { inspected.map(TileSelection.init) }, set: { inspected = $0?.tile })) { item in
            VStack(spacing: 16) {
                image(item.tile.id).rotationEffect(.degrees(Double(item.tile.rotation) * 90)).frame(
                    width: 140, height: 140)
                Text(verbatim: item.tile.id).font(.caption).textSelection(.enabled)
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
            ZStack(alignment: .bottomTrailing) {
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
                                            .foregroundStyle(.white).padding(3).background(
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
                                    .accessibilityLabel(Text("Tile") + Text(verbatim: " (\(tile.x), \(-tile.y))"))
                                    .id(tile.point).offset(
                                        x: CGFloat(tile.x - e.x) * zoom, y: CGFloat(tile.y - e.y) * zoom)
                            }
                            ForEach(Array(game.legalActions.enumerated()), id: \.element.id) { index, a in
                                if a.role != "pass", let x = a.x, let y = a.y, let anchor = a.anchor,
                                    let tile = game.board.first(where: { $0.x == x && $0.y == y })
                                {
                                    let position = rotate(anchor, tile.rotation)
                                    let offset = a.role == "hut" ? zoom * 0.11 : 0
                                    Button {
                                        action = a.id
                                    } label: {
                                        Text(verbatim: String(index + 1)).font(.caption2.weight(.bold))
                                            .foregroundStyle(.white)
                                            .padding(3).background(
                                                action == a.id ? Color.orange : Color.teal, in: Circle())
                                    }.buttonStyle(.plain)
                                        .position(
                                            x: (CGFloat(x - e.x) + position.x) * zoom + offset,
                                            y: (CGFloat(y - e.y) + position.y) * zoom
                                        )
                                        .accessibilityLabel(Text(role(a.role)) + Text(verbatim: " (\(x), \(-y))"))
                                }
                            }
                            ForEach(places, id: \.self) { p in
                                Button {
                                    select(p)
                                } label: {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 5).strokeBorder(
                                            .teal, style: StrokeStyle(lineWidth: 1.5, dash: [4]))
                                        if let hand = game.hand, selected?.point == p {
                                            image(hand).rotationEffect(
                                                .degrees(Double(selected?.rotation ?? 0) * 90)
                                            ).opacity(0.82)
                                        } else {
                                            Image(systemName: "plus").foregroundStyle(.teal)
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
                        .padding(16).frame(minWidth: geo.size.width, minHeight: geo.size.height)
                    }
                }
                HStack {
                    Button {
                        zoom = max(38, zoom - 12)
                    } label: {
                        Label("Zoom out", systemImage: "minus.magnifyingglass")
                    }
                    Button {
                        zoom = min(136, zoom + 12)
                    } label: {
                        Label("Zoom in", systemImage: "plus.magnifyingglass")
                    }
                    Button {
                        reader.scrollTo(game.board.last?.point ?? .init(x: 0, y: 0), anchor: .center)
                    } label: {
                        Label("Last tile", systemImage: "scope")
                    }
                }.labelStyle(.iconOnly).buttonStyle(.bordered).background(.regularMaterial, in: Capsule()).padding(
                    8)
            }.background(Color.teal.opacity(0.10))
                .onChange(of: selected) { _, p in if let p { reader.scrollTo(p.point, anchor: .center) } }
                .onAppear {
                    reader.scrollTo(focus ?? game.board.last?.point ?? .init(x: 0, y: 0), anchor: .center)
                    focus = nil
                }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if game.phase == .finished {
                Text("Final scores").font(.title2.bold())
                ForEach(game.winners, id: \.self) { i in
                    if game.players.indices.contains(i) {
                        Label(game.players[i].name, systemImage: "trophy.fill").foregroundStyle(.orange)
                    }
                }
            } else {
                Text(verbatim: game.players[game.current].name).font(.title2.bold()).accessibilityIdentifier(
                    "shared.turn.name")
                if room.seat != game.current {
                    Text("Waiting for the other clan.").foregroundStyle(.secondary).accessibilityIdentifier(
                        "shared.turn.waiting")
                }
                if game.phase == .place, let hand = game.hand {
                    HStack {
                        image(hand).rotationEffect(.degrees(Double(selected?.rotation ?? 0) * 90)).frame(
                            width: 58, height: 58)
                        Text("Choose a highlighted square, then confirm.").font(.subheadline)
                    }
                    if canAct {
                        HStack {
                            Button("Next square") {
                                guard !places.isEmpty else { return }
                                let i = selected.flatMap { places.firstIndex(of: $0.point) } ?? -1
                                select(places[(i + 1) % places.count])
                            }
                            .accessibilityIdentifier("shared.next")
                            Button("Rotate") {
                                guard let s = selected else { return }
                                let options = game.legalPlacements.filter { $0.point == s.point }
                                if let i = options.firstIndex(of: s) {
                                    selected = options[(i + 1) % options.count]
                                }
                            }.disabled(selected == nil)
                        }
                        Button("Place tile") { if let selected { model.play(.init(placement: selected)) } }
                            .accessibilityIdentifier("shared.place")
                            .buttonStyle(.borderedProminent).disabled(selected == nil)
                    }
                }
                if game.phase == .action, canAct {
                    Text("Choose a role or pass.").font(.subheadline)
                    ForEach(Array(game.legalActions.enumerated()), id: \.element.id) { index, a in
                        Button {
                            action = a.id
                        } label: {
                            HStack {
                                Image(systemName: symbol(a.role))
                                Text(role(a.role))
                                if a.anchor != nil { Text(verbatim: "· \(index+1)").font(.caption) }
                                if a.role == "recall", let x = a.x, let y = a.y {
                                    Text(verbatim: "(\(x), \(-y))").font(.caption)
                                }
                                Spacer()
                                if action == a.id { Image(systemName: "checkmark.circle.fill") }
                            }
                        }.buttonStyle(.bordered).accessibilityIdentifier("shared.action." + a.id)
                    }
                    Button("Confirm action") { if let action { model.play(.init(action: action)) } }.buttonStyle(
                        .borderedProminent
                    ).disabled(action == nil).accessibilityIdentifier("shared.confirm")
                }
                LabeledContent("Regular tiles remaining", value: String(game.remaining))
            }
            if !game.events.isEmpty {
                ForEach(Array(game.events.enumerated()), id: \.offset) { _, event in
                    ForEach(event.players, id: \.self) { seat in
                        if game.players.indices.contains(seat) {
                            Text(verbatim: game.players[seat].name + " +" + String(event.points))
                                .font(.footnote.weight(.semibold))
                        }
                    }
                }
            }
            Divider()
            ForEach(game.players.indices, id: \.self) { i in
                HStack {
                    Circle().fill(colors[i % colors.count]).frame(width: 10, height: 10)
                    Text(verbatim: game.players[i].name)
                    if game.players[i].camp != nil {
                        Image(systemName: "tent.2.fill").accessibilityLabel("Winter camp")
                    }
                    Spacer()
                    Text(verbatim: String(game.players[i].score)).font(.headline)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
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
