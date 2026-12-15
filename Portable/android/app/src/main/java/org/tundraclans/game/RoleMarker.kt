package org.tundraclans.game

import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import androidx.compose.foundation.Canvas as ComposeCanvas
import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import androidx.core.graphics.PathParser

@Composable
internal fun RoleLegend(
    options: List<Action>,
    choice: Action?,
    art: TileArt? = null,
    series: AtelierSeries? = null,
    seat: Int = 0,
) {
    val words = LocalWords.current
    val roles =
        remember(options) {
            options.filter { it.role != "pass" }.groupingBy { it.role }.eachCount()
        }
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        for ((role, count) in roles) {
            Row(
                Modifier.testTag("legend-$role").semantics(mergeDescendants = true) {
                    if (choice?.role == role) stateDescription = words("Selected", "Выбрано")
                },
                horizontalArrangement = Arrangement.spacedBy(5.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                RoleIcon(role, choice?.role == role, art, series, seat)
                Text(
                    words.role(role) + if (count > 1) " ×$count" else "",
                    color = Paper,
                    style = MaterialTheme.typography.labelLarge,
                )
            }
        }
    }
}

@Composable
internal fun RoleIcon(
    role: String,
    selected: Boolean = false,
    art: TileArt? = null,
    series: AtelierSeries? = null,
    seat: Int = 0,
) {
    val illustration = atelierObject(art, series?.token(role, seat), 96)
    val paint = remember { Paint(Paint.ANTI_ALIAS_FLAG) }
    ComposeCanvas(Modifier.size(28.dp).clearAndSetSemantics {}) {
        drawIntoCanvas { target ->
            drawRoleMarker(
                target.nativeCanvas,
                paint,
                center.x,
                center.y,
                size.minDimension * .45f,
                role,
                selected,
                illustration = illustration,
            )
        }
    }
}

internal fun roleFeedbackScale(
    motion: Boolean,
    pressed: Boolean,
    selected: Boolean,
    pulse: Float,
): Float =
    when {
        !motion -> 1f
        pressed -> .94f
        selected -> 1f + .065f * pulse.coerceIn(0f, 1f)
        else -> 1f
    }

// The original Apple shapes in a 100 × 100 viewport. Pre-expand their
// rounded strokes at this scale. API 24 hardware canvases can lose details
// when a subpixel path is stroked before the canvas enlarges it.
private val glyphs: Map<String, Path> =
    mapOf(
            "fisher" to "M13,87 Q44,15 77,15 L81,66 Q78,90 60,70 M21,78 L29,83",
            "gatherer" to
                "M10,45 L90,45 76,83 25,83 Z M32,43 Q50,-5 68,43 M20,62 L81,62 M38,48 L42,78 M64,48 L59,78",
            "hunter" to
                "M24,60 Q15,78 28,86 Q34,75 24,60 M41,56 Q49,72 39,81 Q32,72 41,56 M54,18 Q45,36 58,44 Q64,33 54,18 M71,14 Q79,30 69,39 Q62,30 71,14",
            "hut" to "M9,83 L50,18 92,83 Z M35,80 L50,51 65,80 M42,8 L55,27 M58,8 L47,24",
            "recall" to "M12,40 L39,16 M12,40 L39,60 M13,40 Q96,28 79,70 Q74,90 43,86",
        )
        .let { paths ->
            val stroke =
                Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    style = Paint.Style.STROKE
                    strokeWidth = 7.5f
                    strokeCap = Paint.Cap.ROUND
                    strokeJoin = Paint.Join.ROUND
                }
            paths.mapValues { (_, data) ->
                Path().also { outline ->
                    check(
                        stroke.getFillPath(
                            requireNotNull(PathParser.createPathFromPathData(data)),
                            outline,
                        )
                    )
                }
            }
        }

internal fun drawRoleLeader(
    c: Canvas,
    paint: Paint,
    cell: Cell,
    start: Anchor,
    center: Anchor,
    radius: Float,
    color: Int,
    width: Float,
) {
    val dx = center.x - start.x
    val dy = center.y - start.y
    val length = kotlin.math.hypot(dx, dy)
    if (length <= radius + .008f) return
    val end = 1f - radius / length
    paint.color = color
    paint.strokeWidth = width
    c.drawLine(
        cell.x + start.x,
        cell.y + start.y,
        cell.x + start.x + dx * end,
        cell.y + start.y + dy * end,
        paint,
    )
}

internal fun drawAtelierBitmap(
    c: Canvas,
    paint: Paint,
    image: android.graphics.Bitmap,
    x: Float,
    y: Float,
    side: Float,
) {
    val half = side / 2f
    paint.style = Paint.Style.FILL
    paint.color = android.graphics.Color.WHITE
    paint.isFilterBitmap = true
    c.drawBitmap(image, null, android.graphics.RectF(x - half, y - half, x + half, y + half), paint)
}

internal fun drawRoleMarker(
    c: Canvas,
    paint: Paint,
    x: Float,
    y: Float,
    radius: Float,
    role: String,
    selected: Boolean,
    clan: Int? = null,
    illustration: android.graphics.Bitmap? = null,
) {
    val shape = glyphs[role] ?: return
    c.save()
    c.translate(x, y)
    c.scale(radius, radius)
    val fill = clan ?: if (selected) Ember.toArgb() else 0xff17342b.toInt()
    val ink = if (clan != null || selected) 0xff172d26.toInt() else 0xffffe7b4.toInt()
    paint.style = Paint.Style.FILL
    paint.color = fill
    c.drawCircle(0f, 0f, .97f, paint)
    paint.style = Paint.Style.STROKE
    paint.color =
        if (clan != null) 0xff283a2e.toInt()
        else if (selected) 0xff493821.toInt() else 0xffeadac0.toInt()
    paint.strokeWidth = if (selected) .14f else .09f
    c.drawCircle(0f, 0f, .94f, paint)
    if (illustration != null) {
        drawAtelierBitmap(c, paint, illustration, 0f, 0f, 1.63f)
        c.restore()
        return
    }
    paint.color = ink
    c.translate(-.84f, -.84f)
    c.scale(.0168f, .0168f)
    paint.style = Paint.Style.FILL
    c.drawPath(shape, paint)
    c.restore()
}
