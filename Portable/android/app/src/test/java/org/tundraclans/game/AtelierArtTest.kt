package org.tundraclans.game

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import androidx.test.core.app.ApplicationProvider
import com.caverock.androidsvg.SVG
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35])
class AtelierArtTest {
    private val app: android.app.Application
        get() = ApplicationProvider.getApplicationContext()

    private fun pixels(bitmap: Bitmap) =
        IntArray(bitmap.width * bitmap.height).also {
            bitmap.getPixels(it, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
        }

    // Decode every owner plate and all supplied tokens with the actual shipping SVG pipeline.
    // The independently stripped <use> control must change real pixels in each native START tile.
    @Test
    fun allOwnerVectorsAndReferencedShapesRender() = runBlocking {
        val art = TileArt(app.assets)
        val lands = art.definitions(NEW_DECK)
        assertEquals(97, lands.size)
        assertEquals(386, lands.values.sumOf { it.atelierSites.size })
        val cold = art.definitions(OLD_DECK)
        assertTrue(cold.values.all { it.atelierSites.isEmpty() })
        val sample =
            lands.getValue("REG_RIVER_CURVE_NW_FOREST_ES_MENHIR_DEER_01").atelierSites.getValue(0)
        assertEquals(AtelierSite("RIVER_SEGMENT", Anchor(.435f, .275f), .315f), sample)
        val starts = mutableSetOf<Int>()
        for (series in AtelierSeries.entries) {
            assertEquals(
                lands.keys.map { "$it.svg" }.toSet(),
                app.assets.list("atelier/${series.key}")!!.toSet(),
            )
            for (land in lands.values) {
                val sprite = art.sprite(Sprite(NEW_DECK, series.key, land.id, 96), land)
                assertEquals(96, sprite.width)
                assertEquals(255, Color.alpha(sprite.getPixel(48, 48)))
                assertNotNull(land.clues[series.key])
            }
            val key = Sprite(NEW_DECK, series.key, "START_01", 144)
            val original =
                app.assets.open("atelier/${series.key}/START_01.svg").bufferedReader().use {
                    it.readText()
                }
            val removed = Bitmap.createBitmap(400, 400, Bitmap.Config.ARGB_8888)
            val stripped = original.replace(Regex("""<use\b[^>]*/>"""), "")
            assertNotEquals(original, stripped)
            SVG.getFromString(stripped).renderToCanvas(Canvas(removed))
            val installed = pixels(art.sprite(key, lands.getValue("START_01")))
            val intrinsic = Bitmap.createBitmap(400, 400, Bitmap.Config.ARGB_8888)
            SVG.getFromString(original).renderToCanvas(Canvas(intrinsic))
            val complete = pixels(Bitmap.createScaledBitmap(intrinsic, 144, 144, true))
            val colorError =
                complete.indices
                    .sumOf { i ->
                        kotlin.math.abs(Color.red(complete[i]) - Color.red(installed[i])) +
                            kotlin.math.abs(Color.green(complete[i]) - Color.green(installed[i])) +
                            kotlin.math.abs(Color.blue(complete[i]) - Color.blue(installed[i]))
                    }
                    .toDouble() / (complete.size * 3)
            assertTrue(
                "The complete ${series.key} painting must fit its viewport; mean channel error=$colorError",
                colorError < 10,
            )
            val without = pixels(Bitmap.createScaledBitmap(removed, 144, 144, true))
            assertTrue(
                "Actual SVG references made no visible contribution",
                installed.indices.count { installed[it] != without[it] } > 100,
            )
            starts += installed.contentHashCode()
            for (role in AtelierSeries.roles) {
                val hashes = mutableSetOf<Int>()
                for (seat in 0..4) {
                    val token = art.loadObject(AtelierObject(series.token(role, seat)!!, 96))!!
                    val pix = pixels(token)
                    assertTrue(pix.count { Color.alpha(it) > 200 } > 24)
                    assertTrue(pix.count { Color.alpha(it) == 0 } > 400)
                    hashes += pix.contentHashCode()
                }
                assertEquals(5, hashes.size)
            }
        }
        assertEquals(4, starts.size)
        assertTrue(art.unavailableAtelier.value.isEmpty())
        // These supplied layers are rendered in the game. The 21 optional UI originals are
        // distributed intact; the native interface retains its platform controls and colors.
        assertEquals(21, app.assets.list("atelier/ui")!!.size)
        val folders = listOf("wildlife", "marks", "overlays")
        for (folder in folders) for (file in app.assets.list("atelier/$folder")!!) {
            val obj = AtelierObject("$folder/$file", 96)
            assertNotNull(art.loadObject(obj))
            assertTrue(
                "No sufficiently opaque samples in $folder/$file",
                pixels(art.objectImage(obj)!!).any { Color.alpha(it) > 200 },
            )
        }
        assertNull(AtelierSeries.Ochre.token("pass", 0))
        assertNull(AtelierSeries.Snow.token("hut", 5))
    }

    // Bad or absent feature metadata never turns the wrong connection into an authored site.
    // A missing object, or an unpaintable tile, falls back without altering the game's record.
    @Test
    fun invalidAnchorsAndMissingObjectsFallBack() = runBlocking {
        val art = TileArt(app.assets)
        val land = art.definitions(NEW_DECK).getValue("START_01")
        val doc =
            JSONObject(
                app.assets.open("atelier/anchors.json").bufferedReader().use { it.readText() }
            )
        val rows = doc.getJSONObject(land.id).getJSONArray("features")
        val first = rows.getJSONObject(0)
        first.put("connection_id", rows.getJSONObject(1).getInt("connection_id"))
        assertTrue(AtelierAnchors(doc).tile(NEW_DECK, land.id, land.features).isEmpty())
        first.put("connection_id", 0).put("size", 1.3)
        assertTrue(AtelierAnchors(doc).tile(NEW_DECK, land.id, land.features).isEmpty())
        for (invalid in
            listOf(
                "<garbage>",
                "<svg xmlns='http://www.w3.org/2000/svg' width='1' height='1'/>",
            )) assertNull(renderAtelier(48) { invalid.byteInputStream() })
        val absent = AtelierObject("tokens/absent.svg", 64)
        assertNull(art.loadObject(absent))
        assertTrue(art.objectReady(absent))
        val fixture = land.copy(id = "absent-painting")
        val fallback = art.sprite(Sprite(NEW_DECK, "aurora", fixture.id, 160), fixture)
        val diagram = art.sprite(Sprite(NEW_DECK, TRAIL_MAP, fixture.id, 160), fixture)
        assertArrayEquals(pixels(diagram), pixels(fallback))
        assertTrue(("aurora" to fixture.id) in art.unavailableAtelier.value)
        assertTrue(
            atelierPositions(
                    AtelierSeries.Aurora,
                    mapOf(fixture.id to fixture),
                    art.unavailableAtelier.value,
                )
                .isEmpty()
        )
        assertFalse(("summer" to fixture.id) in art.unavailableAtelier.value)
        val noRegions = land.copy(clues = emptyMap())
        val separate = TileArt(app.assets)
        val safe = separate.sprite(Sprite(NEW_DECK, "ochre", land.id, 96), noRegions)
        assertArrayEquals(
            pixels(separate.sprite(Sprite(NEW_DECK, TRAIL_MAP, land.id, 96), land)),
            pixels(safe),
        )
        assertTrue(
            atelierPositions(AtelierSeries.Ochre, mapOf(land.id to noRegions), emptySet()).isEmpty()
        )
    }
}
