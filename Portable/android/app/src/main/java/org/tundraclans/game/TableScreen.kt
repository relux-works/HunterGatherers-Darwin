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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

@Composable
internal fun TableScreen(model: TableModel, game: Game, room: RoomView?, panel: (String) -> Unit) {
    val w = LocalWords.current
    val land by
        produceState<Map<String, Land>>(emptyMap(), game.deck) {
            value = model.art.definitions(game.deck)
        }
    var selected by
        remember(game.record.optString("seed"), game.board.size, game.phase) {
            mutableStateOf<Position?>(null)
        }
    var rotation by remember(game.hand) { mutableIntStateOf(0) }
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
    val myTurn = room == null || room.connected && room.seat == game.current
    val active = myTurn && !model.busy && !game.finished
    val coords = remember(game.placements) { game.placements.map { it.cell }.distinct() }
    fun pickCell(cell: Cell) {
        val options = game.placements.filter { it.cell == cell }
        val p = options.firstOrNull { it.rotation == rotation } ?: options.firstOrNull() ?: return
        selected = p
        rotation = p.rotation
    }
    fun step() {
        if (coords.isEmpty()) return
        val next = coords[(coords.indexOf(selected?.cell) + 1).mod(coords.size)]
        pickCell(next)
        focus = next
    }
    fun pick(cell: Cell, at: Anchor) {
        if (active && game.phase == "place" && cell in coords) {
            pickCell(cell)
            return
        }
        val tile = game.board.firstOrNull { it.cell == cell } ?: return
        if (active && game.phase == "action") {
            val near =
                markers(game)
                    .filter { it.cell == cell }
                    .map {
                        val a = it.point
                        val dx = a.x - at.x
                        val dy = a.y - at.y
                        it.option to (dx * dx + dy * dy)
                    }
                    .sortedBy { it.second }
            if (near.isNotEmpty() && near.first().second < .12f) {
                val same =
                    near
                        .filter { kotlin.math.abs(it.second - near.first().second) < .002f }
                        .map { it.first }
                action = same[(same.indexOf(action) + 1).mod(same.size)]
                return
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
                Heading(w("The valley is complete", "Долина собрана"))
                Text(
                    game.winners.joinToString { game.players[it].name },
                    color = Ember,
                    fontWeight = FontWeight.Bold,
                )
                Detail(
                    w(
                        "Highest final score wins; ties share victory.",
                        "Побеждает клан с наибольшим счётом. При равенстве победа общая.",
                    )
                )
                for ((i, p) in game.players.withIndex()) ScoreRow(i, p)
                Primary(w("Return to camp", "Вернуться в лагерь"), model::camp, "return-camp")
            } else {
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
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        HandTile(
                            game,
                            model.prefs,
                            land[game.hand],
                            model.art,
                            rotation,
                            Modifier.size(66.dp)
                                .clickable {
                                    inspect = land[game.hand]
                                    inspectedPoint = null
                                }
                                .semantics {
                                    contentDescription =
                                        w("Inspect current tile", "Сведения о тайле")
                                },
                        )
                        Column {
                            Text(
                                if (game.bonus) w("Menhir bonus", "Бонус менгира")
                                else w("Tile in hand", "Тайл в руке"),
                                color = Paper,
                                fontWeight = FontWeight.Bold,
                            )
                            Detail(
                                w("Regular tiles left", "Обычных тайлов осталось") +
                                    ": " +
                                    game.remaining
                            )
                        }
                    }
                    if (model.prefs.hints)
                        Detail(
                            w(
                                "Tap a + cell or choose one below. Rivers, forest and grass must match every neighbour.",
                                "Нажмите клетку с + или выберите её кнопкой. Реки, лес и луг должны совпасть со всеми соседями.",
                            )
                        )
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Secondary(
                            w("Rotate ↻", "Повернуть ↻"),
                            {
                                rotation = (rotation + 1) % 4
                                selected = selected?.copy(rotation = rotation)
                            },
                            "rotate",
                            active,
                        )
                        Secondary(w("Next cell", "Другая клетка"), ::step, "next-cell", active)
                    }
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
                    if (model.prefs.hints)
                        Detail(
                            w(
                                "Choose a numbered feature, or leave this tile empty.",
                                "Выберите участок с номером или оставьте тайл пустым.",
                            )
                        )
                    for ((i, opt) in game.actions.withIndex()) {
                        if (opt.role == "pass") continue
                        val color by
                            animateColorAsState(
                                if (action?.id == opt.id) Color(0xff42583f) else Pine,
                                label = "action",
                            )
                        Surface(
                            onClick = {
                                action = opt
                                if (opt.role == "recall") focus = opt.cell
                            },
                            color = color,
                            shape = RoundedCornerShape(8.dp),
                            border =
                                BorderStroke(
                                    1.dp,
                                    if (action?.id == opt.id) Ember else Soft.copy(alpha = .28f),
                                ),
                            modifier = Modifier.fillMaxWidth().testTag("action-${opt.id}"),
                        ) {
                            Text(
                                (if (opt.anchor != null) "${i+1} · " else "") + w.role(opt.role),
                                Modifier.padding(12.dp),
                                color = Paper,
                            )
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
            if (myTurn && !game.finished) {
                HorizontalDivider(color = Soft.copy(alpha = .22f))
                Row(
                    Modifier.fillMaxWidth().padding(8.dp),
                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    if (game.phase == "place") {
                        Primary(
                            w("Place tile", "Положить тайл"),
                            { selected?.let { model.move(it.move()) } },
                            "place",
                            active && selected in game.placements,
                            Modifier.fillMaxWidth(),
                        )
                    } else {
                        val pass = game.actions.firstOrNull { it.role == "pass" }
                        if (pass != null)
                            FilterChip(
                                selected = action == pass,
                                onClick = { action = pass },
                                enabled = active,
                                label = { Text(w.role("pass")) },
                                modifier = Modifier.heightIn(min = 48.dp).testTag("action-pass"),
                            )
                        Primary(
                            w("Confirm action", "Подтвердить"),
                            { action?.let { model.move(it.move()) } },
                            "confirm-action",
                            active && action != null,
                            Modifier.weight(1f),
                        )
                    }
                }
            }
        }
    }
    Column(Modifier.fillMaxSize().padding(horizontal = 10.dp, vertical = 5.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                modeTitle(game.mode),
                color = Paper,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier.weight(1f),
            )
            if (room != null && room.member.isNotEmpty())
                TextButton(onClick = { panel("chat") }, modifier = Modifier.testTag("chat")) {
                    Text(w("Chat", "Чат") + (if (room.unread > 0) " · ${room.unread}" else ""))
                }
            TextButton(onClick = { menu = true }, modifier = Modifier.testTag("table-menu")) {
                Text(w("Table menu", "Меню стола"))
            }
        }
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
                else w("Offline · last confirmed board", "Офлайн · последнее подтверждённое поле")
            )
        BoxWithConstraints(Modifier.fillMaxSize()) {
            if (maxWidth >= 620.dp) {
                Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    BoardCanvas(
                        game,
                        model.prefs,
                        model.art,
                        land,
                        selected,
                        action,
                        myTurn,
                        focus,
                        ::pick,
                        Modifier.weight(1f).fillMaxHeight(),
                    )
                    Surface(
                        Modifier.widthIn(min = 235.dp, max = 315.dp).fillMaxHeight(),
                        color = Pine,
                        shape = RoundedCornerShape(14.dp),
                    ) {
                        controls()
                    }
                }
            } else {
                Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    BoardCanvas(
                        game,
                        model.prefs,
                        model.art,
                        land,
                        selected,
                        action,
                        myTurn,
                        focus,
                        ::pick,
                        Modifier.fillMaxWidth().weight(.52f),
                    )
                    Surface(
                        Modifier.fillMaxWidth().weight(.48f),
                        color = Pine,
                        shape = RoundedCornerShape(14.dp),
                    ) {
                        controls()
                    }
                }
            }
        }
    }
    if (menu)
        Sheet(w("Table menu", "Меню стола"), { menu = false }) {
            Detail(modeTitle(game.mode) + " · " + deckTitle(game.deck))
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
            Detail(tile.id)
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
