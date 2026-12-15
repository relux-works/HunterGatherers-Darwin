package org.tundraclans.game

import android.app.Application
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.util.LruCache
import androidx.test.core.app.ApplicationProvider
import java.io.ByteArrayOutputStream
import java.io.FileNotFoundException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35])
class AtelierOverviewTest {
    val app: Application
        get() = ApplicationProvider.getApplicationContext()

    // Every native region must be the same row-major authored tile as the packaged overview.
    // A zoom, skin change, stale Land argument or old START_01 cannot introduce another picture.
    @Test
    fun allFamiliesUseExactCellsAndSuppressInvalidSources() = runBlocking {
        val art = TileArt(app.assets)
        val modern = art.definitions(NEW_DECK)
        val old = art.definitions(OLD_DECK)
        val ids = modern.keys.sorted()
        val actual = Bitmap.createBitmap(48, 48, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(actual)
        val box = RectF(0f, 0f, 48f, 48f)
        val paint = Paint(Paint.FILTER_BITMAP_FLAG)
        val oldStart = old.getValue("START_01")
        fun expectedDiagram(deck: String, land: Land): Bitmap {
            val bitmap = Bitmap.createBitmap(48, 48, Bitmap.Config.ARGB_8888)
            Canvas(bitmap).drawBitmap(art.immediateDiagram(deck, land.id, land)!!, null, box, paint)
            return bitmap
        }
        for (series in AtelierSeries.entries) {
            val full =
                app.assets.open("atelier-previews/${series.key}.webp").use {
                    BitmapFactory.decodeStream(it)
                }!!
            assertNotNull(art.overview(series))
            for ((i, id) in ids.withIndex()) {
                val key = Sprite(NEW_DECK, series.key, id, 216)
                assertNull(art.cached(key))
                assertTrue(art.drawCurrent(canvas, key, oldStart, box, paint))
                val expectedPixels = IntArray(48 * 48)
                val renderedPixels = IntArray(48 * 48)
                full.getPixels(expectedPixels, 0, 48, 48 * (i % 10), 48 * (i / 10), 48, 48)
                actual.getPixels(renderedPixels, 0, 48, 0, 0, 48, 48)
                assertArrayEquals("$series $id", expectedPixels, renderedPixels)
            }
            val oldKey = Sprite(OLD_DECK, series.key, oldStart.id, 216)
            assertTrue(art.drawCurrent(canvas, oldKey, modern.getValue(oldStart.id), box, paint))
            assertTrue(actual.sameAs(expectedDiagram(OLD_DECK, oldStart)))
            assertFalse(art.drawCurrent(canvas, oldKey.copy(id = "unknown"), oldStart, box, paint))
        }
        val start = modern.getValue("START_01")
        val failed = Sprite(NEW_DECK, "aurora", start.id, 216)
        art.sprite(failed, start.copy(clues = emptyMap()))
        assertTrue("aurora" to start.id in art.unavailableAtelier.value)
        assertTrue(art.drawCurrent(canvas, failed.copy(side = 144), start, box, paint))
        assertTrue(actual.sameAs(expectedDiagram(NEW_DECK, start)))
        assertTrue(art.drawCurrent(canvas, failed.copy(skin = "ochre"), start, box, paint))
        assertFalse(actual.sameAs(expectedDiagram(NEW_DECK, start)))
        assertNull(readAtelierOverview { throw FileNotFoundException() })
        assertNull(readAtelierOverview { byteArrayOf(1, 2, 3).inputStream() })
        val wrongSize =
            ByteArrayOutputStream()
                .also { actual.compress(Bitmap.CompressFormat.PNG, 100, it) }
                .toByteArray()
        assertNull(readAtelierOverview { wrongSize.inputStream() })
    }

    // The full 97-tile active tier plus one overview costs less than 24 MiB. No per-cell
    // preview raster or image decoding is added to the cache as the visible regions are drawn.
    @Test
    fun fullTableSharesOneAllocationAndRemainsWarm() = runBlocking {
        val art = TileArt(app.assets)
        val lands = art.definitions(NEW_DECK)
        val keys =
            lands.keys.sorted().map {
                Sprite(NEW_DECK, "aurora", it, spriteSize(217f, "aurora", 97))
            }
        val field = TileArt::class.java.getDeclaredField("cache").apply { isAccessible = true }
        @Suppress("UNCHECKED_CAST") val store = field.get(art) as LruCache<Sprite, Bitmap>
        val overview = art.overview(AtelierSeries.Aurora)!!
        assertEquals(480 * 480 * 4, overview.allocationByteCount)
        val canvas = Canvas(Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888))
        val dest = RectF(0f, 0f, 64f, 64f)
        val paint = Paint(Paint.FILTER_BITMAP_FLAG)
        keys.forEach { assertTrue(art.drawCurrent(canvas, it, null, dest, paint)) }
        assertEquals(1, store.putCount())
        keys.forEach { art.sprite(it, lands.getValue(it.id)) }
        for (key in keys) {
            assertNotNull(art.cached(key))
            assertTrue(art.drawCurrent(canvas, key, null, dest, paint))
        }
        assertSame(overview, art.overview(AtelierSeries.Aurora))
        assertEquals(98, store.putCount())
        assertEquals(0, store.evictionCount())
        assertEquals(19024128, store.size())
        assertTrue(store.size() <= store.maxSize())
    }
}
