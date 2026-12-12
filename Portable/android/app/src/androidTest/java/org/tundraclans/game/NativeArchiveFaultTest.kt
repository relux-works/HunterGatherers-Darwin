package org.tundraclans.game

import android.app.ActivityManager
import android.content.Context
import android.os.Process
import android.os.SystemClock
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NativeArchiveFaultTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    // Terminate only the same-UID private archive of the disposable smoke
    // package during a real visit. The native PID and durable match must
    // survive, and retry must require an additional explicit user action.
    @Test
    fun archiveProcessLossReturnsToNativeSave() {
        val activity = ui.activity
        assumeTrue(activity.packageName == "org.tundraclans.game.smoke")
        val store = activity.getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)
        if (store.getString("local", null) == null) {
            ui.onNodeWithTag("new-local").performClick()
            ui.onNodeWithTag("deal").performScrollTo().performClick()
            ui.waitUntil(30_000) {
                ui.onAllNodesWithTag("native-board").fetchSemanticsNodes().isNotEmpty()
            }
            ui.onNodeWithTag("camp").performClick()
        }
        val old = store.getString("local", null)
        assertNotNull(old)
        val nativePid = Process.myPid()
        val manager = activity.getSystemService(ActivityManager::class.java)
        val archivePid = AtomicInteger(0)
        val drop =
            thread(name = "Tundra disposable archive fault") {
                val deadline = SystemClock.elapsedRealtime() + TimeUnit.SECONDS.toMillis(40)
                while (
                    !Thread.currentThread().isInterrupted &&
                        SystemClock.elapsedRealtime() < deadline
                ) {
                    val target =
                        manager.runningAppProcesses?.firstOrNull {
                            it.uid == Process.myUid() &&
                                it.processName == activity.packageName + ":archive"
                        }
                    if (
                        target != null &&
                            target.pid != nativePid &&
                            manager.appTasks.any {
                                it.taskInfo?.topActivity?.className ==
                                    LegacyActivity::class.java.name
                            }
                    ) {
                        archivePid.set(target.pid)
                        Process.killProcess(target.pid)
                        return@thread
                    }
                    SystemClock.sleep(50)
                }
            }
        try {
            ui.onNodeWithTag("archive").performScrollTo().performClick()
            drop.join(45_000)
            assertTrue(
                "The targeted archive process must actually be observed and stopped",
                archivePid.get() > 0,
            )
            ui.waitUntil(45_000) {
                // The separate archive process can die before Android has resumed
                // our task. During that handover there is genuinely no Compose root.
                val resumed = ui.runOnUiThread {
                    ActivityLifecycleMonitorRegistry.getInstance()
                        .getActivitiesInStage(Stage.RESUMED)
                        .filterIsInstance<GameActivity>()
                        .any {
                            val decor = it.window.decorView
                            decor.isAttachedToWindow && decor.isShown && decor.isLaidOut
                        }
                }
                resumed &&
                    ui.onAllNodesWithTag("archive-retry")
                        .fetchSemanticsNodes(atLeastOneRootRequired = false)
                        .isNotEmpty()
            }
            ui.onNodeWithTag("archive-retry").assertIsDisplayed()
            assertEquals(nativePid, Process.myPid())
            assertEquals(old, store.getString("local", null))
            ui.onNodeWithTag("close-sheet").performScrollTo().performClick()
            ui.onNodeWithTag("resume-local").performClick()
            ui.onNodeWithTag("native-board").assertExists()
        } finally {
            if (drop.isAlive) {
                drop.interrupt()
                drop.join(2000)
            }
        }
    }
}
