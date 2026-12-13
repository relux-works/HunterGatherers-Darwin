package org.tundraclans.game

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

internal val Night = Color(0xff112623)
internal val Pine = Color(0xff1e352f)
internal val Paper = Color(0xfff4ead7)
internal val Soft = Color(0xffc0d0bf)
internal val Ember = Color(0xffe6b272)
internal val Ink = Color(0xff282116)
internal val ClanColors =
    listOf(
        Color(0xfff0bc66),
        Color(0xffee8e79),
        Color(0xffa0cf95),
        Color(0xff8ac5e0),
        Color(0xffcdb0df),
    )
internal val DisplayFace = FontFamily(Font(R.font.cormorant_garamond, weight = FontWeight.SemiBold))

internal class Words(val russian: Boolean) {
    operator fun invoke(en: String, ru: String) = if (russian) ru else en

    fun role(value: String) =
        when (value) {
            "hunter" -> invoke("Hunter", "Охотник")
            "gatherer" -> invoke("Gatherer", "Собиратель")
            "fisher" -> invoke("Fisher", "Рыбак")
            "hut" -> invoke("Hut", "Хижина")
            "recall" -> invoke("Recall figure", "Вернуть фигуру")
            else -> invoke("Leave empty", "Без фигуры")
        }
}

internal val LocalWords = staticCompositionLocalOf { Words(false) }

internal fun modeTitle(mode: String) = if (mode == CLASSIC) "HG Classic" else "Tundra Clans"

@Composable
internal fun deckTitle(deck: String): String {
    val w = LocalWords.current
    return if (deck == OLD_DECK) w("Ancient Trails · 95", "Древние тропы · 95")
    else w("New Horizons · 97", "Новые горизонты · 97")
}

@Composable
internal fun skinTitle(skin: String): String {
    val w = LocalWords.current
    return when (skin) {
        "living-ink" -> w("Living Ink", "Живые чернила")
        "scout-marks" -> w("Scout Marks", "Знаки разведчика")
        "trail-map" -> w("Trail Map", "Карта троп")
        else -> w("Woodcut", "Гравюра")
    }
}

@Composable
internal fun CampTheme(language: String, content: @Composable () -> Unit) {
    val configuration = androidx.compose.ui.platform.LocalConfiguration.current
    val russian =
        language == "ru" || language == "system" && configuration.locales[0].language == "ru"
    CompositionLocalProvider(LocalWords provides remember(russian) { Words(russian) }) {
        MaterialTheme(
            colorScheme =
                darkColorScheme(
                    primary = Ember,
                    onPrimary = Ink,
                    background = Night,
                    onBackground = Paper,
                    surface = Pine,
                    onSurface = Paper,
                    surfaceVariant = Color(0xff294237),
                    onSurfaceVariant = Soft,
                    outline = Color(0xff718675),
                    secondary = Color(0xffaacbb2),
                    error = Color(0xffffb1a2),
                ),
            content = content,
        )
    }
}

@Composable
internal fun Heading(text: String, modifier: Modifier = Modifier, large: Boolean = false) {
    Text(
        text,
        modifier,
        fontFamily = DisplayFace,
        fontSize = if (large) 42.sp else 29.sp,
        lineHeight = if (large) 44.sp else 31.sp,
        color = Paper,
        fontWeight = FontWeight.SemiBold,
    )
}

@Composable
internal fun Detail(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier, color = Soft, style = MaterialTheme.typography.bodyMedium)
}

@Composable
internal fun Primary(
    label: String,
    action: () -> Unit,
    tag: String,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
) {
    Button(
        onClick = action,
        enabled = enabled,
        modifier = modifier.heightIn(min = 48.dp).testTag(tag),
        shape = RoundedCornerShape(8.dp),
    ) {
        Text(label, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
internal fun Secondary(
    label: String,
    action: () -> Unit,
    tag: String,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
) {
    OutlinedButton(
        onClick = action,
        enabled = enabled,
        modifier = modifier.heightIn(min = 46.dp).testTag(tag),
        shape = RoundedCornerShape(8.dp),
    ) {
        Text(label, color = if (enabled) Paper else Soft.copy(alpha = .45f))
    }
}

@Composable
internal fun Sheet(title: String, close: () -> Unit, body: @Composable ColumnScope.() -> Unit) {
    androidx.compose.ui.window.Dialog(onDismissRequest = close) {
        Surface(
            shape = RoundedCornerShape(19.dp),
            color = Pine,
            modifier =
                Modifier.fillMaxWidth().heightIn(max = 680.dp).semantics {
                    testTagsAsResourceId = true
                },
        ) {
            Column {
                Row(
                    Modifier.fillMaxWidth()
                        .padding(start = 20.dp, end = 8.dp, top = 6.dp, bottom = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(
                        title,
                        Modifier.weight(1f).semantics { heading() },
                        fontFamily = DisplayFace,
                        fontWeight = FontWeight.SemiBold,
                        color = Paper,
                        style = MaterialTheme.typography.headlineSmall,
                        maxLines = 2,
                        overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                    )
                    TextButton(
                        onClick = close,
                        modifier = Modifier.heightIn(min = 48.dp).testTag("close-sheet"),
                    ) {
                        Text(LocalWords.current("Done", "Готово"), maxLines = 1)
                    }
                }
                HorizontalDivider(color = Soft.copy(alpha = .22f))
                Column(
                    Modifier.weight(1f, fill = false)
                        .fillMaxWidth()
                        .verticalScrollCompat()
                        .padding(horizontal = 20.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                    content = body,
                )
            }
        }
    }
}

@Composable
internal fun Modifier.verticalScrollCompat() =
    this.then(Modifier.verticalScroll(androidx.compose.foundation.rememberScrollState()))
