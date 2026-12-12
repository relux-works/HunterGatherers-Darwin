package org.tundraclans.game

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NativeOnlineTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    // Joins a separate browser host over HTTP adb reverse on the isolated onlineqa
    // app ID, exchanges real server messages, and plays a confirmed second-seat turn.
    @Test
    fun joinBrowserTable() {
        val args = InstrumentationRegistry.getArguments()
        val endpoint = args.getString("endpoint")
        val code = args.getString("code")
        assumeTrue(
            "Requires an explicitly supplied browser host, endpoint and room code",
            endpoint != null && code != null,
        )
        assertTrue(ui.activity.packageName.endsWith(".onlineqa"))
        ui.onNodeWithTag("online").performClick()
        ui.onNodeWithTag("join-tab").performClick()
        ui.onNodeWithTag("endpoint").performTextReplacement(endpoint!!)
        ui.onNodeWithTag("room-name").performTextReplacement("Android Birch")
        ui.onNodeWithTag("room-code").performTextReplacement(code!!)
        ui.onNodeWithTag("submit-room").performScrollTo().performClick()
        val timeout = 180_000L
        ui.waitUntil(timeout) {
            ui.onAllNodesWithTag("lobby-chat").fetchSemanticsNodes().isNotEmpty() ||
                ui.onAllNodesWithTag("chat").fetchSemanticsNodes().isNotEmpty()
        }
        val chatTag =
            if (ui.onAllNodesWithTag("lobby-chat").fetchSemanticsNodes().isNotEmpty()) "lobby-chat"
            else "chat"
        val chatButton = ui.onNodeWithTag(chatTag)
        if (chatTag == "lobby-chat") chatButton.performScrollTo()
        chatButton.performClick()
        ui.onNodeWithTag("chat-input").performTextReplacement("Greetings from Android")
        ui.onNodeWithTag("send-chat").performScrollTo().performClick()
        // The peer must observe this message and send a different reply.
        ui.waitUntil(timeout) {
            ui.onAllNodesWithText("Greetings from browser", substring = true)
                .fetchSemanticsNodes()
                .isNotEmpty()
        }
        ui.onNodeWithTag("close-sheet").performScrollTo().performClick()
        ui.waitUntil(timeout) {
            ui.onAllNodesWithTag("next-cell").fetchSemanticsNodes().isNotEmpty()
        }
        ui.onNodeWithTag("next-cell").performScrollTo().performClick()
        ui.onNodeWithTag("place").performClick()
        ui.waitUntil(timeout) {
            ui.onAllNodesWithTag("action-pass").fetchSemanticsNodes().isNotEmpty()
        }
        ui.onNodeWithTag("action-pass").performClick()
        ui.onNodeWithTag("confirm-action").performClick()
        ui.waitUntil(timeout) {
            ui.onAllNodesWithTag("confirm-action").fetchSemanticsNodes().isEmpty()
        }
        ui.onNodeWithTag("native-board").assertExists()
    }
}
