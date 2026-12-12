package org.tundraclans.game

import android.graphics.Bitmap
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import kotlin.math.*

internal data class Camera(val x: Float = .5f, val y: Float = .5f, val unit: Float = 100f)

internal data class Marker(
    val option: Action,
    val number: Int,
    val cell: Cell,
    val origin: Anchor,
    val point: Anchor,
)

internal fun markers(game: Game): List<Marker> {
    val groups =
        game.actions
            .mapIndexedNotNull { i, action ->
                val cell = action.cell ?: return@mapIndexedNotNull null
                val tile =
                    game.board.firstOrNull { it.cell == cell } ?: return@mapIndexedNotNull null
                val point = action.anchor?.rotated(tile.rotation) ?: return@mapIndexedNotNull null
                Marker(action, i + 1, cell, point, point)
            }
            .groupBy { it.cell to it.origin }
    return groups.values.flatMap { group ->
        if (group.size == 1) group
        else
            group.mapIndexed { i, m ->
                val angle = 2 * PI * i / group.size
                m.copy(
                    point =
                        Anchor(
                            (m.origin.x + .12f * cos(angle).toFloat()).coerceIn(.095f, .905f),
                            (m.origin.y + .12f * sin(angle).toFloat()).coerceIn(.095f, .905f),
                        )
                )
            }
    }
}

internal fun frame(cells: List<Cell>, w: Int, h: Int, density: Float, tilt: Float): Camera {
    if (cells.isEmpty() || w < 1 || h < 1) return Camera(unit = 68f * density)
    val x0 = cells.minOf { it.x }
    val x1 = cells.maxOf { it.x }
    val y0 = cells.minOf { it.y }
    val y1 = cells.maxOf { it.y }
    val size =
        min(w / (x1 - x0 + 1.65f), h / ((y1 - y0 + 1.9f) * tilt))
            .coerceIn(12f * density, 94f * density)
    return Camera((x0 + x1 + 1) / 2f, (y0 + y1 + 1) / 2f, size)
}

internal fun zoomCamera(
    c: Camera,
    at: Offset,
    pan: Offset,
    factor: Float,
    window: IntSize,
    density: Float,
    tilt: Float,
): Camera {
    val next = (c.unit * factor).coerceIn(12 * density, 158 * density)
    val dx = at.x - window.width * .5f
    val dy = at.y - window.height * .5f
    return Camera(
        c.x + dx / c.unit - (dx + pan.x) / next,
        c.y + dy / (c.unit * tilt) - (dy + pan.y) / (next * tilt),
        next,
    )
}

private fun spriteSize(px: Float) =
    when {
        px <= 85 -> 80
        px <= 190 -> 160
        px <= 384 -> 320
        else -> 512
    }

internal fun skinFor(game: Game, prefs: NativePrefs) =
    when {
        game.mode != CLASSIC -> if (prefs.tundraMap) "trail-map" else "tundra"
        game.deck == OLD_DECK -> "trail-map"
        else -> prefs.skin
    }

