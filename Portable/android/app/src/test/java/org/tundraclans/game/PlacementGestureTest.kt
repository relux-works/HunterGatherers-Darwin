package org.tundraclans.game

import android.content.Context
import android.graphics.Bitmap
import androidx.activity.compose.setContent
import androidx.compose.runtime.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.unit.IntSize
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ApplicationProvider
import java.io.File
import kotlin.math.roundToInt
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import org.junit.rules.RuleChain
import org.junit.rules.TestName
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h820dp-port-mdpi")
class PlacementGestureTest {
    private val ui = createAndroidComposeRule<GameActivity>()
    private val testName = TestName()
    private val record =
        """{"format":1,"version":1,"mode":"tundra-clans","seed":"native-drop-0","catalog":"06388854","deck":"new-horizons","players":["Cedar","Ember"],"moves":[]}"""
    private val context: Context
        get() = ApplicationProvider.getApplicationContext()

    private val store
        get() = context.getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)

    @get:Rule
    val fixture: RuleChain =
        RuleChain.outerRule(testName)
            .around(
                object : ExternalResource() {
                    override fun before() {
                        val seed =
                            when {
                                testName.methodName.startsWith("threeArms") -> "android-water-162"
                                testName.methodName.startsWith("crowdedLakeWithTiger") ->
                                    "android-camp-137"
                                testName.methodName == "compactMenhirAndFishRemainVisible" ->
                                    "marker-portrait-29"
                                else -> "native-drop-0"
                            }
                        val selected = JSONObject(record).put("seed", seed).toString()
                        check(
                            store
                                .edit()
                                .clear()
                                .putString("local", selected)
                                .putBoolean(
                                    "roleZoom",
                                    testName.methodName != "threeArmsPreferenceCanKeepOverview",
                                )
                                .putBoolean(
                                    "tilt",
                                    context.resources.configuration.screenWidthDp >= 620,
                                )
                                .commit()
                        )
                    }
                }
            )
            .around(ui)

    private fun moves() =
        JSONObject(store.getString("local", null)!!).getJSONArray("moves").length()

    private fun node(tag: String) = ui.onNodeWithTag(tag)

    private fun bounds(tag: String) = node(tag).fetchSemanticsNode().boundsInRoot

    private fun status() =
        node("native-board").fetchSemanticsNode().config[SemanticsProperties.StateDescription]

    private fun viewport(): BoardViewport {
        node("fit-board").performClick()
        val bounds = bounds("native-board")
        val size = IntSize(bounds.width.roundToInt(), bounds.height.roundToInt())
        val occupied = Tile("START_01", Cell(0, 0), 0, null, false)
        val tilt = if (store.getBoolean("tilt", false)) .8f else 1f
        val camera =
            frame(
                listOf(occupied.cell) + placementBorder(listOf(occupied)),
                size.width,
                size.height,
                1f,
                tilt,
            )
        return BoardViewport(bounds.topLeft, size, camera, tilt)
    }

    private fun drag(from: Offset, to: Offset, cancelDrop: Boolean = false) {
        ui.onRoot().performTouchInput {
            down(from)
            for (i in 1..7) moveTo(from + (to - from) * (i / 7f), delayMillis = 18)
            if (cancelDrop) cancel() else up()
        }
        ui.waitForIdle()
    }

    // Both genuine layouts use the same seed from the real game engine. The
    // east edge needs a clockwise turn, west fits at 0°, and no angle fits north.
    private fun exerciseStaging(expectLarge: Boolean) {
        ui.resumeSavedMatch()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty()
        }
        node("hand-tile").performScrollTo()
        val hand = bounds("hand-tile")
        assertTrue("Readable art width: $hand", hand.width >= if (expectLarge) 124f else 96f)
        val map = viewport()
        fun middle(x: Int, y: Int) = map.rect(Cell(x, y)).center
        val east = middle(1, 0)
        drag(hand.center, east)
        assertTrue(status(), status().contains("Column 1, row 0. Rotation 0°"))
        node("place").assertIsNotEnabled()
        node("preview-right").performClick()
        node("place").assertIsEnabled()
        assertTrue(status(), status().contains("Rotation 90°"))
        val mode = if (expectLarge) "tablet" else "phone"
        capture("$mode-staged")
        val toolbar = bounds("tile-tools")
        assertFalse(
            "Context controls must leave the entire tile visible",
            toolbar.overlaps(map.rect(Cell(1, 0))),
        )
        // Moving an already fitting draft to an occupied cell, off the map,
        // or cancelling a gesture preserves the exact cell and rotation.
        drag(east, middle(0, 0))
        drag(east, Offset(hand.center.x, hand.bottom - 2))
        drag(east, middle(0, -1), cancelDrop = true)
        assertTrue(status(), status().contains("Column 1, row 0. Rotation 90°"))
        node("place").assertIsEnabled()
        drag(east, middle(0, -1))
        assertTrue(
            status(),
            status().contains("Column 0, row -1. Rotation 90°") &&
                status().contains("No rotation fits"),
        )
        node("place").assertIsNotEnabled()
        node("preview-left").performClick()
        assertTrue(status(), status().contains("Rotation 0°"))
        // A direct tap also stages the exact angle without committing it.
        ui.onRoot().performTouchInput { click(east) }
        node("place").assertIsNotEnabled()
        drag(east, middle(-1, 0))
        node("place").assertIsEnabled()
        node("rotate-left").performClick()
        assertTrue(status(), status().contains("Rotation 270°"))
        node("rotate").performClick()
        assertEquals(0, moves())
        val stagedAnchor = bounds("tile-tools")
        val stagedConfirm = bounds("place").center
        assertFalse(
            "Use the free space rather than covering the neighboring occupied tile",
            stagedAnchor.overlaps(map.rect(Cell(0, 0))),
        )
        capture("$mode-before-confirm")
        node("place").performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty()
        }
        assertEquals(1, moves())
        val actionAnchor = bounds("tile-tools")
        assertEquals(stagedConfirm.x, bounds("action-pass").center.x, 1.5f)
        assertEquals(stagedConfirm.y, bounds("action-pass").center.y, 1.5f)
        assertEquals(
            "The tool group stays on the same square after confirming",
            stagedAnchor.left,
            actionAnchor.left,
            1.5f,
        )
        assertEquals(
            "No automatic camera refit on phase/toolbar transition",
            stagedAnchor.top,
            actionAnchor.top,
            1.5f,
        )
        capture("$mode-after-confirm")
        node("preview-sites").performClick()
        ui.onAllNodes(
                SemanticsMatcher("A real option in the near-tile role menu") {
                    SemanticsProperties.TestTag in it.config &&
                        it.config[SemanticsProperties.TestTag].startsWith("action-") &&
                        it.config[SemanticsProperties.TestTag] != "action-pass"
                }
            )
            .onFirst()
            .performClick()
        node("confirm-action").assertIsEnabled()
        capture("$mode-roles")
        node("action-pass").performClick()
        node("action-pass").assertIsSelected()
        assertEquals(1, moves())
        node("confirm-action").performClick()
        try {
            ui.waitUntil(15_000) {
                ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty() && moves() == 2
            }
        } catch (e: ComposeTimeoutException) {
            throw AssertionError(
                "Context action not confirmed; moves=" +
                    moves() +
                    "\n" +
                    ui.onRoot().printToString(),
                e,
            )
        }
    }

    private fun capture(name: String) {
        ui.mainClock.advanceTimeBy(600)
        ui.waitForIdle()
        val target = File("build/reports/placement-screens", "$name.png")
        target.parentFile!!.mkdirs()
        val pixels = ui.onRoot().captureToImage().asAndroidBitmap()
        target.outputStream().use {
            assertTrue(pixels.compress(Bitmap.CompressFormat.PNG, 100, it))
        }
    }

    @Test fun phoneTouchPlacesOnlyAfterExplicitConfirmation() = exerciseStaging(false)

    @Test
    @Config(qualifiers = "en-rUS-w850dp-h620dp-land-mdpi")
    fun tabletTouchPlacesOnlyAfterExplicitConfirmation() = exerciseStaging(true)

    // This real 97-tile record draws a lake, a forest and a tiger. Every
    // available piece is named alongside the same glyph used at its real anchor.
    @Test
    fun crowdedLakeWithTigerShowsItsFourNamedRoles() {
        ui.resumeSavedMatch()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty()
        }
        val map = viewport()
        ui.onRoot().performTouchInput { click(map.rect(Cell(0, -1)).center) }
        repeat(2) { node("preview-right").performClick() }
        node("place").assertIsEnabled().performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("legend-hut").fetchSemanticsNodes().isNotEmpty()
        }
        val words = Words(false)
        for (role in listOf("fisher", "hunter", "gatherer", "hut")) {
            node("legend-$role").assertIsDisplayed()
            ui.onNodeWithText(words.role(role)).assertExists()
        }
        capture("phone-lake-tiger-roles")
        node("preview-sites").performClick()
        val menu =
            ui.onAllNodes(
                    SemanticsMatcher("Role without a compass heading") {
                        val t =
                            if (SemanticsProperties.TestTag in it.config)
                                it.config[SemanticsProperties.TestTag]
                            else ""
                        t.startsWith("action-") && t != "action-pass"
                    }
                )
                .fetchSemanticsNodes()
        assertEquals(4, menu.size)
        assertTrue(
            menu.all { row ->
                row.config[SemanticsProperties.Text].all { label ->
                    listOf("north", "east", "west", "south").none {
                        label.text.contains(it, ignoreCase = true)
                    }
                }
            }
        )
    }

    private fun observedMap() =
        node("native-board").fetchSemanticsNode().config[MapViewportGeometry]

    // Both neighboring real paintings fit the normal compact zoom; their settled geometry and
    // resources stay legible regardless of which feature is offered as a role.
    @Test
    @Config(qualifiers = "en-rUS-w384dp-h768dp-port-200dpi")
    fun crowdedLakeWithTigerLeavesTheAnimalVisible() =
        checkCompactInk("REG_LAKE_N_FOREST_S_TIGER_01", 4, "compact-four-site-tiger")

    @Test
    @Config(qualifiers = "en-rUS-w384dp-h768dp-port-200dpi")
    fun compactMenhirAndFishRemainVisible() =
        checkCompactInk("REG_LAKE_N_FOREST_WS_E_MENHIR_01", 5, "compact-five-site-menhir")

    private fun checkCompactInk(id: String, count: Int, captureName: String) {
        ui.resumeSavedMatch()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty()
        }
        val cell = Cell(0, -1)
        ui.onRoot().performTouchInput { click(observedMap().rect(cell).center) }
        repeat(2) { node("preview-right").performClick() }
        node("place").performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty()
        }
        ui.mainClock.advanceTimeBy(600)
        ui.waitForIdle()
        val game = ui.runOnIdle { ViewModelProvider(ui.activity)[TableModel::class.java].local!! }
        assertEquals(id, game.latest.id)
        val map = observedMap()
        assertTrue(map.camera.unit / context.resources.displayMetrics.density in 170f..172f)
        val targets = mapRoles()
        assertEquals(count, targets.size)
        assertPrintedInkClear(map, targets)
        capture(captureName)
    }

    private fun mapRoles() =
        ui.onAllNodes(
                SemanticsMatcher("An actual map role target") {
                    SemanticsProperties.TestTag in it.config &&
                        it.config[SemanticsProperties.TestTag].startsWith("map-role-")
                }
            )
            .fetchSemanticsNodes()

    private fun assertPrintedInkClear(
        map: BoardViewport,
        roles: List<androidx.compose.ui.semantics.SemanticsNode>,
    ) {
        val model = ui.runOnIdle { ViewModelProvider(ui.activity)[TableModel::class.java] }
        val game = model.local!!
        val tile = game.latest
        val land =
            kotlinx.coroutines.runBlocking { model.art.definitions(game.deck).getValue(tile.id) }
        val ink = printedMarks(land, emptyMap())
        assertTrue(ink.isNotEmpty())
        val density = context.resources.displayMetrics.density
        for (role in roles) {
            val point = map.hit(role.boundsInWindow.center)!!.second
            for (mark in ink) {
                val location = mark.center.rotated(tile.rotation)
                val distance = kotlin.math.hypot(point.x - location.x, point.y - location.y)
                assertTrue(
                    "A lake role covers printed ink",
                    (distance - mark.radius) * map.camera.unit >= 19f * density,
                )
            }
        }
    }

    private fun onThreeArms() {
        ui.resumeSavedMatch()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty()
        }
        ui.waitForIdle()
        val tile = observedMap().rect(Cell(0, -1))
        ui.onRoot().performTouchInput { click(tile.center) }
        node("place").assertIsEnabled()
    }

    // The real three-arm lake has three fishers, three huts and two hunters.
    // Contact targets are physical, disjoint 48-dp regions at the focused scale;
    // the same point confirms placement and offers Pass throughout the phase.
    @Test
    fun threeArmsExpandAroundTheClickedEdgeAndRestoreTheMap() {
        checkLakeTargets(strictEdge = true)
    }

    // At 200 dpi this portrait needs clearance before confirmation for eight full-size targets.
    @Test
    @Config(qualifiers = "en-rUS-w384dp-h768dp-port-200dpi")
    fun threeArmsKeepAllEightSitesOnCompactPortrait() {
        checkLakeTargets(strictEdge = false)
    }

    private fun checkLakeTargets(strictEdge: Boolean) {
        onThreeArms()
        val density = context.resources.displayMetrics.density
        val before = observedMap()
        val oldTile = before.rect(Cell(0, -1))
        val oldBar = bounds("tile-tools")
        val oldConfirm = bounds("place").center
        node("place").performClick()
        ui.waitUntil(15_000) {
            ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty() &&
                observedMap().camera.unit >= 170f * density
        }
        ui.mainClock.advanceTimeBy(600)
        ui.waitForIdle()
        val focused = observedMap()
        assertTrue(focused.camera.unit / density in 170f..220f)
        val newTile = focused.rect(Cell(0, -1))
        assertEquals(oldBar.left, bounds("tile-tools").left, 1.5f)
        assertEquals(oldBar.top, bounds("tile-tools").top, 1.5f)
        assertEquals(oldConfirm.x, bounds("action-pass").center.x, 1.5f)
        assertEquals(oldConfirm.y, bounds("action-pass").center.y, 1.5f)
        assertFalse(newTile.overlaps(oldBar))
        if (strictEdge) {
            if (oldBar.bottom <= oldTile.top + 1) assertEquals(oldTile.top, newTile.top, 1.5f)
            else if (oldBar.top >= oldTile.bottom - 1)
                assertEquals(oldTile.bottom, newTile.bottom, 1.5f)
        }
        val targets = mapRoles()
        assertEquals(8, targets.size)
        assertPrintedInkClear(focused, targets)
        for (one in targets) {
            val box = one.boundsInRoot
            assertTrue(box.width >= 47.8f * density && box.height >= 47.8f * density)
            for (other in targets) if (one.id != other.id) {
                val overlap = box.intersect(other.boundsInRoot)
                assertFalse(
                    box.overlaps(other.boundsInRoot) && overlap.width > 1f && overlap.height > 1f
                )
            }
            ui.onRoot().performTouchInput { click(box.center) }
            node(one.config[SemanticsProperties.TestTag]).assertIsSelected()
            assertEquals(1, moves())
        }
        capture(if (strictEdge) "phone-three-arm-lake-focused" else "compact-lake-focused")
        node("action-pass").performClick()
        node("confirm-action").performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty() && moves() == 2
        }
        assertEquals(before.camera, observedMap().camera)
    }

    // Deliberately zooming smaller keeps that framing. A click on a cell with
    // more choices than available touch targets opens the true chooser and
    // never guesses a piece; enabling a site still requires explicit confirm.
    @Test
    fun threeArmsManualSmallScaleOffersAChooser() {
        onThreeArms()
        node("zoom-out").performClick()
        node("zoom-out").performClick()
        val manual = observedMap()
        node("place").performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty()
        }
        assertEquals(manual.camera, observedMap().camera)
        ui.onRoot().performTouchInput { click(manual.rect(Cell(0, -1)).center) }
        node("site-choice-hut:0").assertExists().performClick()
        node("confirm-action").assertIsEnabled()
        assertEquals(1, moves())
    }

    // A player can disable the role zoom for new tables without touching their camera.
    @Test
    fun threeArmsPreferenceCanKeepOverview() {
        onThreeArms()
        val before = observedMap().camera
        node("place").performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty()
        }
        assertEquals(before, observedMap().camera)
        node("preview-sites").assertIsEnabled()
    }

    // Choosing your own framing after automatic focus is authoritative. A
    // turn boundary no longer restores the camera over that manual choice.
    @Test
    fun threeArmsManualReframingDuringRoleSurvivesTheTurn() {
        onThreeArms()
        node("place").performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty() &&
                observedMap().camera.unit >= 170f
        }
        ui.mainClock.advanceTimeBy(600)
        node("zoom-out").performClick()
        val manual = observedMap().camera
        node("action-pass").performClick()
        node("confirm-action").performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty() && moves() == 2
        }
        assertEquals(manual, observedMap().camera)
    }

    // A real pinch that starts on the draft still operates the camera. A
    // disconnected mid-drag seat may inspect the map but cannot write a move.
    @Test
    fun pinchAndLostAuthorityCannotCommitTheDraft() {
        ui.resumeSavedMatch()
        val activity = ui.activity
        val model = ui.runOnIdle { ViewModelProvider(activity)[TableModel::class.java] }
        val game = model.local!!
        val seat =
            RoomView(
                "FIXTURE",
                "",
                game.mode,
                game.current,
                true,
                game.players.map { it.name },
                true,
                false,
                "playing",
                0,
                "",
                false,
                true,
                game,
                emptyList(),
                false,
                "fixture",
                0,
                emptySet(),
            )
        val view = mutableStateOf(seat)
        ui.runOnUiThread {
            activity.setContent { CampTheme("en") { TableScreen(model, game, view.value) {} } }
        }
        val map = viewport()
        val source = map.rect(Cell(1, 0)).center
        ui.onRoot().performTouchInput { click(source) }
        val before = bounds("tile-tools")
        ui.onRoot().performTouchInput {
            down(0, source)
            down(1, source + Offset(16f, 0f))
            moveTo(1, source + Offset(62f, 10f), delayMillis = 50)
            moveTo(1, source + Offset(81f, 18f), delayMillis = 50)
            up(1)
            up(0)
        }
        assertTrue(status(), status().contains("Column 1, row 0. Rotation 0°"))
        assertNotEquals("The pinch must change actual map geometry", before, bounds("tile-tools"))
        viewport()
        ui.onRoot().performTouchInput {
            down(0, source)
            moveTo(0, source + Offset(-28f, 4f), delayMillis = 50)
            down(1, source + Offset(-4f, 10f))
            moveTo(1, source + Offset(66f, 28f), delayMillis = 50)
            up(1)
            up(0)
        }
        assertTrue(
            "Adding a second finger after a drag must cancel staging",
            status().contains("Column 1, row 0. Rotation 0°"),
        )
        assertEquals(0, moves())
        viewport()
        ui.onRoot().performTouchInput {
            down(source)
            moveTo(source + Offset(-28f, 4f), delayMillis = 70)
        }
        ui.runOnUiThread { view.value = seat.copy(connected = false) }
        ui.onRoot().performTouchInput {
            moveTo(map.rect(Cell(-1, 0)).center)
            up()
        }
        node("tile-tools").assertDoesNotExist()
        node("place").assertDoesNotExist()
        ui.runOnUiThread { view.value = seat.copy(seat = (game.current + 1) % game.players.size) }
        ui.onRoot().performTouchInput { click(source) }
        node("place").assertDoesNotExist()
        node("hand-tile").assertDoesNotExist()
        assertEquals(0, moves())
    }
}
