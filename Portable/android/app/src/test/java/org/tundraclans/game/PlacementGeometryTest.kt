package org.tundraclans.game

import androidx.compose.ui.geometry.*
import androidx.compose.ui.unit.IntSize
import org.junit.Assert.*
import org.junit.Test

class PlacementGeometryTest {
    // The top-edge four-role case from the 320dp phone has a usable in-map
    // slot above a neighboring tile. Never move it onto the app bar or HUD.
    @Test
    fun nearbyArtworkNeverPushesControlsOverWindowChrome() {
        val board = Rect(10f, 53f, 310f, 350f)
        val root = Rect(0f, 0f, 320f, 569f)
        val size = Size(202f, 48f)
        for ((target, other) in
            listOf(
                Rect(103f, 87f, 216f, 200f) to Rect(103f, 200f, 216f, 313f),
                Rect(103f, 207f, 216f, 320f) to Rect(103f, 94f, 216f, 207f),
            )) {
            val at = placementToolbarOrigin(target, board, root, size, 5f, listOf(target, other))!!
            val bar = Rect(at, size)
            assertTrue(
                "The whole toolbar belongs to the board",
                bar.left >= board.left &&
                    bar.right <= board.right &&
                    bar.top >= board.top &&
                    bar.bottom <= board.bottom,
            )
            assertFalse(bar.overlaps(target))
        }
        val short = Rect(10f, 53f, 310f, 110f)
        val tallTile = Rect(120f, 54f, 190f, 109f)
        assertNull(
            "Only the tray can safely expose the full targets here",
            placementToolbarOrigin(tallTile, short, root, size, 5f),
        )
    }

    // The pinned edge faces the previous confirmation point for all four tool
    // positions, including a tilted board. Ordinary camera movement remains
    // possible, and a covering control rail moves away from the staged cell.
    @Test
    fun enlargedRoleTilePinsItsEdgeAndCameraControlsAvoidIt() {
        for (tilt in listOf(1f, .8f)) {
            val map =
                BoardViewport(Offset(10f, 60f), IntSize(580, 450), Camera(.5f, .5f, 100f), tilt)
            val cell = Cell(0, 0)
            val old = map.rect(cell)
            val bars =
                listOf(
                    Rect(old.left, old.top - 52f, old.right, old.top - 4f),
                    Rect(old.left, old.bottom + 4f, old.right, old.bottom + 52f),
                    Rect(old.left - 80f, old.top, old.left - 4f, old.bottom),
                    Rect(old.right + 4f, old.top, old.right + 80f, old.bottom),
                )
            for ((side, bar) in bars.withIndex()) {
                val next = cameraForPinnedEdge(ConfirmedAnchor(cell, map, bar), 186f)!!
                val enlarged = map.copy(camera = next).rect(cell)
                assertEquals(186f, next.unit, .001f)
                assertFalse(bar.overlaps(enlarged))
                val oldEdges = listOf(old.top, old.bottom, old.left, old.right)
                val edges = listOf(enlarged.top, enlarged.bottom, enlarged.left, enlarged.right)
                assertEquals(oldEdges[side], edges[side], .001f)
            }
        }
        val board = Rect(0f, 0f, 380f, 320f)
        val controls = Size(144f, 48f)
        assertEquals(CameraCorner.LowerLeft, cameraCorner(board, controls, 8f, null, null))
        assertEquals(
            CameraCorner.LowerRight,
            cameraCorner(board, controls, 8f, Rect(20f, 250f, 150f, 309f), null),
        )
        assertNull(cameraCorner(Rect(0f, 0f, 110f, 80f), controls, 8f, null, null))
    }

    // Include every empty edge neighbor, even if the current tile can never fit.
    // Remove occupied and diagonal-only cells, and never offer the same cell twice.
    @Test
    fun frontierIsGeometryRatherThanMatchingRotations() {
        val tiles =
            listOf(Cell(0, 0), Cell(1, 0), Cell(1, 1)).map { Tile("id", it, 0, null, false) }
        val border = placementBorder(tiles)
        assertTrue(border.containsAll(listOf(Cell(-1, 0), Cell(0, 1), Cell(1, 2))))
        assertFalse(border.contains(Cell(-1, -1)))
        assertTrue(tiles.none { it.cell in border })
        assertEquals(border.size, border.distinct().size)
    }

    // Round trip window coordinates, negative board cells, zoom and tilted
    // projection through the very same mapping used by taps and drag release.
    @Test
    fun viewportRejectsOutsideAndRetainsExactTile() {
        for (tilt in listOf(1f, .8f)) {
            val v =
                BoardViewport(Offset(20f, 98f), IntSize(501, 391), Camera(-1.25f, 2.4f, 68f), tilt)
            for (p in listOf(Cell(-2, 2), Cell(-1, 1), Cell(0, 3))) {
                val hit = v.hit(v.rect(p).center)!!
                assertEquals(p, hit.first)
                assertEquals(.5f, hit.second.x, .0001f)
                assertEquals(.5f, hit.second.y, .0001f)
            }
            assertNull(v.hit(Offset(19.9f, 200f)))
            assertNull(v.hit(Offset(119f, 489f)))
        }
    }

    // The local controls never overlap their own tile or the map camera.
    // They remain beside it at a viewport boundary, even when the map is short.
    @Test
    fun contextControlsStayOutOfArtwork() {
        val root = Rect(0f, 0f, 393f, 800f)
        val board = Rect(10f, 90f, 383f, 400f)
        val camera = Rect(18f, 344f, 164f, 392f)
        val tools = Size(202f, 48f)
        for (tile in
            listOf(
                Rect(10f, 100f, 115f, 205f),
                Rect(25f, 260f, 145f, 380f),
                Rect(270f, 200f, 383f, 360f),
            )) {
            val offset =
                placementToolbarOrigin(tile, board, root, tools, 5f) { !it.overlaps(camera) }!!
            val bar = Rect(offset, tools)
            assertFalse(bar.overlaps(tile))
            assertFalse(bar.overlaps(camera))
            assertTrue(
                bar.left >= root.left && bar.right <= root.right && bar.bottom <= root.bottom
            )
        }
        assertNull(
            placementToolbarOrigin(Rect(-100f, -100f, -2f, -2f), board, root, tools, 5f) {
                !it.overlaps(camera)
            }
        )
        assertNull(placementToolbarOrigin(board, board, Rect(0f, 0f, 130f, 400f), tools, 5f))
    }
}
