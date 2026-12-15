package org.tundraclans.game

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.semantics.SemanticsPropertyKey
import kotlin.math.*

internal data class RoleTargets(
    val sites: List<Marker>,
    val chooser: Set<Cell>,
    val chooserPoints: Map<Cell, Anchor> = emptyMap(),
)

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
    artwork: Map<Cell, List<MapMark>> = emptyMap(),
    illustratedCells: Set<Cell> = emptySet(),
): RoleTargets {
    val sites = mutableListOf<Marker>()
    val chooser = mutableSetOf<Cell>()
    val chooserPoints = mutableMapOf<Cell, Anchor>()
    val width = unit / density
    val height = width * tilt
    val columns = floor(width / 48f).toInt()
    val rows = floor(height / 48f).toInt()
    for ((cell, group) in markers.groupBy { it.cell }) {
        val ink = artwork[cell].orEmpty()
        fun useChooser() {
            chooser += cell
            if (cell in illustratedCells)
                chooserPoints[cell] = settledRole(Anchor(.5f, .5f), ink).center
        }
        if (columns * rows < group.size || columns < 1 || rows < 1) {
            useChooser()
            continue
        }
        fun distance(a: Anchor, b: Anchor) = hypot((a.x - b.x) * width, (a.y - b.y) * height)
        val clear = group.all { a ->
            roleInkClearance(a.origin, ink, width) >= 0f &&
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
        val slots = roleSlots(columns, rows)
        val (clearSlots, coveredSlots) = slots.partition { roleInkClearance(it, ink, width) >= 0f }
        val open = clearSlots.toMutableList()
        // A manually compressed view still offers every real target that can fit.
        // Use the least obstructed positions only for the choices that have nowhere else to go.
        if (open.size < group.size) {
            if (cell in illustratedCells) {
                val alternate = spacedInkSlots(group.size, width, height, ink)
                if (alternate == null) {
                    useChooser()
                    continue
                }
                open.clear()
                open.addAll(alternate)
            } else
                open +=
                    coveredSlots
                        .sortedByDescending { roleInkClearance(it, ink, width) }
                        .take(group.size - open.size)
        }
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
    return RoleTargets(sites.sortedBy { it.number }, chooser, chooserPoints)
}

internal data class ConfirmedAnchor(
    val cell: Cell,
    val viewport: BoardViewport,
    val controls: Rect,
    val clearance: Float? = null,
)

private fun roleSlots(columns: Int, rows: Int): List<Anchor> =
    (0 until rows).flatMap { y ->
        (0 until columns).map { x -> Anchor((x + .5f) / columns, (y + .5f) / rows) }
    }

// Include the temporary selection pulse and one dp of air outside the painted piece.
private fun roleInkClearance(at: Anchor, ink: List<MapMark>, widthDp: Float): Float {
    val radius = roleInkRadius(widthDp)
    return ink.minOfOrNull { it.clearance(at) - radius } ?: Float.POSITIVE_INFINITY
}

private fun roleInkRadius(width: Float) = (18f / width).coerceIn(.065f, .23f) * 1.065f + 1f / width

// Each row independently uses the clear intervals between the actual painted boxes. Rows,
// columns and alternative offsets are tried only if the ordinary stable lattice covers ink.
private fun spacedInkSlots(
    needed: Int,
    width: Float,
    height: Float,
    ink: List<MapMark>,
): List<Anchor>? {
    val radius = roleInkRadius(width)
    for (transpose in listOf(false, true)) {
        val across = if (transpose) height else width
        val down = if (transpose) width else height
        val count = floor(down / 48f).toInt()
        if (count == 0 || across < 48f) continue
        val furthest = if (count > 1) (down - 48f) / (count - 1) else 48f
        for (step in listOf(48f, (48f + furthest) / 2, furthest).distinct()) {
            val room = (down - 48f - (count - 1) * step).coerceAtLeast(0f)
            for (offset in listOf(room * .5f, 0f, room, room * .25f, room * .75f).distinct()) {
                val choices = mutableListOf<Anchor>()
                for (row in 0 until count) {
                    val y = (24f + offset + row * step) / down
                    val blocked =
                        ink.mapNotNull { mark ->
                                val cx = if (transpose) mark.center.y else mark.center.x
                                val cy = if (transpose) mark.center.x else mark.center.y
                                val hx = if (transpose) mark.halfHeight else mark.halfWidth
                                val hy = if (transpose) mark.halfWidth else mark.halfHeight
                                val dy = max(0f, abs(cy - y) - hy)
                                val reach = radius + mark.radius
                                if (dy >= reach) null
                                else {
                                    val extent =
                                        hx +
                                            sqrt((reach * reach - dy * dy).coerceAtLeast(0f)) +
                                            .0001f
                                    (cx - extent) to (cx + extent)
                                }
                            }
                            .sortedBy { it.first }
                    var x = 24f / across
                    val end = 1f - x
                    fun fill(limit: Float) {
                        while (x <= min(end, limit)) {
                            choices += if (transpose) Anchor(y, x) else Anchor(x, y)
                            x += 48f / across
                        }
                    }
                    for ((start, finish) in blocked) {
                        fill(start)
                        x = max(x, finish)
                    }
                    fill(end)
                }
                if (choices.size >= needed) return choices
            }
        }
    }
    return null
}

internal fun roleWorkspace(
    land: Land,
    rotation: Int,
    tilt: Float,
    marks: List<MapMark>,
    illustrated: Boolean = false,
): Float {
    val base = max(170f, 144f / tilt)
    val ink = marks.map { it.rotated(rotation) }
    if (ink.isEmpty()) return base
    // Reserve drawing room for the hand's features before any actual role is offered.
    // River sites can share a fisher and a hut. The engine alone decides availability.
    val capacity =
        land.features.count { it.type != "LAKE" } +
            land.features.count { it.type.startsWith("RIVER") }
    for (width in listOf(base, max(base, 192f), 218f).distinct()) {
        val slots = roleSlots((width / 48).toInt(), (width * tilt / 48).toInt())
        if (slots.count { roleInkClearance(it, ink, width) >= 0f } >= capacity) return width
    }
    if (illustrated && spacedInkSlots(capacity, 218f, 218f * tilt, ink) != null) return 218f
    return base
}

internal data class RoleFocus(val anchor: ConfirmedAnchor, val camera: Camera)

/**
 * Keep the edge facing the clicked control fixed until the opposite edge reaches the board. A strip
 * with reserved clearance then permits the tile to grow toward it without moving Pass.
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
    val space = anchor.clearance
    val top = if (space != null && above) min(old.top, bar.bottom + space) else old.top
    val bottom = if (space != null && below) max(old.bottom, bar.top - space) else old.bottom
    val leftEdge = if (space != null && left) min(old.left, bar.right + space) else old.left
    val rightEdge = if (space != null && right) max(old.right, bar.left - space) else old.right
    val limit =
        when {
            above -> (bounds.bottom - top) / vertical
            below -> (bottom - bounds.top) / vertical
            left -> bounds.right - leftEdge
            else -> rightEdge - bounds.left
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
            left -> min(old.left, bounds.right - unit) + half
            else -> max(old.right, bounds.left + unit) - half
        }
    val cy =
        when {
            above -> min(old.top, bounds.bottom - unit * vertical) + halfY
            below -> max(old.bottom, bounds.top + unit * vertical) - halfY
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
