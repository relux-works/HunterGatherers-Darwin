package org.tundraclans.game

import org.json.JSONArray
import org.json.JSONObject

internal class PaintedClues(document: JSONObject) {
    private val families =
        buildMap<String, Map<String, List<MapMark>>> {
            if (document.opt("version") != 1) return@buildMap
            val source = document.optJSONObject("families") ?: return@buildMap
            for (family in
                listOf("north", "ink", "scout", "dawn") + AtelierSeries.entries.map { it.key }) {
                val tiles = source.optJSONObject(family) ?: continue
                put(
                    family,
                    buildMap {
                        for (id in tiles.keys()) {
                            val rows = tiles.optJSONArray(id) ?: continue
                            val marks =
                                (0 until rows.length()).mapNotNull { box(rows.optJSONArray(it)) }
                            if (marks.size == rows.length()) put(id, marks)
                        }
                    },
                )
            }
        }

    fun tile(deck: String, id: String): Map<String, List<MapMark>> = buildMap {
        for ((key, entries) in families) if ((deck == OLD_DECK) == (key == "dawn"))
            entries[id]?.let { put(key, it) }
    }

    private fun box(row: JSONArray?): MapMark? {
        if (row == null || row.length() != 4) return null
        val v =
            (0 until 4).map { (row.opt(it) as? Int)?.takeIf { n -> n in 0..256 } ?: return null }
        if (v[0] >= v[2] || v[1] >= v[3]) return null
        // The native canvas draws the painting inside [0.008, 0.992] of its tile.
        val halfUnit = .984f / 512f
        return MapMark(
            Anchor(.008f + (v[0] + v[2]) * halfUnit, .008f + (v[1] + v[3]) * halfUnit),
            0f,
            (v[2] - v[0]) * halfUnit,
            (v[3] - v[1]) * halfUnit,
        )
    }
}

internal fun Land.visualMarks(skin: String, painted: PaintedAnchors): List<MapMark> {
    val family =
        when (skin) {
            "tundra" -> "north"
            "woodcut",
            "living-ink" -> "ink"
            "scout-marks" -> "scout"
            FIRST_LIGHT -> if (painted[id].isNullOrEmpty()) null else "dawn"
            else -> AtelierSeries.named(skin)?.key?.takeIf { !painted[id].isNullOrEmpty() }
        }
    return family?.let(clues::get) ?: printedMarks(this, painted)
}
