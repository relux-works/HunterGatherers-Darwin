package org.tundraclans.game

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.isSpecified
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.unit.IntSize
import kotlin.math.floor

/**
 * Empty orthogonal neighbors are staging positions. The engine's exact (cell, rotation) placements
 * remain the sole authority for a committed move.
 */
internal fun placementBorder(tiles: List<Tile>): List<Cell> {
    val occupied = tiles.mapTo(mutableSetOf()) { it.cell }
    val border = mutableSetOf<Cell>()
    for (p in occupied) {
        border += Cell(p.x, p.y - 1)
        border += Cell(p.x + 1, p.y)
        border += Cell(p.x, p.y + 1)
        border += Cell(p.x - 1, p.y)
    }
    border.removeAll(occupied)
    return border.sortedWith(compareBy<Cell> { it.y }.thenBy { it.x })
}

internal data class BoardViewport(
    val origin: Offset,
    val size: IntSize,
    val camera: Camera,
    val tilt: Float,
) {
    val bounds: Rect
        get() = Rect(origin, Size(size.width.toFloat(), size.height.toFloat()))

    fun hit(at: Offset): Pair<Cell, Anchor>? {
        if (size.width <= 0 || size.height <= 0 || !bounds.contains(at)) return null
        val x = camera.x + (at.x - origin.x - size.width / 2f) / camera.unit
        val y = camera.y + (at.y - origin.y - size.height / 2f) / (camera.unit * tilt)
        val cell = Cell(floor(x).toInt(), floor(y).toInt())
        return cell to Anchor(x - cell.x, y - cell.y)
    }

    fun rect(cell: Cell): Rect {
        val x = origin.x + size.width / 2f + (cell.x - camera.x) * camera.unit
        val y = origin.y + size.height / 2f + (cell.y - camera.y) * camera.unit * tilt
        return Rect(x, y, x + camera.unit, y + camera.unit * tilt)
    }
}

internal class DraftDrag {
    var viewport by mutableStateOf<BoardViewport?>(null)
    var cameraTools by mutableStateOf<Rect?>(null)
    var pendingRole: ConfirmedAnchor? = null
    var roleFocus by mutableStateOf<RoleFocus?>(null)
    var manualCamera = false

    fun useCamera(automatic: Boolean = false) {
        pendingRole = null
        roleFocus = null
        manualCamera = !automatic
    }

    var pointer by mutableStateOf<Offset?>(null)
    val target: Cell?
        get() = pointer?.let { viewport?.hit(it)?.first }
}

internal fun placementToolbarOrigin(
    tile: Rect,
    board: Rect,
    root: Rect,
    tools: Size,
    cameraTools: Rect?,
    gap: Float,
    occupied: List<Rect> = emptyList(),
): Offset? {
    if (!board.contains(tile.center) || root.width < tools.width || root.height < tools.height)
        return null
    var best: Offset? = null
    var bestCovered = Float.POSITIVE_INFINITY
    for (area in listOf(board, root)) {
        if (area.width < tools.width || area.height < tools.height) continue
        val x = (tile.center.x - tools.width / 2f).coerceIn(area.left, area.right - tools.width)
        val y = (tile.center.y - tools.height / 2f).coerceIn(area.top, area.bottom - tools.height)
        val candidates =
            listOf(
                Offset(x, tile.bottom + gap),
                Offset(x, tile.top - gap - tools.height),
                Offset(tile.right + gap, y),
                Offset(tile.left - gap - tools.width, y),
            )
        for (at in candidates) {
            val rect = Rect(at, tools)
            if (
                rect.left < area.left ||
                    rect.right > area.right ||
                    rect.top < area.top ||
                    rect.bottom > area.bottom ||
                    rect.overlaps(tile) ||
                    cameraTools?.overlaps(rect) == true
            )
                continue
            var covered = 0f
            for (other in occupied) {
                if (rect.overlaps(other)) {
                    val overlap = rect.intersect(other)
                    covered += overlap.width * overlap.height
                }
            }
            if (covered == 0f) return at
            if (covered < bestCovered) {
                best = at
                bestCovered = covered
            }
        }
    }
    return best
}

/**
 * Own only a single-finger drag that starts on the hand or staged tile. The committed draft isn't
 * mutated during hover, cancellation or multi-touch.
 */
@Composable
internal fun Modifier.dragPlacement(
    drag: DraftDrag,
    enabled: Boolean,
    canStart: (Offset) -> Boolean,
    onDrop: (Cell) -> Unit,
    generation: Any? = null,
    afterDragPinch: ((Offset, Offset, Float) -> Unit)? = null,
): Modifier {
    var layout by remember { mutableStateOf<LayoutCoordinates?>(null) }
    val starts by rememberUpdatedState(canStart)
    val drop by rememberUpdatedState(onDrop)
    val pinch by rememberUpdatedState(afterDragPinch)
    return this.onGloballyPositioned { layout = it }
        .pointerInput(drag, enabled, generation) {
            if (!enabled) return@pointerInput
            awaitEachGesture {
                val down =
                    awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                val node = layout?.takeIf { it.isAttached } ?: return@awaitEachGesture
                if (!starts(node.localToWindow(down.position))) return@awaitEachGesture
                var moving = false
                var transforming = false
                try {
                    while (true) {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        if (!node.isAttached || event.changes.any { it.isConsumed }) break
                        if (event.changes.count { it.pressed } > 1) {
                            if (!moving && !transforming)
                                break // the board's native pinch detector owns it
                            transforming = true
                            moving = false
                            drag.pointer = null
                        }
                        if (transforming) {
                            if (event.changes.none { it.pressed }) break
                            val at = event.calculateCentroid(useCurrent = false)
                            if (at.isSpecified)
                                pinch?.invoke(at, event.calculatePan(), event.calculateZoom())
                            event.changes.forEach { it.consume() }
                            continue
                        }
                        val change = event.changes.firstOrNull { it.id == down.id } ?: break
                        val at = node.localToWindow(change.position)
                        if (!change.pressed) {
                            if (moving) {
                                change.consume()
                                drag.viewport?.hit(at)?.first?.let(drop)
                            }
                            break
                        }
                        if (
                            !moving &&
                                (change.position - down.position).getDistance() >=
                                    viewConfiguration.touchSlop
                        )
                            moving = true
                        if (moving) {
                            drag.pointer = at
                            change.consume()
                        }
                    }
                } finally {
                    if (moving || transforming) drag.pointer = null
                }
            }
        }
}
