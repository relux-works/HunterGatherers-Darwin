package org.tundraclans.game

import android.content.Context
import android.graphics.Bitmap
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.material3.OutlinedTextField
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModelProvider
import java.io.File
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import org.junit.rules.RuleChain
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h820dp-port-mdpi")
class NativeLayoutTest {
    private val ui = createAndroidComposeRule<GameActivity>()
    @get:Rule
    val fixture: RuleChain =
        RuleChain.outerRule(
                object : ExternalResource() {
                    override fun before() {
                        // Each simulated install starts without another layout test's
                        // match or selected language. Only the test application's stores are used.
                        val app =
                            androidx.test.core.app.ApplicationProvider.getApplicationContext<
                                Context
                            >()
                        for (name in
                            listOf("native-table-v1", "native-rooms-v1", "native-chat-filters")) {
                            check(
                                app.getSharedPreferences(name, Context.MODE_PRIVATE)
                                    .edit()
                                    .clear()
                                    .commit()
                            )
                        }
                    }
                }
            )
            .around(ui)

    // Both authors remain visibly credited in native settings in both locales.
    @Test
    fun memorialCreditKeepsBothNames() {
        ui.onNodeWithTag("settings").performClick()
        ui.onNodeWithText("Game by Ivan Oparin and Alesia Cherniavskaia").assertExists()
        ui.onNodeWithTag("lang-ru").performClick()
        ui.onNodeWithText("Авторы игры — Ivan Oparin и Alesia Cherniavskaia").assertExists()
        ui.onNodeWithTag("lang-en").performClick()
    }

