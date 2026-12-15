package org.tundraclans.game

import android.content.res.AssetManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.util.LruCache
import androidx.core.graphics.PathParser
import com.caverock.androidsvg.SVG
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.*
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject

internal data class Feature(
    val id: Int,
    val type: String,
    val slots: List<String>,
    val anchor: Anchor,
    val animals: List<String>,
    val fish: Int,
    val mushrooms: Int,
    val stone: Boolean,
)

internal data class Land(
    val id: String,
    val edges: List<String>,
    val features: List<Feature>,
    val lake: Boolean,
    val special: String,
    val firstLight: Map<Int, Anchor> = emptyMap(),
    val clues: Map<String, List<MapMark>> = emptyMap(),
    val atelierSites: Map<Int, AtelierSite> = emptyMap(),
)

internal data class Sprite(val deck: String, val skin: String, val id: String, val side: Int)

private const val CACHE_BYTES = 24 * 1024 * 1024
private const val OVERVIEW = 96
private const val NORTHERN_THUMBNAIL = 144
private const val DETAIL = 432

/**
 * Requested side is in physical display pixels. At crowded tablet/desktop zooms all visible sprites
 * must fit the shared LRU, including the hand.
 */
internal fun northernSide(pixels: Float, visibleCount: Int = 1): Int =
    when {
        pixels <= OVERVIEW -> OVERVIEW
        pixels <= NORTHERN_THUMBNAIL -> NORTHERN_THUMBNAIL
        pixels <= DETAIL / 2 || visibleCount > CACHE_BYTES / (4 * DETAIL * DETAIL) - 2 -> DETAIL / 2
        else -> DETAIL
    }

internal fun northernPainting(
    id: String,
    side: Int,
    open: (String) -> java.io.InputStream,
): Bitmap {
    val detail =
        try {
            open("northern/$id.png").use {
                BitmapFactory.decodeStream(
                    it,
                    null,
                    BitmapFactory.Options().apply {
                        inSampleSize =
                            when {
                                side <= OVERVIEW -> 4
                                side <= DETAIL / 2 -> 2
                                else -> 1
                            }
                    },
                )
            }
        } catch (_: IOException) {
            null
        }
    if (detail != null) {
        if (side > NORTHERN_THUMBNAIL || detail.width <= side) return detail
        // The small overview and enlarged role view should keep the same
        // silhouettes. Only this sampled intermediate is owned here.
        return Bitmap.createScaledBitmap(detail, side, side, true).also { detail.recycle() }
    }
    return open("native-tiles/$id.png").use { requireNotNull(BitmapFactory.decodeStream(it)) }
}

internal fun trailAnchor(slots: List<String>): Anchor {
    // Older decks omit many visual anchors. The archive joins each feature
    // through the mean center of its actual edge lanes, including whole sides.
    val points = slots.flatMap { key ->
        val side = "NESW".indexOf(key.substringBefore('_'))
        val lanes =
            when (key.substringAfter('_', "")) {
                "LEFT" -> 0..0
                "RIGHT" -> 2..2
                "CENTER",
                "RIVER" -> 1..1
                else -> 0..2
            }
        if (key == "CENTER" || side < 0) emptyList()
        else
            lanes.map {
                val t = (it + .5f) / 3
                when (side) {
                    0 -> Anchor(t, .075f)
                    1 -> Anchor(.925f, t)
                    2 -> Anchor(1f - t, .925f)
                    else -> Anchor(.075f, 1f - t)
                }
            }
    }
    return if (points.isEmpty()) Anchor(.5f, .5f)
    else
        Anchor(
            points.sumOf { it.x.toDouble() }.toFloat() / points.size,
            points.sumOf { it.y.toDouble() }.toFloat() / points.size,
        )
}

/**
 * Source definitions supply all art geometry. Earlier decks with different topology deliberately
 * use their own diagram instead of guessing artwork IDs.
 */
