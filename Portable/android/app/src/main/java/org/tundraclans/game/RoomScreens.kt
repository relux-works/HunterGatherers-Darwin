package org.tundraclans.game

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.util.Locale

@Composable
internal fun OnlineSetup(model: TableModel) {
    val w = LocalWords.current
    val context = LocalContext.current
    var join by rememberSaveable { mutableStateOf(false) }
    var name by rememberSaveable { mutableStateOf("") }
    var endpoint by rememberSaveable { mutableStateOf(model.prefs.endpoint) }
    var code by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(model.pendingInvite) {
        model.pendingInvite?.let { invite ->
            join = true
            endpoint = invite.endpoint
            code = invite.code
            model.consumedInvite()
        }
    }
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Heading(w("Online table", "Сетевая партия"), large = true)
        Detail(
            w(
                "Use the same game server as your friends. The host shares a six-character room code.",
                "Выберите тот же сервер, что и друзья. Ведущий поделится кодом из шести символов.",
            )
        )
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(
                selected = !join,
                onClick = { join = false },
                label = { Text(w("Host", "Создать")) },
                modifier = Modifier.testTag("host-tab"),
            )
            FilterChip(
                selected = join,
                onClick = { join = true },
                label = { Text(w("Join", "Войти")) },
                modifier = Modifier.testTag("join-tab"),
            )
        }
        if (join)
            Secondary(
                w("Paste invitation", "Вставить приглашение"),
                {
                    val clip = context.getSystemService(ClipboardManager::class.java).primaryClip
                    val item = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)
                    // Read only literal text or a link after the player's explicit tap.
                    val raw = item?.text?.toString() ?: item?.uri?.toString().orEmpty()
                    model.reviewInvite(raw)
                },
                "paste-invitation",
            )
        OutlinedTextField(
            endpoint,
            { endpoint = it.trim() },
            label = { Text(w("Game server URL", "Адрес игрового сервера")) },
            placeholder = { Text("https://…") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth().testTag("endpoint"),
        )
        OutlinedTextField(
            name,
            { if (it.length <= 64) name = it },
            label = { Text(w("Your clan name", "Название вашего клана")) },
            singleLine = true,
            modifier = Modifier.fillMaxWidth().testTag("room-name"),
        )
        if (join)
            OutlinedTextField(
                code,
                { code = it.trim().uppercase(Locale.ROOT).take(6) },
                label = { Text(w("Room code", "Код комнаты")) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth().testTag("room-code"),
            )
        else
            Detail(
                w("Ruleset", "Набор правил") +
                    ": " +
                    modeTitle(model.prefs.mode) +
                    " · New Horizons"
            )
        val valid =
            runCatching { RoomBackend.base(endpoint) }.isSuccess &&
                name.isNotBlank() &&
                (!join || Regex("[A-Z2-9]{6}").matches(code))
        Primary(
            if (join) w("Join room", "Войти в комнату") else w("Create room", "Создать комнату"),
            { model.openRoom(endpoint, name, if (join) code else null) },
            "submit-room",
            valid && !model.busy,
        )
    }
}

