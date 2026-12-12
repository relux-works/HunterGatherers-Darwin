package org.tundraclans.game

import android.content.SharedPreferences
import java.net.URLEncoder
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import org.json.JSONObject

internal data class Message(
    val seq: Int,
    val id: String,
    val name: String,
    val member: String,
    val type: String,
    val text: String,
    val point: Cell?,
    val reaction: String,
    val replyTo: Int?,
)

internal data class RoomView(
    val code: String,
    val endpoint: String,
    val mode: String,
    val seat: Int,
    val host: Boolean,
    val players: List<String>,
    val connected: Boolean,
    val terminal: Boolean,
    val phase: String,
    val revision: Int,
    val member: String,
    val voice: Boolean,
    val stored: Boolean,
    val game: Game?,
    val messages: List<Message>,
    val pendingChat: Boolean,
    val tableId: String,
    val unread: Int,
    val roster: Set<String>,
    val terminalStatus: Int? = null,
    val recovered: Boolean = false,
)

internal interface SeatStorage {
    fun read(): String?

    fun write(value: String): Boolean

    fun clear(): Boolean
}

internal class PreferenceSeatStorage(private val prefs: SharedPreferences) : SeatStorage {
    override fun read() = prefs.getString("seat", null)

    override fun write(value: String) = prefs.edit().putString("seat", value).commit()

    override fun clear() = prefs.edit().remove("seat").commit()
}

/**
 * One native seat. Admission and outgoing chat IDs are written before sending; a retry after
 * process death carries the same identity and intent.
 */
