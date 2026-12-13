package org.tundraclans.game

import android.graphics.Bitmap
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.unit.Density
import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "ru-rRU-w852dp-h620dp-land-mdpi")
class SheetLayoutTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    private fun tag(id: String) = ui.onNodeWithTag(id)

    // The actual Russian settings sheet keeps dismissal visible and stationary
    // as one scrolls between the language controls and archival tools.
    @Test
    fun russianSettingsUsePinnedCloseAndLocalisedNamedLooks() {
        tag("pack-hg-classic").performScrollTo().performClick()
        tag("settings").performClick()
        tag("lang-ru").performScrollTo().performClick()
        val close = tag("close-sheet").assertIsDisplayed()
        val first = close.fetchSemanticsNode().boundsInWindow
        close.assertHeightIsAtLeast(androidx.compose.ui.unit.Dp(48f))
        for ((key, name) in
            listOf(
                "woodcut" to "Гравюра",
                "living-ink" to "Живые чернила",
                "scout-marks" to "Знаки разведчика",
                "trail-map" to "Карта троп",
            )) {
            tag("skin-$key").performScrollTo().assertTextContains(name)
        }
        ui.onNodeWithText("Авторы игры — Ivan Oparin и Alesia Cherniavskaia")
            .performScrollTo()
            .assertIsDisplayed()
        assertEquals(first, close.assertIsDisplayed().fetchSemanticsNode().boundsInWindow)
        val report = File("build/reports/sheet-polish", "ru-settings.png")
        report.parentFile!!.mkdirs()
        val image = ui.onNode(isDialog()).captureToImage().asAndroidBitmap()
        report.outputStream().use { assertTrue(image.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        tag("settings-archive").performScrollTo().assertIsDisplayed()
        tag("lang-ru").assertIsNotDisplayed()
        assertEquals(first, close.assertIsDisplayed().fetchSemanticsNode().boundsInWindow)
        close.performClick()
        tag("settings").assertIsDisplayed()
        tag("new-local").performScrollTo().performClick()
        tag("deck-ancient-trails").assertTextContains("Древние тропы · 95")
        tag("deck-new-horizons").assertTextContains("Новые горизонты · 97")
    }

    // In a narrow 180%-type editable sheet, focused input retains its text,
    // the body can reach its final control and closing never runs that action.
    @Test
    @Config(qualifiers = "en-rUS-w320dp-h520dp-port-mdpi")
    fun largeEditableDialogRetainsFocusActionsAndClosesFromHeader() {
        var ended = false
        ui.runOnUiThread {
            ui.activity.setContent {
                CampTheme("en") {
                    CompositionLocalProvider(LocalDensity provides Density(1f, 1.8f)) {
                        var open by remember { mutableStateOf(true) }
                        if (open)
                            Sheet("A long local table title", { open = false }) {
                                var draft by remember { mutableStateOf("") }
                                OutlinedTextField(
                                    draft,
                                    { draft = it },
                                    label = { Text("Clan name") },
                                    modifier = Modifier.fillMaxWidth().testTag("draft"),
                                )
                                repeat(10) { Detail("Clan ${it+1}") }
                                Primary("Confirm", { ended = true }, "finish")
                            }
                    }
                }
            }
        }
        val close = tag("close-sheet").assertIsDisplayed()
        val position = close.fetchSemanticsNode().boundsInWindow
        val field = tag("draft")
        field.performScrollTo().performClick()
        field.performTextInput("Willow")
        field.assertTextContains("Willow")
        tag("finish").performScrollTo().assertIsDisplayed()
        assertEquals(position, close.assertIsDisplayed().fetchSemanticsNode().boundsInWindow)
        field.performScrollTo().assertTextContains("Willow")
        close.performClick()
        tag("draft").assertDoesNotExist()
        assertFalse(ended)
    }
}
