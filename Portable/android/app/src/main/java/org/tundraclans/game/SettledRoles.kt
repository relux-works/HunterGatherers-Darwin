package org.tundraclans.game

import kotlin.math.*

internal const val SETTLED_RADIUS = .15f

internal data class MapMark(val center: Anchor, val radius: Float)

internal data class SettledRole(val origin: Anchor, val center: Anchor, val leadStart: Anchor)

/**
 * Unrotated printed detail. Several animals on one feature share the horizontal spread used by the
 * northern artist; First Light supplies its own feature centers.
 */
internal fun printedMarks(land: Land, painted: PaintedAnchors): List<MapMark> = buildList {
    for (f in land.features) {
        val at = painted.locate(land.id, f.id, f.anchor) ?: f.anchor
        val marks = buildList {
            repeat(f.animals.size) { add(.09f) }
            if (f.stone) add(.075f)
            if (f.mushrooms > 0) add(.07f)
            if (f.fish > 0) add(if (f.fish > 1) .10f else .075f)
        }
        for ((i, r) in marks.withIndex()) add(
            MapMark(
                Anchor(
                    (at.x + (i - (marks.size - 1) * .5f) * .11f).coerceIn(.08f, .89f),
                    (at.y + .02f).coerceIn(.10f, .89f),
                ),
                r,
            )
        )
    }
}

private val displacements =
    listOf(.11f, .17f, .23f, .29f, .35f).flatMap { distance ->
        (0 until 16).map { i ->
            val angle = -PI / 2 + PI * i / 8
            Anchor((cos(angle) * distance).toFloat(), (sin(angle) * distance).toFloat())
        }
    }

/**
 * Closest collision-free badge center in its own tile. If every safe option is occupied, prefer
 * greatest clearance. Neither the piece's anchor nor its feature ID changes; the short visible
 * leader points back to it.
 */
internal fun settledRole(origin: Anchor, marks: List<MapMark>): SettledRole {
    val inset = SETTLED_RADIUS + .015f
    fun inside(point: Anchor) =
        Anchor(point.x.coerceIn(inset, 1 - inset), point.y.coerceIn(inset, 1 - inset))
    fun distance(a: Anchor, b: Anchor) = hypot(a.x - b.x, a.y - b.y)
    fun clearance(p: Anchor) =
        marks.minOfOrNull { distance(p, it.center) - it.radius - SETTLED_RADIUS } ?: 1f
    var best = inside(origin)
    var safety = clearance(best)
    var length = distance(best, origin)
    if (safety < 0)
        for (delta in displacements) {
            val p = inside(Anchor(origin.x + delta.x, origin.y + delta.y))
            val gap = clearance(p)
            val move = distance(p, origin)
            if (
                (gap >= 0 && (safety < 0 || move < length - .001f)) ||
                    (gap < 0 && safety < 0 && gap > safety)
            ) {
                best = p
                safety = gap
                length = move
            }
        }
    return SettledRole(origin, best, leaderStart(origin, best, marks))
}

internal fun leaderStart(origin: Anchor, center: Anchor, marks: List<MapMark>): Anchor {
    val length = hypot(center.x - origin.x, center.y - origin.y)
    if (length < .001f) return origin
    val dx = (center.x - origin.x) / length
    val dy = (center.y - origin.y) / length
    // Clip the line to the outer edge of any artwork it would traverse.
    var start = 0f
    for (mark in marks) {
        val x = mark.center.x - origin.x
        val y = mark.center.y - origin.y
        val along = x * dx + y * dy
        val q = x * x + y * y - along * along
        val radius = mark.radius + .006f
        if (q < radius * radius && along < length) {
            val end = along + sqrt((radius * radius - q).coerceAtLeast(0f))
            if (end > 0) start = max(start, min(end, length))
        }
    }
    return Anchor(origin.x + start * dx, origin.y + start * dy)
}
