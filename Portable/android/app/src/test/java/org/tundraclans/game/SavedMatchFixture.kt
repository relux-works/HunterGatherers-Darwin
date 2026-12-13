package org.tundraclans.game

import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.isEnabled
import androidx.compose.ui.test.junit4.AndroidComposeTestRule
import androidx.compose.ui.test.performClick
import androidx.lifecycle.ViewModelProvider

/** Compose can be idle while the native rules worker is still replaying the saved table. */
internal fun AndroidComposeTestRule<*, GameActivity>.resumeSavedMatch() {
    val model = runOnIdle { ViewModelProvider(activity)[TableModel::class.java] }
    val ready = hasTestTag("resume-local") and isEnabled()
    waitUntil("The saved match presents an enabled Resume action", 20_000) {
        val resumeAvailable = onAllNodes(ready).fetchSemanticsNodes().size == 1
        runOnIdle {
            check(!model.unreadableSave) { "The native model could not restore the seeded match." }
            check(model.busy || model.local != null) { "No seeded match was available to restore." }
        }
        resumeAvailable
    }
    onNode(ready).performClick()
}
