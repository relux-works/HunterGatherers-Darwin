package org.tundraclans.game

import org.junit.Assert.*
import org.junit.Test

class BoardAccessibilityTest {
    // Rotation is clockwise in screen coordinates. The four spoken edges
    // describe the visible sides for both catalogs and both languages.
    @Test
    fun rotatedEdgesAndPlacementLegality() {
        val land =
            Land(
                "real-shape",
                listOf("FOREST", "RIVER", "GRASS", "FOREST"),
                emptyList(),
                false,
                "NONE",
            )
        val en = Words(false)
        val ru = Words(true)
        assertEquals(
            "Top — forest, right — forest, bottom — river, left — meadow",
            en.edges(land, 1),
        )
        assertEquals("Сверху — река, справа — луг, снизу — лес, слева — лес", ru.edges(land, 3))
        val p = Position(Cell(-1, 2), 1)
        assertEquals("Column -1, row 2. Rotation 90°. Fits here", en.placement(p, 1, listOf(p)))
        assertTrue(en.placement(p.copy(rotation = 2), 2, listOf(p)).endsWith("Doesn’t fit here"))
        assertTrue(ru.placement(null, 0, listOf(p)).contains("Клетка не выбрана"))
        assertEquals("", en.edges(null, 2))
    }

    // Multiple sites with the same role keep distinct numbers/origins; a
    // rotated placed tile identifies its owner and role independently of color.
    @Test
    fun sitesAndPlacedTilesKeepTheirIdentities() {
        val w = Words(true)
        val site = Action("hunter:1", "hunter", Cell(-2, 1), Anchor(.7f, .8f))
        val marker = Marker(site, 3, site.cell!!, Anchor(.2f, .8f), Anchor(.18f, .9f))
        val first = w.site(site, marker)
        assertTrue(
            first.contains("Участок 3") &&
                first.contains("Охотник") &&
                first.contains("внизу слева")
        )
        assertNotEquals(first, w.site(site, marker.copy(number = 4, origin = Anchor(.8f, .2f))))
        assertEquals("Без фигуры", w.site(Action("pass", "pass", null, null), null))
        val tile = Tile("A", Cell(-2, 1), 2, Piece(0, "hut", Anchor(.2f, .2f)), true)
        val forest =
            Feature(
                0,
                "FOREST",
                emptyList(),
                Anchor(.5f, .5f),
                listOf("MAMMOTH", "MAMMOTH"),
                1,
                2,
                true,
            )
        val land =
            Land("A", listOf("RIVER", "GRASS", "FOREST", "GRASS"), listOf(forest), false, "NONE")
        val description = w.placedTile(tile, land, listOf(Player("Ива", 0, 4, 2)))
        assertTrue(description.contains("Мамонт × 2") && description.contains("Грибы: 2"))
        assertTrue(description.contains("Менгир") && description.contains("Рыба: 1"))
        assertTrue(w.placedTile(tile.copy(piece = null), land, emptyList()).contains("Без фигуры"))
        assertTrue(
            description.contains("Ива · Хижина") &&
                description.contains("Поворот 180°") &&
                description.contains("Зимовье")
        )
    }
}
