package org.tundraclans.game

import android.graphics.Bitmap
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle

@Composable
internal fun NativeApp(model: TableModel, openArchive: () -> Unit, askMic: (Boolean) -> Unit) {
    val w = LocalWords.current
    val room by model.rooms.view.collectAsStateWithLifecycle()
    val audio by model.voice.state.collectAsStateWithLifecycle()
    val peers by model.voice.peers.collectAsStateWithLifecycle()
    var panel by rememberSaveable { mutableStateOf<String?>(null) }
    val snack = remember { SnackbarHostState() }
    val game =
        when (model.page) {
            Page.LOBBY,
            Page.ONLINE_SETUP,
            Page.ONLINE_TABLE -> room?.game
            else -> model.local
        }
    LaunchedEffect(room?.phase, model.page) {
        if (model.page == Page.LOBBY && room?.game != null) model.go(Page.ONLINE_TABLE)
    }
    LaunchedEffect(room?.terminal, room?.connected) {
        if (room?.terminal == true || room?.connected != true) model.voice.stop()
    }
    LaunchedEffect(room?.roster) { model.voice.refreshPermissions() }
    val warning = model.warning
    LaunchedEffect(warning) {
        if (warning != null) {
            val msg =
                when (warning) {
                    "connection" ->
                        w(
                            "Unable to reach the room server. Try again when you have a connection.",
                            "Нет связи с сервером комнаты. Повторите после подключения.",
                        )
                    "endpoint" ->
                        w(
                            "Enter the HTTPS address of the room server.",
                            "Введите HTTPS-адрес сервера комнаты.",
                        )
                    "invite" ->
                        w(
                            "Enter a valid game invitation or its six-character room code.",
                            "Введите корректную ссылку-приглашение или код комнаты из шести символов.",
                        )
                    "existing-seat" ->
                        w(
                            "Your saved seat has been kept. Return to your existing room before opening another invitation.",
                            "Существующее место сохранено. Вернитесь в свою комнату перед открытием нового приглашения.",
                        )
                    "missing" ->
                        w(
                            "The server no longer recognizes this seat or room.",
                            "Сервер больше не признаёт это место или комнату.",
                        )
                    "conflict" ->
                        w(
                            "The room changed. Check the current board before trying again.",
                            "Комната изменилась. Сверьте поле перед повтором.",
                        )
                    "storage" ->
                        w(
                            "The current change could not be saved to this device.",
                            "Не удалось записать текущее изменение на устройство.",
                        )
                    "restore" ->
                        w(
                            "The save could not be read. Its original copy has been kept.",
                            "Не удалось прочитать сохранение. Его исходная копия сохранена.",
                        )
                    "microphone" ->
                        w(
                            "Microphone access was not granted; you can still listen and play.",
                            "Доступ к микрофону не предоставлен. Вы по-прежнему можете слушать и играть.",
                        )
                    "voice" ->
                        w(
                            "Voice is unavailable for this room.",
                            "Голосовая связь для этой комнаты недоступна.",
                        )
                    "pending-chat" ->
                        w(
                            "Send the pending message before writing another.",
                            "Сначала отправьте сообщение, ожидающее подтверждения.",
                        )
                    else ->
                        w(
                            "The action could not be completed. Your last confirmed state is kept.",
                            "Не удалось выполнить действие. Последнее подтверждённое состояние сохранено.",
                        )
                }
            model.clearWarning()
            snack.showSnackbar(msg)
        }
    }
    BackHandler(enabled = panel != null || model.page != Page.CAMP) {
        if (panel != null) panel = null else model.camp()
    }
    Scaffold(
        containerColor = Night,
        snackbarHost = { SnackbarHost(snack) },
        modifier = Modifier.fillMaxSize().semantics { testTagsAsResourceId = true },
    ) { insets ->
        Column(Modifier.fillMaxSize().padding(insets)) {
            val tableHasToolbar =
                game != null && (model.page == Page.LOCAL_TABLE || model.page == Page.ONLINE_TABLE)
            if (!tableHasToolbar) {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 3.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    TextButton(
                        onClick = {
                            panel = null
                            model.camp()
                        },
                        modifier = Modifier.testTag("camp"),
                    ) {
                        Text("△", fontSize = 28.sp, color = Ember)
                        Spacer(Modifier.width(6.dp))
                        Text(
                            "Tundra Clans",
                            color = Paper,
                            fontFamily = DisplayFace,
                            fontSize = 25.sp,
                            fontWeight = FontWeight.Bold,
                        )
                    }
                    Spacer(Modifier.weight(1f))
                    TextButton(
                        onClick = { panel = "guide" },
                        modifier = Modifier.testTag("guide"),
                    ) {
                        Text(w("Guide", "Правила"))
                    }
                    TextButton(
                        onClick = { panel = "settings" },
                        modifier = Modifier.testTag("settings"),
                    ) {
                        Text(w("Settings", "Настройки"))
                    }
                }
                HorizontalDivider(color = Soft.copy(alpha = .17f))
            }
            if (
                panel == null &&
                    room?.connected == true &&
                    (model.page == Page.LOBBY || model.page == Page.ONLINE_TABLE)
            ) {
                VoiceSubscriptionNotice(audio, peers, room!!.roster) { panel = "voice" }
            }
            if (audio == AudioState.SPEAKING)
                TextButton(
                    onClick = { model.voice.microphone(false) },
                    modifier = Modifier.testTag("quick-mute"),
                ) {
                    Text(
                        w("● Microphone on · mute", "● Микрофон включён · выключить"),
                        color = Ember,
                    )
                }
            if (model.busy && !tableHasToolbar)
                LinearProgressIndicator(Modifier.fillMaxWidth(), color = Ember)
            when (model.page) {
                Page.CAMP -> Camp(model, room, { panel = it }, openArchive)
                Page.LOCAL_SETUP -> ReadablePane { LocalSetup(model) }
                Page.ONLINE_SETUP -> ReadablePane { OnlineSetup(model) }
                Page.LOBBY ->
                    if (room != null) Lobby(model, room!!, { panel = it })
                    else PendingSeat(model) { panel = "forget" }
                Page.LOCAL_TABLE,
                Page.ONLINE_TABLE ->
                    if (game != null)
                        TableScreen(
                            model,
                            game,
                            if (model.page == Page.ONLINE_TABLE) room else null,
                            { panel = it },
                        )
                    else PendingSeat(model) { panel = "forget" }
            }
        }
    }
    when (panel) {
        "guide" -> Guide { panel = null }
        "settings" -> Settings(model, game, { panel = null }, openArchive)
        "chat" -> room?.let { ChatPanel(model, it) { panel = null } }
        "voice" -> room?.let { VoicePanel(model, it, audio, askMic) { panel = null } }
        "leave" ->
            Sheet(w("Leave this room?", "Покинуть комнату?"), { panel = null }) {
                Detail(
                    w(
                        "Your seat will be released once the server confirms.",
                        "Место освободится после подтверждения сервера.",
                    )
                )
                Primary(
                    w("Leave lobby", "Покинуть комнату"),
                    {
                        panel = null
                        model.leaveRoom(false)
                    },
                    "confirm-leave",
                )
            }
        "forget" ->
            Sheet(w("Forget this room?", "Забыть комнату?"), { panel = null }) {
                Detail(
                    w(
                        "This removes your seat key from this device. The remote scores stay unchanged. A new seat cannot replace you during play; the other clans may be unable to finish.",
                        "Ключ места будет удалён с устройства. Счёт на сервере сохранится. Заменить занятую сторону в начавшейся партии нельзя, и другие кланы могут потерять возможность закончить игру.",
                    )
                )
                Primary(
                    w("Forget on this device", "Забыть на этом устройстве"),
                    {
                        panel = null
                        model.leaveRoom(true)
                    },
                    "confirm-forget",
                )
            }
    }
    if (model.archiveFailure)
        Sheet(w("Web table unavailable", "Веб-стол недоступен"), model::dismissArchiveFailure) {
            Detail(
                w(
                    "The system web display closed unexpectedly. Your previous games remain on this device. You can continue at the native table, or update Android System WebView or Chrome before trying again.",
                    "Системный веб-экран неожиданно закрылся. Прежние сохранения остались на устройстве. Можно продолжить за нативным столом или обновить Android System WebView либо Chrome перед повторной попыткой.",
                )
            )
            Secondary(
                w("Try the web table again", "Ещё раз открыть веб-стол"),
                openArchive,
                "archive-retry",
            )
        }
    if (model.pendingImport != null)
        Sheet(w("Import archived game?", "Перенести архивную партию?"), model::cancelImport) {
            Detail(
                w(
                    "The original stays in the archive. This replaces the native local match after its move history is validated.",
                    "Оригинал останется в архиве. После проверки ходов эта партия заменит местное сохранение нативной версии.",
                )
            )
            Primary(
                w("Import match", "Перенести партию"),
                model::acceptImport,
                "confirm-import",
                !model.busy,
            )
        }
}

