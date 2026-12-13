package org.tundraclans.game

import android.Manifest
import android.app.Service
import android.content.Intent
import android.content.pm.PackageManager
import android.os.*
import android.os.Message as WireMessage
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import org.json.JSONObject

internal object AudioWire {
    const val JOIN = 1
    const val MIC = 2
    const val PEOPLE = 3
    const val VOLUME = 4
    const val STOP = 5
    const val STATE = 6
}

/**
 * Private bound service. A fault in the native media stack cannot take down the separate Android
 * process which owns the board, rules and durable saves.
 */
class VoiceService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var client: Messenger? = null
    private var grant: JSONObject? = null
    private var roster: Set<String> = emptySet()
    private val micIntent = MutableStateFlow(0L)
    private val session by lazy {
        LiveAudioSession(
            applicationContext,
            scope,
            { requireNotNull(grant).also { grant = null } },
            { roster },
        ) {}
    }
    private val inbox =
        Messenger(
            Handler(Looper.getMainLooper()) { m ->
                if (m.sendingUid == Process.myUid()) receive(m)
                true
            }
        )

    override fun onCreate() {
        super.onCreate()
        scope.launch {
            combine(session.state, session.peers, session.problem, micIntent) {
                    state,
                    peers,
                    failure,
                    command ->
                    Bundle().apply {
                        putString("state", state.name)
                        putString("problem", failure)
                        putLong("micIntent", command)
                        putVoicePeers(peers)
                    }
                }
                .collect { data ->
                    try {
                        client?.send(
                            WireMessage.obtain(null, AudioWire.STATE).apply { this.data = data }
                        )
                    } catch (_: RemoteException) {
                        session.stop()
                        client = null
                    }
                }
        }
    }

    private fun receive(m: WireMessage) {
        val data = m.data
        when (m.what) {
            AudioWire.JOIN -> {
                if (client != null || m.replyTo == null) return
                val ticket = data.getString("ticket") ?: return
                if (ticket.length > 16_384) return
                grant = runCatching { JSONObject(ticket) }.getOrNull() ?: return
                roster = data.getStringArrayList("roster")?.take(5)?.toSet().orEmpty()
                client = m.replyTo
                session.listen()
            }
            AudioWire.MIC -> {
                val request = data.getLong("micIntent")
                if (request <= micIntent.value || client == null) return
                val enable = data.getBoolean("enable")
                if (
                    enable &&
                        checkSelfPermission(Manifest.permission.RECORD_AUDIO) !=
                            PackageManager.PERMISSION_GRANTED
                )
                    session.permissionDenied()
                else session.microphone(enable)
                micIntent.value = request
            }
            AudioWire.PEOPLE -> {
                roster = data.getStringArrayList("roster")?.take(5)?.toSet().orEmpty()
                session.refreshPermissions()
            }
            AudioWire.VOLUME ->
                data
                    .getString("id")
                    ?.takeIf { it in roster }
                    ?.let { session.volume(it, data.getFloat("amount")) }
            AudioWire.STOP -> {
                grant = null
                session.stop()
                client = null
            }
        }
    }

    override fun onBind(intent: Intent) = inbox.binder

    override fun onUnbind(intent: Intent): Boolean {
        grant = null
        client = null
        session.stop()
        return false
    }

    override fun onDestroy() {
        grant = null
        client = null
        session.stop()
        scope.launch {
            session.awaitStopped()
            scope.cancel()
        }
        super.onDestroy()
    }
}