    private fun capture(file: String) {
        val image = ui.onRoot().captureToImage().asAndroidBitmap()
        val colors = HashSet<Int>()
        for (y in 0 until image.height step 12) for (x in 0 until image.width step 12) colors.add(
            image.getPixel(x, y)
        )
        assertTrue("The captured native view must contain a rendered scene", colors.size > 20)
        val out = File("build/reports/native-screens", file)
        out.parentFile!!.mkdirs()
        out.outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    private fun openTable() {
        ui.onNodeWithTag("new-local").performClick()
        ui.onNodeWithTag("deal").performScrollTo().performClick()
        if (ui.onAllNodesWithTag("replace-local").fetchSemanticsNodes().isNotEmpty())
            ui.onNodeWithTag("replace-local").performClick()
        try {
            ui.waitUntil(25_000) {
                ui.onAllNodesWithTag("native-board").fetchSemanticsNodes().isNotEmpty()
            }
        } catch (e: ComposeTimeoutException) {
            throw AssertionError(ui.onRoot().printToString(), e)
        }
    }

    private fun chooseCurrentFit() {
        repeat(24) {
            repeat(4) {
                if (
                    SemanticsProperties.Disabled !in
                        ui.onNodeWithTag("place").fetchSemanticsNode().config
                )
                    return
                ui.onNodeWithTag("rotate").performScrollTo().performClick()
            }
            ui.onNodeWithTag("next-cell").performScrollTo().performClick()
        }
        fail("The player must reach a legal orientation before confirming")
    }

    private fun awaitArtwork() {
        val ready = SemanticsMatcher.expectValue(MapArtworkReady, true)
        ui.waitUntil(12_000) { ui.onAllNodes(ready).fetchSemanticsNodes().isNotEmpty() }
        ui.waitForIdle()
    }

    // The hand and the map share a real sprite cache. Reproduce another
    // consumer completing the same reads after composition and before the
    // map can resolve its catalog. Readiness still must reach true.
    @Test
    fun mapObservesSpritesDecodedByAnotherConsumer() {
        openTable()
        val activity = ui.activity
        val model = ui.runOnIdle { ViewModelProvider(activity)[TableModel::class.java] }
        val game = model.local!!
        val art = TileArt(activity.assets)
        val catalog = runBlocking { art.definitions(game.deck) }
        val published = mutableStateOf<Map<String, Land>>(emptyMap())
        ui.runOnUiThread {
            activity.setContent {
                CampTheme("en") {
                    BoardCanvas(
                        game,
                        model.prefs,
                        art,
                        published.value,
                        null,
                        null,
                        true,
                        null,
                        { _, _, _ -> },
                        0,
                        null,
                        null,
                        null,
                        Modifier.size(240.dp),
                    )
                }
            }
        }
        val board = ui.onNodeWithTag("native-board")
        ui.waitForIdle()
        assertFalse(board.fetchSemanticsNode().config[MapArtworkReady])
        runBlocking {
            val px = board.fetchSemanticsNode().config[MapViewportGeometry].camera.unit
            val skin = skinFor(game, model.prefs)
            for (tile in game.board) {
                art.sprite(
                    Sprite(game.deck, skin, tile.id, spriteSize(px, skin, game.board.size)),
                    catalog.getValue(tile.id),
                )
            }
        }
        ui.runOnUiThread { published.value = catalog }
        ui.waitForIdle()
        assertTrue(
            "The observed map sprites were already decoded",
            board.fetchSemanticsNode().config[MapArtworkReady],
        )
    }

    // On the real narrow native screen changing a draft via the focused board
    // never commits it. The separate explicit confirm works and exposes real
    // selected semantics for both a follower and the leave-empty alternative.
    @Test
    fun keyboardAndTalkBackShareTheLegalDraft() {
        openTable()
        val store = ui.activity.getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)
        val before = store.getString("local", null)
        assertNotNull(before)
        val board = ui.onNodeWithTag("native-board")
        board.performSemanticsAction(SemanticsActions.RequestFocus)
        val unselected = board.fetchSemanticsNode().config[SemanticsProperties.StateDescription]
        board.performKeyInput {
            withKeyDown(Key.CtrlLeft) {
                pressKey(Key.N)
                pressKey(Key.R)
            }
        }
        ui.onNodeWithTag("place").assertDoesNotExist()
        assertEquals(
            unselected,
            board.fetchSemanticsNode().config[SemanticsProperties.StateDescription],
        )
        assertEquals(before, store.getString("local", null))
        board.performKeyInput { pressKey(Key.N) }
        chooseCurrentFit()
        ui.onNodeWithTag("place").assertIsEnabled()
        val chosen = board.fetchSemanticsNode().config[SemanticsProperties.StateDescription]
        assertTrue(chosen.contains("Fits here") && chosen.contains("Column"))
        board.performKeyInput { pressKey(Key.R) }
        assertNotEquals(
            chosen,
            board.fetchSemanticsNode().config[SemanticsProperties.StateDescription],
        )
        assertEquals(before, store.getString("local", null))
        val next =
            board.fetchSemanticsNode().config[SemanticsActions.CustomActions].single {
                it.label == "Next adjacent cell"
            }
        ui.runOnIdle { assertTrue(next.action()) }
        chooseCurrentFit()
        ui.onNodeWithTag("place").assertIsEnabled().assertIsDisplayed().performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty()
        }
        assertNotEquals(before, store.getString("local", null))
        val picker = ui.onNodeWithTag("preview-sites")
        val inline = ui.onAllNodesWithTag("preview-sites").fetchSemanticsNodes().isNotEmpty()
        if (inline) picker.performClick()
        val site =
            ui.onAllNodes(
                    SemanticsMatcher("A real follower option") {
                        val tag =
                            if (SemanticsProperties.TestTag in it.config)
                                it.config[SemanticsProperties.TestTag]
                            else null
                        tag?.startsWith("action-") == true && tag != "action-pass"
                    }
                )
                .onFirst()
        site.performScrollTo().performClick()
        if (inline) picker.performClick()
        site.assertIsSelected()
        assertTrue(
            site.fetchSemanticsNode().config[SemanticsProperties.StateDescription].contains("Site")
        )
        if (inline) site.performClick()
        ui.onNodeWithTag("action-pass").performClick().assertIsSelected()
        ui.onNodeWithTag("confirm-action").assertIsEnabled()
        if (inline) picker.performClick()
        site.assertIsNotSelected()
    }

    // A real rendered opponent-turn view at large font scale keeps placed
    // tiles inspectable while withholding all draft actions. Normal letters
    // stay in a focused native text editor and no room or local move is sent.
    @Test
    @Config(qualifiers = "ru-rRU-w850dp-h620dp-land-mdpi")
    fun largeTypeSpectatorCanInspectWithoutMovingOrStealingTyping() {
        openTable()
        val activity = ui.activity
        val model = ui.runOnIdle { ViewModelProvider(activity)[TableModel::class.java] }
        val game = model.local!!
        val original = game.record.toString()
        val room =
            RoomView(
                "FIXTURE",
                "",
                game.mode,
                (game.current + 1) % game.players.size,
                false,
                game.players.map { it.name },
                true,
                false,
                "playing",
                1,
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
        val observedRoom = mutableStateOf(room)
        val text = mutableStateOf("")
        ui.runOnUiThread {
            activity.setContent {
                CampTheme("ru") {
                    CompositionLocalProvider(LocalDensity provides Density(1f, 1.8f)) {
                        Column {
                            OutlinedTextField(
                                text.value,
                                { text.value = it },
                                Modifier.testTag("focus-input"),
                            )
                            TableScreen(model, game, observedRoom.value) {}
                        }
                    }
                }
            }
        }
        ui.onNodeWithTag("focus-input").performClick().performKeyInput {
            pressKey(Key.N)
            pressKey(Key.R)
            pressKey(Key.I)
        }
        assertEquals("nri", text.value)
        val board = ui.onNodeWithTag("native-board")
        board.performSemanticsAction(SemanticsActions.RequestFocus)
        board.performKeyInput {
            pressKey(Key.N)
            pressKey(Key.R)
            pressKey(Key.I)
        }
        val node = board.fetchSemanticsNode()
        val actions = node.config[SemanticsActions.CustomActions].map { it.label }
        assertTrue(actions.any { it.contains("выложенный тайл") })
        assertFalse(actions.any { it.contains("Повернуть") || it.contains("доступная клетка") })
        assertTrue(node.config[SemanticsProperties.StateDescription].contains("Столбец"))
        ui.onNodeWithTag("place").assertDoesNotExist()
        ui.onNodeWithTag("next-cell").assertDoesNotExist()
        ui.runOnUiThread { observedRoom.value = room.copy(connected = false, seat = game.current) }
        val offline = board.fetchSemanticsNode().config
        assertTrue(
            offline[SemanticsProperties.StateDescription].contains("Последнее подтверждённое поле")
        )
        assertFalse(offline[SemanticsActions.CustomActions].any { it.label.contains("Повернуть") })
        ui.onNodeWithTag("place").assertDoesNotExist()
        assertEquals(original, model.local!!.record.toString())
    }

    // At 180% font scaling a narrow phone can still reach a meaningful draft
    // and confirm it; camera and selection targets have 48-dp bounds.
    @Test
    @Config(qualifiers = "en-rUS-w320dp-h620dp-port-mdpi")
    fun largePhoneTextKeepsBoardTargetsAndConfirmationReachable() {
        openTable()
        val activity = ui.activity
        val model = ui.runOnIdle { ViewModelProvider(activity)[TableModel::class.java] }
        ui.runOnUiThread {
            activity.setContent {
                CampTheme("en") {
                    CompositionLocalProvider(LocalDensity provides Density(1f, 1.8f)) {
                        TableScreen(model, model.local!!, null) {}
                    }
                }
            }
        }
        ui.onNodeWithTag("place").assertDoesNotExist()
        ui.onNodeWithText(model.local!!.players.last().name).performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("place").assertDoesNotExist()
        val board = ui.onNodeWithTag("native-board")
        val map = board.fetchSemanticsNode().config[MapViewportGeometry]
        val initial = model.local!!
        val invalid =
            placementBorder(initial.board)
                .flatMap { cell -> (0..3).map { Position(cell, it) } }
                .first {
                    it !in initial.placements && map.bounds.contains(map.rect(it.cell).center)
                }
        val saved =
            activity
                .getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)
                .getString("local", null)
        repeat(invalid.rotation) { ui.onNodeWithTag("rotate").performScrollTo().performClick() }
        ui.onNodeWithTag("place").assertDoesNotExist()
        board.performTouchInput { click(map.rect(invalid.cell).center - map.origin) }
        ui.onNodeWithTag("place").assertIsDisplayed().assertIsNotEnabled()
        val disabledPlace = ui.onNodeWithTag("place").fetchSemanticsNode().boundsInRoot.center
        ui.onRoot().performTouchInput { click(disabledPlace) }
        ui.onNodeWithTag("place").assertIsNotEnabled()
        assertEquals(
            saved,
            activity
                .getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)
                .getString("local", null),
        )
        ui.onNodeWithTag("next-cell").performScrollTo().assertIsDisplayed().performClick()
        chooseCurrentFit()
        ui.onNodeWithTag("place").assertIsDisplayed().assertIsEnabled()
        for (tag in listOf("next-cell", "zoom-in", "zoom-out", "fit-board")) {
            val bounds = ui.onNodeWithTag(tag).getUnclippedBoundsInRoot()
            assertTrue(
                tag,
                (bounds.bottom - bounds.top).value >= 48 &&
                    (bounds.right - bounds.left).value >= 48,
            )
        }
        ui.onNodeWithTag("place").performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty()
        }
        ui.onNodeWithTag("action-pass").assertIsDisplayed().performClick()
        ui.onNodeWithTag("confirm-action").assertIsDisplayed().assertIsEnabled()
    }

    // Render the actual camp and a legal native table on a narrow phone. A stub
    // or an empty screenshot cannot satisfy the control and rendered-color checks.
    @Test
    fun phoneCampAndTable() {
        ui.onNodeWithTag("new-local").assertExists()
        capture("phone-camp.png")
        openTable()
        ui.onNodeWithTag("place").assertDoesNotExist()
        ui.onNodeWithTag("next-cell").performScrollTo().performClick()
        chooseCurrentFit()
        ui.onNodeWithTag("place").assertIsEnabled()
        awaitArtwork()
        capture("phone-table.png")
    }

    // Before any draft the small-phone controls are usable without an empty
    // confirmation bar. Selecting a cell exposes the actual confirmation.
    @Test
    @Config(qualifiers = "en-rUS-w384dp-h683dp-port-mdpi")
    fun compactPhoneCanChooseCellBeforeScrolling() {
        openTable()
        val next =
            ui.onNodeWithTag("next-cell").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val rotate =
            ui.onNodeWithTag("rotate").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        ui.onNodeWithTag("place").assertDoesNotExist()
        assertTrue(
            "Both draft controls must be reachable before scrolling",
            next.width > 0 && rotate.width > 0,
        )
        assertTrue(next.height >= 48 && rotate.height >= 48)
        ui.onNodeWithTag("next-cell").performClick()
        ui.onNodeWithTag("place").assertIsDisplayed()
    }

    // Match the common phone's real logical size. Each name and its numeric
    // score must fit the unscrolled tray in full, rather than merely intersect
    // its clipped scroll viewport. A real tap stages but does not commit.
    @Test
    @Config(qualifiers = "en-rUS-w384dp-h768dp-port-mdpi")
    fun undraftedPhoneShowsBothCompleteScoreRowsAndTapsStillStage() {
        openTable()
        awaitArtwork()
        val disk = ui.activity.getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)
        val original = requireNotNull(disk.getString("local", null))
        val names = JSONObject(original).getJSONArray("players")
        assertEquals(2, names.length())
        val boundary =
            ui.onNode(hasScrollAction() and hasAnyDescendant(hasTestTag("hand-tile")))
                .getUnclippedBoundsInRoot()
        val scores = ui.onAllNodesWithText("0")
        scores.assertCountEquals(2)
        val viewport = ui.onNodeWithTag("native-board")
        ui.onNodeWithTag("place").assertDoesNotExist()
        for (index in 0 until 2) {
            val score = scores[index].assertIsDisplayed().getUnclippedBoundsInRoot()
            val labels = ui.onAllNodesWithText(names.getString(index))
            val label =
                (0 until labels.fetchSemanticsNodes().size)
                    .map { labels[it].getUnclippedBoundsInRoot() }
                    .single { it.top < score.bottom && it.bottom > score.top }
            for (bounds in listOf(label, score)) {
                assertTrue(
                    "A whole score row must fit above the bottom edge",
                    bounds.top >= boundary.top &&
                        bounds.bottom <= boundary.bottom &&
                        bounds.left >= boundary.left &&
                        bounds.right <= boundary.right,
                )
            }
        }
        capture("phone-no-draft-scores.png")
        val map = viewport.fetchSemanticsNode().config[MapViewportGeometry]
        val model = ui.runOnIdle { ViewModelProvider(ui.activity)[TableModel::class.java] }
        val position =
            model.local!!.placements.first { map.bounds.contains(map.rect(it.cell).center) }
        repeat(position.rotation) { ui.onNodeWithTag("rotate").performClick() }
        ui.onNodeWithTag("place").assertDoesNotExist()
        viewport.performTouchInput { click(map.rect(position.cell).center - map.origin) }
        ui.onNodeWithTag("place").assertIsDisplayed().assertIsEnabled()
        assertEquals(original, disk.getString("local", null))
        // The first touch accepts placement; the same physical pixel then
        // selects Pass. The second game operation still needs a separate confirm.
        val at = ui.onNodeWithTag("place").fetchSemanticsNode().boundsInRoot.center
        ui.onRoot().performTouchInput { click(at) }
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty()
        }
        val placed = requireNotNull(disk.getString("local", null))
        assertEquals(1, JSONObject(placed).getJSONArray("moves").length())
        val pass = ui.onNodeWithTag("action-pass")
        assertTrue(
            "The actual confirmed touch remains over Pass",
            pass.fetchSemanticsNode().boundsInRoot.contains(at),
        )
        ui.onRoot().performTouchInput { click(at) }
        pass.assertIsSelected()
        assertEquals(placed, disk.getString("local", null))
        val confirm =
            ui.onNodeWithTag("confirm-action")
                .assertIsEnabled()
                .fetchSemanticsNode()
                .boundsInRoot
                .center
        ui.onRoot().performTouchInput { click(confirm) }
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty() &&
                JSONObject(disk.getString("local", null)!!).getJSONArray("moves").length() == 2
        }
        ui.onNodeWithTag("place").assertDoesNotExist()
    }

    // This fixture was exported by the 0.1.0 release archive itself. The code
    // exercised here is the same result/confirmation path used by LegacyActivity.
    // A corrupt legal-history claim must preserve the previous accepted disk bytes.
    @Test
    fun archivedReleaseImportIsTransactional() {
        openTable()
        val model = ui.runOnIdle { ViewModelProvider(ui.activity)[TableModel::class.java] }
        assertSame(ui.activity.application, model.getApplication<android.app.Application>())
        val store =
            ui.activity.applicationContext.getSharedPreferences(
                "native-table-v1",
                Context.MODE_PRIVATE,
            )
        val initial = store.getString("local", null)
        val raw =
            javaClass.getResourceAsStream("/archive-0.1.0.json")!!.bufferedReader().use {
                it.readText()
            }
        ui.runOnIdle { model.imported(raw) }
        ui.onNodeWithTag("confirm-import").assertExists()
        assertEquals(initial, store.getString("local", null))
        ui.onNodeWithTag("confirm-import").performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("confirm-import").fetchSemanticsNodes().isEmpty() &&
                model.local?.deck == OLD_DECK
        }
        val accepted = store.getString("local", null)!!
        assertEquals("Birch", model.local!!.players.first().name)
        assertEquals(2, JSONObject(accepted).getJSONArray("moves").length())
        val invalid =
            JSONObject(raw).apply {
                getJSONArray("moves").getJSONObject(0).put("x", 0).put("y", 0)
            }
        ui.runOnIdle { model.imported(invalid.toString()) }
        ui.onNodeWithTag("confirm-import").performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("confirm-import").fetchSemanticsNodes().isEmpty() && !model.busy
        }
        assertEquals(accepted, store.getString("local", null))
        assertEquals("Birch", model.local!!.players.first().name)
        assertEquals(2, model.local!!.board.size)
    }

    // The tablet board and controls share a row on the native landscape layout.
    @Test
    @Config(qualifiers = "en-rUS-w1000dp-h700dp-land-mdpi")
    fun tabletTable() {
        openTable()
        awaitArtwork()
        val board = ui.onNodeWithTag("native-board").fetchSemanticsNode().boundsInRoot
        ui.onNodeWithTag("place").assertDoesNotExist()
        val hand = ui.onNodeWithTag("hand-tile").fetchSemanticsNode().boundsInRoot
        assertTrue("The tablet hand must be beside the board", hand.left >= board.right - 1)
        capture("tablet-table.png")
    }
}
