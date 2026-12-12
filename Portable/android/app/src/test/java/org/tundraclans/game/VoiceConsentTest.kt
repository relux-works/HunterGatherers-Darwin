package org.tundraclans.game

import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.*
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class VoiceConsentTest {
    // The configuration passed to LiveKit must keep its recorder cold until
    // microphone publication. The device/peer test verifies actual media.
    @Test
    fun roomAudioOptionsDisableMicrophonePrewarming() {
        assertTrue(nativeVoiceAudioOptions().disableAudioPrewarming)
    }

    // A grant which arrives after leaving the foreground cannot bind the service
    // or revive audio. Denying microphone access must not start a media session.
    @Test
    fun staleGrantAndDeniedPermissionKeepMicOff() {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val delayed = CompletableDeferred<JSONObject>()
        val voice =
            VoiceChannel(
                ApplicationProvider.getApplicationContext(),
                scope,
                { delayed.await() },
                { emptySet() },
                {},
            )
        try {
            voice.listen()
            assertEquals(AudioState.CONNECTING, voice.state.value)
            voice.stop()
            delayed.complete(obj("url" to "ws://127.0.0.1:9", "token" to "fixture"))
            assertEquals(AudioState.OFF, voice.state.value)
            assertFalse(voice.bound)
            voice.permissionDenied()
            assertEquals("permission", voice.problem.value)
            assertFalse(voice.bound)
            assertEquals(AudioState.OFF, voice.state.value)
        } finally {
            voice.stop()
            scope.cancel()
        }
    }
}