@Composable
private fun Camp(model: TableModel, room: RoomView?, panel: (String) -> Unit, archive: () -> Unit) {
    val w = LocalWords.current
    val picture by produceState<Bitmap?>(null) { value = model.art.cover() }
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        BoxWithConstraints(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Pine)
        ) {
            val wide = maxWidth > 650.dp
            Box(Modifier.fillMaxWidth().height(if (wide) 330.dp else 365.dp)) {
                picture?.let {
                    Image(
                        it.asImageBitmap(),
                        null,
                        Modifier.fillMaxSize(),
                        contentScale = ContentScale.Crop,
                        alignment = Alignment.CenterEnd,
                    )
                }
                NorthernLight(model.prefs.atmosphere, Modifier.fillMaxSize())
                Box(
                    Modifier.fillMaxSize()
                        .background(
                            if (wide)
                                Brush.horizontalGradient(
                                    listOf(
                                        Night.copy(alpha = .93f),
                                        Night.copy(alpha = .55f),
                                        Color.Transparent,
                                    )
                                )
                            else
                                Brush.verticalGradient(
                                    0f to Color.Transparent,
                                    .30f to Night.copy(alpha = .04f),
                                    .58f to Night.copy(alpha = .50f),
                                    1f to Night.copy(alpha = .96f),
                                )
                        )
                )
                Column(
                    Modifier.align(Alignment.BottomStart).padding(20.dp).widthIn(max = 450.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Surface(shape = RoundedCornerShape(4.dp), color = Night.copy(alpha = .78f)) {
                        Text(
                            w("2–5 players · Tile strategy", "2–5 игроков · Игра на тайлах"),
                            Modifier.padding(horizontal = 7.dp, vertical = 3.dp),
                            fontSize = 12.sp,
                            color = Ember,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                    Text(
                        "Tundra Clans",
                        fontFamily = DisplayFace,
                        fontWeight = FontWeight.Bold,
                        fontSize = 48.sp,
                        lineHeight = 48.sp,
                        color = Paper,
                    )
                    Detail(
                        w(
                            "Trace a river, shelter a clan, and build a valley together.",
                            "Проложите реку, укройте клан от зимы и соберите северную долину вместе.",
                        )
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Primary(
                            w("Local game", "За одним столом"),
                            { model.go(Page.LOCAL_SETUP) },
                            "new-local",
                            !model.busy,
                        )
                        Secondary(
                            w("Online", "По сети"),
                            {
                                if (model.rooms.hasSeat) model.resumeRoom()
                                else model.go(Page.ONLINE_SETUP)
                            },
                            "online",
                            !model.busy,
                        )
                    }
                }
            }
        }
        if (model.local != null)
            Surface(shape = RoundedCornerShape(12.dp), color = Pine) {
                Row(
                    Modifier.fillMaxWidth().padding(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        Heading(modeTitle(model.local!!.mode))
                        Detail(
                            w("Saved table", "Сохранённая партия") +
                                " · " +
                                model.local!!.board.size
                        )
                    }
                    Primary(
                        w("Resume", "Продолжить"),
                        { model.go(Page.LOCAL_TABLE) },
                        "resume-local",
                        !model.busy,
                    )
                }
            }
        if (model.unreadableSave)
            Detail(
                w(
                    "A previous native save cannot be opened. Start a new match to replace it.",
                    "Предыдущее нативное сохранение не открывается. Его можно заменить новой партией.",
                )
            )
        if (room != null)
            Secondary(
                w("Return to room", "Вернуться в комнату") + " " + room.code,
                model::resumeRoom,
                "resume-room",
                !model.busy,
            )
        Heading(w("Ruleset", "Набор правил"))
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            if (maxWidth >= 650.dp)
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    for (mode in listOf(TUNDRA, CLASSIC)) RuleCard(model, mode, Modifier.weight(1f))
                }
            else
                Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                    for (mode in listOf(TUNDRA, CLASSIC)) RuleCard(model, mode)
                }
        }
        TextButton(onClick = archive, modifier = Modifier.testTag("archive")) {
            Text(w("Web table & previous saved games", "Открыть веб-стол и прежние сохранения"))
        }
    }
}

