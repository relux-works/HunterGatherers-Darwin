package org.tundraclans.game

import android.graphics.Bitmap
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import java.io.File
import kotlin.math.*
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h820dp-port-mdpi")
class RoleFinishTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    private fun record(turns: Int): JSONObject {
        // A genuine deterministic three-seat northern table, created by choosing
        // central legal cells and rotating through the four available roles.
        val r = JSONObject(javaClass.getResource("/roles-60-turns.json")!!.readText())
        val moves = r.getJSONArray("moves")
        while (moves.length() > turns * 2) moves.remove(moves.length() - 1)
        return r
    }

    private fun open(turns: Int): Pair<TableModel, Game> {
        val model = ui.runOnIdle { ViewModelProvider(ui.activity)[TableModel::class.java] }
        ui.runOnUiThread { model.imported(record(turns).toString()) }
        ui.onNodeWithTag("confirm-import").performClick()
        val board = ui.onNodeWithTag("native-board")
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("native-board").fetchSemanticsNodes().isNotEmpty() &&
                model.local?.record?.getJSONArray("moves")?.length() == turns * 2
        }
        ui.waitUntil(20_000) { board.fetchSemanticsNode().config[MapArtworkReady] }
        return model to model.local!!
    }

    private fun capture(name: String) {
        ui.waitForIdle()
        val file = File("build/reports/role-finish", "$name.png")
        file.parentFile!!.mkdirs()
        file.outputStream().use {
            assertTrue(
                ui.onRoot()
                    .captureToImage()
                    .asAndroidBitmap()
                    .compress(Bitmap.CompressFormat.PNG, 100, it)
            )
        }
    }

    // Roles remain distinguishable without guessing an on-tile numeral.
    // Test all four original role drawings in all five clan colors.
    @Test
    fun distinctClanBadgesShareTheFourActualDrawings() {
        for (clan in ClanColors) {
            val images =
                listOf("fisher", "hunter", "gatherer", "hut").map { role ->
                    val bmp = Bitmap.createBitmap(48, 48, Bitmap.Config.ARGB_8888)
                    drawRoleMarker(
                        android.graphics.Canvas(bmp),
                        android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG),
                        24f,
                        24f,
                        21f,
                        role,
                        false,
                        clan.toArgb(),
                    )
                    val colors = IntArray(48 * 48)
                    bmp.getPixels(colors, 0, 48, 0, 0, 48, 48)
                    assertTrue(colors.count { it == clan.toArgb() } > 500)
                    colors.toList()
                }
            assertEquals(4, images.distinct().size)
        }
    }

    // An entire 48dp target can be tapped even at tilt. Outside, adjacent or
    // ambiguous sites never trigger a choice; collocated options go to chooser.
    @Test
    fun hitBoxesAndVisibleRoleLabelsAgree() {
        assertEquals(1f, roleFeedbackScale(false, true, true, 1f))
        assertEquals(1f, roleFeedbackScale(false, false, true, 1f))
        assertEquals(1f, roleFeedbackScale(true, false, false, 1f))
        assertEquals(.94f, roleFeedbackScale(true, true, false, 0f))
        assertEquals(1.065f, roleFeedbackScale(true, false, true, 1f))
        val cell = Cell(1, -1)
        val m =
            Marker(
                Action("fisher:0", "fisher", cell, Anchor(.25f, .40f)),
                2,
                cell,
                Anchor(.25f, .40f),
                Anchor(.25f, .40f),
            )
        val other =
            m.copy(
                option = m.option.copy(id = "fisher:2"),
                number = 3,
                origin = Anchor(.85f, .40f),
                point = Anchor(.85f, .40f),
            )
        val sites = listOf(m, other)
        val target = RoleTargets(sites, emptySet())
        assertSame(m, target.hit(cell, Anchor(.365f, .54f), 200f, .8f, 1f))
        assertNull(target.hit(cell, Anchor(.38f, .4f), 200f, .8f, 1f))
        assertNull(target.hit(Cell(0, 0), m.point, 200f, 1f, 1f))
        assertNull(target.copy(chooser = setOf(cell)).hit(cell, m.point, 200f, 1f, 1f))
        assertNull(
            target.copy(sites = listOf(m, m.copy(number = 3))).hit(cell, m.point, 200f, 1f, 1f)
        )
        assertEquals("Fisher", Words(false).choiceLabel(m.option, m, listOf(m)))
        assertEquals("Fisher · left", Words(false).choiceLabel(m.option, m, sites))
        assertTrue(Words(true).choiceLabel(other.option, other, sites).contains("справа"))
    }

    // Compare the rendered mammoth's central pixels to an otherwise identical
    // control board with that one figure hidden. The clan-colored role must
    // appear at the nearby badge center while the actual animal remains intact.
    @Test
    @Config(qualifiers = "en-rUS-w850dp-h620dp-land-mdpi")
    fun occupiedMammothRemainsVisibleAtWorkingZoom() {
        val (model, g) = open(9)
        assertEquals(
            setOf("hunter", "fisher", "gatherer", "hut"),
            g.board.mapNotNull { it.piece?.role }.toSet(),
        )
        capture("early-table")
        val tile = g.board.single { it.id == "REG_GRASSLAND_MAMMOTH_01" }
        val piece = tile.piece!!
        assertEquals("hunter", piece.role)
        val land = runBlocking { model.art.definitions(g.deck) }
        val marks = printedMarks(land.getValue(tile.id), emptyMap())
        val settled = settledRole(piece.anchor, marks)
        assertTrue(
            marks.all {
                hypot(it.center.x - settled.center.x, it.center.y - settled.center.y) >=
                    it.radius + SETTLED_RADIUS - .001f
            }
        )
        assertNotEquals(settled.origin, settled.center)
        assertEquals(piece.anchor, settled.origin)
        var show by mutableStateOf(true)
        ui.runOnUiThread {
            ui.activity.setContent {
                CampTheme("en") {
                    val projection =
                        if (show) g
                        else
                            g.copy(
                                board =
                                    g.board.map { if (it == tile) it.copy(piece = null) else it }
                            )
                    BoardCanvas(
                        projection,
                        model.prefs.copy(tilt = false),
                        model.art,
                        land,
                        null,
                        null,
                        false,
                        tile.cell,
                        { _, _, _ -> },
                        0,
                        null,
                        null,
                        null,
                        Modifier.fillMaxSize(),
                    )
                }
            }
        }
        val b = ui.onNodeWithTag("native-board")
        repeat(2) { ui.onNodeWithTag("zoom-in").performClick() }
        ui.waitUntil(20_000) { b.fetchSemanticsNode().config[MapArtworkReady] }
        val map = b.fetchSemanticsNode().config[MapViewportGeometry]
        val rect = map.rect(tile.cell)
        fun xy(a: Anchor): Pair<Int, Int> {
            val p = a.rotated(tile.rotation)
            return (rect.left - map.origin.x + p.x * rect.width).roundToInt() to
                (rect.top - map.origin.y + p.y * rect.height).roundToInt()
        }
        val picture = b.captureToImage().asAndroidBitmap()
        capture("early-settled-zoom")
        ui.runOnUiThread { show = false }
        ui.waitForIdle()
        val plain = b.captureToImage().asAndroidBitmap()
        val (x, y) = xy(marks.single().center)
        for (dy in -3..3) for (dx in -3..3) assertEquals(
            plain.getPixel(x + dx, y + dy),
            picture.getPixel(x + dx, y + dy),
        )
        val (cx, cy) = xy(settled.center)
        val clan = ClanColors[piece.player].toArgb()
        val pixels =
            (-10..10).sumOf { dy ->
                (-10..10).count { dx ->
                    picture.getPixel(cx + dx, cy + dy) == clan &&
                        plain.getPixel(cx + dx, cy + dy) != clan
                }
            }
        assertTrue("The actual settled badge must use the original clan's color", pixels > 25)
        assertEquals(g.record.toString(), model.local!!.record.toString())
    }

    // A real late table preserves printed resources and all canonical settled
    // pieces when the camera zooms. An empty feature takes its exact anchor.
    @Test
    fun lateTableRetainsItsRealSettledSites() {
        val (model, g) = open(60)
        val lands = runBlocking { model.art.definitions(g.deck) }
        val lake = lands.getValue("REG_LAKE_N_FOREST_WS_E_MENHIR_01")
        val protected = printedMarks(lake, emptyMap())
        // This one real illustration carries both its two-fish lake and a
        // menhir in the forest. The underlying anchors stay canonical.
        for (feature in
            listOf(lake.features.single { it.stone }, lake.features.single { it.fish == 2 })) {
            val badge = settledRole(feature.anchor, protected)
            assertEquals(feature.anchor, badge.origin)
            assertNotEquals(badge.origin, badge.center)
            assertTrue(
                protected.all {
                    hypot(it.center.x - badge.center.x, it.center.y - badge.center.y) >=
                        it.radius + SETTLED_RADIUS - .001f
                }
            )
        }
        val occupied = g.board.mapNotNull { tile -> tile.piece?.let { tile to it } }
        assertTrue(occupied.size >= 8)
        assertEquals(Anchor(.5f, .5f), settledRole(Anchor(.5f, .5f), emptyList()).center)
        for ((tile, piece) in occupied) {
            val marks = printedMarks(lands.getValue(tile.id), emptyMap())
            val badge = settledRole(piece.anchor, marks)
            assertEquals(piece.anchor, badge.origin)
            assertTrue(
                badge.center.x in SETTLED_RADIUS..1 - SETTLED_RADIUS &&
                    badge.center.y in SETTLED_RADIUS..1 - SETTLED_RADIUS
            )
        }
        capture("late-table")
        repeat(4) { ui.onNodeWithTag("zoom-in").performClick() }
        ui.waitUntil(20_000) {
            ui.onNodeWithTag("native-board").fetchSemanticsNode().config[MapArtworkReady]
        }
        capture("late-zoom")
        assertEquals(g.record.toString(), model.local!!.record.toString())
    }
}