internal class NativeRoom(
    private val storage: SeatStorage,
    private val api: RoomBackend,
    private val engine: RulesRuntime,
    private val scope: CoroutineScope,
    private val report: (Exception) -> Unit,
) {
    private val mutable = MutableStateFlow<RoomView?>(null)
    val view = mutable.asStateFlow()
    private var seat: JSONObject? = null
    private var game: Game? = null
    private var record: JSONObject? = null
    private var watch: Job? = null
    private var chatWatch: Job? = null
    private var generation = 0
    private var busy = false
    private val updateGate = kotlinx.coroutines.sync.Mutex()
    private val chatGate = kotlinx.coroutines.sync.Mutex()
    private val journal = ChatJournal()

    init {
        val stored = storage.read()
        if (stored != null)
            try {
                seat = JSONObject(stored)
            } catch (e: Exception) {
                report(e)
            }
    }

    val hasSeat
        get() = seat != null

    val invite
        get() = view.value?.let { it.endpoint + "?room=" + it.code }

    fun stop() {
        generation++
        watch?.cancel()
        chatWatch?.cancel()
        watch = null
        chatWatch = null
        record = null
        mutable.value = mutable.value?.copy(connected = false)
    }

    private fun save(s: JSONObject) = storage.write(s.toString())

    private suspend fun call(s: JSONObject, suffix: String = "", body: JSONObject? = null) =
        api.request(
            s.getString("endpoint"),
            "rooms/" + s.getString("code") + suffix,
            s.getString("token"),
            body,
        )

    suspend fun open(endpoint: String, name: String, mode: String, code: String?) {
        val base = RoomBackend.base(endpoint).toString()
        require(name.trim().length in 1..64 && (code == null || Regex("[A-Z2-9]{6}").matches(code)))
        check(!busy)
        val path = if (code == null) "rooms" else "rooms/$code/join"
        val body = obj("name" to name.trim()).apply { if (code == null) put("mode", mode) }
        val s =
            seat
                ?: obj(
                    "endpoint" to base,
                    "token" to RoomBackend.capability(),
                    "pending" to path,
                    "body" to body,
                )
        check(
            s.optString("pending") == path &&
                s.getString("endpoint") == base &&
                s.getJSONObject("body").toString() == body.toString()
        )
        check(save(s)) { "storage" }
        seat = s
        admit(s)
    }

    private suspend fun admit(s: JSONObject) {
        busy = true
        try {
            val result =
                api.request(
                    s.getString("endpoint"),
                    s.getString("pending"),
                    s.getString("token"),
                    s.getJSONObject("body"),
                )
            check(result.getString("token") == s.getString("token"))
            if (s !== seat) return
            s.put("code", result.getJSONObject("view").getString("code"))
            s.remove("pending")
            s.remove("body")
            accept(s, result.getJSONObject("view"), true)
            begin()
        } catch (e: RoomFailure) {
            if (e.status in listOf(400, 401, 403, 404, 409, 415, 422)) forget()
            throw e
        } finally {
            busy = false
        }
    }

    suspend fun resume() {
        val s = seat ?: return
        if (busy) return
        if (s.has("pending")) {
            admit(s)
            return
        }
        if (view.value == null)
            s.optJSONObject("last")?.let { cached ->
                try {
                    accept(s, cached, false)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    // The device credential and endpoint are independent of this
                    // optional display mirror. A fresh authorized GET can repair it.
                    s.remove("last")
                    game = null
                    record = null
                    if (runCatching { messages(s) }.isFailure) {
                        s.remove("events")
                        s.remove("chatHead")
                        s.remove("chatEpoch")
                    }
                    save(s)
                }
            }
        if (watch?.isActive != true) begin()
    }

    private fun begin() {
        stop()
        val s = seat ?: return
        val active = generation
        watch = scope.launch {
            var after = -1
            var retry = 500L
            while (active == generation) {
                val epoch = s.optJSONObject("last")?.optString("epoch").orEmpty()
                try {
                    val raw =
                        call(s, "?after=$after&epoch=" + URLEncoder.encode(epoch, "UTF-8"))
                            .getJSONObject("view")
                    if (active != generation) return@launch
                    accept(s, raw, true, epoch)
                    after = view.value?.revision ?: -1
                    retry = 500
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    if (active != generation) return@launch
                    if (epoch != s.optJSONObject("last")?.optString("epoch").orEmpty()) {
                        after = -1
                        continue
                    }
                    val terminal = e is RoomFailure && e.status in listOf(401, 404)
                    mutable.value =
                        view.value?.copy(
                            connected = false,
                            terminal = terminal,
                            terminalStatus = (e as? RoomFailure)?.status,
                        )
                    if (terminal) {
                        chatWatch?.cancel()
                        return@launch
                    }
                    delay(retry)
                    retry = (retry * 2).coerceAtMost(6000)
                    after = -1
                }
            }
        }
        chatWatch = scope.launch {
            var first = true
            while (active == generation) {
                try {
                    if (view.value?.member.isNullOrBlank()) {
                        delay(3000)
                        continue
                    }
                    val epoch = s.optJSONObject("last")?.optString("epoch").orEmpty()
                    val after =
                        if (first || epoch != s.optString("chatEpoch")) -1
                        else s.optInt("chatHead", -1)
                    val observed = journal.stamp
                    val reply = call(s, "/chat?after=$after").getJSONObject("chat")
                    if (active != generation) return@launch
                    if (epoch != s.optJSONObject("last")?.optString("epoch").orEmpty()) {
                        first = true
                        continue
                    }
                    val changed =
                        after < 0 ||
                            reply.optBoolean("reset") ||
                            reply.optInt("head") != after ||
                            reply.list("events").isNotEmpty() ||
                            view.value?.stored != true
                    if (changed) {
                        journal.history(s, epoch, after, observed, reply)
                        publishChat(s)
                    }
                    first = false
                    if (s.has("outgoing") && view.value?.connected == true) drainChat()
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    delay(3000)
                }
            }
        }
    }

    private suspend fun accept(
        s: JSONObject,
        raw: JSONObject,
        connected: Boolean,
        issuedEpoch: String? = null,
    ) {
        updateGate.lock()
        try {
            if (seat !== s) return
            val prev = s.optJSONObject("last")
            val now = prev?.optString("epoch").orEmpty()
            val incoming = raw.optString("epoch")
            if (issuedEpoch != null && issuedEpoch != now && incoming != now) return
            val players = raw.getJSONArray("players").objects()
            require(
                raw.getString("code") == s.getString("code") &&
                    players.size in 1..5 &&
                    raw.getInt("seat") in players.indices
            )
            require(
                raw.getString("mode") in setOf(CLASSIC, TUNDRA) &&
                    raw.getString("phase") in setOf("lobby", "playing", "finished")
            )
            require(
                raw.getInt("revision") >= 0 && players.all { it.getString("name").isNotBlank() }
            )
            val sameEpoch = prev?.optString("epoch") == raw.optString("epoch")
            if (sameEpoch && prev != null && raw.getInt("revision") < prev.getInt("revision"))
                return
            val next = raw.optJSONObject("record")
            if (
                next != null &&
                    (game == null ||
                        record == null ||
                        !sameEpoch ||
                        prev?.optInt("gameRevision") != raw.optInt("gameRevision"))
            ) {
                val oldMoves = record?.optJSONArray("moves")
                val newMoves = next.getJSONArray("moves")
                val canAppend =
                    sameEpoch &&
                        game != null &&
                        record?.opt("seed") == next.opt("seed") &&
                        oldMoves != null &&
                        newMoves.length() == oldMoves.length() + 1 &&
                        (0 until oldMoves.length()).all {
                            oldMoves.get(it).toString() == newMoves.get(it).toString()
                        }
                val prepared =
                    if (canAppend)
                        engine.move("online", newMoves.getJSONObject(newMoves.length() - 1))
                    else engine.restore("online", next)
                if (seat !== s) return
                game = prepared
                record = next
            } else if (next == null) {
                game = null
                record = null
            }
            if (seat !== s) return
            s.put("last", raw)
            val stored =
                if (
                    connected &&
                        sameEpoch &&
                        prev?.optInt("revision") == raw.getInt("revision") &&
                        view.value?.stored == true
                )
                    true
                else save(s)
            val chatMessages = messages(s)
            mutable.value =
                RoomView(
                    raw.getString("code"),
                    s.getString("endpoint"),
                    raw.getString("mode"),
                    raw.getInt("seat"),
                    raw.getBoolean("host"),
                    raw.list("players").map { it.getString("name") },
                    connected,
                    false,
                    raw.getString("phase"),
                    raw.getInt("revision"),
                    raw.optString("memberId"),
                    raw.optBoolean("voiceAvailable"),
                    stored,
                    game,
                    chatMessages,
                    s.has("outgoing"),
                    raw.optString("tableId", raw.getString("code")),
                    unread(s, chatMessages, raw.optString("memberId")),
                    raw.list("players").mapNotNull { it.stringOrNull("id") }.toSet(),
                    recovered =
                        prev != null &&
                            !sameEpoch &&
                            (raw.getInt("revision") < prev.optInt("revision") ||
                                raw.optInt("gameRevision") < prev.optInt("gameRevision")) ||
                            (view.value?.recovered == true &&
                                sameEpoch &&
                                raw.getInt("revision") == prev?.optInt("revision")),
                )
        } finally {
            updateGate.unlock()
        }
    }

    suspend fun command(action: String, move: JSONObject? = null) {
        val s = seat ?: return
        val v = view.value ?: return
        check(!busy && v.connected)
        val issuedEpoch = s.optJSONObject("last")?.optString("epoch").orEmpty()
        busy = true
        try {
            val body = obj("revision" to v.revision)
            if (move != null) body.put("move", move)
            val raw = call(s, "/$action", body).getJSONObject("view")
            accept(s, raw, true, issuedEpoch)
        } catch (e: java.io.IOException) {
            if (
                e !is RoomFailure &&
                    s === seat &&
                    issuedEpoch == s.optJSONObject("last")?.optString("epoch").orEmpty()
            )
                mutable.value = view.value?.copy(connected = false)
            throw e
        } finally {
            busy = false
        }
    }

    suspend fun leaveLobby() {
        val s = seat ?: return
        check(!busy && view.value?.phase == "lobby" && view.value?.connected == true)
        busy = true
        try {
            check(call(s, "/leave", JSONObject()).optBoolean("left"))
            forget()
        } finally {
            busy = false
        }
    }

    fun forget() {
        check(storage.clear()) { "storage" }
        stop()
        journal.clear()
        seat = null
        record = null
        game = null
        mutable.value = null
    }

    private fun messages(s: JSONObject) =
        s.list("events").map {
            Message(
                it.getInt("seq"),
                it.getString("id"),
                it.optString("name"),
                it.optString("memberId"),
                it.getString("type"),
                it.optString("text"),
                if (it.has("x")) Cell(it.getInt("x"), it.getInt("y")) else null,
                it.optString("reaction"),
                if (it.has("replyTo")) it.getInt("replyTo") else null,
            )
        }

    private fun unread(s: JSONObject, chat: List<Message>, member: String): Int = chat.count {
        it.seq > s.optInt("chatRead") && it.member != member
    }

    fun markChatRead() {
        val s = seat ?: return
        val v = view.value ?: return
        val latest = v.messages.maxOfOrNull { it.seq } ?: return
        if (s.optInt("chatRead") >= latest) return
        s.put("chatRead", latest)
        mutable.value = v.copy(unread = 0, stored = save(s))
    }

    private fun publishChat(s: JSONObject) {
        if (seat !== s) return
        val stored = save(s)
        val merged = messages(s)
        mutable.value =
            view.value?.let {
                it.copy(
                    messages = merged,
                    stored = stored,
                    pendingChat = s.has("outgoing"),
                    unread = unread(s, merged, it.member),
                )
            }
    }

    suspend fun send(
        type: String,
        text: String = "",
        point: Cell? = null,
        reaction: String? = null,
        replyTo: Int? = null,
        eventId: String = UUID.randomUUID().toString(),
    ) {
        val s = seat ?: return
        require(type in listOf("text", "pin", "reaction"))
        val clean =
            if (type == "text" || text.isNotBlank())
                requireNotNull(nativeChatText(text)) { "chat-text" }
            else null
        require(Regex("[A-Za-z0-9_-]{8,80}").matches(eventId))
        check(!s.has("outgoing")) { "pending-chat" }
        val event =
            obj(
                "version" to 1,
                "id" to eventId,
                "base" to s.optInt("chatHead", 0),
                "type" to type,
            )
        if (clean != null) event.put("text", clean)
        if (point != null) event.put("x", point.x).put("y", point.y)
        if (reaction != null) event.put("reaction", reaction)
        if (replyTo != null) {
            require(replyTo > 0)
            event.put("replyTo", replyTo)
        }
        s.put("outgoing", event)
        if (!save(s)) {
            s.remove("outgoing")
            throw IllegalStateException("storage")
        }
        mutable.value = view.value?.copy(pendingChat = true)
        drainChat()
    }

    suspend fun drainChat() {
        chatGate.lock()
        try {
            val s = seat ?: return
            val pending = s.optJSONObject("outgoing") ?: return
            val epoch = s.optJSONObject("last")?.optString("epoch").orEmpty()
            val reply =
                try {
                    call(s, "/chat", pending)
                } catch (e: RoomFailure) {
                    if (e.status in listOf(400, 409, 422)) {
                        s.remove("outgoing")
                        save(s)
                        mutable.value = view.value?.copy(pendingChat = false)
                    }
                    throw e
                }
            if (seat !== s) return
            if (epoch != s.optJSONObject("last")?.optString("epoch").orEmpty()) return
            val event = reply.getJSONObject("event")
            check(event.getString("id") == pending.getString("id"))
            journal.receipt(s, epoch, event)
            s.remove("outgoing")
            publishChat(s)
        } finally {
            chatGate.unlock()
        }
    }

    suspend fun voiceGrant(): JSONObject {
        val s = seat ?: throw IllegalStateException("room")
        val v = view.value ?: throw IllegalStateException("room")
        check(v.connected && v.voice)
        val ticket = call(s, "/voice", obj("version" to 1)).getJSONObject("voice")
        check(
            s === seat &&
                view.value?.connected == true &&
                ticket.getInt("version") == 1 &&
                ticket.getString("identity") == v.member &&
                ticket.getString("room") == "tc-" + v.tableId
        )
        return ticket
    }
}
