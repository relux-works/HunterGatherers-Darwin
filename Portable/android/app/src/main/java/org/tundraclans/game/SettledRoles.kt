package org.tundraclans.game

import kotlin.math.*

internal const val SETTLED_RADIUS = .15f

/** A point or authored box, optionally expanded by a radius for a procedural symbol. */
internal data class MapMark(
    val center: Anchor,
    val radius: Float,
    val halfWidth: Float = 0f,
    val halfHeight: Float = 0f,
) {
    fun rotated(turns: Int): MapMark =
        if (turns.mod(2) == 0) copy(center = center.rotated(turns))
        else copy(center = center.rotated(turns), halfWidth = halfHeight, halfHeight = halfWidth)

    fun clearance(point: Anchor): Float {
        val dx = abs(point.x - center.x) - halfWidth
        val dy = abs(point.y - center.y) - halfHeight
        return hypot(max(dx, 0f), max(dy, 0f)) + min(max(dx, dy), 0f) - radius
    }
}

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
    fun inside(p: Anchor) = Anchor(p.x.coerceIn(inset, 1 - inset), p.y.coerceIn(inset, 1 - inset))
    fun clearance(p: Anchor) =
        (marks.minOfOrNull { it.clearance(p) } ?: 1f) - SETTLED_RADIUS - .006f
    var best = inside(origin)
    var room = clearance(best)
    var length = hypot(best.x - origin.x, best.y - origin.y)
    if (room >= 0) return SettledRole(origin, best, leaderStart(origin, best, marks))
    fun consider(candidate: Anchor) {
        val p = inside(candidate)
        val gap = clearance(p)
        val move = hypot(p.x - origin.x, p.y - origin.y)
        if (
            (gap >= 0 && (room < 0 || move < length - .001f)) || (gap < 0 && room < 0 && gap > room)
        ) {
            best = p
            room = gap
            length = move
        }
    }
    for (delta in displacements) consider(Anchor(origin.x + delta.x, origin.y + delta.y))
    // Broad illustrated animals and bonus symbols can occupy all of the nearby sites.
    if (room < 0) {
        val span = (1 - 2 * inset) / 12
        for (row in 0..12) for (column in 0..12) consider(
            Anchor(inset + column * span, inset + row * span)
        )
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
        if (mark.halfWidth > 0f || mark.halfHeight > 0f) {
            var enter = 0f
            var exit = length
            fun clip(offset: Float, direction: Float, extent: Float): Boolean {
                if (abs(direction) < .000001f) return abs(offset) <= extent
                val a = (-extent - offset) / direction
                val b = (extent - offset) / direction
                enter = max(enter, min(a, b))
                exit = min(exit, max(a, b))
                return enter <= exit
            }
            val padding = mark.radius + .008f
            if (
                clip(origin.x - mark.center.x, dx, mark.halfWidth + padding) &&
                    clip(origin.y - mark.center.y, dy, mark.halfHeight + padding)
            )
                start = max(start, exit)
            continue
        }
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
