package org.tundraclans.game

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.graphics.Color
import android.os.Build
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.AndroidComposeTestRule
import androidx.lifecycle.ViewModelProvider
import java.io.File
import kotlin.math.abs
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*

// Compare every field. The only other admissible seat is the existing completed, named lake
// acceptance fixture; always restore that exact record through the normal importer.
internal fun sameFixture(a: Any?, b: Any?): Boolean =
    when {
        a is JSONObject && b is JSONObject ->
            a.length() == b.length() &&
                a.keys().asSequence().all { b.has(it) && sameFixture(a.get(it), b.get(it)) }
        a is JSONArray && b is JSONArray ->
            a.length() == b.length() &&
                (0 until a.length()).all { sameFixture(a.get(it), b.get(it)) }
        else -> a == b
    }

internal fun exerciseArchivedWoodcut(
    ui: AndroidComposeTestRule<*, GameActivity>,
    capture: (String) -> Unit,
) {
    val activity = ui.activity
    assertEquals("org.tundraclans.game.smoke", activity.packageName)
    assertTrue("Disposable emulator required", Build.HARDWARE in setOf("ranchu", "goldfish"))
    assertEquals(
        PackageManager.PERMISSION_DENIED,
        activity.checkSelfPermission(Manifest.permission.INTERNET),
    )
    val disk = activity.getSharedPreferences("native-table-v1", Context.MODE_PRIVATE)
    val archive =
        JSONObject(
            """{"format":1,"version":1,"catalog":"06388854","deck":"new-horizons","mode":"hg-classic","seed":8,"players":["QA archive first","QA archive second"],"moves":[]}"""
        )
    val place = JSONObject("""{"type":"place","x":0,"y":1,"rotation":1}""")
    val fisher = JSONObject("""{"type":"action","id":"fisher:0"}""")
    fun replay(count: Int) =
        JSONObject(archive.toString()).put("moves", JSONArray(listOf(place, fisher).take(count)))
    val lake =
        JSONObject(
            """{"format":1,"version":1,"catalog":"06388854","deck":"new-horizons","mode":"tundra-clans","seed":"android-water-162","players":["QA lake first","QA lake second"],"moves":[{"type":"place","x":0,"y":-1,"rotation":0},{"type":"action","id":"pass"}]}"""
        )
    val previous = disk.getString("local", null)?.let(::JSONObject)
    val restoreLake = sameFixture(previous, lake)
    fun own(record: JSONObject?) = (0..2).any { sameFixture(record, replay(it)) }
    check(previous == null || own(previous) || restoreLake) {
        "Use a fresh disposable profile or the completed smoke lake fixture. The existing game was retained."
    }
    val model = ui.runOnIdle { ViewModelProvider(activity)[TableModel::class.java] }
    check(model.prefs.skin == "woodcut" && !model.prefs.tilt && model.prefs.roleZoom) {
        "Use the default Woodcut smoke settings."
    }
    val board = ui.onNodeWithTag("native-board")
    fun importRecord(record: JSONObject) {
        ui.waitUntil(45_000) {
            ui.onRoot().fetchSemanticsNode()
            !model.busy
        }
        ui.runOnUiThread { model.imported(record.toString()) }
        val accept = hasTestTag("confirm-import") and isEnabled()
        ui.waitUntil(45_000) { ui.onAllNodes(accept).fetchSemanticsNodes().size == 1 }
        ui.onNode(accept).performClick()
        ui.waitUntil(45_000) {
            ui.onAllNodesWithTag("native-board").fetchSemanticsNodes().isNotEmpty() &&
                !model.busy &&
                sameFixture(disk.getString("local", null)?.let(::JSONObject), record)
        }
    }
    val id = "REG_RIVER_STRAIGHT_NS_FOREST_W_E_DEER_02"
    val cell = Cell(0, 1)
    fun map() = board.fetchSemanticsNode().config[MapViewportGeometry]
    fun visibleFish(name: String) {
        capture(name)
        val view = map()
        val tile = view.rect(cell)
        val screen = BitmapFactory.decodeFile(File(activity.filesDir, name).path)
        val offsets = ui.runOnIdle {
            val a = IntArray(2)
            val b = IntArray(2)
            activity.window.decorView.getLocationOnScreen(a)
            activity.window.decorView.getLocationInWindow(b)
            Offset((a[0] - b[0]).toFloat(), (a[1] - b[1]).toFloat())
        }
        try {
            // The authored SVG's fish body is #bf5837, inside this specific box of the 384px
            // authored raster. Count warm body pixels in the actual screen, independent of atlas
            // parsing.
            val left = tile.left + offsets.x
            val top = tile.top + offsets.y
            var body = 0
            for (y in top.toInt() until (top + tile.height).toInt()) for (x in
                left.toInt() until (left + tile.width).toInt()) {
                val a =
                    Anchor(
                            ((x + .5f - left) / tile.width - .008f) / .984f,
                            ((y + .5f - top) / tile.height - .008f) / .984f,
                        )
                        .rotated(3)
                if (a.x !in 123f / 256..135f / 256 || a.y !in 53f / 256..78f / 256) continue
                val pixel = screen.getPixel(x, y)
                if (
                    abs(Color.red(pixel) - 191) <= 38 &&
                        abs(Color.green(pixel) - 88) <= 30 &&
                        abs(Color.blue(pixel) - 55) <= 30
                )
                    body++
            }
            assertTrue("The original Woodcut fish body is concealed", body >= 2)
        } finally {
            screen.recycle()
        }
    }
    try {
        importRecord(archive)
        assertEquals(id, model.local!!.hand)
        val first = map()
        board.performTouchInput { click(first.rect(cell).center - first.origin) }
        ui.onNodeWithTag("preview-right").performClick()
        val placeButton = ui.onNodeWithTag("place")
        val point = placeButton.fetchSemanticsNode().boundsInWindow.center
        val staged = map()
        val toolbar = ui.onNodeWithTag("tile-tools").fetchSemanticsNode().boundsInWindow
        val density = activity.resources.displayMetrics.density
        placeButton.assertIsEnabled().performClick()
        ui.waitUntil(45_000) {
            if (ui.onAllNodesWithTag("map-role-fisher:0").fetchSemanticsNodes().isEmpty())
                return@waitUntil false
            val focus =
                focusForRoleSites(
                    ConfirmedAnchor(cell, staged, toolbar, 5f * density),
                    markers(model.local!!),
                    density,
                )
            focus != null &&
                map().camera.unit >= 170 * density &&
                abs(focus.camera.unit - map().camera.unit) <= 1.5f
        }
        val pass = ui.onNodeWithTag("action-pass").fetchSemanticsNode().boundsInWindow.center
        assertEquals(point.x, pass.x, 2f * activity.resources.displayMetrics.density)
        assertEquals(point.y, pass.y, 2f * activity.resources.displayMetrics.density)
        val site = ui.onNodeWithTag("map-role-fisher:0")
        site.performTouchInput { down(center) }
        try {
            visibleFish("native-woodcut-choice.png")
        } finally {
            site.performTouchInput { up() }
        }
        site.assertIsSelected()
        ui.onNodeWithTag("confirm-action").assertIsEnabled().performClick()
        ui.waitUntil(45_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty() &&
                sameFixture(model.local?.record, replay(2))
        }
        assertEquals(0, model.local!!.board.single { it.cell == cell }.piece!!.connection)
        visibleFish("native-woodcut-occupied.png")
    } finally {
        if (restoreLake) {
            val current = disk.getString("local", null)?.let(::JSONObject)
            if (!sameFixture(current, previous)) {
                check(own(current)) { "An unrelated save was retained." }
                importRecord(previous!!)
            }
        }
    }
}
