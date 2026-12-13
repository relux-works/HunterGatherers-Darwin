package org.tundraclans.game

import androidx.activity.compose.setContent
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import io.livekit.android.room.track.Track
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

class MicrophoneIntentTest {
    private data class Publication(val sid: String)

    // A real LiveKit Source.MICROPHONE and both identities are required.
    // Other participants, a retired room, and a local camera cannot revoke it.
    @Test
    fun onlyThisRoomsOwnMicrophoneIsEligible() {
        val room = Any()
        val me = Any()
        assertTrue(ownsMicrophoneEvent(room, room, me, me, Track.Source.MICROPHONE))
        assertFalse(ownsMicrophoneEvent(room, Any(), me, me, Track.Source.MICROPHONE))
        assertFalse(ownsMicrophoneEvent(null, room, me, me, Track.Source.MICROPHONE))
        assertFalse(ownsMicrophoneEvent(room, room, me, Any(), Track.Source.MICROPHONE))
        assertFalse(ownsMicrophoneEvent(room, room, me, me, Track.Source.CAMERA))
    }

    // A server-muted or removed current publication invalidates its enable;
    // callbacks for a retired publication with the same SID cannot mute its replacement.
    @Test
    fun currentMuteOrUnpublishEndsOnlyItsOwnPublication() {
        for (removed in listOf(false, true)) {
            val mic = MicrophoneIntent<Publication>()
            val first = Publication("same")
            val next = Publication("same")
            val on = mic.change(true)
            assertFalse(mic.confirms(on, null, false))
            assertTrue(mic.confirms(on, first, true))
            assertFalse(mic.ended(next, first, removed, true))
            assertFalse(mic.ended(first, next, removed, true))
            assertFalse(mic.ended(first, first, false, false))
            assertTrue(mic.ended(first, if (removed) null else first, removed, true))
            assertFalse(mic.request.enabled)
            assertFalse(mic.confirms(on, first, true))
            val retry = mic.change(true)
            mic.live(next, next)
            assertTrue(mic.confirms(retry, next, true))
            assertFalse(mic.ended(first, null, true, true))
            assertTrue(mic.request.enabled)
        }
    }

    // Deliver an actual suspended enable ACK after revocation, voluntary mute,
    // or a new room intent. Only the later deliberate enable may become speaking.
    @Test
    fun delayedEnableCannotResurrectSpeech() = runBlocking {
        for (path in listOf("server", "voluntary", "session")) {
            val mic = MicrophoneIntent<Publication>()
            val track = Publication("old")
            val enabled = mic.change(true)
            mic.live(track, track)
            val release = CompletableDeferred<Unit>()
            var accepted = true
            val op =
                launch(start = CoroutineStart.UNDISPATCHED) {
                    release.await()
                    accepted = mic.confirms(enabled, track, true)
                }
            if (path == "server") assertTrue(mic.ended(track, null, true, true))
            else {
                mic.change(false)
                assertFalse(mic.ended(track, track, false, true))
            }
            val explicit = if (path == "session") mic.change(true) else null
            release.complete(Unit)
            op.join()
            assertFalse(accepted)
            if (explicit == null) {
                assertFalse(mic.request.enabled)
                assertFalse(mic.confirms(mic.request, track, true))
                assertTrue(mic.confirms(mic.request, null, false))
            } else {
                val new = Publication("new")
                assertFalse(mic.ended(track, null, true, true))
                assertTrue(mic.confirms(explicit, new, true))
            }
        }
    }

    // A push release owns one request. A latched or newly reconnected mic
    // cannot be silenced by a stale touch or an earlier service notice.
    @Test
    fun pressedAndLatchedMicrophonesHaveIndependentOwnership() {
        assertFalse(acceptVoiceSnapshot(AudioState.SPEAKING, 3, 4))
        assertFalse(acceptVoiceSnapshot(AudioState.SPEAKING, 5, 4))
        assertFalse(acceptVoiceSnapshot(AudioState.LISTENING, 3, 4))
        assertTrue(acceptVoiceSnapshot(AudioState.SPEAKING, 4, 4))
        assertTrue(acceptVoiceSnapshot(AudioState.LISTENING, 4, 4))
        assertTrue(acceptVoiceSnapshot(AudioState.OFF, 3, 4))
        val controls = TalkControls()
        assertNull(controls.press(false))
        val hold = controls.press(true)!!
        assertNull(controls.press(true))
        val latch = controls.toggle(true)
        assertNull(controls.release(hold))
        controls.interrupted(hold)
        assertNull(controls.press(true))
        controls.interrupted(latch)
        val next = controls.press(true)!!
        assertNotNull(controls.release(next))
        assertNull(controls.release(next))
        val previous = controls.press(true)!!
        controls.toggle(false)
        val current = controls.press(true)!!
        assertNull(controls.release(previous))
        assertNotNull(controls.release(current))
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class TalkButtonTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    // Drive the real Compose press through LISTENING→SPEAKING and physical
    // release. Latched speech has no hold button, and denying input never
    // issues a microphone request. No physical capture is involved.
    @Test
    fun ownedPressSurvivesItsOwnSpeakingTransition() {
        var state by mutableStateOf(AudioState.LISTENING)
        var permitted = true
        val owner = TalkControls()
        var starts = 0
        var stops = 0
        var prompts = 0
        ui.activity.setContent {
            CampTheme("en") {
                HoldToTalk(
                    state,
                    "one",
                    { permitted },
                    { prompts++ },
                    {
                        owner.press(state == AudioState.LISTENING)?.also {
                            starts++
                            state = AudioState.SPEAKING
                        }
                    },
                    { id ->
                        if (owner.release(id) != null) {
                            stops++
                            state = AudioState.LISTENING
                        }
                    },
                )
            }
        }
        val hold = ui.onNodeWithTag("voice-hold")
        hold.performTouchInput { down(center) }
        ui.waitForIdle()
        assertEquals(1, starts)
        assertEquals(0, stops)
        hold.assertIsDisplayed()
        hold.performTouchInput { up() }
        ui.waitForIdle()
        assertEquals(1, stops)
        ui.runOnUiThread {
            state = AudioState.SPEAKING
            owner.toggle(true)
        }
        hold.assertDoesNotExist()
        ui.runOnUiThread {
            state = AudioState.LISTENING
            owner.toggle(false)
            permitted = false
        }
        hold.performTouchInput { click(center) }
        ui.waitForIdle()
        assertEquals(1, prompts)
        assertEquals(1, starts)
        assertEquals(1, stops)
    }
}
