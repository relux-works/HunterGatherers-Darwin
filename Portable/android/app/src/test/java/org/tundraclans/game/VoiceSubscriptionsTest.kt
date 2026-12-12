package org.tundraclans.game

import android.os.Bundle
import androidx.activity.compose.setContent
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import io.livekit.android.room.track.Track
import io.livekit.android.room.track.TrackException
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

class VoiceSubscriptionsTest {
    // A delayed SDK callback for a retired publication cannot take a healthy
    // replacement back to unavailable. A distinct genuine failure still warns.
    @Test
    fun lateFailuresStayRetiredUntilAPublicationOrNewParticipant() {
        val status = VoiceSubscriptions()
        status.failed("peer", "old", Track.Kind.AUDIO, false)
        status.unpublished("peer", "old")
        status.received("peer", "active", setOf("active"))
        status.failed("peer", "old", null, false)
        assertFalse(status.unavailable("peer"))
        status.failed("peer", "unknown", null, false)
        assertTrue(status.unavailable("peer"))
        status.received("peer", "active", setOf("active"))
        status.failed("peer", "unknown", null, false)
        assertFalse(status.unavailable("peer"))
        status.failed("another", "old", null, false)
        assertTrue(status.unavailable("another"))
        status.published("peer", "old", Track.Kind.AUDIO)
        status.failed("peer", "old", Track.Kind.AUDIO, false)
        assertTrue(status.unavailable("peer"))
        status.unpublished("peer", "old")
        status.departed("peer")
        status.failed("peer", "old", null, false)
        assertTrue(status.unavailable("peer"))
    }

    // Diagnostics expose fixed categories only, even when the SDK puts a
    // publication identifier in an exception message.
    @Test
    fun diagnosticCategoriesExcludeExceptionText() {
        val invalid = TrackException.InvalidTrackStateException("private-fixture")
        assertEquals("metadata-missing", subscriptionFailureCategory(invalid, false, null))
        assertEquals("invalid-track", subscriptionFailureCategory(invalid, true, true))
        assertEquals("not-allowed", subscriptionFailureCategory(invalid, true, false))
        assertEquals(
            "media-error",
            subscriptionFailureCategory(
                TrackException.MediaException("private-fixture"),
                true,
                true,
            ),
        )
        assertEquals("other", subscriptionFailureCategory(Exception("private-fixture"), true, true))
    }

    // Silence, a publication announcement and an already-received track never
    // create a failure. Independent confirmed failures require independent recovery.
    @Test
    fun recordsOnlyConfirmedFailuresAndKeepsOtherStreamsIndependent() {
        val status = VoiceSubscriptions()
        val audio = Track.Kind.AUDIO
        status.published("first", "a", audio)
        status.failed("first", "a", audio, alreadyReceived = true)
        status.failed("first", "video", Track.Kind.VIDEO, alreadyReceived = false)
        assertFalse(status.unavailable("first"))
        status.failed("first", "a", audio, false)
        status.failed("first", "b", audio, false)
        status.failed("second", "a", audio, false)
        status.received("first", "a", setOf("a", "b"))
        assertTrue(status.unavailable("first"))
        status.unpublished("first", "b")
        assertFalse(status.unavailable("first"))
        assertTrue(status.unavailable("second"))
        status.departed("second")
        assertFalse(status.unavailable("second"))
    }

    // Missing metadata is a real SDK error. Late metadata cannot imply reception;
    // a later known non-voice kind or a genuinely attached replacement resolves it.
    @Test
    fun unresolvedPublicationMetadataCanArriveOrBeReplaced() {
        val status = VoiceSubscriptions()
        status.failed("peer", "m", null, false)
        status.failed("peer", "m", null, false)
        assertTrue(status.unavailable("peer"))
        status.published("peer", "m", Track.Kind.VIDEO)
        assertFalse(status.unavailable("peer"))
        status.failed("peer", "old", null, false)
        status.received("peer", "replacement", setOf("replacement"))
        assertFalse(status.unavailable("peer"))
        status.failed("peer", "new", null, false)
        status.published("peer", "new", Track.Kind.AUDIO)
        assertTrue(status.unavailable("peer"))
        status.received("peer", "new", setOf("new"))
        assertFalse(status.unavailable("peer"))
        assertFalse(VoiceSubscriptions().unavailable("peer"))
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class VoiceSubscriptionNoticeTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    // A real service-state Bundle preserves per-peer volume and failures. The
    // game's two Compose notices follow only an active voice state and table roster.
    @Test
    fun peerSnapshotAndLocalizedNoticeFollowCurrentRoom() {
        val a = VoicePeer("id-1", "Willow", .4f, true)
        val b = VoicePeer("id-2", "Stone", 0f, false)
        val unknown = VoicePeer("id-3", "id-3", 1f, true)
        val snapshot = Bundle().apply { putVoicePeers(listOf(a, b, unknown)) }
        val peers = snapshot.voicePeers()
        assertEquals(listOf(a, b, unknown), peers)
        snapshot.remove("unavailable")
        assertTrue(snapshot.voicePeers().none { it.subscriptionFailed })
        val audio = mutableStateOf(AudioState.LISTENING)
        val russian = mutableStateOf(false)
        val details = mutableStateOf(false)
        val members = mutableStateOf(setOf(a.id, b.id))
        val activity = ui.activity
        ui.runOnUiThread {
            activity.setContent {
                CompositionLocalProvider(LocalWords provides Words(russian.value)) {
                    VoiceSubscriptionNotice(
                        audio.value,
                        peers,
                        members.value,
                        if (details.value) null
                        else {
                            { details.value = true }
                        },
                    )
                }
            }
        }
        ui.onNodeWithTag("voice-reception-details").performClick()
        ui.onNodeWithText("Couldn’t receive a voice stream (Willow).", substring = true)
            .assertExists()
        ui.onNodeWithText("Stone", substring = true).assertDoesNotExist()
        ui.runOnUiThread {
            russian.value = true
            members.value = setOf(unknown.id)
            audio.value = AudioState.SPEAKING
        }
        ui.onNodeWithText("Не удалось подключить звук (игрок)", substring = true).assertExists()
        ui.onNodeWithText(unknown.id, substring = true).assertDoesNotExist()
        ui.runOnUiThread { members.value = setOf(b.id) }
        ui.onNodeWithTag("voice-reception-notice").assertDoesNotExist()
        ui.runOnUiThread {
            members.value = setOf(a.id)
            audio.value = AudioState.OFF
        }
        ui.onNodeWithTag("voice-reception-notice").assertDoesNotExist()
    }
}
