package org.tundraclans.game

import android.graphics.Bitmap
import android.graphics.Canvas as AndroidCanvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import androidx.activity.compose.setContent
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.toArgb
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
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h820dp-port-mdpi")
class AtelierPlayTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    private fun node(tag: String) = ui.onNodeWithTag(tag)

    private fun capture(name: String) {
        val file = File("build/reports/atelier", "$name.png")
        file.parentFile!!.mkdirs()
        file.outputStream().use {
            assertTrue(
                ui.onRoot()
                    .captureToImage()
                    .asAndroidBitmap()
                    .compress(Bitmap.CompressFormat.PNG, 100, it)
            )
        }
    }

    private fun openGame(seed: Int = 7, mode: String = CLASSIC, moves: String = "[]"): TableModel {
        val model = ui.runOnIdle { ViewModelProvider(ui.activity)[TableModel::class.java] }
        val doc =
            JSONObject(
                    """{"format":1,"version":1,"catalog":"06388854","deck":"new-horizons","players":["Cedar","Ember"]}"""
                )
                .put("seed", seed)
                .put("mode", mode)
                .put("moves", org.json.JSONArray(moves))
        ui.runOnUiThread { model.imported(doc.toString()) }
        node("confirm-import").performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("native-board").fetchSemanticsNodes().isNotEmpty() && !model.busy
        }
        return model
    }

    private fun ready() {
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("native-board")
                .fetchSemanticsNodes()
                .singleOrNull()
                ?.config
                ?.get(MapArtworkReady) == true
        }
        ui.waitForIdle()
    }

    private fun inSettings() {
        node("table-menu").performClick()
        node("settings").performScrollTo().performClick()
    }

    // A real native settings change switches the playing table, survives recreation and leaves
    // the legacy choices, the other mode and every accepted move intact.
    @Test
    fun galleryAppliesPerModeAndPreservesSavedTable() {
        val model = openGame()
        val snapshot = model.local!!.record.toString()
        assertEquals("woodcut", skinFor(model.local!!, model.prefs))
        inSettings()
        node("atelier-gallery").performScrollTo().performClick()
        node("atelier-summer").assertExists()
        ui.waitUntil(20_000) {
            AtelierSeries.entries.all {
                ui.onAllNodesWithTag("atelier-preview-${it.key}", useUnmergedTree = true)
                    .fetchSemanticsNodes()
                    .isNotEmpty()
            }
        }
        capture("gallery-phone")
        node("atelier-snow").performScrollTo().performClick().assertIsSelected()
        assertEquals(AtelierSeries.Snow, model.prefs.classicSeries)
        assertNull(model.prefs.tundraSeries)
        node("close-sheet").performClick()
        node("close-sheet").performClick()
        ready()
        capture("snow-first-turn")
        assertEquals(snapshot, model.local!!.record.toString())
        node("table-menu").performClick()
        node("guide").performScrollTo().performClick()
        ui.onNodeWithText("Snow leopard").performScrollTo().assertIsDisplayed()
        node("close-sheet").performClick()
        val prefs =
            ui.activity.getSharedPreferences(
                "native-table-v1",
                android.content.Context.MODE_PRIVATE,
            )
        assertEquals("snow", prefs.getString("classicSeries", null))
        assertEquals(snapshot, prefs.getString("local", null))
        assertEquals("snow", skinFor(model.local!!, model.prefs))
        assertEquals("tundra", skinFor(model.local!!.copy(mode = TUNDRA), model.prefs))
        assertEquals(FIRST_LIGHT, skinFor(model.local!!.copy(deck = OLD_DECK), model.prefs))
        inSettings()
        node("skin-living-ink").performScrollTo().performClick().assertIsSelected()
        assertNull(model.prefs.classicSeries)
        assertEquals("living-ink", skinFor(model.local!!, model.prefs))
        assertEquals(snapshot, model.local!!.record.toString())
    }

    // Compare the real settled layer to the source token, composited upright at the README's
    // independently specified 0.435/0.275 center and 0.315 side. The opposite orientation
    // and a different seat color are deliberately wrong controls.
    @Test
    @Config(qualifiers = "en-rUS-w850dp-h620dp-land-mdpi")
    fun acceptedFisherUsesAuthoredSizeConnectionClanAndUprightOrientation() {
        val moves =
            """[{"type":"place","x":0,"y":-1,"rotation":2},{"type":"action","id":"fisher:0"}]"""
        val model = openGame(moves = moves)
        val g = model.local!!
        val tile = g.latest
        assertEquals("REG_RIVER_CURVE_NW_FOREST_ES_MENHIR_DEER_01", tile.id)
        assertEquals(0, tile.piece!!.connection)
        var show by mutableStateOf(true)
        ui.runOnUiThread {
            model.updatePrefs(model.prefs.copy(classicSeries = AtelierSeries.Aurora, tilt = false))
            ui.activity.setContent {
                val shown =
                    if (show) g
                    else
                        g.copy(
                            board =
                                g.board.map {
                                    if (it.cell == tile.cell) it.copy(piece = null) else it
                                }
                        )
                CampTheme("en") { TableScreen(model, shown, null) {} }
            }
        }
        repeat(2) { node("zoom-in").performClick() }
        ready()
        val board = node("native-board")
        fun viewport() = board.fetchSemanticsNode().config[MapViewportGeometry]
        val map = viewport()
        val actual = board.captureToImage().asAndroidBitmap()
        capture("aurora-settled-tablet")
        ui.runOnUiThread { show = false }
        ready()
        assertEquals(map, viewport())
        val base = board.captureToImage().asAndroidBitmap()
        val r = map.rect(tile.cell)
        val x = r.left - map.origin.x + r.width * (.008f + .984f * (1 - .435f))
        val y = r.top - map.origin.y + r.height * (.008f + .984f * (1 - .275f))
        val side = r.width * .984f * .315f
        val rect = RectF(x - side / 2, y - side / 2, x + side / 2, y + side / 2)
        fun expected(seat: Int, turns: Int): Bitmap {
            val resolution = tokenPixels(max(map.camera.unit * .34f, 36f))
            val token = Bitmap.createBitmap(resolution, resolution, Bitmap.Config.ARGB_8888)
            val raster = AndroidCanvas(token).apply { scale(resolution / 100f, resolution / 100f) }
            ui.activity.assets.open("atelier/" + AtelierSeries.Aurora.token("fisher", seat)!!).use {
                SVG.getFromInputStream(it).renderToCanvas(raster)
            }
            val b = base.copy(Bitmap.Config.ARGB_8888, true)
            AndroidCanvas(b).apply {
                rotate(90f * turns, x, y)
                drawBitmap(
                    token,
                    null,
                    rect,
                    Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG),
                )
            }
            return b
        }
        fun difference(other: Bitmap): Long {
            var total = 0L
            for (py in
                max(0, rect.top.toInt() - 2)..min(
                        base.height - 1,
                        ceil(rect.bottom).toInt() + 2,
                    )) for (px in
                max(0, rect.left.toInt() - 2)..min(base.width - 1, ceil(rect.right).toInt() + 2)) {
                val a = actual.getPixel(px, py)
                val b = other.getPixel(px, py)
                total +=
                    abs(Color.red(a) - Color.red(b)) +
                        abs(Color.green(a) - Color.green(b)) +
                        abs(Color.blue(a) - Color.blue(b))
            }
            return total
        }
        val upright = difference(expected(0, 0))
        val flipped = difference(expected(0, 2))
        val wrongClan = difference(expected(1, 0))
        val absent = difference(base)
        val out = File("build/reports/atelier/token-match.txt")
        out.writeText("source=$upright rotated=$flipped otherClan=$wrongClan absent=$absent\n")
        assertTrue(
            "Actual source did not match upright token: " + out.readText(),
            upright * 3 < min(flipped, min(wrongClan, absent)),
        )
        assertEquals(2, g.record.getJSONArray("moves").length())
    }

    // Camp choices can be independently set in Russian on a narrow phone. A newly constructed
    // real model loads both preferences from disk; switching one off leaves the other intact.
    @Test
    @Config(qualifiers = "ru-rRU-w320dp-h569dp-port-mdpi")
    fun campKeepsBothCollectionsAcrossColdModelRecreation() {
        val model = ui.runOnIdle { ViewModelProvider(ui.activity)[TableModel::class.java] }
        node("settings").performClick()
        node("lang-ru").performScrollTo().performClick()
        node("atelier-gallery").performScrollTo().performClick()
        node("atelier-mode-$TUNDRA").assertIsSelected()
        node("atelier-aurora").performScrollTo().performClick().assertIsSelected()
        node("atelier-mode-$CLASSIC").performClick()
        node("atelier-ochre").performScrollTo().performClick().assertIsSelected()
        ui.onNodeWithText("Красная охра").assertExists()
        val owner =
            object : androidx.lifecycle.ViewModelStoreOwner {
                override val viewModelStore = androidx.lifecycle.ViewModelStore()
            }
        ui.runOnIdle {
            val app = ui.activity.application
            try {
                val cold =
                    ViewModelProvider(owner, ViewModelProvider.AndroidViewModelFactory(app))[
                        TableModel::class.java]
                assertEquals(AtelierSeries.Aurora, cold.prefs.tundraSeries)
                assertEquals(AtelierSeries.Ochre, cold.prefs.classicSeries)
            } finally {
                owner.viewModelStore.clear()
            }
        }
        capture("gallery-ru-narrow")
        node("atelier-original").performScrollTo().performClick()
        assertNull(model.prefs.classicSeries)
        assertEquals(AtelierSeries.Aurora, model.prefs.tundraSeries)
        node("close-sheet").assertIsDisplayed().performClick()
        node("close-sheet").assertIsDisplayed().performClick()
    }

    // A real first hut marks a Tundra camp. Compare the marked and unmarked board at the same
    // camera against the independent owner frame. Only the two cold series use that frame.
    @Test
    fun onlyMarkedColdCampsUseTheWinterOverlay() {
        val model =
            openGame(
                mode = TUNDRA,
                moves =
                    """[{"type":"place","x":0,"y":-1,"rotation":2},{"type":"action","id":"hut:0"}]""",
            )
        val accepted = model.local!!
        val camp = accepted.latest
        assertTrue(camp.camp)
        var show by mutableStateOf(true)
        ui.runOnUiThread {
            ui.activity.setContent {
                val display =
                    if (show) accepted
                    else accepted.copy(board = accepted.board.map { it.copy(camp = false) })
                CampTheme("en") { TableScreen(model, display, null) {} }
            }
        }
        val board = node("native-board")
        for (series in AtelierSeries.entries) {
            ui.runOnUiThread {
                show = true
                model.updatePrefs(model.prefs.copy(tundraSeries = series, tilt = false))
            }
            ready()
            val map = board.fetchSemanticsNode().config[MapViewportGeometry]
            val tile = map.rect(camp.cell)
            val observed = board.captureToImage().asAndroidBitmap()
            if (series == AtelierSeries.Snow) capture("snow-winter-camp")
            ui.runOnUiThread { show = false }
            ready()
            assertEquals(map, board.fetchSemanticsNode().config[MapViewportGeometry])
            val plain = board.captureToImage().asAndroidBitmap()
            val expected = plain.copy(Bitmap.Config.ARGB_8888, true)
            val srcSide = spriteSize(map.camera.unit, series.key, 2)
            val original = Bitmap.createBitmap(srcSide, srcSide, Bitmap.Config.ARGB_8888)
            ui.activity.assets.open("atelier/" + CAMP_FRAME).use {
                SVG.getFromInputStream(it)
                    .renderToCanvas(
                        AndroidCanvas(original).apply { scale(srcSide / 400f, srcSide / 400f) }
                    )
            }
            val l = tile.left - map.origin.x
            val t = tile.top - map.origin.y
            val a = tile.width
            AndroidCanvas(expected)
                .drawBitmap(
                    original,
                    null,
                    RectF(l + .008f * a, t + .008f * a, l + .992f * a, t + .992f * a),
                    Paint(Paint.FILTER_BITMAP_FLAG),
                )
            val warm = plain.copy(Bitmap.Config.ARGB_8888, true)
            AndroidCanvas(warm)
                .drawRect(
                    l + .03f * a,
                    t + .03f * a,
                    l + .97f * a,
                    t + .97f * a,
                    Paint(Paint.ANTI_ALIAS_FLAG).apply {
                        style = Paint.Style.STROKE
                        strokeWidth = .045f * a
                        color = Ember.toArgb()
                    },
                )
            var coldError = 0L
            var warmError = 0L
            var difference = 0L
            fun rgb(a: Int, b: Int) =
                abs(Color.red(a) - Color.red(b)) +
                    abs(Color.green(a) - Color.green(b)) +
                    abs(Color.blue(a) - Color.blue(b))
            for (y in max(0, t.toInt()) until min(plain.height, (t + a).toInt())) for (x in
                max(0, l.toInt()) until min(plain.width, (l + a).toInt())) {
                val left = (x - l) / a
                val top = (y - t) / a
                if (min(min(left, 1 - left), min(top, 1 - top)) > .08f) continue
                val cold = expected.getPixel(x, y)
                val ordinary = warm.getPixel(x, y)
                val distinct = rgb(cold, ordinary)
                if (distinct < 30) continue
                difference += distinct
                coldError += rgb(cold, observed.getPixel(x, y))
                warmError += rgb(ordinary, observed.getPixel(x, y))
            }
            val log = File("build/reports/atelier/camp-" + series.key + ".txt")
            log.parentFile!!.mkdirs()
            log.writeText("cold=$coldError ordinary=$warmError different=$difference\n")
            assertTrue(difference > 1000)
            if (series.cold)
                assertTrue(
                    "Cold camp did not use authored frame: $series " + log.readText(),
                    coldError * 3 < warmError,
                )
            else
                assertTrue(
                    "Warm camp did not use ordinary indicator: $series " + log.readText(),
                    warmError * 3 < coldError,
                )
        }
        assertEquals(2, model.local!!.record.getJSONArray("moves").length())
    }
}
