package org.tundraclans.game

import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import androidx.activity.compose.setContent
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.unit.Density
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.util.concurrent.Executors
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "en-rUS-w384dp-h768dp-port-mdpi")
class FinalStandingsTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()
    private val app: Application
        get() = ApplicationProvider.getApplicationContext()

    private val names = listOf("Birch", "Cedar of the Northern River", "Alder of the Frozen Lake")
    private val store
        get() = app.getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)

    // Generate legal archival records with the packaged engine, an explicit
    // stable policy and seed. Never inject test scores into the view or store.
    private fun play(seed: Int, untilPass: Boolean = false): Game = runBlocking {
        val executor = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
        val runtime =
            RulesRuntime(executor) { path ->
                app.assets.open(path).bufferedReader().use { it.readText() }
            }
        try {
            var g = runtime.create("local", CLASSIC, OLD_DECK, names, "results-$seed")
            var count = 0
            while (!g.finished) {
                check(++count <= 300)
                if (untilPass && g.actions.size == 1 && g.actions.single().role == "pass") break
                val move =
                    if (g.phase == "place") g.placements.first().move()
                    else {
                        val pass = g.actions.first { it.role == "pass" }
                        val role =
                            g.actions.firstOrNull { it.role == "hunter" }
                                ?: g.actions.firstOrNull { it.role != "pass" }
                        (if (g.current == 0) pass else role ?: pass).move()
                    }
                g = runtime.move("local", move)
            }
            g
        } finally {
            runtime.close()
            executor.close()
        }
    }

    private fun open(g: Game, marker: String): TableModel {
        val model = ui.runOnIdle { ViewModelProvider(ui.activity)[TableModel::class.java] }
        ui.runOnUiThread { model.imported(g.record.toString()) }
        ui.onNodeWithTag("confirm-import").performClick()
        ui.waitUntil(20_000) { ui.onAllNodesWithTag(marker).fetchSemanticsNodes().isNotEmpty() }
        return model
    }

    private fun capture(file: String) {
        val image = ui.onRoot().captureToImage().asAndroidBitmap()
        val path = File("build/reports/final-standings", "$file.png")
        path.parentFile!!.mkdirs()
        path.outputStream().use { assertTrue(image.compress(Bitmap.CompressFormat.PNG, 100, it)) }
    }

    private fun waitForPaint() {
        val ready =
            hasTestTag("native-board") and SemanticsMatcher.expectValue(MapArtworkReady, true)
        ui.waitUntil(20_000) { ui.onAllNodes(ready).fetchSemanticsNodes().isNotEmpty() }
    }

    // A real restored end state preserves seat colors/IDs and points while the
    // phone orders the winning clan first and omits the prior action controls.
    @Test
    fun winnerAndScoresSurviveLeavingAndResuming() {
        val g = play(0)
        assertEquals(listOf(0, 57, 75), g.players.map { it.score })
        open(g, "result-title")
        ui.onNodeWithTag("result-title").assertTextEquals("Victory · ${names[2]}")
        val rows = names.indices.map { ui.onNodeWithTag("final-seat-$it") }
        val ys = rows.map { it.fetchSemanticsNode().boundsInRoot.top }
        assertTrue(ys[2] < ys[1] && ys[1] < ys[0])
        rows[2].assertContentDescriptionEquals("Rank 1. ${names[2]}. Points: 75.")
        ui.onNodeWithTag("preview-sites").assertDoesNotExist()
        ui.onNodeWithTag("action-pass").assertDoesNotExist()
        waitForPaint()
        capture("finished-phone")
        val saved = store.getString("local", null)
        ui.onNodeWithTag("return-camp").performScrollTo().performClick()
        ui.onNodeWithTag("resume-local").performClick()
        ui.onNodeWithTag("result-title").assertTextEquals("Victory · ${names[2]}")
        assertEquals(saved, store.getString("local", null))
    }

    // Equal genuine scores share rank 1 in original seat order; the third row
    // shows rank 3. Long names and the last row remain reachable at 180% type.
    @Test
    @Config(qualifiers = "ru-rRU-w320dp-h620dp-port-mdpi")
    fun tiedLongNamesAtLargeType() {
        val g = play(9)
        assertEquals(listOf(0, 79, 79), g.players.map { it.score })
        val model = open(g, "result-title")
        ui.runOnUiThread {
            ui.activity.setContent {
                CampTheme("ru") {
                    CompositionLocalProvider(LocalDensity provides Density(1f, 1.8f)) {
                        TableScreen(model, model.local!!, null) {}
                    }
                }
            }
        }
        ui.onNodeWithTag("result-title").assertTextEquals("Ничья · ${names[1]}, ${names[2]}")
        val ordered = standings(g.players)
        assertEquals(listOf(1, 2, 0), ordered.map { it.seat })
        assertEquals(listOf(1, 1, 3), ordered.map { it.rank })
        for (row in ordered) ui.onNodeWithTag("final-seat-${row.seat}")
            .performScrollTo()
            .assertIsDisplayed()
            .assertContentDescriptionEquals(
                "Место ${row.rank}. ${row.clan.name}. Очки: ${row.clan.score}."
            )
        ui.onNodeWithTag("return-camp").performScrollTo().assertIsDisplayed()
        assertEquals(g.record.toString(), store.getString("local", null))
        waitForPaint()
        capture("finished-large-tie")
    }

    // On this genuine pass-only turn the contextual chooser is absent. Pass
    // still requires selection and confirmation before the record advances.
    @Test
    fun onlyPassKeepsTwoStepConfirmation() {
        val g = play(0, true)
        assertEquals(listOf("pass"), g.actions.map { it.role })
        open(g, "action-pass")
        ui.onNodeWithTag("preview-sites").assertDoesNotExist()
        ui.onNodeWithTag("confirm-action").assertIsNotEnabled()
        val saved = store.getString("local", null)
        ui.onNodeWithTag("action-pass").performClick()
        assertEquals(saved, store.getString("local", null))
        ui.onNodeWithTag("confirm-action").assertIsEnabled().performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty() &&
                store.getString("local", null) != saved
        }
        val moves = org.json.JSONObject(store.getString("local", null)!!).getJSONArray("moves")
        assertEquals(g.record.getJSONArray("moves").length() + 1, moves.length())
        assertEquals("pass", moves.getJSONObject(moves.length() - 1).getString("id"))
    }
}
