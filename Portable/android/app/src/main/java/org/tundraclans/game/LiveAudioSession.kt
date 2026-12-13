package org.tundraclans.game

import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import io.livekit.android.AudioOptions
import io.livekit.android.LiveKit
import io.livekit.android.LiveKitOverrides
import io.livekit.android.events.RoomEvent
import io.livekit.android.events.collect
import io.livekit.android.room.Room
import io.livekit.android.room.participant.Participant
import io.livekit.android.room.participant.ParticipantTrackPermission
import io.livekit.android.room.participant.RemoteParticipant
import io.livekit.android.room.track.LocalAudioTrack
import io.livekit.android.room.track.LocalTrackPublication
import io.livekit.android.room.track.RemoteAudioTrack
import io.livekit.android.room.track.RemoteTrackPublication
import io.livekit.android.room.track.Track
import io.livekit.android.room.track.TrackPublication
import kotlin.coroutines.resume
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import livekit.org.webrtc.RTCStatsCollectorCallback
import org.json.JSONObject

internal enum class AudioState {
    OFF,
    CONNECTING,
    LISTENING,
    SPEAKING,
}

internal fun nativeVoiceAudioOptions() =
    AudioOptions(
        // Start capture during the player's microphone publication. Prewarming
        // can race the first frame: https://github.com/livekit/libwebrtc/issues/358
        disableAudioPrewarming = true,
        javaAudioDeviceModuleCustomizer = { builder ->
            // Android can resample the hardware route. Keep LiveKit's playout
            // and acoustic processing defaults and supply its capture PCM format.
            builder
                .setInputSampleRate(48_000)
                .setUseStereoInput(false)
                .setAudioFormat(AudioFormat.ENCODING_PCM_16BIT)
        },
    )

internal fun publisherPermissions(identities: Set<String>) = identities.map {
    // LiveKit 2.32.0 forwards both values to non-null protobuf string
    // setters. Empty is the wire default for the unused SID; identity
    // remains the single effective restriction on this table member.
    ParticipantTrackPermission(
        participantIdentity = it,
        participantSid = "",
        allTracksAllowed = true,
    )
}

/**
 * Audio belongs to the foreground room. Grant tokens are intentionally never persisted, logged,
 * copied to chat, or exposed to the UI.
 */
