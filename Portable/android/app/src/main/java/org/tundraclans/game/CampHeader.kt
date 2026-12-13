package org.tundraclans.game

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

internal enum class CampAction(val tag: String) {
    Guide("guide"),
    Settings("settings"),
    Chat("chat"),
    Menu("table-menu"),
}

@Composable
internal fun CampHeader(
    title: String,
    home: () -> Unit,
    actions: List<CampAction>,
    onAction: (CampAction) -> Unit,
    unread: Int = 0,
    busy: Boolean = false,
) {
    val w = LocalWords.current
    val labels = actions.map {
        when (it) {
            CampAction.Guide -> w("Guide", "Правила")
            CampAction.Settings -> w("Settings", "Настройки")
            CampAction.Chat -> w("Chat", "Чат") + if (unread > 0) " · $unread" else ""
            CampAction.Menu -> w("Table menu", "Меню стола")
        }
    }
    val density = LocalDensity.current
    val measure = rememberTextMeasurer()
    val titleStyle =
        MaterialTheme.typography.titleLarge.copy(
            fontFamily = DisplayFace,
            fontWeight = FontWeight.SemiBold,
        )
    val actionStyle = MaterialTheme.typography.labelLarge
    val titleWidth =
        with(density) { measure.measure(title, titleStyle, maxLines = 1).size.width.toDp() }
    val widths = labels.map {
        with(density) { measure.measure(it, actionStyle, maxLines = 1).size.width.toDp() + 24.dp }
            .coerceAtLeast(48.dp)
    }
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 6.dp).testTag("camp-toolbar")) {
        val statusWidth = if (busy) 24.dp else 0.dp
        val namedWidth = widths.fold(0.dp) { total, width -> total + width }
        // Account for the measured translation, emblem, breathing room and
        // the text scale in this window. A split tablet can be phone-width.
        val showNames = maxWidth >= titleWidth + namedWidth + statusWidth + 80.dp
        val titleRoom =
            maxWidth - statusWidth - (if (showNames) namedWidth else 48.dp * actions.size)
        val showEmblem = titleRoom >= titleWidth + 34.dp
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            val homeLabel = w("Return to camp", "Вернуться в лагерь")
            Box(Modifier.weight(1f)) {
                Row(
                    Modifier.heightIn(min = 48.dp)
                        .clickable(role = Role.Button, onClickLabel = homeLabel, onClick = home)
                        .testTag("camp")
                        .padding(horizontal = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (showEmblem) {
                        Canvas(Modifier.size(21.dp)) {
                            val line = 1.6.dp.toPx()
                            val a = Offset(size.width * .11f, size.height * .83f)
                            val b = Offset(size.width * .5f, size.height * .13f)
                            val c = Offset(size.width * .89f, size.height * .83f)
                            drawLine(Ember, a, b, line)
                            drawLine(Ember, b, c, line)
                            drawLine(Ember, c, a, line)
                        }
                        Spacer(Modifier.width(6.dp))
                    }
                    Text(
                        title,
                        color = Paper,
                        style = titleStyle,
                        maxLines = if (titleWidth + 12.dp > titleRoom) 2 else 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            if (busy)
                Box(Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(
                        Modifier.size(16.dp),
                        strokeWidth = 2.dp,
                        color = Ember,
                    )
                }
            for ((i, action) in actions.withIndex()) {
                val label = labels[i]
                if (showNames) {
                    TextButton(
                        onClick = { onAction(action) },
                        contentPadding = PaddingValues(horizontal = 8.dp),
                        modifier =
                            Modifier.width(widths[i]).heightIn(min = 48.dp).testTag(action.tag),
                    ) {
                        Text(label, style = actionStyle, maxLines = 1, softWrap = false)
                    }
                } else {
                    val description =
                        if (action == CampAction.Chat && unread > 0)
                            w(
                                "Chat, unread messages: $unread",
                                "Чат, непрочитанных сообщений: $unread",
                            )
                        else label
                    IconButton(
                        onClick = { onAction(action) },
                        modifier =
                            Modifier.size(48.dp).testTag(action.tag).semantics {
                                contentDescription = description
                            },
                    ) {
                        HeaderSymbol(action, unread > 0 && action == CampAction.Chat)
                    }
                }
            }
        }
    }
}

@Composable
private fun HeaderSymbol(action: CampAction, unread: Boolean) {
    Canvas(Modifier.size(24.dp)) {
        val u = size.minDimension / 24f
        fun at(x: Float, y: Float) = Offset(x * u, y * u)
        fun line(x: Float, y: Float, xx: Float, yy: Float) =
            drawLine(Ember, at(x, y), at(xx, yy), 1.7f * u, StrokeCap.Round)
        when (action) {
            CampAction.Guide -> {
                for (side in listOf(-1f, 1f)) {
                    val outer = 12f + 9f * side
                    val page =
                        Path().apply {
                            moveTo(12 * u, 6 * u)
                            quadraticTo((12 + 4 * side) * u, 3 * u, outer * u, 5 * u)
                            lineTo(outer * u, 18 * u)
                            quadraticTo((12 + 4 * side) * u, 16 * u, 12 * u, 19 * u)
                            close()
                        }
                    drawPath(page, Ember, style = Stroke(1.65f * u))
                }
            }
            CampAction.Settings -> {
                for ((y, x) in listOf(6f to 9f, 12f to 16f, 18f to 8f)) {
                    line(3f, y, x - 2.4f, y)
                    line(x + 2.4f, y, 21f, y)
                    drawCircle(Ember, 2.4f * u, at(x, y), style = Stroke(1.65f * u))
                }
            }
            CampAction.Menu -> {
                for (y in listOf(6f, 12f, 18f)) line(4f, y, 20f, y)
            }
            CampAction.Chat -> {
                val bubble =
                    Path().apply {
                        moveTo(4 * u, 4 * u)
                        lineTo(20 * u, 4 * u)
                        lineTo(20 * u, 16 * u)
                        lineTo(10 * u, 16 * u)
                        lineTo(5 * u, 20 * u)
                        lineTo(5 * u, 16 * u)
                        lineTo(4 * u, 16 * u)
                        close()
                    }
                drawPath(bubble, Ember, style = Stroke(1.65f * u))
                if (unread) drawCircle(Ember, 3.2f * u, at(20f, 4f))
            }
        }
    }
}
