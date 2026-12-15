package org.tundraclans.game

import android.app.Application
import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import java.util.UUID
import java.util.concurrent.Executors
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

internal enum class Page {
    CAMP,
    LOCAL_SETUP,
    ONLINE_SETUP,
    LOBBY,
    LOCAL_TABLE,
    ONLINE_TABLE,
}

internal data class NativePrefs(
    val language: String,
    val mode: String,
    val deck: String,
    val skin: String,
    val tilt: Boolean,
    val haptics: Boolean,
    val sound: Boolean,
    val hints: Boolean,
    val endpoint: String,
    val tundraMap: Boolean,
    val atmosphere: Boolean,
    val roleZoom: Boolean = true,
    val earlyArtwork: String = FIRST_LIGHT,
    val tundraSeries: AtelierSeries? = null,
    val classicSeries: AtelierSeries? = null,
)

internal class TableModel(app: Application, val art: TileArt) : AndroidViewModel(app) {
    constructor(app: Application) : this(app, TileArt(app.assets))

    private val store = app.getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)
    private val worker =
        Executors.newSingleThreadExecutor { Thread(it, "Tundra rules") }.asCoroutineDispatcher()
    private val engine =
        RulesRuntime(worker, art::installDefinitions) { name ->
            app.assets.open(name).bufferedReader().use { it.readText() }
        }
    var prefs by
        mutableStateOf(
            NativePrefs(
                store.getString("lang", "system") ?: "system",
                store.getString("mode", TUNDRA) ?: TUNDRA,
                store.getString("deck", NEW_DECK) ?: NEW_DECK,
                store.getString("skin", "woodcut") ?: "woodcut",
                store.getBoolean("tilt", false),
                store.getBoolean("haptics", true),
                store.getBoolean("sound", false),
                store.getBoolean("hints", true),
                store.getString("endpoint", "") ?: "",
                store.getBoolean("tundraMap", false),
                store.getBoolean("atmosphere", true),
                store.getBoolean("roleZoom", true),
                earlySkin(store.getString("earlyArtwork", null)),
                AtelierSeries.named(store.getString("tundraSeries", null)),
                AtelierSeries.named(store.getString("classicSeries", null)),
            )
        )
        private set

    var page by mutableStateOf(Page.CAMP)
        private set

    var local by mutableStateOf<Game?>(null)
        private set

    var busy by mutableStateOf(false)
        private set

    var warning by mutableStateOf<String?>(null)
        private set

    var unreadableSave by mutableStateOf(false)
        private set

    var saved by mutableStateOf(true)
        private set

    var pendingImport by mutableStateOf<JSONObject?>(null)
        private set

    var feedbackTick by mutableStateOf(0)
        private set

    var markedCell by mutableStateOf<Cell?>(null)
        private set

    fun mark(cell: Cell?) {
        markedCell = cell
    }

    val rooms =
        NativeRoom(
            PreferenceSeatStorage(
                app.getSharedPreferences("native-rooms-v1", Context.MODE_PRIVATE)
            ),
            RoomBackend(),
            engine,
            viewModelScope,
            ::error,
        )
    val voice =
        VoiceChannel(
            app,
            viewModelScope,
            rooms::voiceGrant,
            { rooms.view.value?.roster.orEmpty() },
        ) {
            warning = "voice"
        }
    private var foreground = false

    init {
        val previous = store.getString("local", null)
        if (previous != null)
            perform {
                try {
                    local = engine.restore("local", JSONObject(previous))
                } catch (e: Exception) {
                    unreadableSave = true
                    throw e
                }
            }
    }

    fun updatePrefs(next: NativePrefs) {
        prefs = next
        store
            .edit()
            .putString("lang", next.language)
            .putString("mode", next.mode)
            .putString("deck", next.deck)
            .putString("skin", next.skin)
            .putBoolean("tilt", next.tilt)
            .putBoolean("haptics", next.haptics)
            .putBoolean("sound", next.sound)
            .putBoolean("hints", next.hints)
            .putString("endpoint", next.endpoint)
            .putBoolean("tundraMap", next.tundraMap)
            .putBoolean("atmosphere", next.atmosphere)
            .putBoolean("roleZoom", next.roleZoom)
            .putString("earlyArtwork", earlySkin(next.earlyArtwork))
            .putString("tundraSeries", next.tundraSeries?.key)
            .putString("classicSeries", next.classicSeries?.key)
            .apply()
    }

    fun clearWarning() {
        warning = null
    }

    var archiveFailure by mutableStateOf(false)
        private set

    fun archiveFailed() {
        archiveFailure = true
    }

    fun dismissArchiveFailure() {
        archiveFailure = false
    }

    var pendingInvite by mutableStateOf<NativeInvite?>(null)
        private set

    fun reviewInvite(raw: String) {
        val invite = NativeInvite.read(raw)
        if (invite == null) {
            warning = "invite"
            return
        }
        if (rooms.hasSeat) {
            warning = "existing-seat"
            return
        }
        pendingInvite = invite
        page = Page.ONLINE_SETUP
    }

    fun consumedInvite() {
        pendingInvite = null
    }

    fun warn(key: String) {
        warning = key
    }

    private fun error(e: Exception) {
        warning =
            when {
                e is RoomFailure && e.status in listOf(401, 404) -> "missing"
                e is RoomFailure && e.status == 409 -> "conflict"
                e is RoomFailure && e.status == 503 -> "voice"
                e is java.io.IOException -> "connection"
                e.message == "endpoint" -> "endpoint"
                e.message == "storage" -> "storage"
                e.message == "pending-chat" -> "pending-chat"
                unreadableSave -> "restore"
                else -> "action"
            }
    }

    fun go(page: Page) {
        this.page = page
    }

    fun camp() {
        voice.stop()
        page = Page.CAMP
    }

    fun foreground(active: Boolean) {
        foreground = active
        if (active)
            viewModelScope.launch {
                try {
                    rooms.resume()
                    if (!foreground) rooms.stop()
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    error(e)
                }
            }
        else {
            voice.stop()
            rooms.stop()
        }
    }

    private fun perform(action: suspend () -> Unit) {
        if (busy) return
        busy = true
        viewModelScope.launch {
            try {
                action()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error(e)
            } finally {
                busy = false
            }
        }
    }

    private suspend fun storeGame(game: Game) {
        saved =
            withContext(Dispatchers.IO) {
                store.edit().putString("local", game.record.toString()).commit()
            }
        local = game
        unreadableSave = false
        if (!saved) warning = "storage"
    }

    fun start(names: List<String>, mode: String, deck: String) = perform {
        storeGame(
            engine.create(
                "local",
                mode,
                if (mode == CLASSIC) deck else NEW_DECK,
                names,
                UUID.randomUUID().toString(),
            )
        )
        page = Page.LOCAL_TABLE
    }

    fun move(move: JSONObject) = perform {
        when (page) {
            Page.LOCAL_TABLE -> {
                storeGame(engine.move("local", move))
                feedbackTick++
            }
            Page.ONLINE_TABLE -> {
                rooms.command("move", move)
                feedbackTick++
            }
            else -> Unit
        }
    }

    fun undo() = perform {
        val previous = local ?: return@perform
        val record = JSONObject(previous.record.toString())
        val moves = record.getJSONArray("moves")
        if (moves.length() > 0) {
            moves.remove(moves.length() - 1)
            storeGame(engine.restore("local", record))
        }
    }

    fun imported(raw: String) {
        try {
            require(raw.length <= 128000)
            pendingImport = JSONObject(raw)
        } catch (e: Exception) {
            pendingImport = null
            warning = "restore"
        }
    }

    fun cancelImport() {
        pendingImport = null
    }

    fun acceptImport() = perform {
        val record = pendingImport ?: return@perform
        val validated =
            try {
                engine.restore("import", record)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                pendingImport = null
                warning = "restore"
                return@perform
            }
        val written =
            withContext(Dispatchers.IO) {
                store.edit().putString("local", validated.record.toString()).commit()
            }
        if (!written) {
            warning = "storage"
            return@perform
        }
        engine.adoptImport()
        local = validated
        saved = true
        unreadableSave = false
        pendingImport = null
        page = Page.LOCAL_TABLE
    }

    fun openRoom(endpoint: String, name: String, code: String?) = perform {
        rooms.open(endpoint, name, prefs.mode, code)
        updatePrefs(prefs.copy(endpoint = endpoint.trim()))
        page = if (rooms.view.value?.game != null) Page.ONLINE_TABLE else Page.LOBBY
        if (!foreground) rooms.stop()
    }

    fun resumeRoom() = perform {
        page = if (rooms.view.value?.game != null) Page.ONLINE_TABLE else Page.LOBBY
        rooms.resume()
        page = if (rooms.view.value?.game != null) Page.ONLINE_TABLE else Page.LOBBY
    }

    fun startRoom() = perform {
        rooms.command("start")
        page = if (rooms.view.value?.game != null) Page.ONLINE_TABLE else Page.LOBBY
    }

    fun leaveRoom(forget: Boolean) = perform {
        if (forget) rooms.forget() else rooms.leaveLobby()
        camp()
    }

    fun chat(
        type: String,
        text: String = "",
        point: Cell? = null,
        reaction: String? = null,
        replyTo: Int? = null,
        eventId: String = UUID.randomUUID().toString(),
    ) = perform { rooms.send(type, text, point, reaction, replyTo, eventId) }

    fun retryChat() = perform { rooms.drainChat() }

    override fun onCleared() {
        voice.stop()
        rooms.stop()
        CoroutineScope(worker).launch {
            try {
                engine.close()
            } finally {
                worker.close()
            }
        }
        super.onCleared()
    }
}