@Composable
internal fun Lobby(model: TableModel, room: RoomView, open: (String) -> Unit) {
    val w = LocalWords.current
    val context = LocalContext.current
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Heading(w("Around the fire", "Кланы у костра"), large = true)
        Detail(modeTitle(room.mode))
        Text(
            room.code,
            style = MaterialTheme.typography.displaySmall,
            color = Ember,
            fontWeight = FontWeight.Bold,
            modifier = Modifier.testTag("lobby-code"),
        )
        Row(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            Secondary(
                w("Copy code", "Скопировать код"),
                {
                    context
                        .getSystemService(ClipboardManager::class.java)
                        .setPrimaryClip(ClipData.newPlainText("Tundra Clans", room.code))
                },
                "copy-room",
            )
            Secondary(
                w("Invite", "Пригласить"),
                {
                    val i =
                        Intent(Intent.ACTION_SEND)
                            .setType("text/plain")
                            .putExtra(Intent.EXTRA_TEXT, model.rooms.invite)
                    context.startActivity(Intent.createChooser(i, null))
                },
                "invite",
            )
        }
        TextButton(
            onClick = {
                val link = NativeInvite(room.endpoint, room.code).appLink
                context
                    .getSystemService(ClipboardManager::class.java)
                    .setPrimaryClip(ClipData.newPlainText("Tundra Clans", link))
            },
            modifier = Modifier.testTag("copy-app-invite"),
        ) {
            Text(w("Copy app invitation", "Скопировать ссылку для приложения"))
        }
        for ((i, name) in room.players.withIndex()) Text(
            "●  " + name + (if (i == room.seat) w("  · you", "  · вы") else ""),
            color = ClanColors[i],
        )
        if (!room.connected)
            Detail(
                if (room.terminal)
                    w(
                        "This room or seat is no longer available on the server.",
                        "Комната или место больше недоступны на сервере.",
                    )
                else
                    w(
                        "Offline. Showing the saved room.",
                        "Офлайн. Показано сохранённое состояние комнаты.",
                    )
            )
        if (!room.stored)
            Detail(
                w(
                    "Keep the app open: this room update could not be saved.",
                    "Оставьте приложение открытым: новое состояние комнаты не удалось записать.",
                )
            )
        if (room.host)
            Primary(
                w("Start match", "Начать партию"),
                model::startRoom,
                "start-room",
                room.connected && room.players.size >= 2 && !model.busy,
            )
        else
            Detail(
                w(
                    "The host starts when everyone is here.",
                    "Ведущий начнёт партию, когда все присоединятся.",
                )
            )
        if (room.member.isNotEmpty())
            Secondary(
                w("Room chat", "Чат комнаты") + (if (room.unread > 0) " · ${room.unread}" else ""),
                { open("chat") },
                "lobby-chat",
            )
        if (room.voice)
            Secondary(w("Voice channel", "Голосовая связь"), { open("voice") }, "lobby-voice")
        TextButton(onClick = { open(if (room.terminal) "forget" else "leave") }) {
            Text(
                if (room.terminal) w("Forget room", "Забыть комнату")
                else w("Leave lobby", "Покинуть комнату")
            )
        }
    }
}

