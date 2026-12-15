package org.tundraclans.game

import java.io.File
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class PaintedCluesTest {
    private val source =
        generateSequence(File(System.getProperty("user.dir"))) { it.parentFile }
            .map { File(it, "HunterGatherers-iOS/App/Assets/painted-clues.json") }
            .first { it.isFile }
    private val id = "REG_RIVER_STRAIGHT_NS_FOREST_W_E_DEER_02"
    private val land =
        Land(
            id,
            List(4) { "GRASS" },
            listOf(
                Feature(0, "RIVER", listOf("N_CENTER"), Anchor(.5f, .5f), emptyList(), 1, 0, false)
            ),
            false,
            "NONE",
        )

    // Real families stay distinct, genuine empty tiles stay empty, and diagrams or
    // older assets retain the terrain-based fallback. No edition is inferred from a tile ID.
    @Test
    fun lookupUsesTheActualSkinAndEdition() {
        val atlas = PaintedClues(JSONObject(source.readText()))
        val tile = land.copy(clues = atlas.tile(NEW_DECK, id))
        assertEquals(setOf("north", "ink", "scout"), tile.clues.keys)
        assertSame(tile.clues["ink"], tile.visualMarks("woodcut", emptyMap()))
        assertSame(tile.clues["ink"], tile.visualMarks("living-ink", emptyMap()))
        assertSame(tile.clues["scout"], tile.visualMarks("scout-marks", emptyMap()))
        assertSame(tile.clues["north"], tile.visualMarks("tundra", emptyMap()))
        assertNotEquals(tile.clues["ink"], tile.clues["scout"])
        assertEquals(printedMarks(tile, emptyMap()), tile.visualMarks("trail-map", emptyMap()))
        val early = land.copy(id = "START_01", clues = atlas.tile(OLD_DECK, "START_01"))
        assertEquals(setOf("dawn"), early.clues.keys)
        assertSame(
            early.clues["dawn"],
            early.visualMarks(FIRST_LIGHT, mapOf("START_01" to mapOf(0 to Anchor(.5f, .5f)))),
        )
        assertEquals(printedMarks(early, emptyMap()), early.visualMarks(FIRST_LIGHT, emptyMap()))
        assertTrue(atlas.tile(OLD_DECK, id).isEmpty())
    }

    // Quarter turns rotate the long sides of the actual fish envelope too. A neighboring
    // clear point would be rejected by an enclosing circle or an unrotated rectangle.
    @Test
    fun actualRectanglesAndLeadersRotateTogether() {
        val fish =
            PaintedClues(JSONObject(source.readText())).tile(NEW_DECK, id).getValue("ink").first()
        assertTrue(fish.halfHeight > fish.halfWidth)
        for (q in 0..3) {
            val b = fish.rotated(q)
            assertEquals(fish.center.rotated(q), b.center)
            assertEquals(if (q % 2 == 0) fish.halfWidth else fish.halfHeight, b.halfWidth, 1e-6f)
            assertTrue(b.clearance(b.center) < 0f)
            val outside = Anchor(b.center.x + b.halfWidth + .02f, b.center.y + b.halfHeight)
            assertEquals(.02f, b.clearance(outside), .0001f)
            val end = Anchor(b.center.x + .25f, b.center.y)
            val start = leaderStart(b.center, end, listOf(b))
            assertTrue(start.x > b.center.x + b.halfWidth && start.x < end.x)
            val clear = Anchor(b.center.x + .25f, b.center.y + .2f)
            assertEquals(clear, leaderStart(clear, end, listOf(b)))
        }
    }

    // Corruption invalidates only its tile; explicit empty lists and independent families
    // remain distinguishable from unavailable data.
    @Test
    fun malformedGeometryFallsBackWithoutErasingOtherTiles() {
        val document =
            JSONObject(
                """{"version":1,"families":{"ink":{"bad":[[0,0,9,9],[-1,0,3,4]],"empty":[],"reversed":[[30,40,20,50]],"badType":[["4",3,6,9]],"out":[[0,0,257,8]]},"north":{"bad":[[8,20,220,48]]}}}"""
            )
        val atlas = PaintedClues(document)
        for (key in listOf("bad", "reversed", "badType", "out", "missing")) {
            val actual = land.copy(id = key, clues = atlas.tile(NEW_DECK, key))
            assertEquals(
                printedMarks(actual, emptyMap()),
                actual.visualMarks("woodcut", emptyMap()),
            )
        }
        assertEquals(1, atlas.tile(NEW_DECK, "bad").getValue("north").size)
        assertTrue(
            land
                .copy(clues = atlas.tile(NEW_DECK, "empty"))
                .visualMarks("woodcut", emptyMap())
                .isEmpty()
        )
        assertTrue(PaintedClues(document.put("version", 2)).tile(NEW_DECK, "bad").isEmpty())
    }
}
