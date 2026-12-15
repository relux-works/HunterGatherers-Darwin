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
    @State private var draft = TablePlacementDraft()
    @State private var dragSource = UUID()
    @State private var carriedTile: SharedHandDrag?
    @GestureState private var pointer: CGPoint?
    @State private var viewportFrame: CGRect = .zero
    @State private var latticeFrame: CGRect = .zero
    @State private var mapMargins = SharedMapMargins()
    @State private var framing = NativeFraming(context: nil, anchor: nil)
    @State private var hovered: TablePoint?
    @AppStorage("autoZoomEnabled") private var autoRoleZoom = true
    @State private var selectedRole: String?
    @State private var activeOnScreen = true
    @State private var framedTurn: TableMoveContext?
    @State private var initialFraming = false
    @State private var preferredSide: CampPlacementAnchor.Side?
    @State private var cameraReturn = SharedCameraRecall()
    @State private var placementReference: PlacementReference?

    private struct PlacementReference {
        let point: TablePoint
        let tile: CGRect
        let controls: CampPlacementAnchor.Placement
    }

    @State private var hoveredRole: String?
    @AccessibilityFocusState private var focusedSpot: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fixedExtent: SharedMapExtent?
    @State private var stageSize: CGSize = .zero
    @State private var action: String?
    @State private var sitePicker = CampSiteChoices<TableMoveContext>()
    @Environment(\.locale) private var locale
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var zoom: CGFloat = 86
    @State private var inspected: TableTile?
    @State private var showingClans = false
    @ScaledMetric(relativeTo: .body) private var trayLineHeight: CGFloat = 22
    private let colors: [Color] = [CampStyle.gold, .pink, .mint, .cyan, .purple]
    private func words(_ en: String, _ ru: String) -> String { CampStyle.text(locale, en, ru) }
    private var ownsTurn: Bool { model.connected && room.seat == game.current && game.phase != .finished }
    private var canAct: Bool { ownsTurn && !model.busy }
    private var places: [TablePoint] {
        var seen = Set<TablePoint>()
        return game.legalPlacements.compactMap { seen.insert($0.point).inserted ? $0.point : nil }
    }
    private var turn: TableMoveContext { TableMoveContext(room) }
    private var frontier: [TablePoint] { TablePlacementDraft.frontier(game.board) }
    private var extent: SharedMapExtent {
        fixedExtent ?? SharedMapExtent(points: game.board.map(\.point) + frontier)
    }

    var body: some View {
        GeometryReader { geo in
            if game.phase == .finished {
                CampFinishedTable(size: geo.size) { board } results: { finalResults }
            } else {
                activeTable(in: geo.size)
            }
        }
        .overlay {
            GeometryReader { geo in
                if let pointer, let carriedTile, carriedTile.source == dragSource, live(carriedTile.context) {
                    let frame = geo.frame(in: .global)
                    image(carriedTile.hand, side: min(zoom, 106))
                        .rotationEffect(.degrees(Double(carriedTile.rotation) * 90))
                        .frame(width: min(zoom, 106), height: min(zoom, 106)).opacity(0.82)
                        .position(x: pointer.x - frame.minX, y: pointer.y - frame.minY)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        .onChange(of: pointer != nil) { _, active in
            if !active { carriedTile = nil; hovered = nil }
        }
        .onDisappear { carriedTile = nil; hovered = nil; dragSource = UUID() }
        .onGeometryChange(for: CGSize.self) {
            $0.size
        } action: {
            stageSize = $0
        }
        .onChange(of: room.gameRevision) { _, _ in
            if game.phase == .finished { showingClans = false }
            clearDraft()
            action = nil
            selectedRole = nil
            dragSource = UUID()
            if game.phase != .action { fixedExtent = nil }
        }
        .onChange(of: autoRoleZoom) { _, enabled in
            if !enabled { cancelAutomaticCamera() }
        }
        .onChange(of: selectedRole) { _, _ in sitePicker.cancel() }
        .onChange(of: room.tableId) { _, _ in
            showingClans = false
            mapMargins = SharedMapMargins()
            clearDraft()
            dragSource = UUID()
            cancelAutomaticCamera()
            initialFraming = false
            framedTurn = nil
            preferredSide = nil
        }
        .onChange(of: room.epoch) { _, _ in
            showingClans = false
            mapMargins = SharedMapMargins()
            cancelAutomaticCamera()
            framedTurn = nil
            preferredSide = nil
            clearDraft()
            action = nil
            selectedRole = nil
            dragSource = UUID()
            if game.phase != .action { fixedExtent = nil }
            inspected = nil
            fixedExtent = nil
            focus = nil
        }
        .onChange(of: model.connected) { _, available in
            if !available {
                clearDraft()
                action = nil
                dragSource = UUID()
                fixedExtent = nil
            }
        }
        .sheet(item: Binding(get: { inspected.map(TileSelection.init) }, set: { inspected = $0?.tile })) { item in
            VStack(spacing: 16) {
                image(item.tile.id, side: 140).rotationEffect(.degrees(Double(item.tile.rotation) * 90)).frame(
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
                        roleGlyph(p.role).frame(width: 20, height: 20)
                    }
                }
                Button("Pin this square in chat") {
                    inspected = nil
                    onPin(item.tile.point)
                }
                Button("Done") { inspected = nil }
            }.padding().presentationDetents([.medium])
        }
        .sheet(isPresented: $showingClans) {
            NavigationStack {
                ScrollView { standingsRows(details: true).padding(18) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(CampStyle.paper).background(CampStyle.night)
                    .navigationTitle(Text("Clans at the table"))
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showingClans = false }.accessibilityIdentifier("shared.clans.done")
                        }
                    }
            }.presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder private func activeTable(in size: CGSize) -> some View {
        #if os(iOS)
        if size.width >= 560, size.height < 440, size.width > size.height {
            let rail = min(320, max(218, size.width * 0.39))
            HStack(spacing: 0) {
                map(showClans: true)
                Divider()
                ScrollView { compactTurn(in: CGSize(width: rail, height: size.height)) }
                    .frame(width: rail).background(CampStyle.surface)
            }
        } else if size.width < 720 || typeSize.isAccessibilitySize {
            let height = SharedPhoneTableLayout.trayHeight(in: size, line: trayLineHeight, accessibility: typeSize.isAccessibilitySize)
            VStack(spacing: 0) {
                map(showClans: true)
                Divider()
                ViewThatFits(in: .vertical) {
                    compactTurn(in: size).fixedSize(horizontal: false, vertical: true)
                    ScrollView { compactTurn(in: size) }.scrollBounceBehavior(.basedOnSize)
                }.frame(height: height, alignment: .topLeading).background(CampStyle.surface)
            }
        } else { desktopTable(in: size) }
        #else
        desktopTable(in: size)
        #endif
    }

    @ViewBuilder private func desktopTable(in size: CGSize) -> some View {
        if size.width >= 720 && !typeSize.isAccessibilitySize {
            HStack(spacing: 0) {
                board
                Divider()
                ScrollView { controls.padding(12) }.frame(width: min(345, size.width * 0.36))
            }
        } else {
            VStack(spacing: 0) {
                board.frame(height: min(size.height * 0.55, max(130, size.height * 0.43)))
                Divider()
                ScrollView { controls.padding(10) }
            }
        }
    }

    private struct TileSelection: Identifiable {
        let tile: TableTile
        var id: TablePoint { tile.point }
        init(_ value: TableTile) { tile = value }
    }

    private var board: some View { map(showClans: false) }

    private func map(showClans: Bool) -> some View {
        ScrollViewReader { reader in
            let e = extent
            let fittingCells = Set(game.legalPlacements.map(\.point))
            VStack(alignment: .leading, spacing: 0) {
                GeometryReader { geo in
                    let viewport = CGRect(origin: .zero, size: geo.size)
                    let global = geo.frame(in: .global)
                    let lattice = latticeFrame.offsetBy(dx: -global.minX, dy: -global.minY)
                    ZStack(alignment: .topLeading) {
                        tileGrid(origin: lattice.origin)
                        ScrollView([.horizontal, .vertical]) {
                            SharedLattice(extent: e, side: zoom) {
                                ForEach(game.board, id: \.point) { tile in
                                    Button {
                                        inspected = tile
                                    } label: {
                                        ZStack(alignment: .topLeading) {
                                            SharedTileArrival(
                                                recent: tile.point == game.board.last?.point,
                                                reduceMotion: reduceMotion
                                            ) {
                                                image(tile.id, side: zoom - 1).rotationEffect(.degrees(Double(tile.rotation) * 90))
                                            }
                                            if tile.winterCamp == true {
                                                if let def = definitions[tile.id], let overlay = tableArt.campOverlay(for: def) {
                                                    overlay.resizable().scaledToFit().accessibilityHidden(true)
                                                } else {
                                                    Image(systemName: "tent.2.fill").font(.caption2).foregroundStyle(.yellow).padding(2)
                                                }
                                            }
                                            if let occupant = tile.occupant { occupantMarker(occupant, on: tile) }
                                        }.frame(width: zoom - 1, height: zoom - 1)
                                    }.buttonStyle(.plain)
                                        .accessibilityLabel(Text(verbatim: tileLabel(tile)))
                                        .accessibilityIdentifier("shared.occupied.\(tile.x).\(tile.y)")
                                        .id(tile.point).layoutValue(key: SharedCellPoint.self, value: tile.point)
                                }
                                ForEach(ownsTurn && game.phase == .place ? frontier : [], id: \.self) { p in
                                    openCell(p, couldFit: fittingCells.contains(p)).disabled(!canAct)
                                        .id(p).layoutValue(key: SharedCellPoint.self, value: p)
                                }
                            }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { latticeFrame = $0 }
                            .padding(EdgeInsets(top: mapMargins.top, leading: mapMargins.leading,
                                                bottom: mapMargins.bottom, trailing: mapMargins.trailing))
                            .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                        }
                        .defaultScrollAnchor(framing.context == turn ? framing.anchor : nil)
                        .id(framing.id)
                        .accessibilityIdentifier("shared.canvas")
                        // Controls are ordinary sibling views. Native scroll views do not own
                        // their accessibility tree, hit testing, or position on the viewport.
                        if !lattice.isEmpty {
                            mapOverlays(in: viewport, lattice: lattice)
                        }
                    }
                    .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { viewportFrame = $0 }
                }
                HStack(spacing: 4) {
                    HStack(spacing: 0) {
                        cameraButton("Zoom out", symbol: "minus") { manualZoom(max(44, zoom / 1.25)) }
                            .disabled(zoom <= 44)
                        cameraButton("Zoom in", symbol: "plus") { manualZoom(min(285, zoom * 1.25)) }
                            .disabled(zoom >= 285)
                        cameraButton("Last tile", symbol: "scope") {
                            cancelAutomaticCamera()
                            reader.scrollTo(game.board.last?.point ?? .init(x: 0, y: 0), anchor: .center)
                        }
                    }
                    .background(CampStyle.surface, in: Capsule())
                    .overlay { Capsule().strokeBorder(CampStyle.line).allowsHitTesting(false) }
                    if showClans {
                        Spacer(minLength: 0)
                        Button { showingClans = true } label: {
                            ViewThatFits(in: .horizontal) {
                                Label(words("Clans & scores", "Кланы и очки"), systemImage: "person.2")
                                    .fixedSize(horizontal: true, vertical: false)
                                Image(systemName: "person.2")
                            }.font(.callout.weight(.semibold)).padding(.horizontal, 10)
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(CampStyle.gold)
                            .accessibilityLabel(words("Clans and scores", "Кланы и очки"))
                            .accessibilityIdentifier("shared.clans.open")
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
            }
            .background(CampStyle.raised)
            .onChange(of: focus) { _, p in
                if let p {
                    reader.scrollTo(p, anchor: .center)
                    focus = nil
                }
            }
            .onAppear {
                reader.scrollTo(focus ?? game.board.last?.point ?? .init(x: 0, y: 0), anchor: .center)
                focus = nil
            }
        }
    }

    private func cancelAutomaticCamera() {
        cameraReturn.cancel()
        placementReference = nil
        framing.anchor = nil
    }

    private func manualZoom(_ value: CGFloat) {
        cancelAutomaticCamera()
        zoom = value
    }

    private struct SharedCellPoint: LayoutValueKey {
        static let defaultValue: TablePoint? = nil
    }

    /// The ScrollViewReader and the accessibility tree must observe the cell at its real
    /// location, including after a large role zoom. Only occupied and playable cells exist.
    private struct SharedLattice: Layout {
        let extent: SharedMapExtent
        let side: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
            CGSize(width: CGFloat(extent.width) * side, height: CGFloat(extent.height) * side)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
            let square = ProposedViewSize(width: side - 1, height: side - 1)
            for cell in subviews {
                guard let p = cell[SharedCellPoint.self] else { continue }
                cell.place(at: CGPoint(x: bounds.minX + CGFloat(p.x - extent.x) * side,
                                       y: bounds.minY + CGFloat(p.y - extent.y) * side),
                           anchor: .topLeading, proposal: square)
            }
        }
    }

    private struct NativeFraming {
        let id = UUID()
        let context: TableMoveContext?
        var anchor: UnitPoint?
    }

    /// The new native scrolling surface starts with this scale, document and anchor
    /// together. A user's subsequent pan remains native and retains the same identity.
    private func frameCamera(on point: TablePoint, tile: CGRect, in viewport: CGRect) {
        let margins = mapMargins.allowing(tile, point: point, extent: extent, in: viewport)
        let anchor = margins.documentAnchor(for: tile, point: point, extent: extent, viewport: viewport)
        mapMargins = margins
        zoom = tile.width
        framing = NativeFraming(context: turn, anchor: UnitPoint(x: anchor.x, y: anchor.y))
    }

    private struct MapUpdate: Equatable {
        let viewport: CGRect
        let lattice: CGRect
        let turn: TableMoveContext
        let target: TablePoint?
        let canAct: Bool
    }

    private var activePoint: TablePoint? { game.phase == .action ? game.board.last?.point : draft.point }

    private func tileRect(_ p: TablePoint, lattice: CGRect) -> CGRect {
        let e = extent
        return CGRect(
            x: lattice.minX + CGFloat(p.x - e.x) * zoom, y: lattice.minY + CGFloat(p.y - e.y) * zoom, width: zoom,
            height: zoom)
    }

    private func controlsPlacement(for point: TablePoint, viewport: CGRect, lattice: CGRect)
        -> CampPlacementAnchor.Placement
    {
        let occupied = game.board.filter { $0.point != point }.map { tileRect($0.point, lattice: lattice) }
        let tile = tileRect(point, lattice: lattice)
        let size = CampPlacementTools.size
        let bounds = game.phase == .action ? roleBounds(in: viewport) : viewport
        let placement = CampPlacementAnchor.placement(tile: tile, in: bounds, controlSize: size,
            avoiding: occupied, preferred: game.phase == .action ? preferredSide : nil)
        guard game.phase == .place else { return placement }
        let targets = frontier.filter { $0 != point }.map {
            let square = tileRect($0, lattice: lattice)
            return CGPoint(x: square.midX, y: square.midY)
        }
        let horizontal = placement.side == .above || placement.side == .below
        let center = SharedDropGrid.uncover(placement.center, horizontally: horizontal, tile: tile,
                                            viewport: viewport, size: size, targets: targets)
        return .init(center: center, side: placement.side)
    }

    private func mapOverlays(in viewport: CGRect, lattice: CGRect) -> some View {
        let update = MapUpdate(viewport: viewport, lattice: lattice, turn: turn, target: activePoint, canAct: canAct)
        return ZStack(alignment: .topLeading) {
            if canAct, game.phase == .action { roleLayer(viewport: viewport, lattice: lattice) }
            nearbyTools(in: viewport, lattice: lattice)
                .opacity(carrying ? 0 : 1)
                .allowsHitTesting(!carrying)
                .accessibilityHidden(carrying)
        }
        .frame(width: viewport.width, height: viewport.height, alignment: .topLeading).clipped()
        .onChange(of: update, initial: true) { _, snapshot in updateCamera(snapshot) }
    }

    private func updateCamera(_ view: MapUpdate) {
        guard view.viewport.width > 0, view.viewport.height > 0 else { return }
        let shown =
            view.target.map { view.viewport.insetBy(dx: 2, dy: 2).contains(tileRect($0, lattice: view.lattice)) }
            ?? true
        if shown != activeOnScreen { activeOnScreen = shown }
        if !initialFraming {
            initialFraming = true
            let initial = min(130, max(74, min(view.viewport.width, view.viewport.height) / 3.2))
            if abs(zoom - initial) > 0.1 {
                zoom = initial
                return
            }
        }
        if let previousScale = cameraReturn.restoreIfNeeded(context: turn, phase: game.phase, enabled: autoRoleZoom) {
            placementReference = nil
            // Preserve the landscape the player is looking at, including any manual map pan during the role step.
            if abs(zoom - previousScale) > 0.1,
                let visible = game.board.min(by: {
                    centerDistance($0.point, in: view) < centerDistance($1.point, in: view)
                })
            {
                let rect = tileRect(visible.point, lattice: view.lattice)
                let anchor = scrollAnchor(
                    center: CGPoint(x: rect.midX, y: rect.midY), tileSide: zoom, viewport: view.viewport)
                let restored = CGRect(x: view.viewport.minX + (view.viewport.width - previousScale) * anchor.x,
                                      y: view.viewport.minY + (view.viewport.height - previousScale) * anchor.y,
                                      width: previousScale, height: previousScale)
                frameCamera(on: visible.point, tile: restored, in: view.viewport)
            }
            return
        }
        guard game.phase == .action, view.canAct, framedTurn != turn, let point = game.board.last?.point else {
            return
        }
        framedTurn = turn
        guard autoRoleZoom else { return }
        let anchors = roleSpots.filter { $0.point == point }.map(\.actual)
        let focusBounds = roleBounds(in: view.viewport)
        let measured = CampRoleLayout.comfortableSide(anchors: anchors, viewport: focusBounds.size)
        let desired = focusBounds == view.viewport ? measured : max(232, measured)
        let displayed = tileRect(point, lattice: view.lattice)
        let reference = placementReference
        placementReference = nil
        if zoom + 2 >= desired, view.viewport.insetBy(dx: 4, dy: 4).contains(displayed) { return }
        let old = reference?.point == point ? reference?.tile ?? displayed : displayed
        let controls =
            reference?.point == point
            ? reference?.controls ?? controlsPlacement(for: point, viewport: view.viewport, lattice: view.lattice)
            : controlsPlacement(for: point, viewport: view.viewport, lattice: view.lattice)
        let neighbors = game.board.filter { $0.point != point }.map {
            CGSize(width: CGFloat($0.x - point.x), height: CGFloat($0.y - point.y))
        }
        let layout = CampPlacementAnchor.roleFrame(
            from: old, holding: controls, desired: desired, viewport: focusBounds,
            controlSize: CampPlacementTools.size, relativeNeighbors: neighbors)
        preferredSide = layout.tools.side
        if abs(zoom - layout.tile.width) > 0.1 { cameraReturn.remember(zoom, context: turn) }
        frameCamera(on: point, tile: layout.tile, in: view.viewport)
    }

    private func roleBounds(in viewport: CGRect) -> CGRect {
        #if os(iOS)
        // A portrait phone has no cursor to keep pinned to the physical edge. Leave enough
        // breathing room to see the whole feature and a little of the neighboring landscape.
        return SharedPhoneTableLayout.roleBounds(viewport, portrait: stageSize.width < stageSize.height)
        #else
        return viewport
        #endif
    }

    private func centerDistance(_ point: TablePoint, in view: MapUpdate) -> CGFloat {
        let rect = tileRect(point, lattice: view.lattice)
        return hypot(rect.midX - view.viewport.midX, rect.midY - view.viewport.midY)
    }

    // Align the tile and viewport at matching normalized positions, accounting for the tile's own extent.
    private func scrollAnchor(center: CGPoint, tileSide: CGFloat, viewport: CGRect) -> UnitPoint {
        func unit(_ value: CGFloat, _ length: CGFloat) -> CGFloat {
            min(1, max(0, (value - tileSide / 2) / max(1, length - tileSide)))
        }
        return UnitPoint(
            x: unit(center.x - viewport.minX, viewport.width), y: unit(center.y - viewport.minY, viewport.height))
    }

    @ViewBuilder private var locateActive: some View {
        if !activeOnScreen, let p = activePoint {
            Button {
                focus = p
            } label: {
                Label(words("Show active tile", "Показать активный тайл"), systemImage: "scope")
            }
            .buttonStyle(CampButtonStyle()).accessibilityIdentifier("shared.locate-active")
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

    private func cameraButton(_ label: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View
    {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(CampStyle.gold).accessibilityLabel(Text(label)).help(Text(label))
    }

    private var finalResults: some View {
        let clans = game.players.enumerated().map { seat, player in
            CampFinalRanking.Clan(id: seat, name: player.name, points: player.score)
        }
        let ranking = CampFinalRanking(clans: clans, confirmedWinners: game.winners)
        return VStack(alignment: .leading, spacing: 12) {
            CampFinalStandings(ranking: ranking) { colors[$0 % colors.count] }
            if !game.events.isEmpty {
                DisclosureGroup(words("Last-turn awards", "Очки за последний ход")) {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(Array(game.events.enumerated()), id: \.offset) { _, event in
                            ForEach(event.players, id: \.self) { seat in
                                if game.players.indices.contains(seat) {
                                    Text(verbatim: game.players[seat].name + " · " + awardName(event.reason) + " +" + String(event.points))
                                        .font(.subheadline).foregroundStyle(CampStyle.paper)
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                }.tint(CampStyle.gold)
            }
        }
    }

    private func awardName(_ reason: String) -> String {
        switch reason {
        case "forest": return words("Forest", "Лес")
        case "river": return words("River", "Река")
        case "hunting-trap": return words("Hunting trap", "Охотничья ловушка")
        case "logboat": return words("Dugout canoe", "Долблёная лодка")
        case "water-system": return words("Water system", "Речная система")
        case "grassland": return words("Meadow", "Луг")
        case "winter-camp": return words("Winter camp", "Зимовье")
        default: return words("Score", "Очки")
        }
    }

    @ViewBuilder private var turnIdentity: some View {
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
    }

    private func handAndRotations(_ hand: String, side: CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            draggableTile(hand, size: side, id: "shared.hand")
            if canAct {
                CampTileRotationControls(left: { rotateDraft(-1) }, right: { rotateDraft(1) },
                                         idPrefix: "shared.rotate", axis: .vertical)
            }
        }
    }

    private func compactTurn(in size: CGSize) -> some View {
        let side = SharedPhoneTableLayout.handSide(in: size)
        let narrow = size.width < 285 || typeSize.isAccessibilitySize
        let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                            : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 6) {
            if game.players.indices.contains(game.current) {
                HStack(spacing: 8) {
                    Image(systemName: "person.circle.fill").font(.title3)
                        .foregroundStyle(colors[game.current % colors.count]).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) { turnIdentity }
                    Spacer(minLength: 3)
                    Text(verbatim: words("Tiles left: ", "Осталось тайлов: ") + String(game.remaining))
                        .font(.footnote.monospacedDigit()).foregroundStyle(CampStyle.muted)
                }
                if game.phase == .place, let hand = game.hand {
                    layout {
                        handAndRotations(hand, side: side, spacing: 4)
                        if canAct { placementControls }
                    }
                } else if game.phase == .action, canAct {
                    roleControls
                }
            }
        }.padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(CampStyle.paper)
    }

    private func standingsRows(details: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(game.players.indices, id: \.self) { i in
                HStack {
                    Image(
                        systemName: i == game.current && game.phase != .finished
                            ? "chevron.right.circle.fill" : "circle.fill"
                    )
                    .font(.footnote).foregroundStyle(colors[i % colors.count]).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: game.players[i].name)
                        if details {
                            let player = game.players[i]
                            Text(verbatim: words("Figures: ", "Фигуры: ") + String(player.meeples) +
                                 words(" · Huts: ", " · Хижины: ") + String(player.huts))
                                .font(.footnote).foregroundStyle(CampStyle.muted)
                        }
                    }
                    if game.players[i].camp != nil {
                        Image(systemName: "tent.2.fill").accessibilityLabel("Winter camp")
                    }
                    Spacer()
                    Text(verbatim: String(game.players[i].score)).font(.headline.monospacedDigit())
                        .foregroundStyle(CampStyle.gold)
                }.accessibilityElement(children: .combine).accessibilityIdentifier("shared.clans.row.\(i)")
            }
            ForEach(Array(game.events.enumerated()), id: \.offset) { _, event in
                ForEach(event.players, id: \.self) { seat in
                    if game.players.indices.contains(seat) {
                        let label = game.players[seat].name + (details ? " · " + awardName(event.reason) : "")
                        Label(label + " +" + String(event.points), systemImage: "sparkle")
                            .font(.footnote.weight(.semibold)).foregroundStyle(CampStyle.muted)
                    }
                }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            TablePanel {
                if game.players.indices.contains(game.current) {
                    turnIdentity
                    if game.phase == .place, let hand = game.hand {
                        #if os(macOS)
                        let side = CampHandSize.side(in: stageSize, desktop: true)
                        #else
                        let side = CampHandSize.side(in: stageSize, desktop: stageSize.width >= 720)
                        #endif
                        handAndRotations(hand, side: side, spacing: 12)
                        Text(verbatim: words("Tiles left: ", "Осталось тайлов: ") + String(game.remaining))
                            .font(.footnote).foregroundStyle(CampStyle.muted)
                        if canAct { placementControls }
                    }
                    if game.phase == .action, canAct { roleControls }
                }
            }
            TablePanel {
                Text("Clans at the table").font(.system(.title3, design: .serif, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                standingsRows()
            }
        }
        .foregroundStyle(CampStyle.paper)
    }

    private var placementControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let point = draft.point {
                let fits = draft.legal(in: game, at: turn) != nil
                let canRotate = game.legalPlacements.contains { $0.point == point }
                Label {
                    Text(
                        verbatim: fits
                            ? words("Fits here", "Подходит")
                            : canRotate
                                ? words(
                                    "Rotate the tile: another angle fits here.",
                                    "Поверните тайл: другой угол подходит.")
                                : words(
                                    "No rotation fits here. Move the tile to a different space.",
                                    "Ни один поворот не подходит. Переместите тайл на другую клетку."))
                } icon: {
                    Image(systemName: fits ? "checkmark.circle" : "exclamationmark.triangle")
                }
                .font(.subheadline).accessibilityIdentifier("shared.fit")
            } else {
                Text(
                    verbatim: words(
                        "Drag the tile or choose an adjacent square.", "Перетащите тайл или выберите соседнюю клетку."
                    )
                )
                .font(.subheadline).foregroundStyle(CampStyle.muted)
            }
            locateActive
            Button {
                nextPoint()
            } label: {
                Label("Next square", systemImage: "scope")
            }
            .buttonStyle(CampButtonStyle()).accessibilityIdentifier("shared.next")
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }
    }

    @ViewBuilder private var roleControls: some View {
        Text("Choose a role or pass.").font(.subheadline).foregroundStyle(CampStyle.muted)
            .accessibilityIdentifier("shared.phase.role")
        CampRoleLegend(roles: game.legalActions.map(\.role), selected: selectedRole) { role in
            selectedRole = selectedRole == role ? nil : role
            action = nil
            if !activeOnScreen { focus = game.board.last?.point }
        }
        locateActive
        if game.legalActions.contains(where: { $0.role == "recall" }) {
            Button(words("Find a clan member to recall", "Выбрать жителя для возврата")) {
                selectedRole = "recall"
                action = nil
                if let first = game.legalActions.first(where: { $0.role == "recall" }), let x = first.x,
                    let y = first.y
                {
                    focus = .init(x: x, y: y)
                }
            }.buttonStyle(CampButtonStyle())
        }
    }

    private func clues(for tile: TableTile) -> String? {
        guard let definition = definitions[tile.id], let rotation = Rotation(rawValue: tile.rotation) else {
            return nil
        }
        return CampTablePresentation.tileClues(definition, rotation: rotation, locale: locale)
    }

    private func tileLabel(_ tile: TableTile) -> String {
        let terrain =
            definitions[tile.id].map { CampTablePresentation.landscape($0, locale: locale) }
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

    private func live(_ tag: TableMoveContext) -> Bool {
        guard canAct, let latest = model.table, let actual = latest.projection else { return false }
        return tag == TableMoveContext(latest) && latest.seat == actual.current && actual.phase == game.phase
    }

    private func stage(_ point: TablePoint, angle: Int, for tag: TableMoveContext) {
        guard live(tag), game.phase == .place else { return }
        draft.stage(point, angle: angle, at: tag, frontier: frontier)
    }

    private func rotateDraft(_ delta: Int) {
        guard live(turn), game.phase == .place else { return }
        draft.rotate(delta, at: turn)
    }

    private func commitTile(_ tag: TableMoveContext, reference: PlacementReference) {
        guard live(tag), let move = draft.legal(in: game, at: tag) else { return }
        fixedExtent = extent
        preferredSide = reference.controls.side
        placementReference = reference
        model.play(.init(placement: move), expecting: tag)
    }

    private func commitRole(_ id: String, at tag: TableMoveContext) {
        guard sitePicker.site == nil, live(tag), game.phase == .action, game.legalActions.contains(where: { $0.id == id }) else { return }
        model.play(.init(action: id), expecting: tag)
    }

    private func clearDraft() {
        sitePicker.cancel()
        draft = TablePlacementDraft()
        hovered = nil
        hoveredRole = nil
        selectedRole = nil
    }

    private func nextPoint() {
        guard live(turn), !places.isEmpty else { return }
        // Prefer a free square that already fits the player's chosen angle. Never rotate on their behalf.
        let matching = Set(game.legalPlacements.filter { $0.rotation == draft.rotation }.map(\.point))
        let choices = matching.isEmpty ? places : places.filter { matching.contains($0) }
        let i = draft.point.flatMap { choices.firstIndex(of: $0) } ?? -1
        let p = choices[(i + 1) % choices.count]
        stage(p, angle: draft.rotation, for: turn)
        focus = p
    }

    private var carrying: Bool {
        pointer != nil && carriedTile?.source == dragSource && carriedTile?.context == turn
    }

    private func landingCell(at location: CGPoint) -> TablePoint? {
        // This method is called only by an already captured tile drag. The previous tool
        // strip yields its hit area until release; the camera row lies outside viewportFrame.
        let grid = SharedDropGrid(viewport: viewportFrame, lattice: latticeFrame, extent: extent, side: zoom)
        guard let cell = grid.cell(at: location), frontier.contains(cell) else { return nil }
        return cell
    }

    private func tileGesture(_ hand: String) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .updating($pointer) { value, location, _ in location = value.location }
            .onChanged { value in
                if carriedTile == nil, game.phase == .place, live(turn) {
                    carriedTile = SharedHandDrag(source: dragSource, context: turn, rotation: draft.rotation, hand: hand)
                }
                guard let carriedTile, carriedTile.source == dragSource, live(carriedTile.context) else {
                    hovered = nil
                    return
                }
                hovered = landingCell(at: value.location)
            }
            .onEnded { value in
                defer { carriedTile = nil; hovered = nil }
                guard let carriedTile, carriedTile.source == dragSource, carriedTile.context == turn,
                      carriedTile.hand == game.hand, live(carriedTile.context), game.phase == .place,
                      let cell = landingCell(at: value.location) else { return }
                stage(cell, angle: carriedTile.rotation, for: carriedTile.context)
            }
    }

    @ViewBuilder private func draggableTile(_ hand: String, size: CGFloat, id: String) -> some View {
        let artwork = ZStack { image(hand, side: size).rotationEffect(.degrees(Double(draft.rotation) * 90)) }.frame(
            width: size, height: size)
        if canAct, game.phase == .place {
            artwork.contentShape(Rectangle())
                .highPriorityGesture(tileGesture(hand))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: words("Land tile", "Тайл местности")))
                .accessibilityValue(
                    Text(verbatim: words("Rotation ", "Поворот ") + String(draft.rotation * 90) + "°" +
                         (id == "shared.preview" ? draft.point.map { " · (\($0.x), \(-$0.y))" } ?? "" : ""))
                )
                .accessibilityIdentifier(id)
        } else {
            artwork
        }
    }

    private func openCell(_ p: TablePoint, couldFit: Bool) -> some View {
        let staged = draft.point == p && draft.context == turn
        let fits = staged && draft.legal(in: game, at: turn) != nil
        return ZStack {
            if staged, let hand = game.hand {
                draggableTile(hand, size: zoom - 2, id: "shared.preview")
                RoundedRectangle(cornerRadius: 4).strokeBorder(
                    fits ? CampStyle.gold : CampStyle.paper,
                    style: StrokeStyle(lineWidth: 3, dash: fits ? [] : [5, 3])
                ).allowsHitTesting(false)
                Image(systemName: fits ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(CampStyle.night, fits ? CampStyle.gold : CampStyle.paper)
                    .padding(3).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .allowsHitTesting(false).accessibilityHidden(true)
            } else {
                Button {
                    stage(p, angle: draft.rotation, for: turn)
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4).strokeBorder(
                            hovered == p ? CampStyle.gold : CampStyle.muted.opacity(couldFit ? 0.9 : 0.5),
                            style: StrokeStyle(lineWidth: hovered == p ? 3 : 1.5, dash: [5, 4]))
                        Image(systemName: "plus").foregroundStyle(CampStyle.muted)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Choose square") + Text(verbatim: " (\(p.x), \(-p.y))"))
                .accessibilityIdentifier("shared.cell.\(p.x).\(p.y)")
            }
        }
        .frame(width: zoom - 1, height: zoom - 1)

    }

    private func nearbyTools(in viewport: CGRect, lattice: CGRect) -> some View {
        let tag = turn
        let toolSize = CampPlacementTools.size
        return Group {
            if ownsTurn,
                let point = game.phase == .place
                    ? draft.point : (game.phase == .action ? game.board.last?.point : nil),
                !viewport.intersection(tileRect(point, lattice: lattice)).isEmpty
            {
                let position = controlsPlacement(for: point, viewport: viewport, lattice: lattice)
                Group {
                    if game.phase == .place, draft.context == tag {
                        CampPlacementTools(
                            canConfirm: draft.legal(in: game, at: tag) != nil,
                            rotateLeft: { rotateDraft(-1) }, rotateRight: { rotateDraft(1) },
                            confirm: {
                                commitTile(
                                    tag,
                                    reference: .init(
                                        point: point, tile: tileRect(point, lattice: lattice), controls: position))
                            },
                            cancel: {
                                draft.returnToHand()
                                hovered = nil
                                fixedExtent = nil
                            },
                            idPrefix: "shared.preview", confirmID: "shared.place")
                    } else if game.phase == .action {
                        HStack(spacing: 0) {
                            Menu {
                                ForEach(
                                    Array(Set(game.legalActions.map(\.role)).subtracting(["pass"])).sorted(),
                                    id: \.self
                                ) { roleName in
                                    Button {
                                        pickRoleGroup(roleName)
                                    } label: {
                                        Text(role(roleName))
                                    }
                                }
                            } label: {
                                Image(systemName: "person.crop.circle.badge.plus").frame(width: 44, height: 44)
                            }
                            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(CampTilePressStyle())
                            .accessibilityLabel(words("Choose a role", "Выбрать роль")).accessibilityIdentifier(
                                "shared.nearby.role")
                            if let action, let choice = game.legalActions.first(where: { $0.id == action && $0.role != "pass" }) {
                                CampTileTool(
                                    icon: "checkmark", label: words("Confirm action", "Подтвердить действие") + " · " + actionName(choice),
                                    id: "shared.confirm", primary: true
                                ) { commitRole(action, at: tag) }
                                CampTileTool(
                                    icon: "xmark", label: words("Clear role choice", "Снять выбор роли"),
                                    id: "shared.clear-role"
                                ) {
                                    self.action = nil
                                    selectedRole = nil
                                }
                            } else if game.legalActions.contains(where: { $0.id == "pass" }) {
                                CampTileTool(
                                    icon: "forward.end", label: words("Pass", "Пропустить"), id: "shared.nearby.pass",
                                    primary: true
                                ) { commitRole("pass", at: tag) }
                            }
                        }
                        .background(CampStyle.night, in: RoundedRectangle(cornerRadius: 11))
                        .overlay {
                            RoundedRectangle(cornerRadius: 11).strokeBorder(CampStyle.line).allowsHitTesting(false)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(width: toolSize.width, height: toolSize.height)
                .disabled(!canAct || sitePicker.site != nil)
                .position(position.center)
            }
        }
    }

    private struct RoleSpot: Identifiable {
        let point: TablePoint
        let connection: Int?
        let actual: CGPoint
        var choices: [TableAction]
        var id: String { choices[0].id }
    }

    private var roleSpots: [RoleSpot] {
        let tiles = Dictionary(uniqueKeysWithValues: game.board.map { ($0.point, $0) })
        var result: [RoleSpot] = []
        for choice in game.legalActions where choice.role != "pass" {
            guard let x = choice.x, let y = choice.y, let anchor = choice.anchor else { continue }
            let p = TablePoint(x: x, y: y)
            guard let tile = tiles[p] else { continue }
            let target: CGPoint
            if let site = atelierSite(tile, connection: choice.connection) {
                let box = site.frame(in: CGRect(x: 0, y: 0, width: 1, height: 1), rotation: tile.rotation)
                target = CGPoint(x: box.midX, y: box.midY)
            } else {
                target = rotate(anchor, tile.rotation)
            }
            if let i = result.firstIndex(where: {
                $0.point == p && $0.connection == choice.connection && $0.actual == target
            }) {
                result[i].choices.append(choice)
            } else {
                result.append(RoleSpot(point: p, connection: choice.connection, actual: target, choices: [choice]))
            }
        }
        return result
    }

    private func protectsArtwork(_ tile: TableTile, connection: Int?) -> Bool {
        guard let definition = definitions[tile.id],
            let region = definition.connections.first(where: { $0.id == connection })
        else { return false }
        return !region.assets.animals.isEmpty || region.assets.menhir || region.assets.fish > 0
            || region.assets.mushrooms > 0
    }

    private func atelierSite(_ tile: TableTile, connection: Int?) -> AtelierAnchors.Site? {
        guard let definition = definitions[tile.id], let connection else { return nil }
        return tableArt.atelierSites(for: definition)?[connection]
    }

    @ViewBuilder private func occupantMarker(_ occupant: TableOccupant, on tile: TableTile) -> some View {
        if let site = atelierSite(tile, connection: occupant.connection),
           PlayerColor.allCases.indices.contains(occupant.player),
           let figure = tableArt.figure(role: occupant.role, color: PlayerColor.allCases[occupant.player]) {
            let square = CGRect(x: 0, y: 0, width: zoom-1, height: zoom-1)
            let box = site.frame(in: square, rotation: tile.rotation)
            figure.resizable().frame(width: box.width, height: box.height).position(x: box.midX, y: box.midY)
                .frame(width: square.width, height: square.height, alignment: .topLeading).accessibilityHidden(true)
        } else {
            standardMarker(occupant, on: tile)
        }
    }

    private func standardMarker(_ occupant: TableOccupant, on tile: TableTile) -> some View {
        let local = rotate(occupant.anchor, tile.rotation)
        let actual = CGPoint(x: local.x * zoom, y: local.y * zoom)
        let side = min(39, max(19, zoom * 0.21))
        let rect = CGRect(x: 0, y: 0, width: zoom, height: zoom)
        let center = CampFeatureMarker.settled(for: actual, in: rect, diameter: side,
            containsArtwork: protectsArtwork(tile, connection: occupant.connection), painted: paintedRegions(tile, rect))
        return ZStack(alignment: .topLeading) {
            if center != actual {
                Path { path in
                    path.move(to: actual)
                    path.addLine(to: center)
                }.stroke(CampStyle.gold, lineWidth: 1.6)
            }
            roleGlyph(occupant.role).foregroundStyle(CampStyle.night).frame(width: side * 0.68, height: side * 0.68)
                .frame(width: side, height: side).background(
                    colors.indices.contains(occupant.player) ? colors[occupant.player] : CampStyle.muted, in: Circle()
                )
                .overlay(Circle().strokeBorder(CampStyle.night, lineWidth: 1)).position(center)
        }.frame(width: zoom, height: zoom, alignment: .topLeading).accessibilityHidden(true)
    }

    private struct PlacedRoleSpot: Identifiable {
        let spot: RoleSpot
        let anchor: CGPoint
        let center: CGPoint
        let tile: CGRect
        var id: String { spot.id }
    }

    private func arrangedSpots(viewport: CGRect, lattice: CGRect) -> [PlacedRoleSpot] {
        guard let point = activePoint else { return [] }
        let placement = controlsPlacement(for: point, viewport: viewport, lattice: lattice)
        let size = CampPlacementTools.size
        let side = max(44, roleSize)
        var obstacles = [
            CGRect(
                x: placement.center.x - size.width / 2, y: placement.center.y - size.height / 2, width: size.width,
                height: size.height)
        ]
        let visible = roleSpots.compactMap { spot -> RoleSpot? in
            guard let selectedRole else { return spot }
            var filtered = spot
            filtered.choices.removeAll { $0.role != selectedRole }
            return filtered.choices.isEmpty ? nil : filtered
        }
        var result: [PlacedRoleSpot] = []
        let ink = game.board.flatMap { tile -> [CGRect] in
            let rect = tileRect(tile.point, lattice: lattice)
            return viewport.intersects(rect) ? paintedRegions(tile, rect) : []
        }
        for tile in game.board {
            let rect = tileRect(tile.point, lattice: lattice)
            guard viewport.intersects(rect) else { continue }
            let spots = visible.filter { $0.point == tile.point }
            guard !spots.isEmpty else { continue }
            let sites = spots.enumerated().map { i, spot in
                CampRoleLayout.Site(
                    id: i, anchor: CGPoint(x: rect.minX + spot.actual.x * zoom, y: rect.minY + spot.actual.y * zoom),
                    protectsArtwork: protectsArtwork(tile, connection: spot.connection))
            }
            let positions = CampRoleLayout.centers(
                for: sites, tile: rect, viewport: viewport, hit: side, avoiding: obstacles, painted: ink)
            for i in spots.indices {
                guard let center = positions[i] else { continue }
                result.append(PlacedRoleSpot(spot: spots[i], anchor: sites[i].anchor, center: center, tile: rect))
                obstacles.append(CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side))
            }
        }
        return result
    }

    private func roleLayer(viewport: CGRect, lattice: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(arrangedSpots(viewport: viewport, lattice: lattice)) { item in
                roleMarker(item.spot, actual: item.anchor, center: item.center, itemRect: item.tile)
            }
        }.frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
    }

    private var roleSize: CGFloat { min(53, max(32, zoom * 0.24)) }

    @ViewBuilder private func roleGlyph(_ name: String) -> some View {
        if ["hunter", "gatherer", "fisher", "hut"].contains(name) {
            CampRoleGlyph(role: name)
        } else {
            Image(systemName: symbol(name)).resizable().scaledToFit()
        }
    }

    private func roleMarker(_ spot: RoleSpot, actual: CGPoint, center: CGPoint, itemRect: CGRect) -> some View {
        let active =
            spot.choices.contains { $0.id == action } || hoveredRole == spot.id || focusedSpot == spot.id
            || selectedRole != nil
        let context = turn
        let options = spot.choices.map { choice in
            CampSiteChoice(id: choice.id, role: choice.role, title: actionName(choice), enabled: canAct,
                           selected: choice.id == action)
        }
        return ZStack(alignment: .topLeading) {
            if active {
                featureLight(spot, at: actual, in: itemRect)
                    .accessibilityHidden(true).allowsHitTesting(false)
            }
            if center != actual {
                Path { p in
                    p.move(to: actual)
                    p.addLine(to: center)
                }.stroke(CampStyle.gold, lineWidth: active ? 2 : 1)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            CampRoleSiteButton(context: context, identifier: "shared.spot." + spot.id, optionPrefix: "shared.siteChoices",
                               value: accessibleSite(spot), choices: options, picker: $sitePicker, current: { live(context) }, choose: { id in
                if let choice = spot.choices.first(where: { $0.id == id }) { pickRole(choice, at: context) }
            }) { roleBadge(spot, active: active) }
            .accessibilityFocused($focusedSpot, equals: spot.id)
            .onHover { over in
                if over { hoveredRole = spot.id } else if hoveredRole == spot.id { hoveredRole = nil }
            }
            .simultaneousGesture(TapGesture().onEnded { hoveredRole = spot.id })
            .position(center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func roleBadge(_ spot: RoleSpot, active: Bool) -> some View {
        CampRoleBadgeGlyphs(roles: spot.choices.map(\.role), diameter: roleSize, singleSide: roleSize - 14) {
            if artSkin.isAtelier, $0 != "recall", PlayerColor.allCases.indices.contains(game.current) {
                CampArtworkRoleGlyph(skin: artSkin, role: $0, color: PlayerColor.allCases[game.current])
            } else {
                roleGlyph($0)
            }
        }
        .foregroundStyle(active ? CampStyle.night : CampStyle.paper)
        .background(active ? CampStyle.gold : CampStyle.surface, in: Circle())
        .overlay { Circle().strokeBorder(active ? CampStyle.paper : CampStyle.gold, lineWidth: active ? 2.5 : 1.5) }
        .frame(minWidth: 44, minHeight: 44).contentShape(Circle())
    }

    private func pickRoleGroup(_ name: String) {
        let options = game.legalActions.filter { $0.role == name }
        if options.count == 1, let first = options.first {
            pickRole(first, at: turn)
        } else {
            selectedRole = name
            action = nil
            focus =
                name == "recall"
                ? options.first.flatMap { option in
                    guard let x = option.x, let y = option.y else { return nil }
                    return TablePoint(x: x, y: y)
                } : (!activeOnScreen ? activePoint : nil)
        }
    }

    private func accessibleSite(_ spot: RoleSpot) -> String {
        let points = roleSpots
        guard
            let i = points.firstIndex(where: {
                $0.point == spot.point && $0.connection == spot.connection && $0.actual == spot.actual
            })
        else { return "" }
        return words("Site \(i+1) of \(points.count)", "Участок \(i+1) из \(points.count)")
    }

    private func featureLight(_ spot: RoleSpot, at anchor: CGPoint, in rect: CGRect) -> some View {
        let tile = game.board.first { $0.point == spot.point }
        let connection = tile.flatMap { definitions[$0.id] }?.connections.first { $0.id == spot.connection }
        let rotation = tile.flatMap { Rotation(rawValue: $0.rotation) } ?? .degrees0
        return Canvas { context, _ in
            context.clip(to: Path(rect))
            var features = Path()
            for slot in connection?.slots ?? [] {
                features.move(to: anchor)
                features.addLine(
                    to: GameBoardLogic.rotate(
                        GameBoardLogic.slotPoint(slot, in: rect), around: CGPoint(x: rect.midX, y: rect.midY),
                        rotation: rotation))
            }
            context.stroke(
                features, with: .color(CampStyle.gold.opacity(0.52)),
                style: StrokeStyle(lineWidth: max(4, zoom * 0.045), lineCap: .round))
            let r = max(6, zoom * 0.09)
            context.fill(
                Path(ellipseIn: CGRect(x: anchor.x - r, y: anchor.y - r, width: 2 * r, height: 2 * r)),
                with: .color(CampStyle.gold.opacity(0.32)))
        }
    }

    private func pickRole(_ choice: TableAction, at context: TableMoveContext) {
        guard live(context), game.phase == .action, model.table?.projection?.legalActions.contains(choice) == true else {
            return
        }
        action = choice.id
    }

    private func actionName(_ choice: TableAction) -> String {
        let name: String
        switch choice.role {
        case "gatherer": name = words("Gatherer", "Собиратель")
        case "hunter": name = words("Hunter", "Охотник")
        case "fisher": name = words("Fisher", "Рыбак")
        case "hut": name = words("Hut", "Хижина")
        case "recall": name = words("Recall a clan member", "Вернуть соплеменника")
        default: name = words("Pass", "Пропустить")
        }
        return name
    }

    private var artSkin: TileSkin {
        TileSkin.sharedSkin(skin, tundra: room.mode == .tundra)
    }

    private var tableArt: CampTileAppearance { .modern(artSkin) }

    private func paintedRegions(_ tile: TableTile, _ rect: CGRect) -> [CGRect] {
        if artSkin.isAtelier, definitions[tile.id].flatMap({ tableArt.atelierSites(for: $0) }) == nil { return [] }
        return CampPaintedClues.bundled?.regions(tableArt.clueFamily, tile: tile.id, rotation: tile.rotation, in: rect) ?? []
    }

    private func painting(_ id: String, side: CGFloat) -> Image? {
        let pixels = Double(side * displayScale)
        if artSkin.isAtelier {
            return definitions[id].flatMap { tableArt.image(for: $0, pixelSize: pixels) }
        }
        return tableArt.image(for: id, pixelSize: pixels)
    }

    @ViewBuilder private func image(_ id: String, side: CGFloat) -> some View {
        if artSkin == .northern || artSkin.isAtelier {
            if let paint = painting(id, side: side) {
                paint.resizable().aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
            } else if let definition = definitions[id] {
                Canvas { context, size in
                    var drawing = context
                    let tile = BoardTile(instance: .init(definitionID: id, coordinate: .init(x: 0, y: 0), rotation: .degrees0), definition: definition)
                    GameBoardSkeletonRenderer.render(tile: tile, rect: CGRect(origin: .zero, size: size), scale: size.width / GameBoardLogic.baseTileSize,
                        context: &drawing, colorForPalette: GameBoardSkeletonRenderer.color(for:))
                }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
            } else { Image(systemName: "square.dashed").resizable().foregroundStyle(CampStyle.muted).accessibilityHidden(true) }
        } else {
            let name = artSkin.imageName(for: id, pixelSize: Double(zoom) * 3)
            Image(name).resizable().aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
        }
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

/// A camera scale belongs to one seat and server epoch. Manual controls cancel the automatic return.
struct SharedCameraRecall {
    private var context: TableMoveContext?
    private var scale: CGFloat?

    mutating func remember(_ value: CGFloat, context: TableMoveContext) {
        self.context = context
        scale = value
    }

    mutating func cancel() {
        context = nil
        scale = nil
    }

    mutating func restoreIfNeeded(context current: TableMoveContext, phase: TableProjection.Phase, enabled: Bool)
        -> CGFloat?
    {
        guard let context else { return nil }
        guard enabled, current.tableID == context.tableID, current.epoch == context.epoch,
            current.memberID == context.memberID
        else {
            cancel()
            return nil
        }
        guard phase != .action else { return nil }
        let result = scale
        cancel()
        return result
    }
}

/// The portrait table uses the whole stage for sizing, including the camera row, before either turn phase is drawn.
enum SharedPhoneTableLayout {
    static func handSide(in size: CGSize) -> CGFloat {
        let side = CampHandSize.side(in: size, desktop: false)
        return size.width >= 350 && size.height > size.width ? max(104, side) : side
    }

    static func trayHeight(in size: CGSize, line: CGFloat, accessibility: Bool) -> CGFloat {
        let hand = handSide(in: size)
        let natural = CampCompactTray.height(in: size, handSide: hand, textLine: line, accessibility: accessibility)
        guard !accessibility, natural > 0 else { return natural }
        let ideal = min(floor(size.height * 0.52), max(natural, ceil(hand) + 82))
        // The 44pt camera/score controls have 3pt vertical padding. The divider takes at most one point.
        if size.width >= 350, size.height >= 560 { return min(ideal, size.height - 360 - 51) }
        return ideal
    }

    static func roleBounds(_ viewport: CGRect, portrait: Bool) -> CGRect {
        guard portrait, viewport.width >= 330, viewport.width < 560, viewport.height >= 360 else { return viewport }
        return viewport.insetBy(dx: 14, dy: 14)
    }
}

private struct SharedTileArrival<Content: View>: View {
    let recent: Bool
    let reduceMotion: Bool
    @ViewBuilder let content: () -> Content
    @State private var settled = false
    var body: some View {
        content()
            .opacity(recent && !settled && !reduceMotion ? 0.86 : 1)
            .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.17)) { settled = true } }
    }
}