internal class LiveAudioSession(
    private val context: Context,
    private val scope: CoroutineScope,
    private val grant: suspend () -> JSONObject,
    private val members: () -> Set<String>,
    private val report: (Exception) -> Unit,
) {
    private val mutable = MutableStateFlow(AudioState.OFF)
    val state = mutable.asStateFlow()
    private val mutablePeers = MutableStateFlow<List<VoicePeer>>(emptyList())
    val peers = mutablePeers.asStateFlow()
    private val lastProblem = MutableStateFlow<String?>(null)
    val problem = lastProblem.asStateFlow()

    fun permissionDenied() {
        lastProblem.value = "permission"
    }

    private fun failed(problem: String, e: Exception) {
        diagnostic("failure-" + problem, e)
        stop()
        lastProblem.value = problem
        report(e)
    }

    private fun diagnostic(stage: String, error: Throwable? = null) {
        if (BuildConfig.DEBUG)
            android.util.Log.d(
                "TundraVoice",
                "phase=" + stage + (error?.let { " exception=" + it.javaClass.simpleName } ?: ""),
            )
    }

    private val volumes = mutableMapOf<String, Float>()
    private var room: Room? = null
    private var operation: Job? = null
    private var publication: Job? = null
    private val mic = MicrophoneIntent<LocalTrackPublication>()
    private var observer: Job? = null
    private var watchdog: Job? = null
    private var teardown: Job? = null
    private var mediaWatch = MediaWatch()
    private var subscriptions = VoiceSubscriptions()

    fun listen() {
        if (mutable.value != AudioState.OFF) return
        lastProblem.value = null
        mutable.value = AudioState.CONNECTING
        operation = scope.launch {
            var stage = "grant"
            try {
                teardown?.join()
                val ticket = grant()
                stage = "endpoint"
                val url = ticket.getString("url")
                val address =
                    url.replaceFirst(Regex("^wss:"), "https:").replaceFirst(Regex("^ws:"), "http:")
                require(url.startsWith("wss://") || url.startsWith("ws://"))
                RoomBackend.base(address)
                stage = "engine"
                var constructing: Room? = null
                val current =
                    try {
                        withContext(Dispatchers.Default) {
                            constructing =
                                LiveKit.create(
                                    context.applicationContext,
                                    overrides =
                                        LiveKitOverrides(audioOptions = nativeVoiceAudioOptions()),
                                )
                        }
                        requireNotNull(constructing).also { constructing = null }
                    } finally {
                        // A canceled setup cannot orphan a just-created native room.
                        constructing?.release()
                    }
                mediaWatch = MediaWatch()
                room = current
                val connected = CompletableDeferred<Unit>()
                observer =
                    scope.launch(start = CoroutineStart.UNDISPATCHED) {
                        current.events.collect { event ->
                            if (room !== current || event.room !== current) return@collect
                            diagnostic("event-" + event.javaClass.simpleName)
                            when (event) {
                                is RoomEvent.TrackPublished ->
                                    if (
                                        observeLocalMic(
                                            current,
                                            event.participant,
                                            event.publication,
                                        )
                                    )
                                        return@collect
                                is RoomEvent.TrackUnmuted ->
                                    if (
                                        observeLocalMic(
                                            current,
                                            event.participant,
                                            event.publication,
                                        )
                                    )
                                        return@collect
                                is RoomEvent.TrackMuted ->
                                    if (
                                        endedLocalMic(
                                            current,
                                            event.participant,
                                            event.publication,
                                            false,
                                        )
                                    )
                                        return@collect
                                is RoomEvent.TrackUnpublished ->
                                    if (
                                        endedLocalMic(
                                            current,
                                            event.participant,
                                            event.publication,
                                            true,
                                        )
                                    )
                                        return@collect
                                else -> Unit
                            }
                            when (event) {
                                is RoomEvent.Connected,
                                is RoomEvent.Reconnected -> connected.complete(Unit)
                                is RoomEvent.FailedToConnect ->
                                    failed("connection", IllegalStateException("voice"))
                                is RoomEvent.Disconnected,
                                is RoomEvent.Reconnecting ->
                                    failed("connection", IllegalStateException("voice"))
                                is RoomEvent.TrackSubscriptionFailed -> {
                                    val peer = event.participant
                                    val id = peer.identity ?: return@collect
                                    if (
                                        current.remoteParticipants[id] !== peer ||
                                            id.value !in members()
                                    )
                                        return@collect
                                    val publication = peer.trackPublications[event.sid]
                                    if (BuildConfig.DEBUG) {
                                        val category =
                                            subscriptionFailureCategory(
                                                event.exception,
                                                publication != null,
                                                (publication as? RemoteTrackPublication)
                                                    ?.subscriptionAllowed,
                                            )
                                        diagnostic("subscription-" + category)
                                    }
                                    subscriptions.failed(
                                        peer.sid.value,
                                        event.sid,
                                        publication?.kind,
                                        publication?.track is RemoteAudioTrack &&
                                            publication.subscribed,
                                    )
                                    refreshPeers(current)
                                }
                                is RoomEvent.TrackSubscribed -> {
                                    val peer = event.participant
                                    if (
                                        event.track is RemoteAudioTrack &&
                                            current.hasCurrentPeer(peer) &&
                                            peer.trackPublications[event.publication.sid]?.track ===
                                                event.track
                                    ) {
                                        subscriptions.received(
                                            peer.sid.value,
                                            event.publication.sid,
                                            peer.trackPublications.keys,
                                        )
                                    }
                                    refreshPeers(current)
                                }
                                is RoomEvent.TrackPublished -> {
                                    val peer =
                                        event.participant as? RemoteParticipant ?: return@collect
                                    if (
                                        !current.hasCurrentPeer(peer) ||
                                            peer.trackPublications[event.publication.sid] !==
                                                event.publication
                                    )
                                        return@collect
                                    subscriptions.published(
                                        event.participant.sid.value,
                                        event.publication.sid,
                                        event.publication.kind,
                                    )
                                    refreshPeers(current)
                                }
                                is RoomEvent.TrackUnpublished -> {
                                    val peer =
                                        event.participant as? RemoteParticipant ?: return@collect
                                    if (
                                        !current.hasCurrentPeer(peer) ||
                                            event.publication.sid in peer.trackPublications
                                    )
                                        return@collect
                                    subscriptions.unpublished(
                                        event.participant.sid.value,
                                        event.publication.sid,
                                    )
                                    refreshPeers(current)
                                }
                                is RoomEvent.ParticipantDisconnected -> {
                                    subscriptions.departed(event.participant.sid.value)
                                    refreshPeers(current)
                                }
                                is RoomEvent.ParticipantConnected,
                                is RoomEvent.TrackUnsubscribed -> refreshPeers(current)
                                else -> Unit
                            }
                        }
                    }
                stage = "connection"
                withTimeout(35_000) {
                    current.connect(url, ticket.getString("token"))
                    if (current.state != Room.State.CONNECTED) connected.await()
                }
                stage = "transport"
                withTimeout(32_000) {
                    while (observeTransport(current) != MediaVerdict.VERIFIED) delay(600)
                }
                if (room === current) {
                    mutable.value = AudioState.LISTENING
                    stage = "peers"
                    refreshPeers(current)
                    diagnostic("listening")
                    watchdog = scope.launch {
                        while (room === current) {
                            delay(3000)
                            if (
                                current.state != Room.State.CONNECTED ||
                                    observeTransport(current) == MediaVerdict.LOST
                            ) {
                                failed("transport", IllegalStateException("voice"))
                                break
                            }
                        }
                    }
                }
            } catch (e: TimeoutCancellationException) {
                failed("transport", IllegalStateException("voice"))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failed(if (e is SecurityException) "permission" else stage, e)
            } catch (e: LinkageError) {
                failed("engine", IllegalStateException("voice", e))
            }
        }
    }

    // Signalling can join a room before ICE selects a usable pair. Only a
    // succeeded selected transport can promote the native UI to listening.
    private suspend fun observeTransport(current: Room): MediaVerdict = coroutineScope {
        suspend fun sample(publisher: Boolean): AudioPathEvidence? =
            withTimeoutOrNull(6000) {
                withContext(Dispatchers.IO) {
                    suspendCancellableCoroutine { continuation ->
                        val callback = RTCStatsCollectorCallback { report ->
                            val rows =
                                report.statsMap.values.map { stat ->
                                    MediaStat(stat.id, stat.type, stat.members)
                                }
                            val evidence =
                                audioPathEvidence(rows)
                                    .copy(timestamp = report.timestampUs.toLong())
                            if (BuildConfig.DEBUG) {
                                // Counts and state categories only. No addresses, SDP, track
                                // IDs, candidate IDs, display names or credentials enter logs.
                                android.util.Log.d(
                                    "TundraVoice",
                                    "stats publisher=$publisher selected=${evidence.selected} inbound=${evidence.packets>0} types=${rows.size} closed=${evidence.closed} onTime=${continuation.isActive}",
                                )
                            }
                            if (continuation.isActive) continuation.resume(evidence)
                        }
                        if (publisher) current.getPublisherRTCStats(callback)
                        else current.getSubscriberRTCStats(callback)
                    }
                }
            }
        val subscriber = async { sample(false) }
        val publisher = async { sample(true) }
        val verdict =
            mediaWatch.observe(
                android.os.SystemClock.elapsedRealtime(),
                mapOf("sub" to subscriber.await(), "pub" to publisher.await()),
            )
        diagnostic("transport-" + verdict.name.lowercase())
        verdict
    }

    suspend fun awaitStopped() {
        teardown?.join()
    }

    private fun Room.hasCurrentPeer(peer: RemoteParticipant): Boolean =
        peer.identity?.let { remoteParticipants[it] === peer } == true

    private fun refreshPeers(current: Room) {
        mutablePeers.value =
            current.remoteParticipants.map { (id, participant) ->
                val volume = volumes[id.value] ?: 1f
                if (id.value in volumes)
                    participant.audioTrackPublications.forEach { (_, track) ->
                        try {
                            (track as? RemoteAudioTrack)?.setVolume(volume.toDouble())
                        } catch (e: Exception) {
                            diagnostic("peer-volume", e)
                        }
                    }
                VoicePeer(
                    id.value,
                    participant.name?.takeIf { it.isNotBlank() } ?: id.value,
                    volume,
                    subscriptions.unavailable(participant.sid.value),
                )
            }
    }

    fun volume(id: String, amount: Float) {
        val current = room ?: return
        volumes[id] = amount.coerceIn(0f, 1f)
        refreshPeers(current)
    }

    fun refreshPermissions() {
        val current = room ?: return
        if (!mic.request.enabled && mutable.value != AudioState.SPEAKING) return
        try {
            preparePublish(current)
        } catch (e: Exception) {
            failed("permissions", e)
        }
    }

    private fun preparePublish(current: Room) {
        check(current.state == Room.State.CONNECTED)
        val roster = members()
        check(roster.isNotEmpty())
        current.localParticipant.setTrackSubscriptionPermissions(
            false,
            publisherPermissions(roster),
        )
        diagnostic("publisher-scope")
    }

    private fun Room.localMic() = localParticipant.getTrackPublication(Track.Source.MICROPHONE)

    private fun LocalTrackPublication?.isLiveMic(): Boolean =
        this != null && !muted && (track as? LocalAudioTrack)?.enabled == true

    private fun LocalTrackPublication?.isOff(): Boolean = this == null || muted

    private fun observeLocalMic(
        current: Room,
        who: Participant,
        publication: TrackPublication,
    ): Boolean {
        if (!ownsMicrophoneEvent(room, current, current.localParticipant, who, publication.source))
            return who === current.localParticipant
        if (publication !is LocalTrackPublication) return true
        if (publication.isLiveMic() && current.localMic() === publication) {
            if (mic.request.enabled) mic.live(publication, publication)
            else if (
                mutable.value == AudioState.LISTENING || mutable.value == AudioState.SPEAKING
            ) {
                // Never accept a late or unsolicited unmute as consent.
                microphone(false)
            }
        }
        return true
    }

    private fun endedLocalMic(
        current: Room,
        who: Participant,
        publication: TrackPublication,
        removed: Boolean,
    ): Boolean {
        if (!ownsMicrophoneEvent(room, current, current.localParticipant, who, publication.source))
            return who === current.localParticipant
        if (
            publication is LocalTrackPublication &&
                mic.ended(publication, current.localMic(), removed, publication.muted)
        ) {
            if (
                current.state == Room.State.CONNECTED &&
                    mutable.value in listOf(AudioState.LISTENING, AudioState.SPEAKING)
            ) {
                mutable.value = AudioState.LISTENING
                lastProblem.value = "mic-stopped"
            }
        }
        return true
    }

    fun microphone(enabled: Boolean) {
        val current = room ?: return
        if (mutable.value !in listOf(AudioState.LISTENING, AudioState.SPEAKING)) return
        if (
            enabled &&
                AudioRecord.getMinBufferSize(
                    48_000,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                ) <= 0
        ) {
            lastProblem.value = "input"
            return
        }
        mic.change(enabled)
        lastProblem.value = null
        if (publication?.isActive == true) return
        publication = scope.launch {
            while (room === current) {
                val command = mic.request
                try {
                    if (command.enabled) preparePublish(current)
                    val accepted =
                        if (!command.enabled && current.localMic().isOff()) true
                        else current.localParticipant.setMicrophoneEnabled(command.enabled)
                    if (room !== current) return@launch
                    if (command != mic.request) continue
                    val local = current.localMic()
                    if (
                        accepted &&
                            mic.confirms(
                                command,
                                local,
                                if (command.enabled) local.isLiveMic() else !local.isOff(),
                            )
                    ) {
                        mutable.value =
                            if (command.enabled) AudioState.SPEAKING else AudioState.LISTENING
                        return@launch
                    }
                    val reason = if (accepted && command.enabled) "mic-stopped" else "publish"
                    recoverListener(current, reason, IllegalStateException("voice"))
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    if (room !== current) return@launch
                    if (command != mic.request) continue
                    recoverListener(
                        current,
                        if (e is SecurityException) "permission" else "publish",
                        e,
                    )
                }
                // A new explicit enable may have arrived while recovering listener mode.
                if (!mic.request.enabled) return@launch
            }
        }
    }

    private suspend fun recoverListener(current: Room, reason: String, error: Exception) {
        if (room !== current) return
        diagnostic("microphone-" + reason, error)
        val recovery = mic.change(false)
        try {
            if (!current.localMic().isOff())
                withTimeoutOrNull(3500) { current.localParticipant.setMicrophoneEnabled(false) }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            /* Verify the resulting SDK publication below. */
        }
        if (room !== current) return
        if (current.state == Room.State.CONNECTED && current.localMic().isOff()) {
            if (recovery != mic.request) return
            mutable.value = AudioState.LISTENING
            lastProblem.value = reason
            report(error)
        } else failed(reason, error)
    }

    fun stop() {
        lastProblem.value = null
        val old = room
        val connecting = operation
        val publishing = publication
        room = null
        mic.change(false)
        publication?.cancel()
        publication = null
        mutablePeers.value = emptyList()
        subscriptions = VoiceSubscriptions()
        volumes.clear()
        mutable.value = AudioState.OFF
        observer?.cancel()
        observer = null
        watchdog?.cancel()
        watchdog = null
        operation?.cancel()
        operation = null
        if (old != null)
            teardown = scope.launch {
                connecting?.cancelAndJoin()
                publishing?.cancelAndJoin()
                old.disconnect()
                old.release()
            }
    }
}
