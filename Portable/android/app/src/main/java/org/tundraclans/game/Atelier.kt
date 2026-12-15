package org.tundraclans.game

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Rect
import com.caverock.androidsvg.SVG
import com.caverock.androidsvg.SVGParseException
import java.io.IOException
import java.io.InputStream
import org.json.JSONObject

private val playableArtFeatures = setOf("FOREST", "RIVER_SEGMENT", "GRASSLAND")

internal enum class AtelierSeries(
    val key: String,
    val en: String,
    val ru: String,
    val cold: Boolean = false,
) {
    Summer("summer", "Amber Valley", "Янтарная долина"),
    Ochre("ochre", "Red Ochre", "Красная охра"),
    Snow("snow", "First Snow", "Первый снег", true),
    Aurora("aurora", "Polar Night", "Полярная ночь", true);

    fun title(words: Words) = words(en, ru)

    fun token(role: String, seat: Int): String? =
        if (role in roles && seat in colors.indices) "tokens/$key-$role-${colors[seat]}.svg"
        else null

    companion object {
        private val byKey = entries.associateBy { it.key }
        val roles = listOf("hunter", "gatherer", "fisher", "hut")
        val colors = listOf("yellow", "red", "green", "blue", "violet")

        fun named(key: String?) = byKey[key]
    }
}

internal data class AtelierSite(val type: String, val center: Anchor, val side: Float) {
    // BoardCanvas draws the SVG in the inner 98.4% of the square.
    fun onTile() = Anchor(.008f + .984f * center.x, .008f + .984f * center.y)
}

internal data class AtelierObject(val path: String, val pixels: Int)

internal const val CAMP_FRAME = "overlays/winter-camp.svg"

internal const val OVERVIEW_CELL = 48
internal const val SHEET_WIDTH = 10 * OVERVIEW_CELL

// Bound a damaged optional resource before allocating its pixel storage.
internal fun readAtelierOverview(source: () -> InputStream): Bitmap? =
    try {
        val dimensions = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        source().use { BitmapFactory.decodeStream(it, null, dimensions) }
        if (dimensions.outWidth == SHEET_WIDTH && dimensions.outHeight == SHEET_WIDTH)
            source().use { BitmapFactory.decodeStream(it) }
        else null
    } catch (_: IOException) {
        null
    }

internal fun tokenPixels(side: Float) =
    when {
        side <= 48f -> 48
        side <= 96f -> 96
        else -> 160
    }

internal class AtelierAnchors(private val document: JSONObject) {
    // The four shared 480px overview paintings use the same sorted 97 original tile IDs.
    // Index the artist's catalog, independently of the selected game or its next draws.
    val overviewCells: Map<String, Rect> =
        document
            .keys()
            .asSequence()
            .sorted()
            .toList()
            .takeIf { it.size == 97 }
            ?.mapIndexed { i, id ->
                val x = i % 10 * OVERVIEW_CELL
                val y = i / 10 * OVERVIEW_CELL
                id to Rect(x, y, x + OVERVIEW_CELL, y + OVERVIEW_CELL)
            }
            ?.toMap()
            .orEmpty()

    fun tile(deck: String, id: String, features: List<Feature>): Map<Int, AtelierSite> {
        if (deck != NEW_DECK) return emptyMap()
        val rows = document.optJSONObject(id)?.optJSONArray("features") ?: return emptyMap()
        val expected = features.filter { it.type in playableArtFeatures }.associateBy { it.id }
        if (rows.length() != expected.size) return emptyMap()
        val sites = mutableMapOf<Int, AtelierSite>()
        for (i in 0 until rows.length()) {
            val row = rows.optJSONObject(i) ?: return emptyMap()
            val connection = row.opt("connection_id") as? Int ?: return emptyMap()
            val feature = expected[connection] ?: return emptyMap()
            if (connection in sites || row.optString("type") != feature.type) return emptyMap()
            val x = (row.opt("x") as? Number)?.toFloat() ?: return emptyMap()
            val y = (row.opt("y") as? Number)?.toFloat() ?: return emptyMap()
            val size = (row.opt("size") as? Number)?.toFloat() ?: return emptyMap()
            val extent = size * 0.5f
            val available = extent..(1f - extent)
            if (size !in 0.2f..0.34f || x !in available || y !in available) return emptyMap()
            sites[connection] = AtelierSite(feature.type, Anchor(x, y), size)
        }
        return sites
    }
}

internal fun atelierPositions(
    series: AtelierSeries,
    lands: Map<String, Land>,
    missing: Set<Pair<String, String>>,
): PaintedAnchors = buildMap {
    for (land in lands.values) if (
        land.atelierSites.isNotEmpty() &&
            series.key in land.clues &&
            (series.key to land.id) !in missing
    )
        put(land.id, land.atelierSites.mapValues { it.value.onTile() })
}

// These standalone sources specify both a viewBox and fixed intrinsic dimensions. Set the
// rendered document dimensions explicitly or a smaller Android canvas will crop the drawing.
internal fun renderAtelier(pixels: Int, source: () -> InputStream): Bitmap? =
    try {
        source().use { input ->
            val svg = SVG.getFromInputStream(input)
            val box = svg.documentViewBox
            if (box == null || box.width() <= 0f || box.height() <= 0f) null
            else {
                svg.documentWidth = pixels.toFloat()
                svg.documentHeight = pixels.toFloat()
                Bitmap.createBitmap(pixels, pixels, Bitmap.Config.ARGB_8888).also {
                    svg.renderToCanvas(Canvas(it))
                }
            }
        }
    } catch (_: IOException) {
        null
    } catch (_: SVGParseException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    }
