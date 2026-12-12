package org.tundraclans.game

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.os.Process
import android.view.View
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.webkit.WebView
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NativeTableTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    private fun hasWebView(view: View): Boolean =
        view is WebView ||
            view is ViewGroup && (0 until view.childCount).any { hasWebView(view.getChildAt(it)) }

    private fun awaitDrawnFrames() {
        val view = ui.activity.window.decorView
        val frames = CountDownLatch(2)
        val listener = ViewTreeObserver.OnDrawListener {
            frames.countDown()
            if (frames.count > 0) view.postInvalidateOnAnimation()
        }
        ui.runOnUiThread {
            view.viewTreeObserver.addOnDrawListener(listener)
            view.postInvalidateOnAnimation()
        }
        try {
            assertTrue("Game window did not draw two frames", frames.await(15, TimeUnit.SECONDS))
        } finally {
            ui.runOnUiThread { view.viewTreeObserver.removeOnDrawListener(listener) }
        }
    }

    private fun screenshot(name: String) {
        ui.waitForIdle()
        val screen = InstrumentationRegistry.getInstrumentation().uiAutomation
        repeat(3) {
            awaitDrawnFrames()
            val bitmap = screen.takeScreenshot() ?: return@repeat
            try {
                assertTrue("Empty display capture", bitmap.width > 0 && bitmap.height > 0)
                File(ui.activity.filesDir, name).outputStream().use { output ->
                    assertTrue(
                        "Could not encode the display capture",
                        bitmap.compress(Bitmap.CompressFormat.PNG, 100, output),
                    )
                }
            } finally {
                bitmap.recycle()
            }
            return
        }
        fail(
            "Android returned no display capture for " + name + " after three drawn-frame attempts"
        )
    }

    // The smoke flavor has no network permission. These actions must execute
    // against the packaged native QuickJS runtime and a real Compose board.
    // A second instrumentation invocation proves persistence across processes.
    @Test
    fun offlineTurnAndColdRestore() {
        val activity = ui.activity
        org.junit.Assume.assumeTrue(
            "Requires the isolated no-network smoke APK",
            activity.packageName.endsWith(".smoke"),
        )
        assertEquals(
            PackageManager.PERMISSION_DENIED,
            activity.checkSelfPermission(Manifest.permission.INTERNET),
        )
        ui.runOnUiThread { assertFalse(hasWebView(activity.window.decorView)) }
        val store = activity.getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)
        val witness = activity.getSharedPreferences("native-smoke-witness", Context.MODE_PRIVATE)
        val phase = InstrumentationRegistry.getArguments().getString("phase") ?: "turn"
        if (phase == "restore") {
            assertNotEquals(witness.getInt("pid", -1), Process.myPid())
            val stored = store.getString("local", null)
            assertNotNull(stored)
            assertEquals(witness.getString("saved", "missing"), stored)
            ui.waitUntil(30_000) {
                ui.onAllNodesWithTag("resume-local").fetchSemanticsNodes().isNotEmpty()
            }
            ui.onNodeWithTag("resume-local").performClick()
            ui.onNodeWithTag("native-board").assertExists()
            assertEquals(2, JSONObject(stored!!).getJSONArray("moves").length())
            screenshot("native-restored.png")
            return
        }
        assertEquals("turn", phase)
        ui.onNodeWithTag("new-local").assertExists()
        screenshot("native-camp.png")
        ui.onNodeWithTag("new-local").performClick()
        ui.onNodeWithTag("player-0").performTextReplacement("North")
        ui.onNodeWithTag("player-1").performTextReplacement("River")
        ui.onNodeWithTag("deal").performScrollTo().performClick()
        if (ui.onAllNodesWithTag("replace-local").fetchSemanticsNodes().isNotEmpty())
            ui.onNodeWithTag("replace-local").performClick()
        ui.waitUntil(30_000) {
            ui.onAllNodesWithTag("native-board").fetchSemanticsNodes().isNotEmpty()
        }
        ui.onNodeWithTag("place").assertIsNotEnabled()
        ui.onNodeWithTag("next-cell").performScrollTo().performClick()
        ui.onNodeWithTag("place").performClick()
        ui.waitUntil(30_000) {
            ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty()
        }
        ui.onNodeWithTag("action-pass").performClick()
        ui.onNodeWithTag("confirm-action").performClick()
        ui.waitUntil(30_000) {
            store.getString("local", null)?.let {
                JSONObject(it).getJSONArray("moves").length() == 2
            } == true
        }
        ui.runOnUiThread { assertFalse(hasWebView(activity.window.decorView)) }
        val saved = store.getString("local", null)
        assertTrue(witness.edit().putInt("pid", Process.myPid()).putString("saved", saved).commit())
        screenshot("native-table.png")
    }
}