@Composable
internal fun ChatPanel(model: TableModel, room: RoomView, close: () -> Unit) {
    val w = LocalWords.current
    val context = LocalContext.current
    val preferences =
        remember(context) {
            context.getSharedPreferences("native-chat-filters", Context.MODE_PRIVATE)
        }
    var hidden by
        remember(room.tableId) {
            mutableStateOf(preferences.getStringSet(room.tableId, emptySet()).orEmpty().toSet())
        }
    fun hide(ids: Set<String>) {
        hidden = ids
        preferences.edit().putStringSet(room.tableId, ids).apply()
    }
    val draftKey = "draft/${room.tableId}/${room.member}"
    var draft by
        remember(draftKey) { mutableStateOf(ChatDraft.read(preferences.getString(draftKey, null))) }
    val latest by rememberUpdatedState(draft)
    fun saveDraft(d: ChatDraft) {
        val edit = preferences.edit()
        if (d == ChatDraft()) edit.remove(draftKey) else edit.putString(draftKey, d.encode())
        edit.apply()
    }
    LaunchedEffect(draft) {
        kotlinx.coroutines.delay(240)
        saveDraft(draft)
    }
    DisposableEffect(draftKey) { onDispose { saveDraft(latest) } }
    val reply = draft.reply
    val validText = nativeChatText(draft.text)

    var selected by rememberSaveable(room.code) { mutableStateOf<Int?>(null) }
    val shown = room.messages.filter { it.member !in hidden }
    val list = rememberLazyListState()
    var previousCount by remember { mutableIntStateOf(0) }
    LaunchedEffect(room.messages.lastOrNull()?.seq, room.pendingChat, hidden) {
        if (
            shown.isNotEmpty() &&
                (previousCount == 0 ||
                    (list.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0) >=
                        previousCount - 2)
        )
            list.scrollToItem(shown.lastIndex)
        previousCount = shown.size
        model.rooms.markChatRead()
        draft = draft.acknowledged(room.messages, room.member)
    }
    Sheet(w("Room chat", "Чат комнаты"), close) {
        if (!room.connected)
            Detail(w("Offline · last received messages", "Офлайн · последние полученные сообщения"))
        if (hidden.isNotEmpty())
            TextButton(onClick = { hide(emptySet()) }) {
                Text(w("Show hidden members", "Показать скрытых участников"))
            }
        if (shown.isEmpty())
            Detail(w("Start the conversation at your table.", "Начните разговор за вашим столом."))
        else
            LazyColumn(
                Modifier.fillMaxWidth().height(205.dp).testTag("messages"),
                state = list,
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                items(shown, key = { it.seq }) { m ->
                    Column(
                        Modifier.fillMaxWidth().clickable {
                            selected = if (selected == m.seq) null else m.seq
                        }
                    ) {
                        Text(
                            m.name,
                            color = Ember,
                            fontWeight = FontWeight.Bold,
                            style = MaterialTheme.typography.labelMedium,
                        )
                        m.replyTo?.let { seq ->
                            val parent = shown.firstOrNull { it.seq == seq }
                            Detail(
                                "↳ " +
                                    (parent?.let { it.name + ": " + it.text.take(60) }
                                        ?: w("Earlier message", "Предыдущее сообщение"))
                            )
                        }
                        when (m.type) {
                            "reaction" -> Text(reactionName(w, m.reaction), color = Paper)
                            "pin" ->
                                TextButton(
                                    onClick = {
                                        m.point?.let {
                                            if (room.game != null) {
                                                model.mark(it)
                                                close()
                                                model.go(Page.ONLINE_TABLE)
                                            }
                                        }
                                    }
                                ) {
                                    Text("⌖ ${m.point?.x}, ${m.point?.y}  " + m.text)
                                }
                            else -> Text(m.text, color = Paper)
                        }
                        if (selected == m.seq)
                            Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                                TextButton(
                                    onClick = {
                                        draft = draft.copy(reply = m.seq)
                                        selected = null
                                    }
                                ) {
                                    Text(w("Reply", "Ответить"))
                                }
                                if (m.member != room.member)
                                    TextButton(
                                        onClick = {
                                            hide(hidden + m.member)
                                            selected = null
                                        }
                                    ) {
                                        Text(w("Hide for me", "Скрыть у меня"))
                                    }
                            }
                    }
                }
            }
        reply?.let { seq ->
            TextButton(onClick = { draft = draft.copy(reply = null) }) {
                Text(
                    w("Reply to", "Ответ для") +
                        " " +
                        (room.messages.firstOrNull { it.seq == seq }?.name ?: "#" + seq) +
                        "  ×"
                )
            }
        }
        OutlinedTextField(
            draft.text,
            { if (it.length <= 1400) draft = draft.copy(text = it) },
            isError = draft.text.isNotBlank() && validText == null,
            supportingText =
                if (draft.text.isNotBlank() && validText == null)
                    ({
                        Text(
                            w(
                                "Use up to 280 visible characters on one line.",
                                "До 280 видимых символов в одной строке.",
                            )
                        )
                    })
                else null,
            label = { Text(w("Message", "Сообщение")) },
            maxLines = 3,
            modifier = Modifier.fillMaxWidth().testTag("chat-input"),
        )
        Primary(
            if (room.connected) w("Send", "Отправить")
            else w("Queue message", "Сохранить до подключения"),
            {
                val id = java.util.UUID.randomUUID().toString()
                draft = draft.submitting(id)
                saveDraft(draft)
                model.chat("text", draft.text, replyTo = reply, eventId = id)
            },
            "send-chat",
            validText != null && !room.pendingChat && !room.terminal && !model.busy,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            for (r in listOf("hello", "nice", "thanks", "wait")) TextButton(
                onClick = { model.chat("reaction", reaction = r) },
                enabled = room.connected && !room.pendingChat && !model.busy,
                contentPadding = PaddingValues(3.dp),
            ) {
                Text(reactionName(w, r), style = MaterialTheme.typography.labelMedium)
            }
        }
        if (room.pendingChat)
            Secondary(
                w("Retry pending message", "Повторить отправку"),
                model::retryChat,
                "retry-chat",
                room.connected && !model.busy,
            )
    }
}

