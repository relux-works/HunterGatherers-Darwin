package org.tundraclans.game

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.ComposeContentTestRule

/**
 * Drive the same explicit controls as a player. A staged empty cell need not fit the held angle and
 * must never be treated as an accepted move.
 */
internal fun ComposeContentTestRule.findFittingEarlyDraft() {
    val place = onNodeWithTag("place")
    repeat(24) {
        onNodeWithTag("next-cell").performScrollTo().performClick()
        repeat(4) {
            if (SemanticsProperties.Disabled !in place.fetchSemanticsNode().config) return
            onNodeWithTag("rotate").performScrollTo().performClick()
        }
    }
    error("No fitting early-game tile orientation was reached")
}
