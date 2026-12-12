package org.tundraclans.game

import android.os.Bundle
import io.livekit.android.room.track.Track
import io.livekit.android.room.track.TrackException

// Fixed diagnostic vocabulary. SDK exception messages can contain private track IDs.
internal fun subscriptionFailureCategory(
    error: Exception,
    hasPublication: Boolean,
    allowed: Boolean?,
): String =
    when {
        allowed == false -> "not-allowed"
        error is TrackException.MediaException -> "media-error"
        !hasPublication -> "metadata-missing"
        error is TrackException.InvalidTrackStateException -> "invalid-track"
        else -> "other"
    }

/** Unreceived microphone publications in this room. Opaque keys never leave the media process. */
internal class VoiceSubscriptions {
    private data class Publication(val participant: String, val track: String)

    // The SDK can report a failed subscription before any publication metadata
    // arrives. A grant for this game table permits only microphone publication.
    private val missing = mutableMapOf<Publication, Track.Kind?>()
    // The SDK may deliver the end of its metadata retry after unpublication.
    // Keep a small window per connected participant, released on departure.
    private val retired = mutableMapOf<String, LinkedHashSet<String>>()

    private fun retire(participant: String, track: String) {
        val recent = retired.getOrPut(participant) { linkedSetOf() }
        recent.add(track)
        if (recent.size > 32) recent.remove(recent.first())
    }

    fun failed(participant: String, track: String, kind: Track.Kind?, alreadyReceived: Boolean) {
        if (retired[participant]?.contains(track) == true) return
        val key = Publication(participant, track)
        if (alreadyReceived || (kind != null && kind != Track.Kind.AUDIO)) missing.remove(key)
        else missing[key] = kind ?: missing[key]
    }

    fun published(participant: String, track: String, kind: Track.Kind) {
        retired[participant]?.remove(track)
        val key = Publication(participant, track)
        if (key in missing) {
            if (kind == Track.Kind.AUDIO) missing[key] = kind else missing.remove(key)
        }
    }

    fun received(participant: String, track: String, published: Set<String>) {
        retired[participant]?.remove(track)
        // A newly received mic can replace one whose metadata never arrived.
        // Keep any other named publication still waiting for its own recovery.
        missing.remove(Publication(participant, track))
        missing.entries.removeAll { (key, kind) ->
            val replaced = key.participant == participant && kind == null && key.track !in published
            if (replaced) retire(participant, key.track)
            replaced
        }
    }

    fun unpublished(participant: String, track: String) {
        missing.remove(Publication(participant, track))
        retire(participant, track)
    }

    fun departed(participant: String) {
        missing.keys.removeAll { it.participant == participant }
        retired.remove(participant)
    }

    fun unavailable(participant: String): Boolean =
        missing.keys.any { it.participant == participant }
}

internal data class VoicePeer(
    val id: String,
    val name: String,
    val volume: Float,
    val subscriptionFailed: Boolean = false,
)

internal fun Bundle.putVoicePeers(peers: List<VoicePeer>) {
    putStringArrayList("ids", ArrayList(peers.map { it.id }))
    putStringArrayList("names", ArrayList(peers.map { it.name }))
    putFloatArray("levels", peers.map { it.volume }.toFloatArray())
    putBooleanArray("unavailable", peers.map { it.subscriptionFailed }.toBooleanArray())
}

internal fun Bundle.voicePeers(): List<VoicePeer> {
    val names = getStringArrayList("names").orEmpty()
    val levels = getFloatArray("levels")
    val unavailable = getBooleanArray("unavailable")
    return getStringArrayList("ids").orEmpty().mapIndexed { i, id ->
        VoicePeer(
            id,
            names.getOrNull(i) ?: id,
            levels?.getOrNull(i) ?: 1f,
            unavailable?.getOrNull(i) ?: false,
        )
    }
}
