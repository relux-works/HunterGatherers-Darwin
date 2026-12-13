package org.tundraclans.game

import android.graphics.Bitmap
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.unit.dp
import org.json.JSONObject

internal const val FIRST_LIGHT = "first-light"
internal const val TRAIL_MAP = "trail-map"

internal typealias PaintedAnchors = Map<String, Map<Int, Anchor>>

internal fun earlySkin(value: String?): String = if (value == TRAIL_MAP) TRAIL_MAP else FIRST_LIGHT

/**
 * Unrotated artwork positions only. The original catalogs, legal choices, role IDs, occupancy,
 * saved records and network messages always stay canonical.
 */
internal fun readPaintedAnchors(doc: JSONObject, imageNames: Set<String>): PaintedAnchors {
    if (doc.optInt("version") != 1) return emptyMap()
    val tiles = doc.optJSONObject("tiles") ?: return emptyMap()
    return buildMap {
        for (id in tiles.keys()) {
            if ("$id.png" !in imageNames) continue
            val entries = tiles.optJSONObject(id) ?: continue
            val positions = mutableMapOf<Int, Anchor>()
            for (key in entries.keys()) {
                val connection = key.toIntOrNull() ?: continue
                val point = entries.optJSONObject(key) ?: continue
                val x = (point.opt("x") as? Number)?.toDouble() ?: continue
                val y = (point.opt("y") as? Number)?.toDouble() ?: continue
                if (connection >= 0 && x in 0.0..1.0 && y in 0.0..1.0)
                    positions[connection] = Anchor(x.toFloat(), y.toFloat())
            }
            if (positions.size == entries.length() && positions.isNotEmpty()) put(id, positions)
        }
    }
}

internal fun PaintedAnchors.locate(id: String, connection: Int?, canonical: Anchor?): Anchor? =
    connection?.let { this[id]?.get(it) } ?: canonical

/** Both selector swatches show the same genuine starting tile. */
@Composable
internal fun EarlyArtworkSample(art: TileArt, skin: String) {
    val picture by
        produceState<Bitmap?>(null, art, skin) {
            val definition = art.definitions(OLD_DECK)["START_01"] ?: return@produceState
            value = art.sprite(Sprite(OLD_DECK, skin, definition.id, 80), definition)
        }
    picture?.let { Image(it.asImageBitmap(), null, Modifier.size(36.dp)) }
}
