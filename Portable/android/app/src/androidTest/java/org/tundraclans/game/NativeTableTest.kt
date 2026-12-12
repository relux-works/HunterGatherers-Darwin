package org.tundraclans.game

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.os.Process
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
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

    private fun screenshot(name: String) {
        val bitmap = InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot()
        requireNotNull(bitmap)
        File(ui.activity.filesDir, name).outputStream().use {
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        bitmap.recycle()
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