private fun reactionName(w: Words, r: String) =
    when (r) {
        "hello" -> w("Hello", "Привет")
        "nice" -> w("Nice!", "Здорово!")
        "thanks" -> w("Thanks", "Спасибо")
        else -> w("Wait", "Подожди")
    }

@Composable
internal fun VoiceSubscriptionNotice(
    state: AudioState,
    peers: List<VoicePeer>,
    members: Set<String>,
    openVoice: (() -> Unit)? = null,
) {
    if (state != AudioState.LISTENING && state != AudioState.SPEAKING) return
    val unavailable = peers.filter { it.subscriptionFailed && it.id in members }
    if (unavailable.isEmpty()) return
    val w = LocalWords.current
    val notice = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
    if (openVoice != null) {
        TextButton(onClick = openVoice, modifier = notice.testTag("voice-reception-details")) {
            Text(
                w("Audio missing · Open voice channel", "Не всех слышно · Открыть голосовую связь"),
                color = Ember,
            )
        }
    } else {
        val names = unavailable.joinToString { peer ->
            peer.name.takeUnless { it.isBlank() || it == peer.id } ?: w("another player", "игрок")
        }
        Text(
            w(
                "Couldn’t receive a voice stream ($names). Disconnect audio, then join as a listener to try again.",
                "Не удалось подключить звук ($names). Отключите звук и снова подключитесь слушателем.",
            ),
            modifier = notice.testTag("voice-reception-notice"),
            color = Ember,
        )
    }
}

@Composable
internal fun HoldToTalk(
    state: AudioState,
    table: String,
    permitted: () -> Boolean,
    askPermission: () -> Unit,
    begin: () -> Long?,
    end: (Long) -> Unit,
) {
    val w = LocalWords.current
    var held by remember(table) { mutableStateOf<Long?>(null) }
    val permissionNow by rememberUpdatedState(permitted)
    val beginNow by rememberUpdatedState(begin)
    val endNow by rememberUpdatedState(end)
    val promptNow by rememberUpdatedState(askPermission)
    if (state != AudioState.LISTENING && !(state == AudioState.SPEAKING && held != null)) return
    Surface(
        color = MaterialTheme.colorScheme.surfaceVariant,
        shape = MaterialTheme.shapes.medium,
        modifier =
            Modifier.fillMaxWidth().testTag("voice-hold").pointerInput(table) {
                detectTapGestures(
                    onPress = {
                        if (!permissionNow()) {
                            promptNow()
                            return@detectTapGestures
                        }
                        val owner = beginNow() ?: return@detectTapGestures
                        val release = endNow
                        held = owner
                        try {
                            tryAwaitRelease()
                        } finally {
                            release(owner)
                            if (held == owner) held = null
                        }
                    }
                )
            },
    ) {
        Text(
            w("Hold to talk", "Удерживайте, чтобы говорить"),
            Modifier.padding(14.dp),
            color = Paper,
        )
    }
}

