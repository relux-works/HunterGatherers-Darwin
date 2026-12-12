package org.tundraclans.game

import android.Manifest
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.*
import android.os.Message as WireMessage
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONObject

/**
 * Foreground owner of an explicit, same-app binding. The credential crosses Binder once; no media
 * token is saved in a Bundle for process recreation.
 */
internal class VoiceChannel(
    private val context: Context,
    private val scope: CoroutineScope,
    private val grant: suspend () -> JSONObject,
    private val members: () -> Set<String>,
    private val report: (Exception) -> Unit,
) {
    private val current = MutableStateFlow(AudioState.OFF)
    val state = current.asStateFlow()
    private val people = MutableStateFlow<List<VoicePeer>>(emptyList())
    val peers = people.asStateFlow()
    private val failure = MutableStateFlow<String?>(null)
    val problem = failure.asStateFlow()
    private var generation = 0L
    private var connection: ServiceConnection? = null
    private var service: Messenger? = null
    internal val bound
        get() = service != null

    private var preparing: Job? = null
    private var deadline: Job? = null

    fun listen() {
        if (current.value != AudioState.OFF || connection != null || preparing?.isActive == true)
            return
        val ticketId = ++generation
        current.value = AudioState.CONNECTING
        failure.value = null
        preparing = scope.launch {
            try {
                val ticket = withTimeout(12_000) { grant() }
                if (ticketId != generation) return@launch
                bind(ticketId, ticket)
            } catch (e: TimeoutCancellationException) {
                if (ticketId == generation) fail("grant")
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                if (ticketId == generation) fail("grant")
            }
        }
    }

    private fun bind(ticketId: Long, ticket: JSONObject) {
        var pending: String? = ticket.toString()
        val callbacks =
            Messenger(
                Handler(Looper.getMainLooper()) { message ->
                    if (
                        message.sendingUid == Process.myUid() &&
                            ticketId == generation &&
                            message.what == AudioWire.STATE
                    ) {
                        val b = message.data
                        val value =
                            b.getString("state")?.let {
                                runCatching { AudioState.valueOf(it) }.getOrNull()
                            }
                        val problem = b.getString("problem")
                        // The service's initial empty snapshot may have been queued
                        // before JOIN was handled. It is not a disconnect signal.
                        if (
                            value == AudioState.OFF &&
                                problem == null &&
                                current.value == AudioState.CONNECTING
                        )
                            return@Handler true
                        if (problem != null && value == AudioState.OFF) fail(problem)
                        else if (value != null) {
                            current.value = value
                            failure.value = problem
                            if (value == AudioState.LISTENING || value == AudioState.SPEAKING) {
                                deadline?.cancel()
                                deadline = null
                            }
                            val ids = b.getStringArrayList("ids").orEmpty()
                            val names = b.getStringArrayList("names").orEmpty()
                            val levels = b.getFloatArray("levels")
                            people.value = ids.mapIndexed { i, id ->
                                VoicePeer(id, names.getOrNull(i) ?: id, levels?.getOrNull(i) ?: 1f)
                            }
                        }
                    }
                    true
                }
            )
        val binding =
            object : ServiceConnection {
                override fun onServiceConnected(name: ComponentName, binder: IBinder) {
                    if (ticketId != generation) return
                    service = Messenger(binder)
                    armDeadline(ticketId, 85_000)
                    val secret = pending ?: return
                    pending = null
                    send(
                        AudioWire.JOIN,
                        Bundle().apply {
                            putString("ticket", secret)
                            putStringArrayList("roster", ArrayList(members()))
                        },
                        callbacks,
                    )
                }

                override fun onServiceDisconnected(name: ComponentName) {
                    if (ticketId == generation) fail("engine")
                }

                override fun onBindingDied(name: ComponentName) {
                    if (ticketId == generation) fail("engine")
                }

                override fun onNullBinding(name: ComponentName) {
                    if (ticketId == generation) fail("engine")
                }
            }
        connection = binding
        if (
            !context.bindService(
                Intent(context, VoiceService::class.java),
                binding,
                Context.BIND_AUTO_CREATE,
            )
        ) {
            pending = null
            fail("engine")
            return
        }
        armDeadline(ticketId, 35_000)
    }

    private fun armDeadline(ticketId: Long, timeout: Long) {
        deadline?.cancel()
        deadline = scope.launch {
            delay(timeout)
            if (ticketId == generation && current.value == AudioState.CONNECTING) fail("transport")
        }
    }

    private fun send(what: Int, data: Bundle = Bundle(), reply: Messenger? = null) {
        try {
            service?.send(
                WireMessage.obtain(null, what).apply {
                    this.data = data
                    replyTo = reply
                }
            )
        } catch (_: RemoteException) {
            fail("engine")
        }
    }

    fun microphone(enabled: Boolean) {
        if (current.value != AudioState.LISTENING && current.value != AudioState.SPEAKING) return
        if (
            enabled &&
                context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) !=
                    PackageManager.PERMISSION_GRANTED
        ) {
            permissionDenied()
            return
        }
        failure.value = null
        send(AudioWire.MIC, Bundle().apply { putBoolean("enable", enabled) })
    }

    fun permissionDenied() {
        failure.value = "permission"
    }

    fun volume(id: String, amount: Float) {
        send(
            AudioWire.VOLUME,
            Bundle().apply {
                putString("id", id)
                putFloat("amount", amount.coerceIn(0f, 1f))
            },
        )
    }

    fun refreshPermissions() {
        send(
            AudioWire.PEOPLE,
            Bundle().apply { putStringArrayList("roster", ArrayList(members())) },
        )
    }

    private fun fail(reason: String) {
        finish(reason)
        report(IllegalStateException("voice"))
    }

    fun stop() {
        finish(null)
    }

    private fun finish(reason: String?) {
        generation++
        deadline?.cancel()
        deadline = null
        preparing?.cancel()
        preparing = null
        val remote = service
        service = null
        try {
            remote?.send(WireMessage.obtain(null, AudioWire.STOP))
        } catch (_: RemoteException) {
            /* Already stopped. */
        }
        connection?.let {
            try {
                context.unbindService(it)
            } catch (_: IllegalArgumentException) {
                /* Failed binding. */
            }
        }
        connection = null
        current.value = AudioState.OFF
        people.value = emptyList()
        failure.value = reason
    }
}
