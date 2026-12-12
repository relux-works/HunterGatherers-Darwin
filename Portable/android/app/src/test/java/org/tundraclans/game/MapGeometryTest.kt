package org.tundraclans.game

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.unit.IntSize
import org.junit.Assert.*
import org.junit.Test

class MapGeometryTest {
    // Historical connections without illustrated anchors keep their own edge
    // locations. A whole side uses three ports, in clockwise path order.
    @Test
    fun archivedPortGeometry() {
        val north = trailAnchor(listOf("N"))
        val south = trailAnchor(listOf("S"))
        assertEquals(.5f, north.x, .0001f)
        assertEquals(.075f, north.y, .0001f)
        assertEquals(.925f, south.y, .0001f)
        assertNotEquals(north, south)
        assertEquals(Anchor(.5f, .5f), trailAnchor(listOf("CENTER")))
        val west = trailAnchor(listOf("W_LEFT"))
        assertTrue(west.y > .8f)
        val rotated = north.rotated(1)
        assertEquals(.925f, rotated.x, .0001f)
        assertEquals(.5f, rotated.y, .0001f)
    }

    // Pinch and pan keep the same board point under a moving fingertip in
    // both flat and tilted projections.
    @Test
    fun cameraPreservesFocalPoint() {
        val start = Camera(2f, -1f, 81f)
        val at = Offset(163f, 215f)
        val pan = Offset(12f, -6f)
        val win = IntSize(360, 480)
        for (tilt in listOf(1f, .8f)) {
            val after = zoomCamera(start, at, pan, 1.35f, win, 1f, tilt)
            assertEquals(
                start.x + (at.x - 180) / start.unit,
                after.x + (at.x + pan.x - 180) / after.unit,
                .0001f,
            )
            assertEquals(
                start.y + (at.y - 240) / (start.unit * tilt),
                after.y + (at.y + pan.y - 240) / (after.unit * tilt),
                .0001f,
            )
        }
    }
}