@Composable
internal fun BoardCanvas(
    game: Game,
    prefs: NativePrefs,
    art: TileArt,
    lands: Map<String, Land>,
    selected: Position?,
    action: Action?,
    legal: Boolean,
    focusCell: Cell?,
    onPick: (Cell, Anchor) -> Unit,
    modifier: Modifier = Modifier,
) {
    val words = LocalWords.current
    val density = LocalDensity.current.density
    val tilt = if (prefs.tilt) .80f else 1f
    var window by remember { mutableStateOf(IntSize.Zero) }
    val seed = game.record.optString("seed")
    var camera by remember(seed) { mutableStateOf(Camera(unit = 80 * density)) }
    val positions = remember(game.placements) { game.placements.map { it.cell }.distinct() }
    val all = remember(game.board, positions) { game.board.map { it.cell } + positions }
    fun fit() {
        camera = frame(all, window.width, window.height, density, tilt)
    }
    LaunchedEffect(seed, window) { if (window != IntSize.Zero) fit() }
    LaunchedEffect(focusCell) {
        focusCell?.let {
            val dx = abs(it.x + .5f - camera.x) * camera.unit
            val dy = abs(it.y + .5f - camera.y) * camera.unit * tilt
            if (dx > window.width * .4f || dy > window.height * .4f)
                camera = camera.copy(x = it.x + .5f, y = it.y + .5f)
        }
    }
    val arrival = remember(seed) { Animatable(1f) }
    var previousCount by remember(seed) { mutableIntStateOf(game.board.size) }
    LaunchedEffect(game.board.size) {
        val placed = game.board.size == previousCount + 1
        previousCount = game.board.size
        if (placed) {
            arrival.snapTo(0f)
            arrival.animateTo(1f, tween(200))
        } else arrival.snapTo(1f)
    }
    val currentPick by rememberUpdatedState(onPick)
    val bounds =
        RectF(
            camera.x - window.width / (2 * camera.unit) - 1.2f,
            camera.y - window.height / (2 * camera.unit * tilt) - 1.2f,
            camera.x + window.width / (2 * camera.unit) + .3f,
            camera.y + window.height / (2 * camera.unit * tilt) + .3f,
        )
    fun visible(c: Cell) = bounds.contains(c.x.toFloat(), c.y.toFloat())
    val visibleTiles = game.board.filter { visible(it.cell) }
    val skin = skinFor(game, prefs)
    val side = spriteSize(camera.unit)
    val ids =
        (visibleTiles.map { it.id } + listOfNotNull(game.hand.takeIf { selected != null }))
            .distinct()
    var revision by remember { mutableIntStateOf(0) }
    val available =
        remember(ids, game.deck, skin, side, revision) {
            ids.isNotEmpty() && ids.all { art.cached(Sprite(game.deck, skin, it, side)) != null }
        }
    val markerLayout = remember(game.actions, game.board) { markers(game) }
    LaunchedEffect(ids, skin, side, lands, game.deck) {
        for (id in ids) {
            val land = lands[id] ?: continue
            val key = Sprite(game.deck, skin, id, side)
            if (art.cached(key) == null) {
                art.sprite(key, land)
                revision++
            }
        }
    }
    val paint = remember { Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG) }
    val surface =
        remember(window) {
            Brush.radialGradient(
                listOf(Color(0xff3d5847), Color(0xff2a4437), Color(0xff193128)),
                center = Offset(window.width * .49f, window.height * .43f),
                radius = max(1f, max(window.width, window.height) * .72f),
            )
        }
    Box(modifier.clip(RoundedCornerShape(14.dp)).background(Color(0xff294237))) {
        Canvas(
            Modifier.fillMaxSize()
                .testTag("native-board")
                .semantics {
                    contentDescription =
                        words(
                            "Board, ${game.board.size} tiles. Use the controls below to select a cell.",
                            "Поле, тайлов: ${game.board.size}. Клетку можно выбрать кнопкой под полем.",
                        )
                    stateDescription =
                        if (available) words("Map artwork ready", "Карта отрисована")
                        else words("Loading tile artwork", "Загрузка рисунков тайлов")
                }
                .onSizeChanged { window = it }
                .pointerInput(seed, window, tilt) {
                    detectTransformGestures { at, pan, z, _ ->
                        camera = zoomCamera(camera, at, pan, z, window, density, tilt)
                    }
                }
                .pointerInput(seed, window, tilt) {
                    detectTapGestures { p ->
                        val wx = (p.x - window.width / 2f) / camera.unit + camera.x
                        val wy = (p.y - window.height / 2f) / (camera.unit * tilt) + camera.y
                        val x = floor(wx).toInt()
                        val y = floor(wy).toInt()
                        currentPick(Cell(x, y), Anchor(wx - x, wy - y))
                    }
                }
        ) {
            revision
            drawRect(surface)
            drawIntoCanvas { target ->
                val c = target.nativeCanvas
                val unit = camera.unit
                c.save()
                c.translate(
                    size.width / 2 - camera.x * unit,
                    size.height / 2 - camera.y * unit * tilt,
                )
                c.scale(unit, unit * tilt)
                paint.style = Paint.Style.STROKE
                paint.color = 0x284b715e
                paint.strokeWidth = 1f / unit
                for (x in floor(bounds.left).toInt()..ceil(bounds.right).toInt()) c.drawLine(
                    x.toFloat(),
                    bounds.top,
                    x.toFloat(),
                    bounds.bottom,
                    paint,
                )
                for (y in floor(bounds.top).toInt()..ceil(bounds.bottom).toInt()) c.drawLine(
                    bounds.left,
                    y.toFloat(),
                    bounds.right,
                    y.toFloat(),
                    paint,
                )
                if (legal)
                    for (cell in positions) {
                        if (!visible(cell)) continue
                        val x = cell.x.toFloat()
                        val y = cell.y.toFloat()
                        paint.style = Paint.Style.FILL
                        paint.color = 0x275cb685
                        c.drawRect(x + .03f, y + .03f, x + .97f, y + .97f, paint)
                        paint.style = Paint.Style.STROKE
                        paint.strokeWidth = .017f
                        paint.color = 0xff87a78e.toInt()
                        c.drawRoundRect(
                            x + .045f,
                            y + .045f,
                            x + .955f,
                            y + .955f,
                            .045f,
                            .045f,
                            paint,
                        )
                        c.drawLine(x + .42f, y + .5f, x + .58f, y + .5f, paint)
                        c.drawLine(x + .5f, y + .42f, x + .5f, y + .58f, paint)
                    }
                fun tile(id: String, cell: Cell, rotation: Int) {
                    val x = cell.x.toFloat()
                    val y = cell.y.toFloat()
                    paint.style = Paint.Style.FILL
                    paint.color = 0xff14291f.toInt()
                    c.drawRect(
                        x + .015f,
                        y + .03f,
                        x + .995f,
                        y + (if (prefs.tilt) 1.075f else 1f),
                        paint,
                    )
                    c.save()
                    c.translate(x + .5f, y + .5f)
                    c.rotate(rotation * 90f)
                    val image = art.cached(Sprite(game.deck, skin, id, side))
                    if (image != null) {
                        paint.color = android.graphics.Color.WHITE
                        c.drawBitmap(image, null, RectF(-.492f, -.492f, .492f, .492f), paint)
                    } else {
                        paint.color = 0xff9fa47a.toInt()
                        c.drawRect(-.49f, -.49f, .49f, .49f, paint)
                    }
                    c.restore()
                }
                for (t in visibleTiles) {
                    val animate = t == game.latest && arrival.value < 1f
                    if (animate) {
                        c.save()
                        val scale = .94f + .06f * arrival.value
                        c.translate(0f, -.08f * (1 - arrival.value))
                        c.scale(scale, scale, t.cell.x + .5f, t.cell.y + .5f)
                    }
                    tile(t.id, t.cell, t.rotation)
                    if (t.camp) {
                        paint.style = Paint.Style.STROKE
                        paint.color = Ember.toArgb()
                        paint.strokeWidth = .045f
                        c.drawRect(
                            t.cell.x + .03f,
                            t.cell.y + .03f,
                            t.cell.x + .97f,
                            t.cell.y + .97f,
                            paint,
                        )
                    }
                    t.piece?.let { piece ->
                        val a = piece.anchor.rotated(t.rotation)
                        c.save()
                        c.translate(t.cell.x + a.x, t.cell.y + a.y)
                        val shape =
                            if (piece.role == "hut")
                                Path().apply {
                                    moveTo(-.15f, .12f)
                                    lineTo(0f, -.17f)
                                    lineTo(.15f, .12f)
                                    close()
                                }
                            else
                                Path().apply {
                                    addCircle(0f, -.08f, .067f, Path.Direction.CW)
                                    moveTo(-.1f, .12f)
                                    lineTo(-.045f, -.055f)
                                    lineTo(.045f, -.055f)
                                    lineTo(.1f, .12f)
                                    close()
                                }
                        paint.style = Paint.Style.STROKE
                        paint.strokeWidth = .035f
                        paint.color = 0xff1f3025.toInt()
                        c.drawPath(shape, paint)
                        paint.style = Paint.Style.FILL
                        paint.color = ClanColors[piece.player].toArgb()
                        c.drawPath(shape, paint)
                        c.restore()
                    }
                    if (animate) c.restore()
                }
                if (selected != null && game.hand != null) {
                    tile(game.hand, selected.cell, selected.rotation)
                    paint.style = Paint.Style.STROKE
                    paint.strokeWidth = .055f
                    paint.color =
                        if (selected in game.placements) Ember.toArgb() else 0xffed9980.toInt()
                    c.drawRect(
                        selected.cell.x + .025f,
                        selected.cell.y + .025f,
                        selected.cell.x + .975f,
                        selected.cell.y + .975f,
                        paint,
                    )
                }
                if (legal)
                    for (m in markerLayout) {
                        val x = m.cell.x + m.point.x
                        val y = m.cell.y + m.point.y
                        if (m.point != m.origin) {
                            paint.color = Ember.toArgb()
                            paint.strokeWidth = .024f
                            c.drawLine(m.cell.x + m.origin.x, m.cell.y + m.origin.y, x, y, paint)
                        }
                        paint.style = Paint.Style.FILL
                        paint.color = if (action == m.option) Ember.toArgb() else 0xff263c30.toInt()
                        c.drawCircle(x, y, .093f, paint)
                        paint.color = if (action == m.option) Ink.toArgb() else Paper.toArgb()
                        paint.textSize = .13f
                        paint.textAlign = Paint.Align.CENTER
                        paint.isFakeBoldText = true
                        c.drawText(m.number.toString(), x, y + .045f, paint)
                    }
                c.restore()
            }
        }
        Surface(
            Modifier.align(Alignment.BottomStart).padding(8.dp),
            shape = RoundedCornerShape(10.dp),
            color = Night.copy(alpha = .94f),
        ) {
            Row {
                for ((label, tag, factor) in
                    listOf(
                        Triple("−", "zoom-out", .8f),
                        Triple("+", "zoom-in", 1.25f),
                        Triple("⌖", "fit-board", 0f),
                    )) {
                    IconButton(
                        onClick = {
                            if (factor == 0f) fit()
                            else
                                camera =
                                    zoomCamera(
                                        camera,
                                        Offset(window.width * .5f, window.height * .5f),
                                        Offset.Zero,
                                        factor,
                                        window,
                                        density,
                                        tilt,
                                    )
                        },
                        modifier =
                            Modifier.testTag(tag).semantics {
                                contentDescription =
                                    when (tag) {
                                        "zoom-in" -> words("Zoom in", "Увеличить")
                                        "zoom-out" -> words("Zoom out", "Уменьшить")
                                        else -> words("Fit board", "Всё поле")
                                    }
                            },
                    ) {
                        Text(label, color = Paper)
                    }
                }
            }
        }
    }
}

@Composable
internal fun HandTile(
    game: Game,
    prefs: NativePrefs,
    land: Land?,
    art: TileArt,
    rotation: Int,
    modifier: Modifier = Modifier,
) {
    val id = game.hand ?: return
    val key = Sprite(game.deck, skinFor(game, prefs), id, 160)
    val bitmap by
        produceState<Bitmap?>(art.cached(key), key, land) {
            if (land != null) value = art.sprite(key, land)
        }
    Canvas(modifier.clip(RoundedCornerShape(5.dp)).background(Color(0xff9ca178))) {
        bitmap?.let { b ->
            drawIntoCanvas { target ->
                val c = target.nativeCanvas
                c.save()
                c.rotate(90f * rotation, size.width / 2, size.height / 2)
                c.drawBitmap(
                    b,
                    null,
                    RectF(0f, 0f, size.width, size.height),
                    Paint(Paint.FILTER_BITMAP_FLAG),
                )
                c.restore()
            }
        }
    }
}