@Composable
internal fun VoicePanel(
    model: TableModel,
    room: RoomView,
    state: AudioState,
    askMic: (Boolean) -> Unit,
    close: () -> Unit,
) {
    val w = LocalWords.current
    val context = LocalContext.current
    val peers by model.voice.peers.collectAsStateWithLifecycle()
    val problem by model.voice.problem.collectAsStateWithLifecycle()
    Sheet(w("Voice channel", "Голосовая связь"), close) {
        if (room.connected) VoiceSubscriptionNotice(state, peers, room.roster)
        if (!room.connected || problem != null)
            Text(
                when {
                    !room.connected ->
                        w(
                            "Reconnect to the game room before joining audio.",
                            "Восстановите связь с комнатой перед подключением звука.",
                        )
                    problem == "permission" ->
                        w(
                            "Microphone access is off. You can listen, or enable Microphone in Android app permissions.",
                            "Доступ к микрофону отключён. Можно слушать или разрешить микрофон в настройках приложения Android.",
                        )
                    problem == "grant" ->
                        w(
                            "The room server could not grant audio access. Reconnect to this seat and retry.",
                            "Сервер комнаты не выдал доступ к звуку. Подключитесь к своему месту и повторите.",
                        )
                    problem == "endpoint" ->
                        w(
                            "The media address is unsupported. Use a secure WebSocket media server.",
                            "Адрес медиасервера не поддерживается. Используйте защищённый WebSocket.",
                        )
                    problem == "engine" ->
                        w(
                            "The native audio engine is unavailable on this device.",
                            "Нативный аудиодвижок недоступен на этом устройстве.",
                        )
                    problem == "transport" ->
                        w(
                            "Voice could not connect. Check your connection and try again. Your game is still open.",
                            "Не удалось подключить звук. Проверьте соединение и попробуйте ещё раз. Партия по-прежнему открыта.",
                        )
                    problem == "input" ->
                        w(
                            "This input cannot supply the microphone format. Listening is still available.",
                            "Этот источник не поддерживает формат микрофона. Вы по-прежнему можете слушать.",
                        )
                    problem == "mic-stopped" && state == AudioState.LISTENING ->
                        w(
                            "Your microphone is off. You are still listening. Turn it on again to speak.",
                            "Ваш микрофон выключен. Вы продолжаете слушать. Чтобы говорить, включите его снова.",
                        )
                    problem == "mic-stopped" ->
                        w(
                            "Voice disconnected while the microphone was stopping. Join again as a listener.",
                            "Голосовая связь прервалась при выключении микрофона. Подключитесь снова как слушатель.",
                        )
                    problem == "publish" ->
                        w(
                            "Your microphone is off. Check the audio input and Android permission before trying again.",
                            "Микрофон выключен. Проверьте устройство ввода и разрешение Android, затем повторите.",
                        )
                    else ->
                        w(
                            "Could not maintain the media connection. Check that the voice server is reachable, then join as a listener again.",
                            "Соединение с медиасервером недоступно. Проверьте подключение и повторно войдите слушателем.",
                        )
                },
                modifier = Modifier.testTag("voice-problem"),
                color = MaterialTheme.colorScheme.error,
            )
        Detail(
            w(
                "Listen first. Your microphone stays off until you enable it. Leaving the table or putting the app in the background disconnects audio.",
                "Сначала вы только слушаете. Микрофон включается отдельно. При выходе из стола или сворачивании приложения звук отключается.",
            )
        )
        Text(
            when (state) {
                AudioState.OFF -> w("Disconnected", "Нет подключения")
                AudioState.CONNECTING -> w("Connecting…", "Подключение…")
                AudioState.LISTENING ->
                    w("Listening · microphone off", "Слушаете · микрофон выключен")
                AudioState.SPEAKING -> w("Microphone on", "Микрофон включён")
            },
            color = if (state == AudioState.SPEAKING) Ember else Soft,
        )
        if (state == AudioState.OFF)
            Primary(
                w("Join as listener", "Подключиться слушателем"),
                model.voice::listen,
                "voice-listen",
                room.connected && room.voice,
            )
        if (state == AudioState.LISTENING || state == AudioState.SPEAKING)
            Primary(
                if (state == AudioState.SPEAKING) w("Mute microphone", "Выключить микрофон")
                else w("Enable microphone", "Включить микрофон"),
                {
                    if (state == AudioState.SPEAKING) model.voice.microphone(false)
                    else askMic(true)
                },
                "voice-mic",
            )
        if (state == AudioState.LISTENING || state == AudioState.SPEAKING) {
            HoldToTalk(
                state,
                room.tableId,
                {
                    ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) ==
                        PackageManager.PERMISSION_GRANTED
                },
                { askMic(false) },
                model.voice::beginHold,
                model.voice::endHold,
            )
            for (peer in peers) {
                Text(peer.name, color = Paper, fontWeight = FontWeight.Bold)
                Slider(
                    value = peer.volume,
                    onValueChange = { model.voice.volume(peer.id, it) },
                    modifier = Modifier.testTag("peer-volume"),
                )
                TextButton(
                    onClick = { model.voice.volume(peer.id, if (peer.volume == 0f) 1f else 0f) }
                ) {
                    Text(
                        if (peer.volume == 0f) w("Unmute for me", "Снова слушать")
                        else w("Mute for me", "Не слушать")
                    )
                }
            }
        }
        if (state != AudioState.OFF)
            Secondary(w("Disconnect audio", "Отключить звук"), model.voice::stop, "voice-stop")
    }
}
