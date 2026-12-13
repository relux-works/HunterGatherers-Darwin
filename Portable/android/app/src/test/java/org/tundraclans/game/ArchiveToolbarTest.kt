package org.tundraclans.game

import android.app.Application
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.RippleDrawable
import android.view.ContextThemeWrapper
import android.view.View
import android.widget.Button
import android.widget.LinearLayout
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.util.Locale
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w320dp-h569dp-port-mdpi")
class ArchiveToolbarTest {
    // The real archive Activity still exposes both named platform buttons and
    // its original return result. This host check does not exercise a WebView provider.
    @Test
    fun nativeCampReturnsFromTheRealArchiveActivity() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val controller =
            org.robolectric.Robolectric.buildActivity(
                    LegacyActivity::class.java,
                    ArchiveVisit.intent(app),
                )
                .setup()
        try {
            val activity = controller.get()
            val actions =
                listOf(R.string.archive_back, R.string.archive_import).map { id ->
                    val views = ArrayList<View>()
                    activity.window.decorView.findViewsWithText(
                        views,
                        activity.getString(id),
                        View.FIND_VIEWS_WITH_TEXT,
                    )
                    assertEquals(1, views.size)
                    views.single() as Button
                }
            assertNotSame(actions[0], actions[1])
            assertTrue(actions[0].performClick())
            assertTrue(activity.isFinishing)
            assertEquals(
                LegacyActivity.RETURNED,
                org.robolectric.Shadows.shadowOf(activity).resultCode,
            )
        } finally {
            controller.pause().stop().destroy()
        }
    }

    private fun toolbar(
        language: String,
        scale: Float,
        back: () -> Unit = {},
        transfer: () -> Unit = {},
    ): ArchiveToolbar {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val config =
            Configuration(app.resources.configuration).apply {
                setLocale(Locale.forLanguageTag(language))
                densityDpi = 160
                fontScale = scale
            }
        val ctx = ContextThemeWrapper(app.createConfigurationContext(config), R.style.TundraTheme)
        return ArchiveToolbar(ctx, back, transfer)
    }

    private fun render(bar: ArchiveToolbar, width: Int, file: String) {
        bar.measure(
            View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(480, View.MeasureSpec.AT_MOST),
        )
        bar.layout(0, 0, width, bar.measuredHeight)
        val metrics = File("build/reports/archive-toolbar", "$file.txt")
        metrics.parentFile!!.mkdirs()
        metrics.writeText(
            "width=$width height=${bar.height} orientation=${bar.orientation} " +
                (0 until bar.childCount)
                    .map { bar.getChildAt(it) }
                    .filterIsInstance<Button>()
                    .joinToString { "target=${it.width}x${it.height}, font=${it.textSize}" }
        )
        val bitmap = Bitmap.createBitmap(width, bar.height, Bitmap.Config.ARGB_8888)
        bar.draw(Canvas(bitmap))
        val out = File("build/reports/archive-toolbar", "$file.png")
        out.parentFile!!.mkdirs()
        out.outputStream().use { assertTrue(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
    }

    private fun exactButton(bar: ArchiveToolbar, text: Int): Button {
        val label = bar.resources.getString(text)
        val matching = ArrayList<View>()
        bar.findViewsWithText(matching, label, View.FIND_VIEWS_WITH_TEXT)
        assertEquals(1, matching.size)
        val button = matching.single() as Button
        assertEquals(label, button.text.toString())
        assertEquals(label, button.layout.text.toString())
        assertTrue(button.isClickable && button.isFocusable)
        assertTrue(button.width >= 48 && button.height >= 48)
        assertTrue(button.left >= bar.paddingLeft && button.right <= bar.width - bar.paddingRight)
        assertTrue(button.top >= bar.paddingTop && button.bottom <= bar.height - bar.paddingBottom)
        for (i in 0 until button.layout.lineCount) assertEquals(
            0,
            button.layout.getEllipsisCount(i),
        )
        assertTrue(
            button.compoundDrawablesRelative[0] != null && button.background is RippleDrawable
        )
        assertEquals("android.widget.Button", button.accessibilityClassName.toString())
        return button
    }

    // Both genuine native actions are complete, distinct, focusable controls,
    // found using exactly the historical archive runner's text semantics.
    @Test
    fun ordinaryPhoneKeepsTheOriginalActionsInOneQuietRow() {
        var camp = 0
        var imports = 0
        for (lang in listOf("en", "ru")) {
            val bar = toolbar(lang, 1f, { camp++ }, { imports++ })
            render(bar, 320, "regular-$lang")
            val back = exactButton(bar, R.string.archive_back)
            val take = exactButton(bar, R.string.archive_import)
            assertEquals(LinearLayout.HORIZONTAL, bar.orientation)
            assertEquals(52, bar.height)
            assertTrue(back.right <= take.left)
            val previous = imports
            assertTrue(back.performClick())
            assertEquals(previous, imports)
            assertTrue(take.performClick())
            assertEquals(previous + 1, imports)
        }
        assertEquals(2, camp)
        assertEquals(2, imports)
    }

    // The same toolbar reacts to narrow/wide window remeasurement. With
    // large Russian type it preserves both translated labels without overlap,
    // cutting the text, shrinking the font, or firing either action.
    @Test
    fun systemFontAndRotationReflowWithoutLosingTapTargets() {
        var clicks = 0
        val normal = toolbar("ru", 1f)
        render(normal, 320, "comparison-ru")
        val bar = toolbar("ru", 2f, { clicks++ }, { clicks++ })
        render(bar, 280, "large-ru-narrow")
        val back = exactButton(bar, R.string.archive_back)
        val take = exactButton(bar, R.string.archive_import)
        assertEquals(LinearLayout.VERTICAL, bar.orientation)
        assertTrue(back.bottom <= take.top)
        assertTrue(take.textSize > 1.4f * exactButton(normal, R.string.archive_import).textSize)
        render(bar, 720, "large-ru-landscape")
        assertEquals(LinearLayout.HORIZONTAL, bar.orientation)
        assertTrue(
            exactButton(bar, R.string.archive_back).right <=
                exactButton(bar, R.string.archive_import).left
        )
        assertEquals(0, clicks)
    }
}
