package org.tundraclans.game

import io.livekit.android.room.track.Track

internal fun ownsMicrophoneEvent(
    room: Any?,
    eventRoom: Any,
    self: Any,
    participant: Any,
    source: Track.Source,
): Boolean = room === eventRoom && self === participant && source == Track.Source.MICROPHONE

internal data class MicRequest(val id: Long, val enabled: Boolean)

/**
 * Transport loss is always authoritative. A delayed local-mic snapshot cannot overwrite the
 * response to a newer deliberate command.
 */
internal fun acceptVoiceSnapshot(
    state: AudioState,
    serviceRequest: Long,
    latestRequest: Long,
): Boolean =
    state == AudioState.OFF || state == AudioState.CONNECTING || serviceRequest == latestRequest

/** Owned by one room session and driven on the service's main dispatcher. */
internal class MicrophoneIntent<P : Any> {
    var request = MicRequest(0, false)
        private set

    private var publication: P? = null

    fun change(enabled: Boolean): MicRequest {
        if (!enabled) publication = null
        request = MicRequest(request.id + 1, enabled)
        return request
    }

    fun live(candidate: P, current: P?) {
        if (request.enabled && candidate === current) publication = candidate
    }

    fun ended(candidate: P, current: P?, removed: Boolean, muted: Boolean): Boolean {
        if (!request.enabled || publication !== candidate) return false
        // The SDK removes an unpublished entry before dispatch. A different
        // current object (even one with the same SID) is a new publication.
        if (removed && current != null || !removed && (candidate !== current || !muted))
            return false
        change(false)
        return true
    }

    /**
     * A successful SDK coroutine is insufficient without its live local microphone. An obsolete
     * completion must never resurrect speech.
     */
    fun confirms(command: MicRequest, current: P?, audible: Boolean): Boolean {
        if (command != request || command.enabled != audible) return false
        if (command.enabled) {
            if (current == null) return false
            publication = current
        } else publication = null
        return true
    }
}

/** A release can turn off only the microphone request its own press made. */
internal class TalkControls {
    var sequence = 0L
        private set

    private var held: Long? = null
    private var latched = false

    fun toggle(enabled: Boolean): Long {
        held = null
        latched = enabled
        return ++sequence
    }

    fun press(listening: Boolean): Long? {
        if (!listening || latched || held != null) return null
        return (++sequence).also { held = it }
    }

    fun release(owner: Long): Long? = if (owner == held) toggle(false) else null

    fun interrupted(command: Long) {
        if (command == sequence) {
            held = null
            latched = false
        }
    }
}
