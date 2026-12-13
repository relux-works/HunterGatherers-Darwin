package org.tundraclans.game

import android.graphics.BitmapFactory
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModelProvider
import java.io.FileNotFoundException
import kotlinx.coroutines.runBlocking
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
class NorthernDetailTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    // Measure real pixels and follow the same painted plate across the
    // thumbnail/high-density boundary. An unavailable or damaged detail
    // stream recovers the archived original at both ends of the scale.
    @Test
    fun physicalTiersAndOptionalRecoveryUseTheActualPaintings() {
        val assets = ui.activity.assets
        val id = "START_01"
        val small = assets.open("native-tiles/$id.png").use { BitmapFactory.decodeStream(it) }
        val large = assets.open("northern/$id.png").use { BitmapFactory.decodeStream(it) }
        assertEquals(144, small.width)
        assertEquals(432, large.width)
        assertFalse(large.sameAs(android.graphics.Bitmap.createScaledBitmap(small, 432, 432, true)))
        assertEquals(96, spriteSize(96f, "tundra"))
        assertEquals(144, spriteSize(96.01f, "tundra"))
        assertEquals(144, spriteSize(144f, "tundra"))
        assertEquals(216, spriteSize(144.01f, "tundra"))
        assertEquals(216, spriteSize(216f, "tundra"))
        assertEquals(432, spriteSize(216.01f, "tundra"))
        assertEquals(160, spriteSize(145f, TRAIL_MAP))
        val requests = mutableListOf<String>()
        val thumbnail =
            northernPainting(id, 144) {
                requests.add(it)
                assets.open(it)
            }
        assertEquals(listOf("northern/$id.png"), requests)
        assertEquals(144, thumbnail.width)
        val sourceHalf =
            assets.open("northern/$id.png").use {
                BitmapFactory.decodeStream(
                    it,
                    null,
                    BitmapFactory.Options().apply { inSampleSize = 2 },
                )
            }
        assertTrue(
            thumbnail.sameAs(
                android.graphics.Bitmap.createScaledBitmap(
                    requireNotNull(sourceHalf),
                    144,
                    144,
                    true,
                )
            )
        )
        assertFalse(small.sameAs(thumbnail))
        assertEquals(96, northernPainting(id, 96, assets::open).width)
        val sampled = northernPainting(id, 216, assets::open)
        assertEquals(216, sampled.width)
        assertTrue(large.sameAs(northernPainting(id, 432, assets::open)))
        for (requested in listOf(96, 432)) for (truncate in listOf(false, true)) {
            requests.clear()
            val recovered =
                northernPainting(id, requested) { path ->
                    requests.add(path)
                    if (!path.startsWith("northern/")) assets.open(path)
                    else if (truncate) assets.open(path).use { it.readNBytes(5).inputStream() }
                    else throw FileNotFoundException(path)
                }
            assertEquals(listOf("northern/$id.png", "native-tiles/$id.png"), requests)
            assertTrue(small.sameAs(recovered))
        }
    }

    // At the maximum catalog population all visible 216px detail sprites and
    // a separately enlarged hand remain resident inside the 24 MiB cache.
    @Test
    fun crowdedViewportKeepsEveryRequestedNorthernTileReady() = runBlocking {
        val art = TileArt(ui.activity.assets)
        val lands = art.definitions(NEW_DECK)
        assertEquals(97, lands.size)
        val side = spriteSize(270f, "tundra", lands.size)
        assertEquals(216, side)
        val keys = lands.values.map { Sprite(NEW_DECK, "tundra", it.id, side) }
        for (key in keys) assertEquals(side, art.sprite(key, lands.getValue(key.id)).width)
        val larger = keys.first().copy(side = 432)
        assertNull(art.cached(larger))
        assertSame(art.cached(keys.first()), art.display(larger))
        art.sprite(larger, lands.getValue(larger.id))
        assertTrue(keys.all { art.cached(it)?.width == side })
        assertEquals(432, art.cached(larger)!!.width)
    }

    // Both editions use the ID START_01; an old-deck request must never pick
    // the northern illustration from the unrelated modern catalog.
    @Test
    fun earlyCatalogCannotBorrowNorthernArtBySharedId() = runBlocking {
        val art = TileArt(ui.activity.assets)
        val early = art.definitions(OLD_DECK).getValue("START_01")
        val request = Sprite(OLD_DECK, "tundra", early.id, 432)
        assertTrue(
            art.sprite(request, early).sameAs(art.sprite(request.copy(skin = TRAIL_MAP), early))
        )
    }

    // Measure both genuine sources on the same host/native Skia run. The
    // test enforces decoded dimensions and memory, not a hardware-specific time.
    @Test
    fun allOverviewSurfacesStaySmall() = runBlocking {
        val assets = ui.activity.assets
        val lands = TileArt(assets).definitions(NEW_DECK)
        val overview = mutableListOf<Long>()
        val archival = mutableListOf<Long>()
        var bytes = 0
        for ((i, id) in lands.keys.sorted().withIndex()) {
            fun measure(newArt: Boolean) {
                val start = System.nanoTime()
                val image =
                    if (newArt) northernPainting(id, 96, assets::open)
                    else assets.open("native-tiles/$id.png").use { BitmapFactory.decodeStream(it) }
                (if (newArt) overview else archival).add(System.nanoTime() - start)
                assertEquals(if (newArt) 96 else 144, image.width)
                if (newArt) bytes += image.allocationByteCount
                image.recycle()
            }
            measure(i % 2 == 0)
            measure(i % 2 != 0)
        }
        assertEquals(97, overview.size)
        assertTrue(bytes <= 97 * 96 * 96 * 4)
        val file = java.io.File("build/reports/northern-detail/overview.txt")
        file.parentFile!!.mkdirs()
        fun summary(values: List<Long>) =
            values.sorted().let {
                "median=${it[it.size/2]/1000}us p95=${it[(it.size-1)*95/100]/1000}us"
            }
        file.writeText(
            "Decoded overview bytes=$bytes across 97 unique tiles\nSampled northern: ${summary(overview)}\nArchived originals: ${summary(archival)}\n"
        )
    }

    // Render a real game with its hand at exactly 144 then 145 device pixels.
    // Zoom the board with the actual on-screen control and wait for every new
    // map bucket to finish; neither interaction changes the authorized record.
    @Test
    fun realHandAndCameraUseRequestedDensityWithoutMoving() {
        val a = ui.activity
        val model = ui.runOnIdle { ViewModelProvider(a)[TableModel::class.java] }
        ui.runOnUiThread { model.start(listOf("Birch", "Stone"), TUNDRA, NEW_DECK) }
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("native-board").fetchSemanticsNodes().isNotEmpty()
        }
        val g = model.local!!
        val saved = g.record.toString()
        val art = TileArt(a.assets)
        val lands = runBlocking { art.definitions(NEW_DECK) }
        var handWidth by mutableIntStateOf(144)
        ui.runOnUiThread {
            a.setContent {
                CampTheme("en") {
                    Column {
                        HandTile(
                            g,
                            model.prefs,
                            lands[g.hand],
                            art,
                            0,
                            Modifier.size(handWidth.dp).testTag("measured-hand"),
                        )
                        BoardCanvas(
                            g,
                            model.prefs,
                            art,
                            lands,
                            null,
                            null,
                            true,
                            null,
                            { _, _, _ -> },
                            0,
                            null,
                            null,
                            null,
                            Modifier.size(295.dp),
                        )
                    }
                }
            }
        }
        val hand = Sprite(NEW_DECK, "tundra", g.hand!!, 144)
        fun waitHand(side: Int) {
            ui.waitUntil(20_000) {
                ui.onNodeWithTag("measured-hand").fetchSemanticsNode()
                art.cached(hand.copy(side = side))?.width == side
            }
        }
        waitHand(144)
        ui.runOnUiThread { handWidth = 145 }
        waitHand(216)
        val board = ui.onNodeWithTag("native-board")
        val zoom = ui.onNodeWithTag("zoom-in")
        var px = board.fetchSemanticsNode().config[MapViewportGeometry].camera.unit
        repeat(12) {
            if (px <= 216f) {
                zoom.performClick()
                px = board.fetchSemanticsNode().config[MapViewportGeometry].camera.unit
            }
        }
        assertTrue("The real viewport must reach the high tier", px > 216)
        ui.waitUntil(20_000) {
            board.fetchSemanticsNode().config[MapArtworkReady] &&
                art.cached(Sprite(NEW_DECK, "tundra", g.latest.id, 432))?.width == 432
        }
        assertEquals(saved, model.local!!.record.toString())
    }
}
