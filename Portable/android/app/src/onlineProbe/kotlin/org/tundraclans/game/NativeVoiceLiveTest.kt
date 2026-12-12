package org.tundraclans.game

import android.Manifest
import android.app.ActivityManager
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NativeVoiceLiveTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    // Optional real SFU journey. No ordinary instrumentation call or physical
    // device may opt into this fixture just by opening the game.
    @Test
    fun publishToBrowser() {
        val instrument = InstrumentationRegistry.getInstrumentation()
        val args = InstrumentationRegistry.getArguments()
        val endpoint = args.getString("endpoint")
        val code = args.getString("code")
        val awaitBrowser = args.getString("awaitBrowser") == "yes"
        assumeTrue(
            "Requires explicit endpoint, code and allowSyntheticMic=yes",
            args.getString("allowSyntheticMic") == "yes" && endpoint != null && code != null,
        )
        assumeTrue("The lab permission grant requires API 28+", Build.VERSION.SDK_INT >= 28)
        val activity = ui.activity
        assertTrue("Disposable onlineqa package only", activity.packageName.endsWith(".onlineqa"))
        assertTrue(
            "Only a dedicated Android emulator is accepted",
            Build.HARDWARE in setOf("ranchu", "goldfish", "cutf_cvm"),
        )
        assertTrue(
            "The QA room server must be literal loopback",
            RoomBackend.base(endpoint!!).host in setOf("127.0.0.1", "localhost"),
        )
        assertTrue(Regex("[A-Z2-9]{6}").matches(code!!))
        fun mark(stage: String) {
            instrument.sendStatus(
                0,
                Bundle().apply { putString("stream", "\nTundra native media: " + stage + "\n") },
            )
        }
        val model = ui.runOnIdle { ViewModelProvider(activity)[TableModel::class.java] }
        val record = activity.getSharedPreferences("native-rooms-v1", 0).getString("seat", null)
        if (record != null) {
            val existing = org.json.JSONObject(record)
            assertTrue(
                "Use the existing test room code, or reset only the disposable onlineqa app before starting",
                existing.optString("code") == code &&
                    RoomBackend.base(existing.getString("endpoint")).toString() ==
                        RoomBackend.base(endpoint).toString(),
            )
        }
        // Grant solely after all gates pass, before SFU signalling so an OS
        // permission sheet cannot consume the RTC deadline on a slow emulator.
        instrument.uiAutomation.grantRuntimePermission(
            activity.packageName,
            Manifest.permission.RECORD_AUDIO,
        )
        assertEquals(AudioState.OFF, model.voice.state.value)
        fun exists(tag: String) = ui.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty()
        fun tap(tag: String, scroll: Boolean = false) {
            val node = ui.onNodeWithTag(tag)
            if (scroll) node.performScrollTo()
            node.performClick()
        }
        var livePid = 0
        try {
            tap("online")
            if (record == null) {
                tap("join-tab")
                ui.onNodeWithTag("endpoint").performTextReplacement(endpoint)
                ui.onNodeWithTag("room-name").performTextReplacement("Android Voice")
                ui.onNodeWithTag("room-code").performTextReplacement(code)
                tap("submit-room", true)
            }
            ui.waitUntil(150_000) { exists("lobby-voice") || exists("table-menu") }
            if (exists("lobby-voice")) tap("lobby-voice", true)
            else {
                tap("table-menu")
                tap("voice", true)
            }
            val start = System.currentTimeMillis()
            tap("voice-listen", true)
            ui.waitUntil(130_000) {
                model.voice.state.value == AudioState.LISTENING || model.voice.problem.value != null
            }
            assertEquals(
                "Listen failed: " + model.voice.problem.value,
                AudioState.LISTENING,
                model.voice.state.value,
            )
            val manager = activity.getSystemService(ActivityManager::class.java)
            livePid =
                manager.runningAppProcesses
                    .single {
                        it.uid == android.os.Process.myUid() &&
                            it.processName == activity.packageName + ":voice"
                    }
                    .pid
            fun inbound(): Boolean {
                val fd =
                    instrument.uiAutomation.executeShellCommand(
                        "logcat -d --pid " + livePid + " -v epoch -s TundraVoice:D"
                    )
                return android.os.ParcelFileDescriptor.AutoCloseInputStream(fd)
                    .bufferedReader()
                    .useLines { lines ->
                        lines.any { line ->
                            val whenMs =
                                line
                                    .trimStart()
                                    .substringBefore(' ')
                                    .toDoubleOrNull()
                                    ?.times(1000)
                                    ?.toLong()
                            whenMs != null &&
                                whenMs >= start - 1000 &&
                                line.contains("inbound=true") &&
                                line.contains("selected=true")
                        }
                    }
            }
            val deadline = SystemClock.elapsedRealtime() + 70_000
            var received = false
            while (!received && SystemClock.elapsedRealtime() < deadline) {
                received = inbound()
                if (!received) SystemClock.sleep(1200)
            }
            assertTrue(
                "No fresh authenticated inbound audio was observed for the browser speaker",
                received,
            )
            assertEquals(AudioState.LISTENING, model.voice.state.value)
            mark("listener connected with real inbound audio; microphone still off")
            tap("voice-mic", true)
            ui.waitUntil(100_000) {
                model.voice.state.value == AudioState.SPEAKING || model.voice.problem.value != null
            }
            assertEquals(
                "Microphone publication failed: " + model.voice.problem.value,
                AudioState.SPEAKING,
                model.voice.state.value,
            )
            mark("microphone published")
            tap("close-sheet", true)
            if (exists("lobby-chat")) tap("lobby-chat", true) else tap("chat")
            val beforeAnnounce = model.rooms.view.value!!.messages.maxOfOrNull { it.seq } ?: 0
            ui.onNodeWithTag("chat-input").performTextReplacement("Android microphone published")
            tap("send-chat", true)
            ui.waitUntil(50_000) {
                model.rooms.view.value?.messages?.any {
                    it.seq > beforeAnnounce &&
                        it.member == model.rooms.view.value?.member &&
                        it.text == "Android microphone published"
                } == true
            }
            val announced =
                model.rooms.view.value!!
                    .messages
                    .first {
                        it.seq > beforeAnnounce &&
                            it.member == model.rooms.view.value?.member &&
                            it.text == "Android microphone published"
                    }
                    .seq
            val startHold = SystemClock.elapsedRealtime()
            var acknowledged = false
            while (SystemClock.elapsedRealtime() - startHold < 120_000) {
                assertEquals(
                    "Voice stopped during publication: " + model.voice.problem.value,
                    AudioState.SPEAKING,
                    model.voice.state.value,
                )
                acknowledged =
                    model.rooms.view.value?.messages?.any {
                        it.seq > announced &&
                            it.member != model.rooms.view.value?.member &&
                            it.text == "Browser received Android audio"
                    } == true
                if (
                    SystemClock.elapsedRealtime() - startHold >= 22_000 &&
                        (!awaitBrowser || acknowledged)
                )
                    break
                SystemClock.sleep(500)
            }
            if (awaitBrowser)
                assertTrue(
                    "Independent browser did not acknowledge receiving Android audio after this exact publication",
                    acknowledged,
                )
            mark(
                if (awaitBrowser)
                    "remote browser acknowledged Android audio; minimum speaking hold met"
                else "22s local publication; remote audio reception not asserted"
            )
        } finally {
            ui.runOnIdle { model.voice.stop() }
        }
    }
}