internal class TileArt(
    private val assets: AssetManager,
    private val rasterWorker: CoroutineDispatcher = Dispatchers.Default,
) {
    private fun document(name: String): JSONObject? =
        try {
            assets.open(name).bufferedReader().use { JSONObject(it.readText()) }
        } catch (_: IOException) {
            null
        } catch (_: org.json.JSONException) {
            null
        }

    private val atelierAnchors by lazy { document("atelier/anchors.json")?.let(::AtelierAnchors) }
    private val atelierClues by lazy { document("data/atelier-clues.json")?.let(::PaintedClues) }
    private val missingAtelier = MutableStateFlow<Set<Pair<String, String>>>(emptySet())
    val unavailableAtelier = missingAtelier.asStateFlow()
    private val absentObjects = ConcurrentHashMap.newKeySet<String>()
    private val objects =
        object : LruCache<AtelierObject, Bitmap>(4 * 1024 * 1024) {
            override fun sizeOf(key: AtelierObject, value: Bitmap) = value.allocationByteCount
        }

    fun objectImage(key: AtelierObject): Bitmap? = objects.get(key)

    fun objectReady(key: AtelierObject) = objectImage(key) != null || key.path in absentObjects

    suspend fun loadObject(key: AtelierObject): Bitmap? =
        withContext(rasterWorker) {
            if (key.path in absentObjects) return@withContext null
            objectImage(key)
                ?: readAtelier(key.path, key.pixels)?.also { objects.put(key, it) }
                ?: run {
                    absentObjects.add(key.path)
                    null
                }
        }

    private val clueAtlas: PaintedClues? by lazy {
        try {
            assets.open("data/painted-clues.json").bufferedReader().use {
                PaintedClues(JSONObject(it.readText()))
            }
        } catch (_: IOException) {
            null
        } catch (_: org.json.JSONException) {
            null
        }
    }
    private val missingPaintings = MutableStateFlow<Set<String>>(emptySet())
    val unavailableFirstLight = missingPaintings.asStateFlow()
    private val paintedPositions: PaintedAnchors by lazy {
        try {
            val files = assets.list("classic/first-light").orEmpty().toSet()
            val doc =
                assets.open("data/first-light-anchors.json").bufferedReader().use {
                    JSONObject(it.readText())
                }
            readPaintedAnchors(doc, files)
        } catch (_: IOException) {
            emptyMap()
        } catch (_: org.json.JSONException) {
            emptyMap()
        }
    }
    private val cache =
        object : LruCache<Sprite, Bitmap>(CACHE_BYTES) {
            override fun sizeOf(key: Sprite, value: Bitmap) = value.allocationByteCount
        }
    private val catalog = ConcurrentHashMap<String, Map<String, Land>>()
    private val overviewLock = Mutex()
    private val absentOverviews = ConcurrentHashMap.newKeySet<AtelierSeries>()

    // Whole sheets and complete tiles share the same 24 MiB LRU. A displayed cell merely
    // references a source rectangle; no per-tile bitmap is allocated for an overview.
    private fun overviewKey(series: AtelierSeries) =
        Sprite(NEW_DECK, series.key, "@overview", SHEET_WIDTH)

    fun cachedOverview(series: AtelierSeries) = cache.get(overviewKey(series))

    suspend fun overview(series: AtelierSeries): Bitmap? {
        cachedOverview(series)?.let {
            return it
        }
        if (series in absentOverviews) return null
        return withContext(rasterWorker) {
            overviewLock.withLock {
                cachedOverview(series)?.let {
                    return@withLock it
                }
                if (series in absentOverviews) return@withLock null
                val path = "atelier-previews/${series.key}.webp"
                val picture = readAtelierOverview { assets.open(path) }
                if (picture == null) absentOverviews.add(series)
                else cache.put(overviewKey(series), picture)
                picture
            }
        }
    }

    fun drawCurrent(
        canvas: Canvas,
        key: Sprite,
        supplied: Land?,
        destination: RectF,
        paint: Paint,
        previousSize: Bitmap? = null,
    ): Boolean {
        (display(key) ?: previousSize)?.let {
            canvas.drawBitmap(it, null, destination, paint)
            return true
        }
        val land = currentDefinition(key.deck, key.id, supplied) ?: return false
        val series = AtelierSeries.named(key.skin)
        if (
            key.deck == NEW_DECK &&
                series != null &&
                land.atelierSites.isNotEmpty() &&
                series.key in land.clues &&
                (series.key to key.id) !in missingAtelier.value
        ) {
            val sheet = cachedOverview(series)
            val cell = atelierAnchors?.overviewCells?.get(key.id)
            if (sheet != null && cell != null) {
                canvas.drawBitmap(sheet, cell, destination, paint)
                return true
            }
        }
        val diagram = immediateDiagram(key.deck, key.id, land) ?: return false
        canvas.drawBitmap(diagram, null, destination, paint)
        return true
    }

    suspend fun cover() =
        withContext(Dispatchers.IO) {
            assets.open("visuals/valley.webp").use { BitmapFactory.decodeStream(it) }
        }

    fun cachedDefinitions(deck: String): Map<String, Land>? = catalog[deck]

    // The rules worker already has the bundled deck document in hand. Publish the entire
    // immutable geometry map before it can return a playable game; bitmaps remain asynchronous.
    fun installDefinitions(deck: String, document: String) {
        parseDefinitions(deck) { document }
    }

    suspend fun definitions(deck: String): Map<String, Land> =
        catalog[deck]
            ?: withContext(Dispatchers.Default) {
                parseDefinitions(deck) {
                    assets.open(deckFiles.getValue(deck)).bufferedReader().use { it.readText() }
                }
            }

    private fun parseDefinitions(deck: String, source: () -> String): Map<String, Land> =
        synchronized(catalog) {
            catalog.getOrPut(deck) {
                val doc = JSONObject(source())
                doc.list("tiles").associate { t ->
                    val anchors =
                        t.optJSONObject("visual_anchors")?.list("features").orEmpty().associateBy {
                            it.getInt("connection_id")
                        }
                    val features =
                        t.list("connections").map { f ->
                            val id = f.getInt("id")
                            val a = anchors[id]
                            val marks = f.optJSONObject("assets") ?: JSONObject()
                            val slots =
                                f.getJSONArray("connects").let { arr ->
                                    (0 until arr.length()).map(arr::getString)
                                }
                            val animals =
                                marks
                                    .optJSONArray("animals")
                                    ?.let { arr -> (0 until arr.length()).map(arr::getString) }
                                    .orEmpty()
                            val anchor =
                                if (a != null)
                                    Anchor(
                                        a.getDouble("x").toFloat(),
                                        a.getDouble("y").toFloat(),
                                    )
                                else trailAnchor(slots)
                            Feature(
                                id,
                                f.getString("type"),
                                slots,
                                anchor,
                                animals,
                                marks.optInt("fish"),
                                marks.optInt("mushrooms"),
                                marks.optBoolean("menhir"),
                            )
                        }
                    val id = t.getString("id")
                    val edges = t.getJSONObject("edges")
                    id to
                        Land(
                            id,
                            listOf("N", "E", "S", "W").map(edges::getString),
                            features,
                            t.optBoolean("has_lake") || features.any { it.type == "LAKE" },
                            t.optString("special", "NONE"),
                            if (deck == OLD_DECK)
                                paintedPositions[id]
                                    ?.takeIf { map ->
                                        map.keys == features.map { it.id }.toSet()
                                    }
                                    .orEmpty()
                            else emptyMap(),
                            clueAtlas?.tile(deck, id).orEmpty() +
                                (if (deck == NEW_DECK) atelierClues?.tile(deck, id).orEmpty()
                                else emptyMap()),
                            if (deck == NEW_DECK) atelierAnchors?.tile(deck, id, features).orEmpty()
                            else emptyMap(),
                        )
                }
            }
        }

    fun cached(k: Sprite): Bitmap? = cache.get(k)

    // A playable game already has its complete logical catalog. Never take another deck or
    // tile's shape from a stale caller when that authoritative catalog is available.
    fun currentDefinition(deck: String, id: String, supplied: Land?): Land? {
        val known = catalog[deck] ?: return supplied?.takeIf { it.id == id }
        return known[id]
    }

    // Share the smallest normal Trail Map bucket between hand, drag, stage and board. Only
    // cold tiles pay this one bounded, asset-free drawing cost inside the existing LRU.
    fun immediateDiagram(deck: String, id: String, supplied: Land?): Bitmap? {
        val land = currentDefinition(deck, id, supplied) ?: return null
        val key = Sprite(deck, TRAIL_MAP, id, 80)
        return cache.get(key) ?: trailMap(land, key.side).also { cache.put(key, it) }
    }

    /**
     * Keep the same painted tile visible while its higher-resolution bucket loads. Readiness still
     * uses cached() and requires the requested bucket to finish.
     */
    fun display(k: Sprite): Bitmap? {
        cached(k)?.let {
            return it
        }
        if ((k.skin != "tundra" && AtelierSeries.named(k.skin) == null) || k.side <= OVERVIEW)
            return null
        if (k.side > DETAIL / 2)
            cached(k.copy(side = DETAIL / 2))?.let {
                return it
            }
        if (k.side > NORTHERN_THUMBNAIL)
            cached(k.copy(side = NORTHERN_THUMBNAIL))?.let {
                return it
            }
        return cached(k.copy(side = OVERVIEW))
    }

    suspend fun sprite(key: Sprite, land: Land): Bitmap =
        withContext(rasterWorker) {
            cache.get(key)?.let {
                return@withContext it
            }
            val result =
                when (key.skin) {
                    FIRST_LIGHT -> {
                        val painted =
                            if (
                                key.deck == OLD_DECK &&
                                    land.firstLight.isNotEmpty() &&
                                    land.id !in missingPaintings.value
                            ) {
                                try {
                                    assets.open("classic/first-light/${land.id}.png").use { input ->
                                        BitmapFactory.decodeStream(
                                            input,
                                            null,
                                            BitmapFactory.Options().apply {
                                                inSampleSize =
                                                    when {
                                                        key.side <= 96 -> 4
                                                        key.side <= 192 -> 2
                                                        else -> 1
                                                    }
                                            },
                                        )
                                    }
                                } catch (_: IOException) {
                                    null
                                }
                            } else null
                        if (painted == null && land.firstLight.isNotEmpty())
                            missingPaintings.update { it + land.id }
                        painted ?: trailMap(land, key.side)
                    }
                    "living-ink",
                    "scout-marks" -> svg(key.skin, land.id, key.side)
                    "woodcut" ->
                        if (key.side > 384) svg("living-ink", land.id, key.side)
                        else
                            assets.open("classic/woodcut/${land.id}.png").use {
                                requireNotNull(
                                    BitmapFactory.decodeStream(
                                        it,
                                        null,
                                        BitmapFactory.Options().apply {
                                            inSampleSize =
                                                when {
                                                    key.side <= 96 -> 4
                                                    key.side <= 192 -> 2
                                                    else -> 1
                                                }
                                        },
                                    )
                                )
                            }
                    "trail-map" -> trailMap(land, key.side.coerceAtMost(384))
                    "tundra" ->
                        if (key.deck == NEW_DECK) northernPainting(land.id, key.side, assets::open)
                        else trailMap(land, key.side.coerceAtMost(384))
                    else -> {
                        val series =
                            requireNotNull(AtelierSeries.named(key.skin)) { "Unknown tile artwork" }
                        val tile = series.key to land.id
                        val picture =
                            if (
                                key.deck == NEW_DECK &&
                                    land.atelierSites.isNotEmpty() &&
                                    series.key in land.clues &&
                                    tile !in missingAtelier.value
                            )
                                readAtelier("${series.key}/${land.id}.svg", key.side)
                            else null
                        if (picture == null) missingAtelier.update { it + tile }
                        picture ?: trailMap(land, key.side.coerceAtMost(384))
                    }
                }
            cache.put(key, result)
            result
        }

    private fun svg(skin: String, id: String, side: Int): Bitmap {
        val bitmap = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        assets.open("classic/$skin/$id.svg").use { input ->
            SVG.getFromInputStream(input)
                .renderToCanvas(Canvas(bitmap), RectF(0f, 0f, side.toFloat(), side.toFloat()))
        }
        return bitmap
    }

    private fun readAtelier(path: String, side: Int): Bitmap? =
        renderAtelier(side) { assets.open("atelier/$path") }

    private fun trailMap(land: Land, n: Int): Bitmap {
        val result = Bitmap.createBitmap(n, n, Bitmap.Config.ARGB_8888)
        val c = Canvas(result)
        c.scale(n / 96f, n / 96f)
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        fun color(type: String) =
            when (type) {
                "FOREST" -> 0xff539769.toInt()
                "RIVER",
                "RIVER_SEGMENT",
                "RIVER_SYSTEM" -> 0xff5486ae.toInt()
                "LAKE" -> 0xff65acb6.toInt()
                else -> 0xffcfb551.toInt()
            }
        fun edge(side: Int, lane: Int): RectF =
            when (side) {
                0 -> RectF(lane * 32f, 0f, (lane + 1) * 32f, 14.4f)
                1 -> RectF(81.6f, lane * 32f, 96f, (lane + 1) * 32f)
                2 -> RectF((2 - lane) * 32f, 81.6f, (3 - lane) * 32f, 96f)
                else -> RectF(0f, (2 - lane) * 32f, 14.4f, (3 - lane) * 32f)
            }
        c.drawColor(0xffd1d1c5.toInt())
        land.edges.forEachIndexed { side, type ->
            p.color = color(type)
            for (lane in 0..2) c.drawRect(edge(side, lane), p)
        }
        p.color = 0xffe9e9df.toInt()
        c.drawRect(28.8f, 28.8f, 67.2f, 67.2f, p)
        for (f in land.features) {
            val paths =
                f.slots.flatMap { key ->
                    val side = "NESW".indexOf(key.substringBefore('_'))
                    if (key == "CENTER" || side < 0) emptyList()
                    else {
                        val lanes =
                            when (key.substringAfter('_', "")) {
                                "LEFT" -> 0..0
                                "RIGHT" -> 2..2
                                "CENTER",
                                "RIVER" -> 1..1
                                else -> 0..2
                            }
                        lanes.map { edge(side, it) }
                    }
                }
            val x = 96 * f.anchor.x
            val y = 96 * f.anchor.y
            p.color = color(f.type)
            p.alpha = 145
            paths.forEach { c.drawRect(it, p) }
            p.alpha = 255
            p.strokeWidth = 2.2f
            paths.forEach { c.drawLine(it.centerX(), it.centerY(), x, y, p) }
            c.drawCircle(x, y, if (f.type == "LAKE") 5.5f else 3.5f, p)
            drawMarks(c, p, f, x, y)
        }
        p.color = 0xff716f5d.toInt()
        p.style = Paint.Style.STROKE
        p.strokeWidth = 1f
        c.drawRect(.5f, .5f, 95.5f, 95.5f, p)
        return result
    }

    // The silhouettes are the project's own icon set, also used on the web map.
    private val marks =
        mapOf(
                "MAMMOTH" to
                    "M0 5Q-4 0-1-4Q1-8 7-7Q13-7 15-2L17-2 18 2Q18 7 20 5Q20 9 17 8L15 3 14 3 14 8 11 8 11 3 6 4 5 8 2 8 2 4Z",
                "AUROCHS" to
                    "M-2 1Q-1-5 7-4L12-5 15-3 18-6 17-2 19-1 17 2 13 2 12 6 10 6 10 2 4 3 3 7 1 7 1 2Z",
                "DEER" to
                    "M0 1Q1-3 8-2L12-1 14-6 15-8 16-6 18-5 16-3 14 1 11 4 12 8 10 8 8 4 4 4 2 8 0 8 1 3Z M15-7 14-12 15-10 17-13 16-9 19-10 16-7Z",
                "TIGER" to
                    "M0 2Q0-3 6-3L11-2 14-4 17-4 18-3 18 0 14 1 12 3 12 7 10 7 9 3 4 3 2 7 0 7 1 2Q-4 1-4-3Q-7-7-3-6Q-2-4-2-2Z",
                "fish" to "M-5 0Q0-6 6 0Q0 6-5 0Zm0 0-4 4v-8Z",
                "stone" to "M-4 6-3-6 0-9 4-5 5 6Z",
                "fungus" to "M-6 0Q-5-8 0-8Q4-8 6 0H2L3 6H-2L-1 0Z",
            )
            .mapValues { PathParser.createPathFromPathData(it.value) }

    private fun drawMarks(c: Canvas, p: Paint, f: Feature, x: Float, y: Float) {
        val symbols = buildList {
            addAll(f.animals)
            if (f.fish > 0) add("fish")
            if (f.stone) add("stone")
            if (f.mushrooms > 0) add("fungus")
        }
        for ((i, mark) in symbols.withIndex()) {
            val path = marks[mark] ?: continue
            c.save()
            c.translate(
                (x + (i - (symbols.size - 1) / 2f) * 10).coerceIn(7f, 92f),
                y.coerceIn(8f, 91f),
            )
            c.scale(.62f, .62f)
            if (mark in f.animals) c.translate(-7f, 0f)
            p.style = Paint.Style.STROKE
            p.strokeWidth = 2.4f
            p.color = 0xfff0deae.toInt()
            c.drawPath(path, p)
            p.style = Paint.Style.FILL
            p.color = if (mark == "fish") 0xff345e60.toInt() else 0xff514c36.toInt()
            c.drawPath(path, p)
            if (mark == "fish" && f.fish > 1) {
                p.textAlign = Paint.Align.LEFT
                p.textSize = 10f
                p.isFakeBoldText = true
                c.drawText(f.fish.toString(), 6f, 3f, p)
            }
            c.restore()
        }
    }
}