@Composable
private fun RuleCard(model: TableModel, mode: String, modifier: Modifier = Modifier) {
    val w = LocalWords.current
    Surface(
        onClick = { model.updatePrefs(model.prefs.copy(mode = mode)) },
        shape = RoundedCornerShape(12.dp),
        color = if (mode == model.prefs.mode) Color(0xff304438) else Pine,
        border =
            BorderStroke(
                1.dp,
                if (mode == model.prefs.mode) Ember else Soft.copy(alpha = .2f),
            ),
        modifier = modifier.fillMaxWidth().testTag("pack-$mode"),
    ) {
        Row(Modifier.padding(15.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Heading(modeTitle(mode))
                Detail(
                    if (mode == TUNDRA)
                        w(
                            "Your first hut becomes a winter camp.",
                            "Первая хижина становится зимовьем.",
                        )
                    else
                        w(
                            "Original decks, artwork and scoring.",
                            "Исходные колоды, иллюстрации и правила подсчёта.",
                        )
                )
            }
            RadioButton(selected = mode == model.prefs.mode, onClick = null)
        }
    }
}

@Composable
private fun ReadablePane(content: @Composable () -> Unit) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Box(Modifier.widthIn(max = 680.dp).fillMaxHeight()) { content() }
    }
}

@Composable
private fun LocalSetup(model: TableModel) {
    val w = LocalWords.current
    val defaults =
        if (w.russian) listOf("Кедр", "Ива", "Лиственница", "Ольха", "Можжевельник")
        else listOf("Cedar", "Willow", "Larch", "Alder", "Juniper")
    var count by rememberSaveable { mutableIntStateOf(2) }
    var names by rememberSaveable { mutableStateOf(ArrayList(defaults)) }
    var confirm by rememberSaveable { mutableStateOf(false) }
    fun start() {
        confirm = false
        model.start(names.take(count).map(String::trim), model.prefs.mode, model.prefs.deck)
    }
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Heading(w("Set the table", "Подготовка стола"), large = true)
        Detail(
            modeTitle(model.prefs.mode) +
                " · " +
                w("2–5 clans on one device", "2–5 кланов за одним экраном")
        )
        if (model.prefs.mode == CLASSIC) {
            Heading(w("Deck", "Колода"))
            Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                for (d in listOf(NEW_DECK, OLD_DECK)) FilterChip(
                    selected = model.prefs.deck == d,
                    onClick = { model.updatePrefs(model.prefs.copy(deck = d)) },
                    label = { Text(deckTitle(d)) },
                    modifier = Modifier.testTag("deck-$d"),
                )
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            for (i in 2..5) FilterChip(
                selected = count == i,
                onClick = { count = i },
                label = { Text("$i") },
                modifier = Modifier.testTag("players-$i"),
            )
        }
        repeat(count) { i ->
            OutlinedTextField(
                value = names[i],
                onValueChange = { v ->
                    if (v.length <= 64) names = ArrayList(names).apply { set(i, v) }
                },
                singleLine = true,
                label = { Text(w("Clan", "Клан") + " " + (i + 1)) },
                modifier = Modifier.fillMaxWidth().testTag("player-$i"),
            )
        }
        Primary(
            w("Deal tiles", "Разложить тайлы"),
            { if (model.local != null || model.unreadableSave) confirm = true else start() },
            "deal",
            names.take(count).all { it.isNotBlank() } && !model.busy,
        )
    }
    if (confirm)
        Sheet(w("Replace the local game?", "Заменить местную партию?"), { confirm = false }) {
            Detail(
                w(
                    "This deal replaces the current native local save. Archived and online rooms keep their own records.",
                    "Новая партия заменит текущее нативное сохранение. Архив и сетевые комнаты сохраняются отдельно.",
                )
            )
            Primary(
                w("Start new game", "Начать новую партию"),
                ::start,
                "replace-local",
                !model.busy,
            )
        }
}

@Composable
internal fun PendingSeat(model: TableModel, forget: () -> Unit) {
    val w = LocalWords.current
    Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Heading(w("Reconnect to your room", "Восстановить комнату"))
        Detail(
            w(
                "The room request is saved on this device. Retry with a connection.",
                "Запрос комнаты сохранён на устройстве. Повторите при подключении.",
            )
        )
        Primary(w("Retry", "Повторить"), model::resumeRoom, "retry-room", !model.busy)
        Secondary(
            w("Forget pending room", "Забыть запрос комнаты"),
            forget,
            "forget-pending",
            !model.busy,
        )
    }
}
