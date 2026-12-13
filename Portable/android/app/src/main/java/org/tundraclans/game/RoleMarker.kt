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

@Composable
internal fun RoleLegend(options: List<Action>, choice: Action?) {
    val words = LocalWords.current
    val roles =
        remember(options) {
            options.filter { it.role != "pass" }.groupingBy { it.role }.eachCount()
        }
    val paint = remember { Paint(Paint.ANTI_ALIAS_FLAG) }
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
                ComposeCanvas(Modifier.size(25.dp).clearAndSetSemantics {}) {
                    drawIntoCanvas { target ->
                        drawRoleMarker(
                            target.nativeCanvas,
                            paint,
                            center.x,
                            center.y,
                            size.minDimension * .43f,
                            role,
                            choice?.role == role,
                            null,
                        )
                    }
                }
                Text(
                    words.role(role) + if (count > 1) " ×$count" else "",
                    color = Paper,
                    style = MaterialTheme.typography.labelLarge,
                )
            }
        }
    }
}

/** Separate silhouettes keep the map readable without reading a numeric key. */
internal fun drawRoleMarker(
    c: Canvas,
    paint: Paint,
    x: Float,
    y: Float,
    radius: Float,
    role: String,
    selected: Boolean,
    number: Int?,
) {
    c.save()
    c.translate(x, y)
    c.scale(radius, radius)
    paint.style = Paint.Style.FILL
    paint.color = if (selected) Ember.toArgb() else 0xff17342b.toInt()
    c.drawCircle(0f, 0f, 1f, paint)
    paint.color = if (selected) Ink.toArgb() else 0xffffe7b4.toInt()
    paint.style = Paint.Style.STROKE
    paint.strokeWidth = .09f
    c.drawCircle(0f, 0f, .92f, paint)
    if (selected) {
        paint.color = Ember.toArgb()
        c.drawCircle(0f, 0f, 1.10f, paint)
        paint.color = Ink.toArgb()
    }
    val shape = Path()
    when (role) {
        "fisher" -> {
            shape.moveTo(-.28f, 0f)
            shape.quadTo(.06f, -.61f, .58f, 0f)
            shape.quadTo(.06f, .61f, -.28f, 0f)
            shape.lineTo(-.59f, -.29f)
            shape.lineTo(-.59f, .29f)
            shape.close()
        }
        "hunter" -> {
            shape.moveTo(-.52f, .5f)
            shape.lineTo(.46f, -.48f)
            shape.lineTo(.14f, -.42f)
            shape.moveTo(.46f, -.48f)
            shape.lineTo(.4f, -.16f)
            shape.moveTo(-.48f, -.42f)
            shape.quadTo(.27f, -.34f, .42f, .48f)
            shape.close()
        }
        "hut" -> {
            shape.moveTo(-.62f, .18f)
            shape.lineTo(0f, -.55f)
            shape.lineTo(.62f, .18f)
            shape.moveTo(-.45f, .02f)
            shape.lineTo(-.45f, .49f)
            shape.lineTo(.45f, .49f)
            shape.lineTo(.45f, .02f)
            shape.moveTo(0f, .49f)
            shape.lineTo(0f, .18f)
        }
        "gatherer" -> {
            shape.moveTo(-.4f, .43f)
            shape.quadTo(-.7f, -.35f, .48f, -.51f)
            shape.quadTo(.68f, .44f, -.4f, .43f)
            shape.moveTo(-.49f, .55f)
            shape.lineTo(.24f, -.23f)
        }
        else -> {
            shape.moveTo(-.50f, -.12f)
            shape.lineTo(-.12f, -.49f)
            shape.moveTo(-.50f, -.12f)
            shape.lineTo(-.12f, .20f)
            shape.moveTo(-.45f, -.12f)
            shape.quadTo(.72f, -.42f, .34f, .48f)
        }
    }
    paint.strokeWidth = .14f
    c.drawPath(shape, paint)
    if (number != null) {
        paint.style = Paint.Style.FILL
        paint.color = Ink.toArgb()
        c.drawCircle(.69f, .70f, .45f, paint)
        paint.color = Paper.toArgb()
        paint.textAlign = Paint.Align.CENTER
        paint.textSize = .68f
        c.drawText(number.toString(), .69f, .92f, paint)
    }
    c.restore()
}
