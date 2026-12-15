package org.tundraclans.game

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.AndroidComposeTestRule
import androidx.lifecycle.ViewModelProvider
import java.security.MessageDigest
import kotlin.math.abs
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*

// The optional device test only replaces an empty slot, this specific fixture, or the exact
// ordinary smoke-test record previously witnessed by this offline app. Guard both imports
// again inside their actual button action so another pending provider cannot be confirmed.
internal fun exerciseAtelier(
    ui: AndroidComposeTestRule<*, GameActivity>,
    capture: (String, Boolean) -> Unit,
) {
    val activity = ui.activity
    assertEquals("org.tundraclans.game.smoke", activity.packageName)
    assertTrue("Disposable emulator required", Build.HARDWARE in setOf("ranchu", "goldfish"))
    assertEquals(
        PackageManager.PERMISSION_DENIED,
        activity.checkSelfPermission(Manifest.permission.INTERNET),
    )
    val store = activity.getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)
    val journal = activity.getSharedPreferences("native-smoke-witness", Context.MODE_PRIVATE)
    val previous = store.getString("local", null)
    val witnessed = journal.getString("saved", null)
    val record =
        JSONObject(
            """{"format":1,"version":1,"catalog":"06388854","deck":"new-horizons","mode":"hg-classic","seed":7,"players":["QA atelier first","QA atelier second"],"moves":[]}"""
        )
    val place = JSONObject("""{"type":"place","x":0,"y":-1,"rotation":2}""")
    val fisher = JSONObject("""{"type":"action","id":"fisher:0"}""")
    fun replay(n: Int) =
        JSONObject(record.toString()).put("moves", JSONArray(listOf(place, fisher).take(n)))
    fun ours(raw: String?) = raw != null && (0..2).any { sameFixture(JSONObject(raw), replay(it)) }
    val smoke =
        witnessed?.let(::JSONObject)?.takeIf {
            it.optString("catalog") == "06388854" &&
                it.optInt("version") == 1 &&
                sameFixture(it.optJSONArray("players"), JSONArray(listOf("North", "River"))) &&
                it.optJSONArray("moves")?.length() == 2
        }
    check(previous == null || ours(previous) || (smoke != null && previous == witnessed)) {
        "Use an empty or specifically witnessed disposable smoke save. The other table was retained."
    }
    // A prior interrupted run may recover its original ordinary fixture, but never a stale
    // witness from an unrelated earlier table. Persist only the digest of the admitted record.
    val receiptKey = "atelier-active-smoke-digest"
    fun digest(raw: String) =
        MessageDigest.getInstance("SHA-256").digest(raw.toByteArray()).joinToString("") {
            "%02x".format(it)
        }
    val receipt = witnessed?.takeIf { smoke != null }?.let(::digest)
    val restore =
        when {
            previous != null && previous == witnessed && receipt != null -> {
                check(journal.edit().putString(receiptKey, receipt).commit())
                previous
            }
            ours(previous) && receipt != null && journal.getString(receiptKey, null) == receipt ->
                witnessed
            else -> null
        }
    val model = ui.runOnIdle { ViewModelProvider(activity)[TableModel::class.java] }
    val initialSeries = model.prefs.classicSeries
    fun node(tag: String) = ui.onNodeWithTag(tag)
    fun accept(expected: String?, desired: JSONObject) {
        ui.waitUntil(45_000) {
            ui.onRoot().fetchSemanticsNode()
            !model.busy
        }
        ui.runOnUiThread {
            check(store.getString("local", null) == expected && model.pendingImport == null)
            model.imported(desired.toString())
        }
        val confirm = hasTestTag("confirm-import") and isEnabled()
        ui.waitUntil(45_000) { ui.onAllNodes(confirm).fetchSemanticsNodes().size == 1 }
        ui.onNode(confirm).performSemanticsAction(SemanticsActions.OnClick) { click ->
            check(
                store.getString("local", null) == expected &&
                    sameFixture(model.pendingImport, desired) &&
                    !model.busy
            ) {
                "A changed save or confirmation was retained."
            }
            assertTrue(click())
        }
        ui.waitUntil(45_000) {
            ui.onAllNodesWithTag("native-board").fetchSemanticsNodes().isNotEmpty() &&
                !model.busy &&
                store.getString("local", null)?.let { sameFixture(JSONObject(it), desired) } == true
        }
    }
    try {
        accept(previous, record)
        val opening = store.getString("local", null)
        node("table-menu").performClick()
        node("settings").performScrollTo().performClick()
        node("atelier-gallery").performScrollTo().performClick()
        ui.waitUntil(45_000) {
            AtelierSeries.entries.all {
                ui.onAllNodesWithTag("atelier-preview-${it.key}", useUnmergedTree = true)
                    .fetchSemanticsNodes()
                    .isNotEmpty()
            }
        }
        node("atelier-aurora").performScrollTo().performClick().assertIsSelected()
        capture("native-atelier-gallery.png", false)
        node("close-sheet").performClick()
        node("close-sheet").performClick()
        assertEquals(opening, store.getString("local", null))
        val board = node("native-board")
        fun view() = board.fetchSemanticsNode().config[MapViewportGeometry]
        val cell = Cell(0, -1)
        val before = view()
        board.performTouchInput { click(before.rect(cell).center - before.origin) }
        repeat(2) { node("preview-right").performClick() }
        val staged = view()
        val toolbar = node("tile-tools").fetchSemanticsNode().boundsInWindow
        node("place").assertIsEnabled().performClick()
        val density = activity.resources.displayMetrics.density
        ui.waitUntil(45_000) {
            if (ui.onAllNodesWithTag("map-role-fisher:0").fetchSemanticsNodes().isEmpty())
                return@waitUntil false
            val g = model.local!!
            val painted =
                atelierPositions(
                    AtelierSeries.Aurora,
                    model.art.cachedDefinitions(g.deck)!!,
                    model.art.unavailableAtelier.value,
                )
            val plan =
                focusForRoleSites(
                    ConfirmedAnchor(cell, staged, toolbar, 5f * density),
                    markers(g, painted),
                    density,
                )
            board.fetchSemanticsNode().config[MapArtworkReady] &&
                (plan == null || abs(view().camera.unit - plan.camera.unit) <= 1.5f)
        }
        val site = node("map-role-fisher:0")
        site.performTouchInput { down(center) }
        try {
            capture("native-atelier-choice.png", true)
        } finally {
            site.performTouchInput { up() }
        }
        site.assertIsSelected()
        node("confirm-action").assertIsEnabled().performClick()
        ui.waitUntil(45_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty() &&
                sameFixture(model.local?.record, replay(2))
        }
        assertEquals(0, model.local!!.latest.piece!!.connection)
        capture("native-atelier-occupied.png", true)
    } finally {
        ui.runOnUiThread {
            if (
                model.prefs.classicSeries == AtelierSeries.Aurora &&
                    initialSeries != AtelierSeries.Aurora &&
                    ours(store.getString("local", null))
            )
                model.updatePrefs(model.prefs.copy(classicSeries = initialSeries))
        }
        val current = store.getString("local", null)
        if (restore != null && current != restore) {
            check(ours(current)) { "Another provider's save was retained." }
            accept(current, JSONObject(restore))
            assertEquals(restore, store.getString("local", null))
        }
        if (
            restore != null &&
                store.getString("local", null) == restore &&
                journal.getString(receiptKey, null) == receipt
        )
            check(journal.edit().remove(receiptKey).commit())
    }
}
