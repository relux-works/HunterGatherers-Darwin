package org.tundraclans.game

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.os.Build
import android.os.Process
import android.view.View
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.webkit.WebView
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.unit.IntSize
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.roundToInt
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NativeTableTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    private fun resumeSavedTable() {
        val resume = hasTestTag("resume-local") and isEnabled()
        ui.waitUntil(30_000) { ui.onAllNodes(resume).fetchSemanticsNodes().size == 1 }
        ui.onNode(resume).performClick()
    }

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

    private fun screenshot(name: String, expectMap: Boolean = false) {
        ui.waitForIdle()
        if (expectMap) {
            // The window can draw a placeholder before its real tile sprites
            // decode. Require readiness from the actual board before capture.
            val ready =
                hasTestTag("native-board") and SemanticsMatcher.expectValue(MapArtworkReady, true)
            ui.waitUntil(45_000) {
                ui.onAllNodes(ready)
                    .fetchSemanticsNodes(atLeastOneRootRequired = false)
                    .isNotEmpty()
            }
        }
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
            resumeSavedTable()
            ui.onNodeWithTag("native-board").assertExists()
            assertEquals(2, JSONObject(stored!!).getJSONArray("moves").length())
            screenshot("native-restored.png", expectMap = true)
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
        ui.onNodeWithTag("place").assertDoesNotExist()
        ui.findFittingEarlyDraft()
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
        screenshot("native-table.png", expectMap = true)
    }

    // On the isolated no-network emulator this checks true cross-composable
    // pointer delivery while leaving the supplied legal-history bytes intact.
    @Test
    fun dragAndMoveDraftWithoutCommitting() {
        org.junit.Assume.assumeTrue(
            InstrumentationRegistry.getArguments().getString("checkDraftGestures") == "yes"
        )
        val activity = ui.activity
        assertEquals("org.tundraclans.game.smoke", activity.packageName)
        assertTrue(
            "Use the disposable Android emulator",
            Build.HARDWARE in setOf("ranchu", "goldfish"),
        )
        assertEquals(
            PackageManager.PERMISSION_DENIED,
            activity.checkSelfPermission(Manifest.permission.INTERNET),
        )
        val store = activity.getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)
        val original = store.getString("local", null)
        assertNotNull(
            "Run offlineTurnAndColdRestore first to prepare an isolated saved table",
            original,
        )
        resumeSavedTable()
        ui.waitUntil(30_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty()
        }
        val model = ui.runOnIdle { ViewModelProvider(activity)[TableModel::class.java] }
        val game = requireNotNull(model.local)
        val border = placementBorder(game.board)
        ui.onNodeWithTag("hand-tile").performScrollTo()
        ui.onNodeWithTag("fit-board").performClick()
        val canvas = ui.onNodeWithTag("native-board")
        val bounds = canvas.fetchSemanticsNode().boundsInRoot
        val size = IntSize(bounds.width.roundToInt(), bounds.height.roundToInt())
        val tilt = if (model.prefs.tilt) .8f else 1f
        val density = activity.resources.displayMetrics.density
        val map =
            BoardViewport(
                bounds.topLeft,
                size,
                frame(game.board.map { it.cell } + border, size.width, size.height, density, tilt),
                tilt,
            )
        val zoom = ui.onNodeWithTag("fit-board").fetchSemanticsNode().boundsInRoot
        val visible = border.filter { cell ->
            val point = map.rect(cell).center
            bounds.contains(point) && (point.y < zoom.top || point.x > zoom.right)
        }
        assertTrue("The early map should show two adjacent empty cells", visible.size >= 2)
        val first = visible.first()
        val next = visible.last()
        val hand = ui.onNodeWithTag("hand-tile").fetchSemanticsNode().boundsInRoot
        fun drag(a: Offset, b: Offset) {
            ui.onRoot().performTouchInput { swipe(a, b, 350) }
            ui.waitForIdle()
        }
        ui.onNodeWithTag("place").assertDoesNotExist()
        canvas.performTouchInput { click(map.rect(first).center - map.origin) }
        if (Position(first, 0) in game.placements) ui.onNodeWithTag("place").assertIsEnabled()
        else ui.onNodeWithTag("place").assertIsNotEnabled()
        assertEquals(
            "A real tap stages a tile without writing a move",
            original,
            store.getString("local", null),
        )
        drag(hand.center, map.rect(first).center)
        ui.onNodeWithTag("preview-right").performClick()
        assertTrue(
            canvas.fetchSemanticsNode().config[SemanticsProperties.StateDescription].contains("90°")
        )
        drag(map.rect(first).center, map.rect(next).center)
        ui.onNodeWithTag("preview-left").performClick()
        val ru =
            model.prefs.language == "ru" ||
                model.prefs.language == "system" &&
                    activity.resources.configuration.locales[0].language == "ru"
        val speech = canvas.fetchSemanticsNode().config[SemanticsProperties.StateDescription]
        assertTrue(speech.contains(Words(ru).cell(next)) && speech.contains("0°"))
        if (Position(next, 0) in game.placements) ui.onNodeWithTag("place").assertIsEnabled()
        else ui.onNodeWithTag("place").assertIsNotEnabled()
        screenshot("native-staged.png", expectMap = true)
        assertEquals(
            "Dragging and rotating must not replace the durable game record",
            original,
            store.getString("local", null),
        )
    }

    // Actual newly illustrated table and accepted upright fisher on a disposable smoke device.
    @Test
    fun atelierOnFreshEmulator() {
        org.junit.Assume.assumeTrue(
            InstrumentationRegistry.getArguments().getString("atelierFixture") == "yes"
        )
        exerciseAtelier(ui) { name, onMap -> screenshot(name, expectMap = onMap) }
    }

    // Actual quarter-turned Woodcut artwork, clickable roles and the durable settled fisher.
    @Test
    fun archivedWoodcutOnFreshEmulator() {
        org.junit.Assume.assumeTrue(
            InstrumentationRegistry.getArguments().getString("archivedWoodcutFixture") == "yes"
        )
        exerciseArchivedWoodcut(ui) { name -> screenshot(name, expectMap = true) }
    }

    // Separate opt-in fixture for a new disposable emulator profile. It refuses
    // any pre-existing personal/other test table, even inside the smoke package.
    @Test
    fun threeArmLakeFocusOnFreshEmulator() {
        org.junit.Assume.assumeTrue(
            InstrumentationRegistry.getArguments().getString("crowdedRoleFixture") == "yes"
        )
        val activity = ui.activity
        assertEquals("org.tundraclans.game.smoke", activity.packageName)
        assertTrue(
            "Dedicated Android emulator required",
            Build.HARDWARE in setOf("ranchu", "goldfish"),
        )
        assertEquals(
            PackageManager.PERMISSION_DENIED,
            activity.checkSelfPermission(Manifest.permission.INTERNET),
        )
        val disk = activity.getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)
        val prior = disk.getString("local", null)?.let(::JSONObject)
        val labNames = listOf("QA lake first", "QA lake second")
        check(
            prior == null ||
                (prior.optString("seed") == "android-water-162" &&
                    prior.optJSONArray("players")?.let {
                        it.length() == 2 &&
                            it.getString(0) == labNames[0] &&
                            it.getString(1) == labNames[1]
                    } == true)
        ) {
            "Use a fresh disposable emulator profile. The existing game was retained."
        }
        val record =
            JSONObject()
                .put("format", 1)
                .put("version", 1)
                .put("mode", TUNDRA)
                .put("seed", "android-water-162")
                .put("catalog", "06388854")
                .put("deck", NEW_DECK)
                .put("players", org.json.JSONArray(labNames))
                .put("moves", org.json.JSONArray())
        val model = ui.runOnIdle { ViewModelProvider(activity)[TableModel::class.java] }
        ui.runOnUiThread { model.imported(record.toString()) }
        ui.onNodeWithTag("confirm-import").performClick()
        ui.waitUntil(45_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty()
        }
        val board = ui.onNodeWithTag("native-board")
        fun map() = board.fetchSemanticsNode().config[MapViewportGeometry]
        fun box(tag: String) = ui.onNodeWithTag(tag).fetchSemanticsNode().boundsInRoot
        val before = map()
        val north = Cell(0, -1)
        // The very first playable hand must already describe its edges. Waiting for artwork here
        // would hide a real cold-start race between the clicked Place and the resulting Pass.
        val game = ui.runOnIdle { model.local!! }
        val land = model.art.cachedDefinitions(game.deck)?.get(game.hand)
        assertNotNull("Hand geometry missing on a playable turn", land)
        val spoken =
            ui.onNodeWithTag("hand-tile")
                .fetchSemanticsNode()
                .config[SemanticsProperties.StateDescription]
        assertTrue(
            listOf(Words(false), Words(true)).any {
                spoken.contains(it.edges(land, 0), ignoreCase = true)
            }
        )
        board.performTouchInput { click(before.rect(north).center - before.origin) }
        val confirm = box("place").center
        ui.onNodeWithTag("place").assertIsEnabled().performClick()
        val density = activity.resources.displayMetrics.density
        ui.waitUntil(45_000) {
            ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty() &&
                map().camera.unit >= 170f * density
        }
        assertEquals(confirm.x, box("action-pass").center.x, 2f * density)
        assertEquals(confirm.y, box("action-pass").center.y, 2f * density)
        val sites =
            ui.onAllNodes(
                    SemanticsMatcher("Actual distinct map targets") {
                        SemanticsProperties.TestTag in it.config &&
                            it.config[SemanticsProperties.TestTag].startsWith("map-role-")
                    }
                )
                .fetchSemanticsNodes()
        assertEquals(8, sites.size)
        val tile = ui.runOnIdle { model.local!!.latest }
        val ink = printedMarks(land!!, emptyMap())
        assertEquals(2, ink.size)
        for (site in sites) {
            val shown = map()
            val at = shown.hit(site.boundsInWindow.center)!!.second
            for (mark in ink) {
                val location = mark.center.rotated(tile.rotation)
                val distance = kotlin.math.hypot(at.x - location.x, at.y - location.y)
                assertTrue(
                    "A lake role covers printed ink",
                    (distance - mark.radius) * shown.camera.unit >= 19f * density,
                )
            }
            val rect = site.boundsInRoot
            assertTrue(rect.width >= 47.5f * density && rect.height >= 47.5f * density)
            for (other in sites) if (site.id != other.id) {
                val overlap = rect.intersect(other.boundsInRoot)
                assertFalse(
                    rect.overlaps(other.boundsInRoot) &&
                        overlap.width > density &&
                        overlap.height > density
                )
            }
            ui.onRoot().performTouchInput { click(rect.center) }
            ui.onNodeWithTag(site.config[SemanticsProperties.TestTag]).assertIsSelected()
        }
        screenshot("native-three-arm-roles.png", expectMap = true)
        ui.onNodeWithTag("action-pass").performClick()
        ui.onNodeWithTag("confirm-action").performClick()
        ui.waitUntil(45_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty() &&
                JSONObject(disk.getString("local", null)!!).getJSONArray("moves").length() == 2
        }
        assertEquals(before.camera, map().camera)
    }
}
