package org.tundraclans.game

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import androidx.activity.compose.setContent
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.ViewModelStoreOwner
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.*
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.runBlocking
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
@Config(sdk = [35], qualifiers = "en-rUS-w384dp-h768dp-port-200dpi")
class ColdHandTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    // Keep only the real artwork worker busy. Rules, input, layout and drawing run normally.
    // The test must play the first tile and reveal a different, truthful hand before any of
    // the selected illustrations can decode, then show the actual requested painting.
    @Test fun firstPlayableHandDragDraftAndNextHandMatchTheirRealTile() = exerciseHeldArtwork(false)

    // Repeat the same real gestures while the active season's sheet is ready but its full SVGs
    // are held. Changing to an archival skin must immediately stop using the seasonal pixels.
    @Test
    fun readySeasonCoversHandDragDraftAndNextHandWhileIllustrationsLoad() =
        exerciseHeldArtwork(true)

    private fun exerciseHeldArtwork(withOverview: Boolean) {
        val app = ui.activity.application
        val executor = Executors.newSingleThreadExecutor()
        val release = CountDownLatch(1)
        val worker = executor.asCoroutineDispatcher()
        val art = TileArt(app.assets, worker)
        if (withOverview) runBlocking { assertNotNull(art.overview(AtelierSeries.Aurora)) }
        executor.submit { check(release.await(90, TimeUnit.SECONDS)) }
        val references = TileArt(app.assets)
        val owner =
            object : ViewModelStoreOwner {
                override val viewModelStore = ViewModelStore()
            }
        val model = ui.runOnIdle {
            val factory =
                object : ViewModelProvider.Factory {
                    @Suppress("UNCHECKED_CAST")
                    override fun <T : ViewModel> create(modelClass: Class<T>): T =
                        TableModel(app, art) as T
                }
            ViewModelProvider(owner, factory)[TableModel::class.java]
        }
        fun node(tag: String) = ui.onNodeWithTag(tag)
        val board = node("native-board")
        val hand = node("hand-tile")
        fun map() = board.fetchSemanticsNode().config[MapViewportGeometry]
        fun expectedPreview(id: String, skin: String): Bitmap {
            val defs = art.cachedDefinitions(NEW_DECK)!!
            if (withOverview && skin == "aurora") {
                val sheet =
                    app.assets.open("atelier-previews/aurora.webp").use {
                        android.graphics.BitmapFactory.decodeStream(it)
                    }
                val i = defs.keys.sorted().indexOf(id)
                return Bitmap.createBitmap(sheet, i % 10 * 48, i / 10 * 48, 48, 48)
            }
            return runBlocking {
                references.sprite(Sprite(NEW_DECK, TRAIL_MAP, id, 80), defs.getValue(id))
            }
        }
        fun shown(id: String, rotation: Int, final: Boolean): Bitmap {
            val actual = hand.captureToImage().asAndroidBitmap()
            val g = model.local!!
            assertEquals(id, g.hand)
            val def = art.cachedDefinitions(g.deck)!!.getValue(id)
            val skin = skinFor(g, model.prefs)
            val px = spriteSize(actual.width.toFloat(), skin)
            val expected =
                if (final) runBlocking { references.sprite(Sprite(g.deck, skin, id, px), def) }
                else expectedPreview(id, skin)
            val image = Bitmap.createBitmap(actual.width, actual.height, Bitmap.Config.ARGB_8888)
            Canvas(image).apply {
                rotate(90f * rotation, width / 2f, height / 2f)
                drawBitmap(
                    expected,
                    null,
                    RectF(0f, 0f, width.toFloat(), height.toFloat()),
                    Paint(Paint.FILTER_BITMAP_FLAG),
                )
            }
            var difference = 0L
            var count = 0
            val colors = mutableSetOf<Int>()
            for (y in 6 until actual.height - 6) for (x in 6 until actual.width - 6) {
                val a = actual.getPixel(x, y)
                val b = image.getPixel(x, y)
                colors += a
                difference +=
                    abs(Color.red(a) - Color.red(b)) +
                        abs(Color.green(a) - Color.green(b)) +
                        abs(Color.blue(a) - Color.blue(b))
                count++
            }
            assertTrue(
                "The playable hand was a flat background (colors=${colors.size})",
                colors.size > 8,
            )
            assertTrue(
                "Wrong tile, orientation, or artwork: mean RGB error ${difference.toDouble()/(3*count)}",
                difference < 3L * count * 4,
            )
            return actual
        }
        fun evidence(name: String) {
            val file =
                File(
                    "build/reports/cold-hand",
                    (if (withOverview) "overview-" else "") + "$name.png",
                )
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
        try {
            val record =
                JSONObject(
                    """{"format":1,"version":1,"catalog":"06388854","deck":"new-horizons","mode":"hg-classic","seed":7,"players":["QA atelier first","QA atelier second"],"moves":[]}"""
                )
            ui.runOnUiThread {
                model.updatePrefs(
                    model.prefs.copy(
                        classicSeries = AtelierSeries.Aurora,
                        tilt = false,
                        atmosphere = false,
                    )
                )
                ui.activity.setContent {
                    CampTheme("en") { model.local?.let { TableScreen(model, it, null) {} } }
                }
                model.imported(record.toString())
                model.acceptImport()
            }
            ui.waitUntil(20_000) {
                ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty()
            }
            val first = "REG_RIVER_CURVE_NW_FOREST_ES_MENHIR_DEER_01"
            shown(first, 0, false)
            val initialPrefs = model.prefs
            for (legacy in listOf("woodcut", "living-ink", "scout-marks", TRAIL_MAP)) {
                ui.runOnUiThread {
                    model.updatePrefs(initialPrefs.copy(skin = legacy, classicSeries = null))
                }
                shown(first, 0, false)
            }
            // The old Aurora sheet must not leak into another season while its worker is held.
            ui.runOnUiThread {
                model.updatePrefs(initialPrefs.copy(classicSeries = AtelierSeries.Snow))
            }
            shown(first, 0, false)
            ui.runOnUiThread { model.updatePrefs(initialPrefs) }
            node("rotate").performClick()
            shown(first, 1, false)
            val original = map()
            val cell = Cell(0, -1)
            val at = original.rect(cell).center
            val from = hand.fetchSemanticsNode().boundsInWindow.center
            val beforeDrag = ui.onRoot().captureToImage().asAndroidBitmap()
            val diagram = expectedPreview(first, "aurora")
            ui.onRoot().performTouchInput {
                down(from)
                for (i in 1..7) moveTo(from + (at - from) * (i / 7f), delayMillis = 16)
            }
            val floating = ui.onRoot().captureToImage().asAndroidBitmap()
            val side = original.camera.unit.coerceIn(84f * 1.25f, 126f * 1.25f)
            val ghostLeft = (at.x - side * .5f).roundToInt()
            val ghostTop = (at.y - side * 1.12f).roundToInt()
            val mix = beforeDrag.copy(Bitmap.Config.ARGB_8888, true)
            Canvas(mix).apply {
                translate(ghostLeft.toFloat(), ghostTop.toFloat())
                rotate(90f, side.roundToInt() * .5f, side.roundToInt() * .5f)
                drawBitmap(
                    diagram,
                    null,
                    RectF(0f, 0f, side.roundToInt().toFloat(), side.roundToInt().toFloat()),
                    Paint(Paint.FILTER_BITMAP_FLAG).apply { alpha = 219 },
                )
            }
            fun rgb(a: Int, b: Int) =
                abs(Color.red(a) - Color.red(b)) +
                    abs(Color.green(a) - Color.green(b)) +
                    abs(Color.blue(a) - Color.blue(b))
            var ghostError = 0L
            var ghostSamples = 0
            for (y in (ghostTop + side * .18f).toInt()..(ghostTop + side * .47f).toInt()) for (x in
                (ghostLeft + side * .15f).toInt()..(ghostLeft + side * .85f).toInt()) {
                ghostError += rgb(floating.getPixel(x, y), mix.getPixel(x, y))
                ghostSamples++
            }
            assertTrue(
                "Dragged tile must show the rotated current hand: mean RGB error " +
                    ghostError / (3f * ghostSamples),
                ghostError < 3L * ghostSamples * 7,
            )
            ui.onRoot().performTouchInput { up() }
            node("place").assertIsNotEnabled()
            assertEquals(0, model.local!!.record.getJSONArray("moves").length())
            val draft = board.captureToImage().asAndroidBitmap()
            val rect = map().rect(cell).translate(-map().origin)
            val predicted = Bitmap.createBitmap(draft.width, draft.height, Bitmap.Config.ARGB_8888)
            Canvas(predicted).apply {
                rotate(90f, rect.center.x, rect.center.y)
                drawBitmap(
                    diagram,
                    null,
                    RectF(
                        rect.left + .008f * rect.width,
                        rect.top + .008f * rect.height,
                        rect.right - .008f * rect.width,
                        rect.bottom - .008f * rect.height,
                    ),
                    Paint(Paint.FILTER_BITMAP_FLAG),
                )
            }
            var stagedError = 0L
            var stagedSamples = 0
            for (y in
                (rect.top + rect.height * .12f).toInt()..(rect.bottom - rect.height * .12f)
                        .toInt()) for (x in
                (rect.left + rect.width * .12f).toInt()..(rect.right - rect.width * .12f).toInt()) {
                stagedError += rgb(draft.getPixel(x, y), predicted.getPixel(x, y))
                stagedSamples++
            }
            assertTrue(
                "Staged tile must show the same rotated terrain: mean RGB error " +
                    stagedError / (3f * stagedSamples),
                stagedError < 3L * stagedSamples * 5,
            )
            node("preview-right").performClick()
            node("place").assertIsEnabled().performClick()
            ui.waitUntil(20_000) {
                ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty()
            }
            node("preview-sites").performClick()
            node("action-fisher:0").performClick()
            node("confirm-action").assertIsEnabled().performClick()
            ui.waitUntil(20_000) {
                ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty() &&
                    model.local!!.record.getJSONArray("moves").length() == 2
            }
            val next = "REG_FOREST_W_E_DEER_01"
            shown(next, 0, false)
            evidence("next-hand-before-decode")
            assertEquals(1, model.local!!.current)
            assertEquals(79, model.local!!.remaining)
            val width = hand.fetchSemanticsNode().boundsInRoot.width
            val finalSprite = Sprite(NEW_DECK, "aurora", next, spriteSize(width, "aurora"))
            assertNull(art.cached(finalSprite))
            release.countDown()
            ui.waitUntil(20_000) { hand.fetchSemanticsNode().config[HandArtworkReady] }
            assertNotNull(art.cached(finalSprite))
            ui.waitForIdle()
            shown(next, 0, true)
            evidence("next-hand-illustrated")
            assertEquals(2, model.local!!.record.getJSONArray("moves").length())
        } finally {
            release.countDown()
            ui.runOnUiThread {
                ui.activity.setContent {}
                owner.viewModelStore.clear()
            }
            worker.close()
        }
    }

    // Both genuine editions use only their own prepared definitions, even if a stale caller
    // supplies another tile. The same small preview is reused; it never becomes a painted skin.
    @Test
    fun smallDiagramsRespectDeckAndTileIdentity() = runBlocking {
        val art = TileArt(ui.activity.assets)
        val source = TileArt(ui.activity.assets)
        val modern = art.definitions(NEW_DECK)
        val old = art.definitions(OLD_DECK)
        val wrong = modern.getValue("REG_FOREST_W_E_DEER_01")
        for ((deck, lands) in listOf(NEW_DECK to modern, OLD_DECK to old)) {
            for ((id, land) in lands) {
                val diagram = art.immediateDiagram(deck, id, wrong)!!
                assertSame(diagram, art.immediateDiagram(deck, id, null))
                val expected = source.sprite(Sprite(deck, TRAIL_MAP, id, 80), land)
                assertTrue("Wrong logical tile", diagram.sameAs(expected))
                assertNull(art.cached(Sprite(deck, "aurora", id, 80)))
            }
        }
        assertNull(art.immediateDiagram(NEW_DECK, "no-such-tile", wrong))
        assertNull(art.immediateDiagram(NEW_DECK, "no-such-tile", wrong.copy(id = "no-such-tile")))
    }
}
