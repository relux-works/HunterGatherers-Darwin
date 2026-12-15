package org.tundraclans.game

import android.app.Application
import android.graphics.Bitmap
import android.util.LruCache
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlinx.coroutines.asCoroutineDispatcher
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
class AtelierCacheTest {
    // Use 81 distinct accepted board paintings and the real native 24 MiB LRU. A small
    // high-density zoom around the detail boundary must reuse the whole visible working set.
    @Test
    fun crowdedTableHasNoIdleDecodeOrEvictionAtTheDetailBoundary() = runBlocking {
        val app: Application = ApplicationProvider.getApplicationContext()
        val art = TileArt(app.assets)
        val worker = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
        val engine =
            RulesRuntime(worker, art::installDefinitions) { p ->
                app.assets.open(p).bufferedReader().use { it.readText() }
            }
        try {
            var game =
                engine.create(
                    "local",
                    TUNDRA,
                    NEW_DECK,
                    listOf("Cedar", "Ember"),
                    "native-81-atelier",
                )
            while (game.board.size < 81 && !game.finished) game =
                engine.move(
                    "local",
                    if (game.phase == "place")
                        game.placements.minBy { abs(it.cell.x) + abs(it.cell.y) }.move()
                    else game.actions.single { it.role == "pass" }.move(),
                )
            assertEquals(81, game.board.size)
            val ids = game.board.map { it.id }.distinct()
            assertEquals(81, ids.size)
            val land = art.cachedDefinitions(NEW_DECK)!!
            val field = TileArt::class.java.getDeclaredField("cache").apply { isAccessible = true }
            @Suppress("UNCHECKED_CAST") val cache = field.get(art) as LruCache<Sprite, Bitmap>
            val result = mutableListOf<String>()
            for (skin in listOf("tundra", "aurora")) {
                val oldPuts = cache.putCount()
                val keys = ids.map { Sprite(NEW_DECK, skin, it, spriteSize(216f, skin, ids.size)) }
                assertTrue(keys.all { it.side == 216 })
                for (key in keys) art.sprite(key, land.getValue(key.id))
                val ready = cache.putCount()
                val evictions = cache.evictionCount()
                val references = keys.map { art.cached(it)!! }
                repeat(6) { pass ->
                    val px = if (pass % 2 == 0) 217f else 216f
                    val side = spriteSize(px, skin, ids.size)
                    for ((i, id) in ids.withIndex()) {
                        val k = Sprite(NEW_DECK, skin, id, side)
                        val shown = art.cached(k) ?: art.sprite(k, land.getValue(id))
                        assertSame(references[i], shown)
                    }
                }
                assertEquals(81, ready - oldPuts)
                assertEquals(ready, cache.putCount())
                assertEquals(evictions, cache.evictionCount())
                assertTrue(cache.size() <= cache.maxSize())
                assertEquals(432, spriteSize(217f, skin, 1))
                result +=
                    "$skin visible=${keys.size} tier=${keys.first().side} warmRasters=${ready-oldPuts} idleRasters=${cache.putCount()-ready} idleEvictions=${cache.evictionCount()-evictions} bytes=${cache.size()} limit=${cache.maxSize()}"
            }
            val out = File("build/reports/atelier/cache.txt")
            out.parentFile!!.mkdirs()
            out.writeText(result.joinToString("\n") + "\n")
        } finally {
            engine.close()
            worker.close()
        }
    }
}
