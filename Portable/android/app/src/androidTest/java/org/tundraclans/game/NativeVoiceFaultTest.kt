package org.tundraclans.game

import android.app.ActivityManager
import android.os.Process
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NativeVoiceFaultTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    // Drop only the bound audio process of this purpose-built disposable APK.
    // Its genuine Binder death must leave the distinct game process usable and
    // clear the microphone/peers, without silently starting another connection.
    @Test
    fun failedMediaProcessLeavesGameAlive() {
        val activity = ui.activity
        assumeTrue(activity.packageName.endsWith(".onlineqa"))
        val gamePid = Process.myPid()
        val task = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        val stalled = java.net.ServerSocket(0, 1, java.net.InetAddress.getByName("127.0.0.1"))
        task.launch(Dispatchers.IO) {
            try {
                stalled.accept().use { awaitCancellation() }
            } catch (_: java.io.IOException) {
                /* Closing this disposable fixture unblocks accept. */
            }
        }
        val link =
            VoiceChannel(
                activity.applicationContext,
                task,
                {
                    obj(
                        "url" to "ws://127.0.0.1:${stalled.localPort}",
                        "token" to "offline-test-fixture",
                    )
                },
                { emptySet() },
                {},
            )
        try {
            ui.runOnIdle { link.listen() }
            ui.waitUntil(20_000) { link.bound }
            val manager = activity.getSystemService(ActivityManager::class.java)
            val audio =
                manager.runningAppProcesses.single {
                    it.uid == Process.myUid() && it.processName == activity.packageName + ":voice"
                }
            assertNotEquals(gamePid, audio.pid)
            Process.killProcess(audio.pid)
            ui.waitUntil(20_000) {
                link.state.value == AudioState.OFF && link.problem.value == "engine"
            }
            assertFalse(link.bound)
            assertTrue(link.peers.value.isEmpty())
            assertEquals(gamePid, Process.myPid())
            ui.onNodeWithTag("new-local").performClick()
            ui.onNodeWithTag("deal").assertExists()
        } finally {
            stalled.close()
            ui.runOnIdle {
                link.stop()
                task.cancel()
            }
        }
    }
}
