package org.tundraclans.game

import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.ViewModelStoreOwner
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.util.concurrent.Executors
import kotlinx.coroutines.asCoroutineDispatcher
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
class FirstLightTest {
    private val ui = createAndroidComposeRule<GameActivity>()
    private val app: Application
        get() = ApplicationProvider.getApplicationContext()

    private val prefs
        get() = app.getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)

    private val initial =
        """{"format":1,"version":1,"mode":"hg-classic","catalog":"e9e09bda","seed":"native-dawn-0","players":["Birch","Stone"],"moves":[],"deck":"ancient-trails"}"""

    @get:Rule
    val fixture: RuleChain =
        RuleChain.outerRule(
                object : ExternalResource() {
                    override fun before() {
                        // Model a genuine pre-upgrade save/preferences without an early-art key.
                        check(
                            prefs
                                .edit()
                                .clear()
                                .putString("local", initial)
                                .putString("mode", CLASSIC)
                                .putString("deck", OLD_DECK)
                                .putString("skin", "living-ink")
                                .commit()
                        )
                    }
                }
            )
            .around(ui)

    private fun node(tag: String) = ui.onNodeWithTag(tag)

    private fun artReady() {
        val ready =
            hasTestTag("native-board") and SemanticsMatcher.expectValue(MapArtworkReady, true)
        ui.waitUntil(20_000) { ui.onAllNodes(ready).fetchSemanticsNodes().isNotEmpty() }
        ui.waitForIdle()
    }

    private fun boardSample(): List<Int> {
        artReady()
        val board = node("native-board")
        val map = board.fetchSemanticsNode().config[MapViewportGeometry]
        val rect = map.rect(Cell(0, 0))
        val pixels = board.captureToImage().asAndroidBitmap()
        return (1..18).flatMap { row ->
            (1..18).map { col ->
                pixels.getPixel(
                    (rect.left - map.origin.x + col * rect.width / 20).toInt(),
                    (rect.top - map.origin.y + row * rect.height / 20).toInt(),
                )
            }
        }
    }

    private fun capture(name: String) {
        val out = File("build/reports/first-light", "$name.png")
        out.parentFile!!.mkdirs()
        val image = ui.onRoot().captureToImage().asAndroidBitmap()
        out.outputStream().use { assertTrue(image.compress(Bitmap.CompressFormat.PNG, 100, it)) }
    }

    private fun settingsAtTable() {
        node("table-menu").performClick()
        node("settings").performScrollTo().performClick()
    }

    // Both looks render the very same saved 95-tile table. Visual changes
    // persist separately from the player's existing 97-tile memorial skin.
    @Test
    fun oldTableRendersAndSwitchesBothRealLooksWithoutWritingMoves() {
        node("resume-local").performClick()
        val dawn = boardSample()
        assertTrue("The starting tile is genuinely painted", dawn.toSet().size > 70)
        capture("ancient-trails-first-light")
        settingsAtTable()
        node("skin-first-light").assertIsSelected()
        node("skin-living-ink").assertDoesNotExist()
        node("lang-ru").performClick()
        ui.onNodeWithText("Первый свет").assertExists()
        ui.onNodeWithText("Карта троп").assertExists()
        node("skin-trail-map").performScrollTo().performClick().assertIsSelected()
        node("close-sheet").assertIsDisplayed().performClick()
        val trail = boardSample()
        assertTrue(
            "Changing skin must change the actual tile pixels",
            dawn.indices.count { dawn[it] != trail[it] } > dawn.size / 2,
        )
        capture("ancient-trails-trail-map")
        assertEquals(initial, prefs.getString("local", null))
        assertEquals("living-ink", prefs.getString("skin", null))
        assertEquals(TRAIL_MAP, prefs.getString("earlyArtwork", null))
        val owner =
            object : ViewModelStoreOwner {
                override val viewModelStore = ViewModelStore()
            }
        ui.runOnIdle {
            try {
                val cold =
                    ViewModelProvider(owner, ViewModelProvider.AndroidViewModelFactory(app))[
                        TableModel::class.java]
                assertEquals(TRAIL_MAP, cold.prefs.earlyArtwork)
                assertEquals("living-ink", cold.prefs.skin)
            } finally {
                owner.viewModelStore.clear()
            }
        }
        settingsAtTable()
        node("skin-first-light").performScrollTo().performClick().assertIsSelected()
        node("close-sheet").assertIsDisplayed().performClick()
        assertEquals(dawn, boardSample())
        assertEquals(initial, prefs.getString("local", null))
        node("camp").performClick()
        node("new-local").performScrollTo().performClick()
        node("deck-$NEW_DECK").performClick()
        node("camp").performClick()
        node("settings").performClick()
        node("skin-living-ink").assertIsSelected()
        node("skin-first-light").assertDoesNotExist()
        assertEquals(FIRST_LIGHT, prefs.getString("earlyArtwork", null))
        assertEquals(initial, prefs.getString("local", null))
    }

    // The full shipped image bytes decode, missing/corrupt inputs fall back
    // to the real Trail Map, and an action's canonical wire ID and save
    // geometry remain unchanged when its painted marker is displayed.
    @Test
    fun realPackedArtMissingImageAndRotatedActionAnchors() = runBlocking {
        val art = TileArt(app.assets)
        val definitions = art.definitions(OLD_DECK)
        assertEquals(95, definitions.size)
        assertEquals(274, definitions.values.sumOf { it.firstLight.size })
        assertTrue(
            definitions.values.all { it.firstLight.keys == it.features.map { f -> f.id }.toSet() }
        )
        val start = definitions.getValue("START_01")
        assertEquals(FIRST_LIGHT, earlySkin(null))
        assertEquals(FIRST_LIGHT, earlySkin("unrecognized"))
        assertEquals(TRAIL_MAP, earlySkin(TRAIL_MAP))
        val rendered = art.sprite(Sprite(OLD_DECK, FIRST_LIGHT, start.id, 320), start)
        val expected =
            app.assets.open("classic/first-light/START_01.png").use {
                BitmapFactory.decodeStream(it)
            }
        assertEquals(384, expected.width)
        assertTrue(rendered.sameAs(expected))
        val missing = start.copy(id = "absent-painting-fixture")
        val fallback = art.sprite(Sprite(OLD_DECK, FIRST_LIGHT, missing.id, 160), missing)
        assertTrue(
            fallback.sameAs(art.sprite(Sprite(OLD_DECK, TRAIL_MAP, missing.id, 160), missing))
        )
        assertTrue(missing.id in art.unavailableFirstLight.value)
        val noGeometry = start.copy(id = "missing-layout-fixture", firstLight = emptyMap())
        val withoutLayout = art.sprite(Sprite(OLD_DECK, FIRST_LIGHT, noGeometry.id, 80), noGeometry)
        assertTrue(
            withoutLayout.sameAs(
                art.sprite(Sprite(OLD_DECK, TRAIL_MAP, noGeometry.id, 80), noGeometry)
            )
        )
        assertTrue(art.definitions(NEW_DECK).values.all { it.firstLight.isEmpty() })
        val broken =
            JSONObject(
                """{"version":1,"tiles":{"A":{"0":{"x":2,"y":0.5}},"B":{"1":{"x":0.3,"y":0.7}},"C":{"0":{"x":0.5,"y":0.5}}}}"""
            )
        assertEquals(setOf("B"), readPaintedAnchors(broken, setOf("A.png", "B.png")).keys)
        assertTrue(readPaintedAnchors(broken.put("version", 2), setOf("B.png")).isEmpty())
        val executor = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
        val engine =
            RulesRuntime(executor) { path ->
                app.assets.open(path).bufferedReader().use { it.readText() }
            }
        try {
            val fresh = engine.restore("local", JSONObject(initial))
            val pos = Position(Cell(0, -1), 2)
            assertTrue(pos in fresh.placements)
            val placed = engine.move("local", pos.move())
            val original = placed.record.toString()
            val selected = placed.actions.single { it.id == "hunter:1" }
            val atlas = definitions.mapValues { it.value.firstLight }
            val plain = markers(placed).single { it.option.id == selected.id }
            val painting = markers(placed, atlas).single { it.option.id == selected.id }
            assertSame(selected, painting.option)
            assertEquals(1, selected.connection)
            assertNotEquals(plain.origin, painting.origin)
            assertEquals(
                atlas.getValue(placed.latest.id).getValue(1).rotated(pos.rotation),
                painting.origin,
            )
            assertEquals(original, placed.record.toString())
            val occupied = engine.move("local", painting.option.move())
            val piece = occupied.latest.piece!!
            assertEquals(selected.connection, piece.connection)
            assertEquals(selected.anchor, piece.anchor)
            assertEquals(
                painting.origin,
                atlas
                    .locate(occupied.latest.id, piece.connection, piece.anchor)!!
                    .rotated(pos.rotation),
            )
            val restored = engine.restore("online", JSONObject(occupied.record.toString()))
            assertEquals(occupied.board, restored.board)
            assertEquals(occupied.record.toString(), restored.record.toString())
        } finally {
            engine.close()
            executor.close()
        }
    }

    // Click the actual painted site on a rotated historical tile and commit it.
    // Only the canonical move ID can appear in the durable, portable record.
    @Test
    fun rotatedPaintedMapTargetCommitsTheOriginalHunter() {
        node("resume-local").performClick()
        artReady()
        val board = node("native-board")
        val map = board.fetchSemanticsNode().config[MapViewportGeometry]
        repeat(2) { node("rotate").performScrollTo().performClick() }
        board.performTouchInput { click(map.rect(Cell(0, -1)).center - map.origin) }
        node("place").assertIsEnabled().performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("map-role-hunter:1").fetchSemanticsNodes().isNotEmpty()
        }
        ui.mainClock.advanceTimeBy(600)
        ui.waitForIdle()
        val target = node("map-role-hunter:1")
        val targetCenter = target.fetchSemanticsNode().boundsInRoot.center
        ui.onRoot().performTouchInput { click(targetCenter) }
        target.assertIsSelected()
        capture("ancient-trails-first-light-roles")
        node("confirm-action").assertIsEnabled().performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty() &&
                JSONObject(prefs.getString("local", null)!!).getJSONArray("moves").length() == 2
        }
        val move =
            JSONObject(prefs.getString("local", null)!!).getJSONArray("moves").getJSONObject(1)
        assertEquals(setOf("type", "id"), move.keys().asSequence().toSet())
        assertEquals("hunter:1", move.getString("id"))
    }
}
