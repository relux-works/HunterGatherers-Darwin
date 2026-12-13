package org.tundraclans.game

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.semantics.SemanticsPropertyKey
import kotlin.math.*

internal data class RoleTargets(val sites: List<Marker>, val chooser: Set<Cell>)

/**
 * The painted center, TalkBack box and physical tap use the same 48dp square. Never choose a
 * different site from the neighboring tile.
 */
internal fun RoleTargets.hit(
    cell: Cell,
    at: Anchor,
    unit: Float,
    tilt: Float,
    density: Float,
): Marker? {
    if (cell in chooser) return null
    return sites.singleOrNull { m ->
        m.cell == cell &&
            abs(m.point.x - at.x) * unit < 24f * density &&
            abs(m.point.y - at.y) * unit * tilt < 24f * density
    }
}

internal val MapViewportGeometry = SemanticsPropertyKey<BoardViewport>("MapViewportGeometry")

internal enum class CameraCorner {
    LowerLeft,
    LowerRight,
    UpperLeft,
    UpperRight,
}

internal fun boardCameraCorner(
    board: Rect,
    density: Float,
    tile: Rect?,
    toolbar: Rect?,
): CameraCorner? {
    val button = (48f * density).roundToInt().toFloat()
    return cameraCorner(
        board,
        Size(3 * button, button),
        (8f * density).roundToInt().toFloat(),
        tile,
        toolbar,
    )
}

internal fun cameraCorner(
    board: Rect,
    footprint: Size,
    inset: Float,
    tile: Rect?,
    toolbar: Rect?,
): CameraCorner? {
    val x0 = board.left + inset
    val x1 = board.right - inset - footprint.width
    val y0 = board.top + inset
    val y1 = board.bottom - inset - footprint.height
    if (x1 < x0 || y1 < y0) return null
    val corners =
        listOf(
            CameraCorner.LowerLeft to Offset(x0, y1),
            CameraCorner.LowerRight to Offset(x1, y1),
            CameraCorner.UpperLeft to Offset(x0, y0),
            CameraCorner.UpperRight to Offset(x1, y0),
        )
    return corners
        .firstOrNull { (_, point) ->
            val rect = Rect(point, footprint)
            tile?.overlaps(rect) != true && toolbar?.overlaps(rect) != true
        }
        ?.first
}

/**
 * Leave real anchors in place where possible. If two would share a physical touch target, move
 * their badges to distinct slots and keep leaders to the original features. A map too small for
 * 48dp sites uses a single chooser.
 */
internal fun roleTargets(
    markers: List<Marker>,
    unit: Float,
    tilt: Float,
    density: Float,
): RoleTargets {
    val sites = mutableListOf<Marker>()
    val chooser = mutableSetOf<Cell>()
    val width = unit / density
    val height = width * tilt
    val columns = floor(width / 48f).toInt()
    val rows = floor(height / 48f).toInt()
    for ((cell, group) in markers.groupBy { it.cell }) {
        if (columns * rows < group.size || columns < 1 || rows < 1) {
            chooser += cell
            continue
        }
        fun distance(a: Anchor, b: Anchor) = hypot((a.x - b.x) * width, (a.y - b.y) * height)
        val clear = group.all { a ->
            a.origin.x * width >= 24f &&
                (1 - a.origin.x) * width >= 24f &&
                a.origin.y * height >= 24f &&
                (1 - a.origin.y) * height >= 24f &&
                group.none { b ->
                    b !== a &&
                        abs(a.origin.x - b.origin.x) * width < 48f &&
                        abs(a.origin.y - b.origin.y) * height < 48f
                }
        }
        if (clear) {
            sites += group.map { it.copy(point = it.origin) }
            continue
        }
        val slots =
            (0 until rows).flatMap { row ->
                (0 until columns).map { col ->
                    Anchor((col + .5f) / columns, (row + .5f) / rows)
                }
            }
        val open = slots.toMutableList()
        val waiting = group.toMutableList()
        while (waiting.isNotEmpty()) {
            var best = Float.POSITIVE_INFINITY
            var option = waiting.first()
            var point = open.first()
            for (m in waiting) for (a in open) {
                val d = distance(m.origin, a)
                if (d < best) {
                    best = d
                    option = m
                    point = a
                }
            }
            sites += option.copy(point = point)
            waiting.remove(option)
            open.remove(point)
        }
    }
    return RoleTargets(sites.sortedBy { it.number }, chooser)
}

internal data class ConfirmedAnchor(val cell: Cell, val viewport: BoardViewport, val controls: Rect)

internal data class RoleFocus(val anchor: ConfirmedAnchor, val camera: Camera)

/**
 * Keep the edge facing the already-used confirm/pass hotspot fixed. If the screen cannot support
 * genuine enlargement without covering that hotspot, the ordinary Role chooser is kept instead.
 */
internal fun cameraForPinnedEdge(anchor: ConfirmedAnchor, desired: Float): Camera? {
    val map = anchor.viewport
    val bounds = map.bounds
    val old = map.rect(anchor.cell)
    val bar = anchor.controls
    val vertical = map.tilt
    val above = bar.bottom <= old.top + 1
    val below = bar.top >= old.bottom - 1
    val left = bar.right <= old.left + 1
    val right = bar.left >= old.right - 1
    if (!above && !below && !left && !right) return null
    val limit =
        when {
            above -> (bounds.bottom - old.top) / vertical
            below -> (old.bottom - bounds.top) / vertical
            left -> bounds.right - old.left
            else -> old.right - bounds.left
        }
    val unit = minOf(desired, limit, bounds.width, bounds.height / vertical)
    if (unit <= 1f) return null
    val half = unit / 2f
    val halfY = half * vertical
    val cx =
        when {
            above || below ->
                old.center.x.coerceIn(
                    bounds.left + half,
                    max(bounds.left + half, bounds.right - half),
                )
            left -> old.left + half
            else -> old.right - half
        }
    val cy =
        when {
            above -> old.top + halfY
            below -> old.bottom - halfY
            else ->
                old.center.y.coerceIn(
                    bounds.top + halfY,
                    max(bounds.top + halfY, bounds.bottom - halfY),
                )
        }
    val camera =
        Camera(
            anchor.cell.x + .5f - (cx - bounds.center.x) / unit,
            anchor.cell.y + .5f - (cy - bounds.center.y) / (unit * vertical),
            unit,
        )
    val tile = map.copy(camera = camera).rect(anchor.cell)
    return camera.takeUnless { tile.overlaps(bar) }
}

internal fun focusForRoleSites(
    anchor: ConfirmedAnchor,
    sites: List<Marker>,
    density: Float,
): RoleFocus? {
    val options = sites.filter { it.cell == anchor.cell }
    if (options.size < 3) return null
    val map = anchor.viewport
    val close = options.any { a ->
        options.any { b ->
            a !== b &&
                hypot(
                    (a.origin.x - b.origin.x) * map.camera.unit,
                    (a.origin.y - b.origin.y) * map.camera.unit * map.tilt,
                ) < 50f * density
        }
    }
    if (!close) return null
    val desired = (if (options.size >= 6) 218f else 196f) * density
    val camera = cameraForPinnedEdge(anchor, desired) ?: return null
    if (camera.unit < map.camera.unit * 1.14f || camera.unit < 150f * density) return null
    return RoleFocus(anchor, camera)
}
