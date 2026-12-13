package org.tundraclans.game

import android.graphics.Bitmap
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModelProvider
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
@Config(sdk = [35], qualifiers = "en-rUS-w320dp-h569dp-port-mdpi")
class MinimumHeaderTest {
    @get:Rule val ui = createAndroidComposeRule<GameActivity>()

    private fun tag(id: String) = ui.onNodeWithTag(id)

    private fun awaitLandscape() {
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("camp-landscape", useUnmergedTree = true)
                .fetchSemanticsNodes()
                .isNotEmpty()
        }
        ui.waitForIdle()
        val image =
            ui.onNodeWithTag("camp-landscape", useUnmergedTree = true)
                .captureToImage()
                .asAndroidBitmap()
        val colors = hashSetOf<Int>()
        for (y in 0 until image.height step 4) for (x in 0 until image.width step 4) colors.add(
            image.getPixel(x, y)
        )
        assertTrue("The actual northern panorama must be painted", colors.size > 500)
    }

    private fun capture(file: String) {
        ui.waitForIdle()
        val out = File("build/reports/minimum-header", "$file.png")
        out.parentFile!!.mkdirs()
        out.outputStream().use {
            assertTrue(
                ui.onRoot()
                    .captureToImage()
                    .asAndroidBitmap()
                    .compress(Bitmap.CompressFormat.PNG, 100, it)
            )
        }
    }

    // At the minimum phone width both navigation targets retain their native
    // hit area without vertically wrapping the toolbar or burying the hero.
    @Test
    fun smallCampAndSetupKeepOneRowAndUsableNavigation() {
        val header = tag("camp-toolbar")
        header.assertHeightIsEqualTo(48.dp)
        val left =
            tag("guide")
                .assertContentDescriptionEquals("Guide")
                .assertWidthIsEqualTo(48.dp)
                .assertHeightIsEqualTo(48.dp)
        val right =
            tag("settings")
                .assertContentDescriptionEquals("Settings")
                .assertWidthIsEqualTo(48.dp)
                .assertHeightIsEqualTo(48.dp)
        assertEquals(
            left.fetchSemanticsNode().boundsInRoot.top,
            right.fetchSemanticsNode().boundsInRoot.top,
        )
        tag("camp").assertTextContains("Tundra Clans")
        tag("new-local").assertIsDisplayed()
        awaitLandscape()
        capture("phone-camp")
        left.performClick()
        tag("close-sheet").assertIsDisplayed().performClick()
        right.performClick()
        tag("close-sheet").assertIsDisplayed().performClick()
        tag("new-local").performClick()
        header.assertHeightIsEqualTo(48.dp)
        tag("player-0").performScrollTo().assertIsDisplayed()
        tag("deal").performScrollTo().assertIsDisplayed()
        capture("phone-setup")
        tag("camp").performClick()
        tag("new-local").assertIsDisplayed()
    }

    // Allow Russian hero text and both buttons to take more height at 200%.
    // Horizontal action targets stay distinct and the local form can scroll.
    @Test
    fun largeRussianHomeRetainsBothModesAndFields() {
        val a = ui.activity
        val model = ui.runOnIdle { ViewModelProvider(a)[TableModel::class.java] }
        ui.runOnUiThread {
            a.setContent {
                CampTheme("ru") {
                    CompositionLocalProvider(LocalDensity provides Density(1f, 2f)) {
                        NativeApp(model, {}, {})
                    }
                }
            }
        }
        tag("guide").assertContentDescriptionEquals("Правила").assertWidthIsEqualTo(48.dp)
        tag("settings").assertContentDescriptionEquals("Настройки").assertIsDisplayed()
        assertTrue(tag("camp-toolbar").fetchSemanticsNode().boundsInRoot.height <= 116)
        awaitLandscape()
        tag("new-local").performScrollTo().assertTextContains("За одним столом").assertIsDisplayed()
        tag("online").performScrollTo().assertTextContains("По сети").assertIsDisplayed()
        capture("phone-large-ru")
        tag("pack-hg-classic").performScrollTo().performClick()
        tag("new-local").performScrollTo().performClick()
        for ((deck, label) in
            listOf(
                "new-horizons" to "Новые горизонты · 97",
                "ancient-trails" to "Древние тропы · 95",
            )) {
            val option =
                tag("deck-$deck").performScrollTo().assertIsDisplayed().assertTextContains(label)
            assertTrue(
                "Long Russian edition names get more than half the pane, not a few letters per line",
                option.fetchSemanticsNode().boundsInRoot.width > 160,
            )
        }
        tag("deck-ancient-trails").performClick().assertIsSelected()
        capture("phone-ru-editions")
        tag("player-1").performScrollTo().performTextReplacement("Ива")
        tag("deal").performScrollTo().assertIsEnabled()
        tag("settings").performClick()
        tag("close-sheet").performClick()
        tag("player-1").performScrollTo().assertTextContains("Ива")
    }

    // The local width of a tablet pane and the translated text determine
    // presentation, including a busy online table with unread messages.
    @Test
    @Config(qualifiers = "ru-rRU-w852dp-h620dp-land-mdpi")
    fun splitWindowKeepsReadableModeAndAllOnlineActions() {
        val a = ui.activity
        var width by mutableIntStateOf(320)
        var last: CampAction? = null
        ui.runOnUiThread {
            a.setContent {
                CampTheme("ru") {
                    CompositionLocalProvider(LocalDensity provides Density(1f, 1.65f)) {
                        Box(Modifier.width(width.dp)) {
                            CampHeader(
                                "HG Classic",
                                {},
                                listOf(CampAction.Chat, CampAction.Menu),
                                { last = it },
                                28,
                                true,
                            )
                        }
                    }
                }
            }
        }
        tag("camp").assertTextContains("HG Classic")
        val chat = tag("chat").assertContentDescriptionEquals("Чат, непрочитанных сообщений: 28")
        val menu = tag("table-menu").assertContentDescriptionEquals("Меню стола")
        assertFalse(
            chat.fetchSemanticsNode().boundsInRoot.overlaps(menu.fetchSemanticsNode().boundsInRoot)
        )
        chat.performClick()
        assertEquals(CampAction.Chat, last)
        menu.performClick()
        assertEquals(CampAction.Menu, last)
        capture("split-table")
        ui.runOnUiThread { width = 820 }
        tag("chat").assertTextContains("Чат · 28")
        tag("table-menu").assertTextContains("Меню стола")
        capture("wide-table")
    }

    private fun openFourRoleTable(): TableModel {
        val a = ui.activity
        val model = ui.runOnIdle { ViewModelProvider(a)[TableModel::class.java] }
        val record =
            """{"format":1,"version":1,"mode":"tundra-clans","seed":"android-camp-137","catalog":"06388854","deck":"new-horizons","players":["Cedar","Ember"],"moves":[{"type":"place","x":0,"y":-1,"rotation":2}]}"""
        ui.runOnUiThread { model.imported(record) }
        tag("confirm-import").performClick()
        val board =
            hasTestTag("native-board") and SemanticsMatcher.expectValue(MapArtworkReady, true)
        ui.waitUntil(20_000) { ui.onAllNodes(board).fetchSemanticsNodes().isNotEmpty() }
        return model
    }

    // At 320dp the whole strip stays inside the actual board throughout this
    // restored role phase. A neighbouring occupied cell cannot displace it
    // onto either toolbar, and the scoped legend remains scrollable.
    @Test
    fun compactRoleLegendAndActionsRemainReachable() {
        val model = openFourRoleTable()
        var first: androidx.compose.ui.geometry.Rect? = null
        repeat(5) {
            ui.mainClock.advanceTimeBy(32)
            val map = tag("native-board").fetchSemanticsNode().config[MapViewportGeometry]
            val tools =
                tag("tile-tools")
                    .assertWidthIsEqualTo(202.dp)
                    .assertHeightIsEqualTo(48.dp)
                    .fetchSemanticsNode()
                    .boundsInWindow
            assertEquals("Visible full-width strip", 202f, tools.width, .01f)
            assertEquals("Visible full-height strip", 48f, tools.height, .01f)
            assertEquals(tools, tools.intersect(map.bounds))
            assertFalse(tools.overlaps(map.rect(model.local!!.latest.cell)))
            for (id in
                listOf(
                    "camp-toolbar",
                    "table-menu",
                    "zoom-in",
                    "zoom-out",
                    "fit-board",
                )) assertFalse(tools.overlaps(tag(id).fetchSemanticsNode().boundsInWindow))
            if (first != null)
                assertEquals("The stable camera cannot oscillate the strip", first, tools)
            if (first == null) {
                val file = File("build/reports/minimum-header/four-role-bounds.txt")
                file.parentFile!!.mkdirs()
                file.writeText(
                    "Board ${map.bounds}\nActive tile ${map.rect(model.local!!.latest.cell)}\nStrip $tools\nHeader ${tag("camp-toolbar").fetchSemanticsNode().boundsInWindow}\n"
                )
            }
            first = tools
        }
        for (role in listOf("hunter", "fisher", "hut", "gatherer")) tag("legend-$role")
            .performScrollTo()
            .assertIsDisplayed()
        tag("table-menu").assertIsDisplayed()
        capture("phone-four-roles")
        assertEquals(1, model.local!!.record.getJSONArray("moves").length())
    }

    // A real split pane narrower than a 202dp strip has no partial floating
    // buttons. Selecting via the tray survives resizing and commits only
    // through explicit confirmation, using exactly the original move ID.
    @Test
    fun impossibleStripUsesTrayAcrossResizing() {
        val model = openFourRoleTable()
        val a = ui.activity
        var width by mutableIntStateOf(208)
        ui.runOnUiThread {
            a.setContent {
                CampTheme("en") {
                    Box(Modifier.width(width.dp).fillMaxHeight()) {
                        TableScreen(model, model.local!!, null) {}
                    }
                }
            }
        }
        tag("tile-tools").assertDoesNotExist()
        val record = model.local!!.record.toString()
        tag("confirm-action").assertIsNotEnabled()
        tag("action-pass").assertIsDisplayed().performClick()
        tag("confirm-action").assertIsEnabled()
        val pass = tag("action-pass").fetchSemanticsNode().boundsInWindow
        val confirm = tag("confirm-action").fetchSemanticsNode().boundsInWindow
        assertTrue(
            "Long tray actions must remain legible",
            confirm.top >= pass.bottom && confirm.width > 150,
        )
        assertEquals(record, model.local!!.record.toString())
        capture("impossible-width-tray")
        ui.runOnUiThread { width = 320 }
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("tile-tools").fetchSemanticsNodes().isNotEmpty()
        }
        tag("action-pass").assertIsSelected()
        val f = tag("tile-tools").fetchSemanticsNode().boundsInWindow
        assertEquals(
            f,
            f.intersect(
                tag("native-board").fetchSemanticsNode().config[MapViewportGeometry].bounds
            ),
        )
        ui.runOnUiThread { width = 208 }
        tag("tile-tools").assertDoesNotExist()
        tag("confirm-action").assertIsDisplayed().performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("hand-tile").fetchSemanticsNodes().isNotEmpty()
        }
        val moves = model.local!!.record.getJSONArray("moves")
        assertEquals(2, moves.length())
        assertEquals("pass", moves.getJSONObject(1).getString("id"))
    }

    // At 320dp / 200% type each language and both historic skin families
    // are fully reachable by vertical scrolling. There is no hidden sideways
    // strip, clipped button or replacement of a selected catalog.
    @Test
    fun settingsExposeWholeHistoricChipsAtLargeType() {
        val a = ui.activity
        val model = ui.runOnIdle { ViewModelProvider(a)[TableModel::class.java] }
        ui.runOnUiThread {
            model.updatePrefs(model.prefs.copy(mode = CLASSIC, deck = NEW_DECK, language = "en"))
        }
        var standardWidth = 0f
        fun checkChips(early: Boolean) {
            tag("settings").performClick()
            val sideways =
                SemanticsMatcher.keyIsDefined(
                    androidx.compose.ui.semantics.SemanticsProperties.HorizontalScrollAxisRange
                )
            for (lang in listOf("en", "ru")) {
                tag("lang-$lang").performScrollTo().performClick().assertIsSelected()
                assertTrue(ui.onAllNodes(sideways).fetchSemanticsNodes().isEmpty())
                val options =
                    if (early) listOf("first-light", "trail-map")
                    else listOf("woodcut", "living-ink", "scout-marks", "trail-map")
                val dialog = ui.onNode(isDialog()).fetchSemanticsNode().boundsInWindow
                for (id in
                    listOf("lang-system", "lang-ru", "lang-en") + options.map { "skin-$it" }) {
                    val chip = tag(id).performScrollTo().assertIsDisplayed()
                    val visible = chip.fetchSemanticsNode().boundsInWindow
                    if (!early && lang == "en" && id == "skin-trail-map")
                        assertTrue(
                            "The dialog itself must use large system type",
                            visible.width > standardWidth + 12,
                        )
                    assertEquals(visible, visible.intersect(dialog))
                    assertEquals(
                        "The entire chip fits in this pane",
                        chip.fetchSemanticsNode().size.width.toFloat(),
                        visible.width,
                        1f,
                    )
                }
                tag("skin-trail-map").performClick().assertIsSelected()
                capture("phone-settings-" + (if (early) "early" else "modern") + "-" + lang)
                tag("close-sheet").assertIsDisplayed()
            }
            tag("close-sheet").performClick()
        }
        tag("settings").performClick()
        val first = tag("skin-woodcut").assertIsDisplayed().fetchSemanticsNode().boundsInWindow
        val last = tag("skin-trail-map").assertIsDisplayed().fetchSemanticsNode().boundsInWindow
        standardWidth = last.width
        assertTrue(
            "All memorial skins are visible without sideways scrolling",
            last.top >= first.bottom,
        )
        capture("phone-settings-all-art")
        tag("close-sheet").performClick()
        val standard = org.robolectric.RuntimeEnvironment.getFontScale()
        try {
            org.robolectric.RuntimeEnvironment.setFontScale(2f)
            ui.activityRule.scenario.recreate()
            ui.waitForIdle()
            assertEquals(2f, ui.activity.resources.configuration.fontScale, .001f)
            checkChips(false)
            tag("new-local").performScrollTo().performClick()
            tag("deck-ancient-trails").performScrollTo().performClick()
            tag("camp").performClick()
            checkChips(true)
            val active = ui.runOnIdle { ViewModelProvider(ui.activity)[TableModel::class.java] }
            assertEquals(OLD_DECK, active.prefs.deck)
        } finally {
            org.robolectric.RuntimeEnvironment.setFontScale(standard)
        }
    }

    // Record the actual draw commands as well as native pixels. This rejects
    // subpixel stroked paths even on newer Skia versions which can render them.
    @Test
    fun roleInkUsesFullSizedFilledGeometryForOlderHardware() {
        for (clan in listOf<Int?>(null, ClanColors[1].toArgb())) {
            val prints = mutableSetOf<List<Int>>()
            for (role in listOf("fisher", "hunter", "gatherer", "hut")) {
                val bmp = Bitmap.createBitmap(32, 32, Bitmap.Config.ARGB_8888)
                var shapes = 0
                val canvas =
                    object : android.graphics.Canvas(bmp) {
                        override fun drawPath(path: Path, paint: Paint) {
                            val bounds = RectF()
                            path.computeBounds(bounds, true)
                            assertTrue(
                                "Role has genuine source geometry",
                                bounds.width() > 45 && bounds.height() > 45,
                            )
                            assertEquals(Paint.Style.FILL, paint.style)
                            shapes++
                            super.drawPath(path, paint)
                        }
                    }
                drawRoleMarker(
                    canvas,
                    Paint(Paint.ANTI_ALIAS_FLAG),
                    16f,
                    16f,
                    14f,
                    role,
                    false,
                    clan,
                )
                assertEquals(1, shapes)
                val ink = if (clan == null) 0xffffe7b4.toInt() else 0xff172d26.toInt()
                val inside = (7..24).flatMap { y -> (7..24).map { x -> bmp.getPixel(x, y) } }
                assertTrue("Actual ink inside the badge", inside.count { it == ink } > 4)
                prints.add(inside)
            }
            assertEquals(4, prints.size)
        }
    }
}
