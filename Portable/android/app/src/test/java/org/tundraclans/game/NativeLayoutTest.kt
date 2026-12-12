package org.tundraclans.game

import android.content.Context
import android.graphics.Bitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import java.io.File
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

    private fun awaitArtwork() {
        val ready =
            SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Map artwork ready")
        ui.waitUntil(12_000) { ui.onAllNodes(ready).fetchSemanticsNodes().isNotEmpty() }
        ui.waitForIdle()
    }

    // Render the actual camp and a legal native table on a narrow phone. A stub
    // or an empty screenshot cannot satisfy the control and rendered-color checks.
    @Test
    fun phoneCampAndTable() {
        ui.onNodeWithTag("new-local").assertExists()
        capture("phone-camp.png")
        openTable()
        ui.onNodeWithTag("place").assertIsNotEnabled()
        ui.onNodeWithTag("next-cell").performScrollTo().performClick()
        ui.onNodeWithTag("place").assertIsEnabled()
        awaitArtwork()
        capture("phone-table.png")
    }

    // On a compact phone the actionable tile controls precede the explanatory
    // paragraph. Keep placement confirmation visible while the tray scrolls.
    @Test
    @Config(qualifiers = "en-rUS-w384dp-h683dp-port-mdpi")
    fun compactPhoneCanChooseCellBeforeScrolling() {
        openTable()
        val next =
            ui.onNodeWithTag("next-cell").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val rotate =
            ui.onNodeWithTag("rotate").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val place = ui.onNodeWithTag("place").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertTrue(next.bottom <= place.top + 1 && rotate.bottom <= place.top + 1)
        assertTrue(next.height >= 44 && rotate.height >= 44)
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
        val place = ui.onNodeWithTag("place").fetchSemanticsNode().boundsInRoot
        assertTrue("Table controls must be beside the tablet board", place.left >= board.right - 1)
        capture("tablet-table.png")
    }
}
