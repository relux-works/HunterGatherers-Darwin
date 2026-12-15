package org.tundraclans.game

import android.graphics.Bitmap
import android.graphics.Canvas as AndroidCanvas
import android.graphics.Color
import androidx.activity.compose.setContent
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import com.caverock.androidsvg.SVG
import java.io.File
import kotlin.math.*
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "en-rUS-w384dp-h768dp-port-mdpi")
class ArchivedClueTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    // Isolate actual authored gameplay-object instances and their original vector paths.
    // These two Woodcut sources place the instances directly in an untransformed group.
    private fun mask(tile: String, kind: String): Bitmap {
        val art =
            ui.activity.assets.open("classic/living-ink/$tile.svg").bufferedReader().use {
                it.readText()
            }
        val defs =
            Regex("""<defs\b[^>]*>.*?</defs>""", RegexOption.DOT_MATCHES_ALL).find(art)!!.value
        val objectGroup =
            Regex("""<g id="$kind-\d+"[^>]*>\s*<use\b[^>]*/>\s*</g>""").find(art)!!.value
        val source =
            """<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="400" height="400" viewBox="0 0 400 400">$defs$objectGroup</svg>"""
        return Bitmap.createBitmap(400, 400, Bitmap.Config.ARGB_8888).also {
            SVG.getFromString(source).renderToCanvas(AndroidCanvas(it))
        }
    }

    private fun exercise(seed: Int, cell: Cell, id: String) {
        val model = ui.runOnIdle { ViewModelProvider(ui.activity)[TableModel::class.java] }
        val record =
            JSONObject(
                    """{"format":1,"version":1,"mode":"hg-classic","catalog":"06388854","deck":"new-horizons","players":["Cedar","Ember"],"moves":[]}"""
                )
                .put("seed", seed)
        ui.runOnUiThread {
            model.updatePrefs(model.prefs.copy(skin = "woodcut", tilt = false, atmosphere = false))
            model.imported(record.toString())
        }
        ui.onNodeWithTag("confirm-import").performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty()
        }
        var draw by mutableStateOf(true)
        ui.runOnUiThread {
            ui.activity.setContent {
                val g = model.local!!
                val display =
                    if (draw) g
                    else
                        g.copy(actions = emptyList(), board = g.board.map { it.copy(piece = null) })
                CampTheme("en") { TableScreen(model, display, null) {} }
            }
        }
        val board = ui.onNodeWithTag("native-board")
        fun viewport() = board.fetchSemanticsNode().config[MapViewportGeometry]
        fun settle() {
            ui.mainClock.advanceTimeBy(600)
            ui.waitForIdle()
            ui.waitUntil(20_000) { board.fetchSemanticsNode().config[MapArtworkReady] }
        }
        settle()
        assertEquals(id, model.local!!.hand)
        val before = viewport()
        board.performTouchInput { click(before.rect(cell).center - before.origin) }
        ui.onNodeWithTag("preview-right").performClick()
        ui.onNodeWithTag("place").assertIsEnabled().performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty()
        }
        settle()
        val out = File("build/reports/archived-clues").apply { mkdirs() }
        val samples = listOf("fish", "deer").associateWith { mask(id, it) }
        val results = mutableListOf<String>()
        var totalHidden = 0
        fun compare(stage: String, shown: Bitmap, projection: BoardViewport) {
            ui.runOnUiThread { draw = false }
            ui.waitForIdle()
            val plain = board.captureToImage().asAndroidBitmap()
            val ref = viewport()
            val rect = projection.rect(cell)
            val bare = ref.rect(cell)
            assertEquals(projection, ref)
            val tile = model.local!!.board.single { it.cell == cell }
            assertEquals(id, tile.id)
            assertEquals(1, tile.rotation)
            for ((name, m) in samples) {
                val touched = hashSetOf<Pair<Int, Int>>()
                var hidden = 0
                for (y in 0 until 400) for (x in 0 until 400) {
                    val p = m.getPixel(x, y)
                    if (
                        Color.alpha(p) < 235 ||
                            maxOf(Color.red(p), Color.green(p), Color.blue(p)) > 220
                    )
                        continue
                    val a =
                        Anchor(.008f + .984f * (x + .5f) / 400, .008f + .984f * (y + .5f) / 400)
                            .rotated(tile.rotation)
                    fun xy(r: androidx.compose.ui.geometry.Rect, map: BoardViewport) =
                        Pair(
                            (r.left - map.origin.x + r.width * a.x).toInt(),
                            (r.top - map.origin.y + r.height * a.y).toInt(),
                        )
                    val (ix, iy) = xy(rect, projection)
                    val (px, py) = xy(bare, ref)
                    if (!touched.add(ix to iy)) continue
                    val v = shown.getPixel(ix, iy)
                    val b = plain.getPixel(px, py)
                    if (
                        maxOf(
                            abs(Color.red(v) - Color.red(b)),
                            abs(Color.green(v) - Color.green(b)),
                            abs(Color.blue(v) - Color.blue(b)),
                        ) > 30
                    )
                        hidden++
                }
                assertTrue(
                    "Raw authored object did not yield an independent sample",
                    touched.size >= 15,
                )
                totalHidden += hidden
                results.add(
                    "$seed $stage $name $hidden/${touched.size} width=${rect.width} plain=${bare.width}"
                )
            }
            File(out, "$seed-$stage.png").outputStream().use {
                shown.compress(Bitmap.CompressFormat.PNG, 100, it)
            }
            ui.runOnUiThread { draw = true }
            ui.waitForIdle()
        }
        val fisher = ui.onNodeWithTag("map-role-fisher:0")
        fisher.assertExists().performTouchInput { down(center) }
        val pressed = board.captureToImage().asAndroidBitmap()
        val chosenView = viewport()
        fisher.performTouchInput { up() }
        fisher.assertIsSelected()
        compare("pressed", pressed, chosenView)
        val current = fisher.fetchSemanticsNode().boundsInRoot.center
        ui.onRoot().performTouchInput { click(current) }
        fisher.assertIsSelected()
        ui.onNodeWithTag("confirm-action").assertIsEnabled().performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty() &&
                model.local!!.record.getJSONArray("moves").length() == 2
        }
        settle()
        compare("settled", board.captureToImage().asAndroidBitmap(), viewport())
        File(out, "$seed.txt").writeText(results.joinToString("\n") + "\n")
        assertEquals(results.joinToString("\n"), 0, totalHidden)
        val stored = model.local!!
        val tile = stored.board.single { it.cell == cell }
        assertEquals(1, tile.rotation)
        assertEquals("fisher", tile.piece!!.role)
        assertEquals(0, tile.piece!!.connection)
        assertEquals(
            "fisher:0",
            stored.record.getJSONArray("moves").getJSONObject(1).getString("id"),
        )
    }

    // With real native placement and accepted records, pressed and settled ink must match a
    // same-camera rendering with only the visual overlays suppressed. The mask is independent
    // of the protection resource; duplicate raw samples projected into one pixel count once.
    @Test fun straightRiver() = exercise(8, Cell(0, 1), "REG_RIVER_STRAIGHT_NS_FOREST_W_E_DEER_02")

    @Test
    @Config(qualifiers = "en-rUS-w320dp-h640dp-port-mdpi")
    fun curvedRiver() = exercise(150, Cell(1, 0), "REG_RIVER_CURVE_NW_DEER_FISH_01")

    // Each published plate protects its own real ink when a legal land or river connection
    // receives a permanent piece. Check the same coordinate transforms used by the board.
    @Test
    fun allSettledSites() {
        val art = TileArt(ui.activity.assets)
        val failures = mutableListOf<String>()
        var checks = 0
        for (deck in listOf(NEW_DECK, OLD_DECK)) {
            val lands = kotlinx.coroutines.runBlocking { art.definitions(deck) }
            val families =
                if (deck == NEW_DECK) listOf("tundra", "living-ink", "scout-marks")
                else listOf(FIRST_LIGHT)
            for (land in lands.values) for (skin in families) {
                val painted =
                    if (skin == FIRST_LIGHT) mapOf(land.id to land.firstLight) else emptyMap()
                val marks = land.visualMarks(skin, painted)
                for (feature in land.features) {
                    val original =
                        painted.locate(land.id, feature.id, feature.anchor) ?: feature.anchor
                    val placed = settledRole(original, marks)
                    assertEquals(original, placed.origin)
                    for (q in 0..3) {
                        checks++
                        val gap =
                            marks.minOfOrNull { it.rotated(q).clearance(placed.center.rotated(q)) }
                                ?: 1f
                        if (gap + .001f < SETTLED_RADIUS)
                            failures += "$skin ${land.id} ${feature.id} $q $gap"
                    }
                }
            }
        }
        val dir = File("build/reports/archived-clues").apply { mkdirs() }
        File(dir, "sweep.txt")
            .writeText(
                "checked=$checks collisions=${failures.size}\n" + failures.joinToString("\n")
            )
        assertTrue("Actual authored clue still covered: " + failures.take(5), failures.isEmpty())
    }
}
