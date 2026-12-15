package org.tundraclans.game

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

@Composable
internal fun TableScreen(model: TableModel, game: Game, room: RoomView?, panel: (String) -> Unit) {
    val w = LocalWords.current
    val haptic = LocalHapticFeedback.current
    fun tick() {
        if (model.prefs.haptics) haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
    }
    val density = LocalDensity.current
    val displayDensity = density.density
    val largeText = density.fontScale >= 1.4f
    val land =
        model.art.cachedDefinitions(game.deck)
            ?: key(game.deck) {
                produceState<Map<String, Land>>(emptyMap()) {
                        value = model.art.definitions(game.deck)
                    }
                    .value
            }
    val skin = skinFor(game, model.prefs)
    val unavailable by model.art.unavailableFirstLight.collectAsState()
    val missingAtelier by model.art.unavailableAtelier.collectAsState()
    val series = AtelierSeries.named(skin)
    val painted: PaintedAnchors =
        remember(land, skin, unavailable, missingAtelier) {
            if (skin == FIRST_LIGHT)
                land.values
                    .filter { it.firstLight.isNotEmpty() && it.id !in unavailable }
                    .associate { it.id to it.firstLight }
            else if (series != null) atelierPositions(series, land, missingAtelier) else emptyMap()
        }
    val displayedSites = remember(game.actions, game.board, painted) { markers(game, painted) }
    var selected by
        remember(
            room?.tableId,
            room?.seat,
            game.record.optString("seed"),
            game.hand,
            game.current,
            game.placements,
            game.phase,
        ) {
            mutableStateOf<Position?>(null)
        }
    var rotation by
        remember(
            room?.tableId,
            room?.seat,
            game.record.optString("seed"),
            game.current,
            game.board.size,
            game.hand,
        ) {
            mutableIntStateOf(0)
        }
    var action by
        remember(game.latest.cell, game.phase, game.actions) { mutableStateOf<Action?>(null) }
    var focus by remember { mutableStateOf<Cell?>(null) }
    LaunchedEffect(model.markedCell) {
        model.markedCell?.let {
            focus = it
            model.mark(null)
        }
    }
    var inspect by remember { mutableStateOf<Land?>(null) }
    var inspectedPoint by remember { mutableStateOf<Cell?>(null) }
    var menu by rememberSaveable { mutableStateOf(false) }
    var undo by rememberSaveable { mutableStateOf(false) }
    val myTurn =
        room == null ||
            room.connected && !room.terminal && room.phase == "playing" && room.seat == game.current
    val active = myTurn && !model.busy && !game.finished
    val boardRoomStatus =
        when {
            room == null -> null
            !room.connected ->
                w("Offline. Last confirmed board", "Офлайн. Последнее подтверждённое поле")
            !myTurn && !game.finished -> w("Another clan is playing", "Сейчас ход другого клана")
            else -> null
        }
    val coords = remember(game.board) { placementBorder(game.board) }
    val canChoose = active && game.phase == "place" && game.hand != null && coords.isNotEmpty()
    val drag = remember(game.record.optString("seed"), room?.tableId, room?.seat) { DraftDrag() }
    var rootBounds by remember { mutableStateOf(Rect.Zero) }
    val largePane = LocalConfiguration.current.screenWidthDp >= 620
    val anchor = if (game.phase == "action") game.latest.cell else selected?.cell
    val handLand = game.hand?.let(land::get)
    val tilt = drag.viewport?.tilt ?: 1f
    val roleWidth =
        remember(handLand, rotation, tilt, skin, painted) {
            handLand?.let {
                roleWorkspace(
                    it,
                    rotation,
                    tilt,
                    it.visualMarks(skin, painted),
                    series != null && it.id in painted,
                )
            } ?: 0f
        }
    val toolsFrame =
        if (myTurn && !game.finished)
            placementToolbarFrame(
                anchor,
                drag,
                rootBounds,
                density,
                game.board,
                reserveForRoles = game.phase == "place" && model.prefs.roleZoom && !largeText,
                preferredRoleWidthDp = roleWidth,
            )
        else null
    val trayVisible = toolsFrame == null || largeText
    fun pickCell(cell: Cell) {
        if (canChoose && cell in coords) {
            if (selected?.cell != cell) tick()
            selected = Position(cell, rotation)
        }
    }
    fun step(delta: Int) {
        if (!canChoose) return
        // From the tray prefer a currently fitting square; never turn the tile
        // for the player. Subsequent steps can reach every adjacent square.
        val index = coords.indexOf(selected?.cell)
        val next =
            if (index < 0) {
                val ordered = if (delta < 0) coords.asReversed() else coords
                ordered.firstOrNull { Position(it, rotation) in game.placements } ?: ordered.first()
            } else coords[(index + delta).mod(coords.size)]
        pickCell(next)
        focus = next
    }
    fun rotate(delta: Int) {
        if (!canChoose) return
        tick()
        rotation = (rotation + delta).mod(4)
        selected = selected?.copy(rotation = rotation)
    }
    var rolePickerAt by
        remember(game.phase, game.current, room?.tableId) { mutableStateOf<Cell?>(null) }
    fun confirmPlacement() {
        val draft = selected ?: return
        if (canChoose && draft.rotation == rotation && draft in game.placements) {
            val map = drag.viewport
            drag.pendingRole =
                if (model.prefs.roleZoom && !drag.manualCamera && toolsFrame != null && map != null)
                    ConfirmedAnchor(draft.cell, map, toolsFrame, with(density) { 5.dp.toPx() })
                else null
            model.move(draft.move())
        }
    }
    fun selectAction(option: Action) {
        if (!active || game.phase != "action" || option !in game.actions) return
        if (action?.id != option.id) tick()
        action = option
    }
    fun confirmAction() {
        val option = action ?: return
        if (active && game.phase == "action" && option in game.actions) model.move(option.move())
    }
    fun pick(cell: Cell, at: Anchor, targets: RoleTargets) {
        if (active && game.phase == "place" && cell in coords) {
            pickCell(cell)
            return
        }
        val tile = game.board.firstOrNull { it.cell == cell } ?: return
        if (active && game.phase == "action") {
            val map = drag.viewport
            if (map != null) {
                val focusPlan = drag.roleFocus
                if (
                    focusPlan != null &&
                        focusPlan.anchor.cell == cell &&
                        kotlin.math.abs(focusPlan.camera.unit - map.camera.unit) > 1f
                ) {
                    rolePickerAt = cell
                    return
                }
                if (cell in targets.chooser) {
                    rolePickerAt = cell
                    return
                }
                val hit = targets.hit(cell, at, map.camera.unit, map.tilt, displayDensity)
                if (hit != null) {
                    selectAction(hit.option)
                    return
                }
            }
        }
        inspect = land[tile.id]
        inspectedPoint = cell
    }
    val hud: @Composable () -> Unit = {
        Column(
            Modifier.fillMaxWidth().padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (game.finished) {
                FinalStandings(game.players, game.winners)
                Primary(w("Return to camp", "Вернуться в лагерь"), model::camp, "return-camp")
            } else {
                if (!myTurn || game.phase != "place")
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(Modifier.size(13.dp).background(ClanColors[game.current], CircleShape))
                        Column {
                            Detail(
                                if (room != null && myTurn) w("Your turn", "Ваш ход")
                                else w("Clan turn", "Ход клана")
                            )
                            Heading(game.players[game.current].name)
                        }
                    }
                if (!myTurn) {
                    Detail(
                        if (room?.connected == true)
                            w(
                                "The other clan is playing. You can explore the map.",
                                "Ход другого клана. Вы можете осматривать карту.",
                            )
                        else
                            w(
                                "Last confirmed board. Reconnect before making a move.",
                                "Последнее подтверждённое поле. Для хода нужно подключение.",
                            )
                    )
                } else if (game.phase == "place") {
                    PlacementHand(
                        game,
                        model.prefs,
                        land[game.hand],
                        model.art,
                        rotation,
                        largePane,
                        canChoose,
                        drag,
                        { cell -> pickCell(cell) },
                        { delta -> rotate(delta) },
                        { step(1) },
                        {
                            inspect = land[game.hand]
                            inspectedPoint = null
                        },
                    )
                    if (selected != null || rotation != 0) {
                        Text(
                            w.placementHint(selected, rotation, game.placements),
                            Modifier.testTag("placement-status").semantics {
                                liveRegion = LiveRegionMode.Polite
                                stateDescription = w.placement(selected, rotation, game.placements)
                            },
                            color = Paper,
                            style = MaterialTheme.typography.bodyMedium,
                        )
                    }
                    if (model.prefs.hints)
                        Detail(
                            w(
                                "Drag the tile or tap a + square.",
                                "Перетащите тайл или выберите клетку с +.",
                            )
                        )
                } else {
                    val player = game.players[game.current]
                    Detail(
                        w("Figures", "Фигуры") +
                            ": " +
                            player.figures +
                            "   ·   " +
                            w("Huts", "Хижины") +
                            ": " +
                            player.huts
                    )
                    val roleAvailable = game.actions.any { it.role != "pass" }
                    if (model.prefs.hints && !roleAvailable)
                        Detail(
                            w(
                                "Only Pass is available. Select it and confirm.",
                                "Доступен только пас. Выберите его и подтвердите.",
                            )
                        )
                    if (model.prefs.hints && roleAvailable)
                        Detail(
                            w(
                                if (trayVisible) "Tap a marked site or choose its role below."
                                else "Tap a marked site or choose Role beside the tile.",
                                if (trayVisible) "Нажмите знак на тайле или выберите роль ниже."
                                else "Нажмите знак на тайле или «Роль» рядом с ним.",
                            )
                        )
                    val sites =
                        remember(displayedSites) { displayedSites.associateBy { it.option.id } }
                    if (!trayVisible && roleAvailable) {
                        RoleLegend(game.actions, action, model.art, series, game.current)
                    }
                    if (trayVisible)
                        for (opt in game.actions) {
                            if (opt.role == "pass") continue
                            val color by
                                animateColorAsState(
                                    if (action?.id == opt.id) Color(0xff42583f) else Pine,
                                    label = "action",
                                )
                            Surface(
                                onClick = {
                                    selectAction(opt)
                                    if (opt.role == "recall") focus = opt.cell
                                },
                                enabled = active,
                                color = color,
                                shape = RoundedCornerShape(8.dp),
                                border =
                                    BorderStroke(
                                        1.dp,
                                        if (action?.id == opt.id) Ember
                                        else Soft.copy(alpha = .28f),
                                    ),
                                modifier =
                                    Modifier.fillMaxWidth()
                                        .heightIn(min = 48.dp)
                                        .testTag("action-${opt.id}")
                                        .semantics {
                                            role = Role.RadioButton
                                            this.selected = action?.id == opt.id
                                            stateDescription = w.site(opt, sites[opt.id])
                                        },
                            ) {
                                Row(
                                    Modifier.padding(10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    RoleIcon(
                                        opt.role,
                                        action?.id == opt.id,
                                        model.art,
                                        series,
                                        game.current,
                                    )
                                    Text(
                                        w.choiceLabel(opt, sites[opt.id], displayedSites),
                                        color = Paper,
                                    )
                                }
                            }
                        }
                }
                HorizontalDivider(color = Soft.copy(alpha = .15f))
                for (award in game.awards.filter { it.points > 0 }) {
                    val reason =
                        when (award.reason) {
                            "forest" -> w("Forest", "Лес")
                            "river" -> w("River", "Река")
                            "water-system" -> w("Water system", "Водная система")
                            "winter-camp" -> w("Winter camp", "Зимовье")
                            "hunting-trap" -> w("Hunting trap", "Ловушка")
                            "logboat" -> w("Logboat", "Лодка")
                            else -> w("Hunt", "Охота")
                        }
                    Text(
                        award.players.joinToString { game.players[it].name } +
                            " +" +
                            award.points +
                            " · " +
                            reason,
                        color = Ember,
                    )
                }
                for ((i, p) in game.players.withIndex()) ScoreRow(i, p)
            }
        }
    }
    val controls: @Composable () -> Unit = {
        Column(Modifier.fillMaxSize()) {
            Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState())) {
                hud()
            }
            if (
                myTurn &&
                    !game.finished &&
                    trayVisible &&
                    (game.phase != "place" || selected != null)
            ) {
                HorizontalDivider(color = Soft.copy(alpha = .22f))
                BoxWithConstraints(Modifier.fillMaxWidth().padding(8.dp)) {
                    if (game.phase == "place") {
                        Primary(
                            w("Place tile", "Положить тайл"),
                            { confirmPlacement() },
                            "place",
                            active && selected in game.placements,
                            Modifier.fillMaxWidth(),
                        )
                    } else {
                        val pass = game.actions.firstOrNull { it.role == "pass" }
                        val passLabel = w.role("pass")
                        val confirmLabel = w("Confirm action", "Подтвердить")
                        val passChoice: @Composable () -> Unit = {
                            if (pass != null)
                                FilterChip(
                                    selected = action == pass,
                                    onClick = { selectAction(pass) },
                                    enabled = active,
                                    label = { Text(passLabel) },
                                    modifier =
                                        Modifier.heightIn(min = 48.dp).testTag("action-pass"),
                                )
                        }
                        val accept: @Composable (Modifier) -> Unit = { bounds ->
                            Primary(
                                confirmLabel,
                                { confirmAction() },
                                "confirm-action",
                                active && action != null,
                                bounds,
                            )
                        }
                        val measure = androidx.compose.ui.text.rememberTextMeasurer()
                        val labelStyle = MaterialTheme.typography.labelLarge
                        val rowWidth =
                            with(LocalDensity.current) {
                                val passWidth =
                                    measure
                                        .measure(passLabel, labelStyle, maxLines = 1)
                                        .size
                                        .width
                                        .toDp()
                                val confirmWidth =
                                    measure
                                        .measure(
                                            confirmLabel,
                                            labelStyle.copy(fontWeight = FontWeight.SemiBold),
                                            maxLines = 1,
                                        )
                                        .size
                                        .width
                                        .toDp()
                                passWidth +
                                    32.dp +
                                    7.dp +
                                    (confirmWidth + 48.dp).coerceAtLeast(64.dp)
                            }
                        if (
                            (largeText && maxWidth < 380.dp) ||
                                (pass != null && maxWidth < rowWidth)
                        ) {
                            Column(
                                Modifier.fillMaxWidth(),
                                verticalArrangement = Arrangement.spacedBy(3.dp),
                            ) {
                                passChoice()
                                accept(Modifier.fillMaxWidth())
                            }
                        } else {
                            Row(
                                Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(7.dp),
                            ) {
                                passChoice()
                                accept(Modifier.weight(1f))
                            }
                        }
                    }
                }
            }
        }
    }
    val overlay: @Composable (Rect, Rect?) -> Unit = { bounds, frame ->
        PlacementOverlay(
            game,
            model.prefs,
            model.art,
            land[game.hand],
            rotation,
            active,
            selected,
            action,
            drag,
            bounds,
            frame,
            trayVisible,
            { delta -> rotate(delta) },
            { confirmPlacement() },
            { option -> selectAction(option) },
            { confirmAction() },
            displayedSites,
        )
    }
    val boardPane: @Composable (Modifier) -> Unit = { area ->
        BoxWithConstraints(
            area.clipToBounds(),
            contentAlignment = androidx.compose.ui.AbsoluteAlignment.TopLeft,
        ) {
            BoardCanvas(
                game,
                model.prefs,
                model.art,
                land,
                selected.takeIf { canChoose },
                action,
                active,
                focus,
                { cell, point, targets -> pick(cell, point, targets) },
                rotation,
                if (canChoose) { delta -> step(delta) } else null,
                if (canChoose) { delta -> rotate(delta) } else null,
                boardRoomStatus,
                Modifier.fillMaxSize(),
                draftDrag = drag,
                onStage = { cell -> pickCell(cell) },
                painted = painted,
                toolbarBounds = toolsFrame.takeIf { drag.pointer == null },
            )
            val map = drag.viewport
            // Wait for this board's actual size after a window change. Keeping
            // the controls inside this pane also protects the app bar and tray.
            if (
                drag.pointer == null &&
                    toolsFrame != null &&
                    map != null &&
                    map.size.width == constraints.maxWidth &&
                    map.size.height == constraints.maxHeight
            ) {
                overlay(map.bounds, toolsFrame)
            }
        }
    }
    Box(
        Modifier.fillMaxSize().onGloballyPositioned { rootBounds = it.boundsInWindow() },
        contentAlignment = androidx.compose.ui.AbsoluteAlignment.TopLeft,
    ) {
        Column(Modifier.fillMaxSize().padding(horizontal = 10.dp, vertical = 5.dp)) {
            val toolbarActions =
                if (room != null && room.member.isNotEmpty())
                    listOf(CampAction.Chat, CampAction.Menu)
                else listOf(CampAction.Menu)
            CampHeader(
                modeTitle(game.mode),
                model::camp,
                toolbarActions,
                { action ->
                    if (action == CampAction.Chat) panel("chat") else menu = true
                },
                unread = room?.unread ?: 0,
                busy = model.busy,
            )
            if (room?.recovered == true)
                Detail(
                    w(
                        "The server restored an earlier room save. This is the confirmed board.",
                        "Сервер восстановил более раннее сохранение комнаты. Показано подтверждённое поле.",
                    )
                )
            if (room != null && !room.connected)
                Detail(
                    if (room.terminalStatus == 401)
                        w(
                            "The server no longer recognizes this seat. Last confirmed board.",
                            "Сервер больше не признаёт это место. Показано сохранённое поле.",
                        )
                    else if (room.terminalStatus == 404)
                        w(
                            "This room is no longer on the server. Last confirmed board.",
                            "Комнаты больше нет на сервере. Показано сохранённое поле.",
                        )
                    else
                        w(
                            "Offline · last confirmed board",
                            "Офлайн · последнее подтверждённое поле",
                        )
                )
            BoxWithConstraints(Modifier.fillMaxSize()) {
                if (maxWidth >= 620.dp) {
                    val hudWidth =
                        (maxWidth * (if (largeText) .44f else .35f)).coerceIn(
                            235.dp,
                            if (largeText) 400.dp else 315.dp,
                        )
                    Row(
                        Modifier.fillMaxSize(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        boardPane(Modifier.weight(1f).fillMaxHeight())
                        Surface(
                            Modifier.width(hudWidth).fillMaxHeight(),
                            color = Pine,
                            shape = RoundedCornerShape(14.dp),
                        ) {
                            controls()
                        }
                    }
                } else {
                    val resultsHeight = maxHeight * if (largeText) .72f else .62f
                    Column(
                        Modifier.fillMaxSize(),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        if (game.finished) {
                            Surface(
                                Modifier.fillMaxWidth().heightIn(max = resultsHeight),
                                color = Pine,
                                shape = RoundedCornerShape(14.dp),
                            ) {
                                Column(Modifier.verticalScroll(rememberScrollState())) { hud() }
                            }
                        }
                        boardPane(Modifier.fillMaxWidth().weight(if (largeText) .42f else .59f))
                        if (!game.finished)
                            Surface(
                                Modifier.fillMaxWidth().weight(if (largeText) .58f else .41f),
                                color = Pine,
                                shape = RoundedCornerShape(14.dp),
                            ) {
                                controls()
                            }
                    }
                }
            }
        }
        if (drag.pointer != null) overlay(rootBounds, null)
    }
    if (rolePickerAt != null && active && game.phase == "action") {
        Sheet(w("Choose a role", "Выберите роль"), { rolePickerAt = null }) {
            for (marker in displayedSites.filter { it.cell == rolePickerAt }) {
                OutlinedButton(
                    onClick = {
                        selectAction(marker.option)
                        rolePickerAt = null
                    },
                    modifier =
                        Modifier.heightIn(min = 48.dp)
                            .testTag("site-choice-${marker.option.id}")
                            .semantics {
                                role = Role.RadioButton
                                this.selected = action?.id == marker.option.id
                                stateDescription = w.site(marker.option, marker)
                            },
                ) {
                    RoleIcon(
                        marker.option.role,
                        action?.id == marker.option.id,
                        model.art,
                        series,
                        game.current,
                    )
                    Spacer(Modifier.width(8.dp))
                    Text(w.choiceLabel(marker.option, marker, displayedSites), color = Paper)
                }
            }
        }
    }
    if (menu)
        Sheet(w("Table menu", "Меню стола"), { menu = false }) {
            Detail(modeTitle(game.mode) + " · " + deckTitle(game.deck))
            Secondary(
                w("Field guide", "Полевой справочник"),
                {
                    menu = false
                    panel("guide")
                },
                "guide",
            )
            Secondary(
                w("Settings", "Настройки"),
                {
                    menu = false
                    panel("settings")
                },
                "settings",
            )
            if (room == null && game.record.getJSONArray("moves").length() > 0)
                Secondary(
                    w("Undo last action", "Отменить последнее действие"),
                    {
                        menu = false
                        undo = true
                    },
                    "undo",
                )
            if (room != null) {
                if (room.member.isNotEmpty())
                    Secondary(
                        w("Room chat", "Чат комнаты"),
                        {
                            menu = false
                            panel("chat")
                        },
                        "room-chat",
                    )
                if (room.voice)
                    Secondary(
                        w("Voice channel", "Голосовая связь"),
                        {
                            menu = false
                            panel("voice")
                        },
                        "voice",
                    )
                TextButton(
                    onClick = {
                        menu = false
                        panel("forget")
                    }
                ) {
                    Text(w("Forget room on this device", "Забыть комнату на устройстве"))
                }
            }
            Primary(
                w("Return to camp", "Вернуться в лагерь"),
                {
                    menu = false
                    model.camp()
                },
                "return-camp",
            )
        }
    if (undo)
        Sheet(w("Undo the last action?", "Отменить последнее действие?"), { undo = false }) {
            Detail(
                w(
                    "The native rules engine will replay the match up to the previous decision.",
                    "Движок восстановит положение до последнего решения.",
                )
            )
            Primary(
                w("Undo action", "Отменить действие"),
                {
                    undo = false
                    model.undo()
                },
                "confirm-undo",
            )
        }
    inspect?.let { tile ->
        Sheet(w("Tile details", "Сведения о тайле"), { inspect = null }) {
            val angle = game.board.firstOrNull { it.cell == inspectedPoint }?.rotation ?: rotation
            Detail(w.rotation(angle) + ". " + w.edges(tile, angle))
            for (f in tile.features) {
                val type =
                    when (f.type) {
                        "RIVER_SEGMENT" -> w("River", "Река")
                        "FOREST" -> w("Forest", "Лес")
                        "LAKE" -> w("Lake", "Озеро")
                        else -> w("Meadow", "Луг")
                    }
                val labels = buildList {
                    if (f.fish > 0) add(w("Fish", "Рыба") + " × " + f.fish)
                    if (f.stone) add(w("Menhir", "Менгир"))
                    if (f.mushrooms > 0) add(w("Mushrooms", "Грибы") + " × " + f.mushrooms)
                    f.animals.forEach { animal ->
                        add(
                            when (animal) {
                                "MAMMOTH" -> w("Mammoth", "Мамонт")
                                "TIGER" -> w("Tiger", "Тигр")
                                "AUROCHS" -> w("Aurochs", "Тур")
                                else -> w("Deer", "Олень")
                            }
                        )
                    }
                }
                Detail(type + (if (labels.isEmpty()) "" else " · " + labels.joinToString()))
            }
            Detail(w("Catalog ID", "Код в каталоге") + " · " + tile.id)
            if (room != null && inspectedPoint != null)
                Secondary(
                    w("Pin this tile in chat", "Отметить тайл в чате"),
                    {
                        model.chat("pin", point = inspectedPoint)
                        inspect = null
                        panel("chat")
                    },
                    "pin-tile",
                    room.connected,
                )
        }
    }
}

@Composable
private fun ScoreRow(index: Int, p: Player) {
    Row(
        Modifier.fillMaxWidth().padding(vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(Modifier.size(10.dp).background(ClanColors[index], CircleShape))
        Text(p.name, Modifier.weight(1f), color = Paper)
        Text(p.score.toString(), color = Ember, fontWeight = FontWeight.Bold)
    }
}
