package org.tundraclans.game

import android.graphics.Bitmap
import android.graphics.Paint
import android.graphics.RectF
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.IntOffset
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

internal fun markers(game: Game, painted: PaintedAnchors = emptyMap()): List<Marker> {
    val groups =
        game.actions
            .mapIndexedNotNull { i, action ->
                val cell = action.cell ?: return@mapIndexedNotNull null
                val tile =
                    game.board.firstOrNull { it.cell == cell } ?: return@mapIndexedNotNull null
                val point =
                    painted
                        .locate(tile.id, action.connection, action.anchor)
                        ?.rotated(tile.rotation) ?: return@mapIndexedNotNull null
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
        min(w / (x1 - x0 + 1.40f), h / ((y1 - y0 + 1.60f) * tilt))
            .coerceIn(12f * density, 128f * density)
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
    val next = (c.unit * factor).coerceIn(12 * density, 240 * density)
    val dx = at.x - window.width * .5f
    val dy = at.y - window.height * .5f
    return Camera(
        c.x + dx / c.unit - (dx + pan.x) / next,
        c.y + dy / (c.unit * tilt) - (dy + pan.y) / (next * tilt),
        next,
    )
}

internal fun spriteSize(px: Float, skin: String, visibleCount: Int = 1) =
    when {
        skin == "tundra" || AtelierSeries.named(skin) != null -> northernSide(px, visibleCount)
        px <= 85 -> 80
        px <= 190 -> 160
        px <= 384 -> 320
        else -> 512
    }

internal fun skinFor(game: Game, prefs: NativePrefs) =
    when {
        game.mode != CLASSIC ->
            prefs.series(game.mode, game.deck)?.key
                ?: if (prefs.tundraMap) "trail-map" else "tundra"
        game.deck == OLD_DECK -> earlySkin(prefs.earlyArtwork)
        else -> prefs.classicSeries?.key ?: prefs.skin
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
    onPick: (Cell, Anchor, RoleTargets) -> Unit,
    rotation: Int,
    stepDraft: ((Int) -> Unit)?,
    rotateDraft: ((Int) -> Unit)?,
    roomStatus: String?,
    modifier: Modifier = Modifier,
    draftDrag: DraftDrag? = null,
    onStage: (Cell) -> Unit = {},
    painted: PaintedAnchors = emptyMap(),
    toolbarBounds: Rect? = null,
) {
    val words = LocalWords.current
    val density = LocalDensity.current.density
    val tilt = if (prefs.tilt) .80f else 1f
    var window by remember { mutableStateOf(IntSize.Zero) }
    val seed = game.record.optString("seed")
    var camera by remember(seed) { mutableStateOf(Camera(unit = 80 * density)) }
    val drag = draftDrag ?: remember { DraftDrag() }
    var keyboardFocus by remember { mutableStateOf(false) }
    var inspected by
        remember(seed, game.board.size, selected, rotation, action) { mutableIntStateOf(-1) }
    fun inspectPlaced(step: Int): Boolean {
        if (game.board.isEmpty()) return false
        inspected =
            if (inspected < 0 && step < 0) game.board.lastIndex
            else (inspected + step).mod(game.board.size)
        val cell = game.board[inspected].cell
        drag.useCamera()
        camera = camera.copy(x = cell.x + .5f, y = cell.y + .5f)
        return true
    }
    val positions =
        remember(game.board, game.phase) {
            if (game.phase == "place") placementBorder(game.board) else emptyList()
        }
    var origin by remember { mutableStateOf(Offset.Zero) }
    val viewport = BoardViewport(origin, window, camera, tilt)
    SideEffect { drag.viewport = viewport }
    DisposableEffect(drag) {
        onDispose {
            drag.viewport = null
        }
    }
    val all = remember(game.board, positions) { game.board.map { it.cell } + positions }
    fun fit() {
        camera = frame(all, window.width, window.height, density, tilt)
    }
    fun cameraControl(factor: Float) {
        drag.useCamera(automatic = factor == 0f)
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
    }
    var hasInitialFrame by remember(seed) { mutableStateOf(false) }
    LaunchedEffect(seed, window) {
        if (!hasInitialFrame && window != IntSize.Zero) {
            fit()
            hasInitialFrame = true
        }
    }
    LaunchedEffect(focusCell) {
        focusCell?.let {
            val dx = abs(it.x + .5f - camera.x) * camera.unit
            val dy = abs(it.y + .5f - camera.y) * camera.unit * tilt
            if (dx > window.width * .4f || dy > window.height * .4f)
                camera = camera.copy(x = it.x + .5f, y = it.y + .5f)
        }
    }
    val context = androidx.compose.ui.platform.LocalContext.current
    val settling = remember(seed) { Animatable(0f) }
    var previousMoves by
        remember(seed) { mutableIntStateOf((game.record.optJSONArray("moves")?.length() ?: 0)) }
    LaunchedEffect(seed, game.current, game.phase, game.board.size) {
        val moves = (game.record.optJSONArray("moves")?.length() ?: 0)
        val completedTurn = moves > previousMoves && (game.phase == "place" || game.finished)
        previousMoves = moves
        val motion =
            android.provider.Settings.Global.getFloat(
                context.contentResolver,
                android.provider.Settings.Global.ANIMATOR_DURATION_SCALE,
                1f,
            ) > 0f
        if (completedTurn && motion && prefs.atmosphere) {
            settling.snapTo(.52f)
            settling.animateTo(0f, tween(460))
        } else settling.snapTo(0f)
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
    val series = AtelierSeries.named(skin)
    val ids =
        (visibleTiles.map { it.id } + listOfNotNull(game.hand.takeIf { selected != null }))
            .distinct()
    val side = spriteSize(camera.unit, skin, ids.size)
    val tokenSide = tokenPixels(max(camera.unit * .34f, 36f * density))
    val illustratedCells =
        remember(visibleTiles, series, painted) {
            if (series == null) emptySet()
            else visibleTiles.filter { it.id in painted }.mapTo(mutableSetOf()) { it.cell }
        }
    val objectKeys =
        remember(visibleTiles, game.actions, game.current, series, painted, tokenSide, side) {
            buildSet {
                if (series != null) {
                    for (t in visibleTiles) if (t.id in painted) {
                        if (t.camp && series.cold) add(AtelierObject(CAMP_FRAME, side))
                        t.piece?.let { p ->
                            series.token(p.role, p.player)?.let {
                                add(AtelierObject(it, tokenSide))
                            }
                        }
                    }
                    for (option in game.actions) if (option.cell in illustratedCells)
                        series.token(option.role, game.current)?.let {
                            add(AtelierObject(it, tokenSide))
                        }
                }
            }
        }
    var revision by remember { mutableIntStateOf(0) }
    val available =
        remember(ids, game.deck, skin, side, objectKeys, revision) {
            ids.isNotEmpty() &&
                ids.all { art.cached(Sprite(game.deck, skin, it, side)) != null } &&
                objectKeys.all(art::objectReady)
        }
    val allMarkers = remember(game.actions, game.board, painted) { markers(game, painted) }
    val roleInk =
        remember(allMarkers, game.board, lands, skin, painted) {
            allMarkers
                .map { it.cell }
                .distinct()
                .associateWith { cell ->
                    val tile = game.board.first { it.cell == cell }
                    lands[tile.id]?.visualMarks(skin, painted).orEmpty().map {
                        it.rotated(tile.rotation)
                    }
                }
        }
    val targets =
        remember(allMarkers, camera.unit, tilt, density, roleInk, illustratedCells) {
            roleTargets(allMarkers, camera.unit, tilt, density, roleInk, illustratedCells)
        }
    val markerLayout = targets.sites
    val choiceLeaders =
        remember(markerLayout, roleInk) {
            buildMap {
                for ((cell, markers) in
                    markerLayout.filter { it.point != it.origin }.groupBy { it.cell }) {
                    val marks = roleInk[cell].orEmpty()
                    for (m in markers) put(m.option.id, leaderStart(m.origin, m.point, marks))
                }
            }
        }
    LaunchedEffect(
        seed,
        game.phase,
        game.current,
        legal,
        prefs.roleZoom,
        skin,
        lands.isNotEmpty(),
    ) {
        val currentFocus = drag.roleFocus
        if (game.phase != "action" || !prefs.roleZoom) {
            if (currentFocus != null) {
                camera = currentFocus.anchor.viewport.camera
                drag.roleFocus = null
            }
            return@LaunchedEffect
        }
        if (!legal || drag.manualCamera || lands.isEmpty()) return@LaunchedEffect
        val anchor = drag.pendingRole ?: return@LaunchedEffect
        drag.pendingRole = null
        if (anchor.cell != game.latest.cell || anchor.viewport.bounds != viewport.bounds)
            return@LaunchedEffect
        val plan = focusForRoleSites(anchor, allMarkers, density) ?: RoleFocus(anchor, camera)
        drag.roleFocus = plan
        if (plan.camera == camera) return@LaunchedEffect
        val motion =
            android.provider.Settings.Global.getFloat(
                context.contentResolver,
                android.provider.Settings.Global.ANIMATOR_DURATION_SCALE,
                1f,
            ) > 0f
        if (!motion || !prefs.atmosphere) camera = plan.camera
        else
            Animatable(anchor.viewport.camera.unit).animateTo(plan.camera.unit, tween(180)) {
                if (drag.roleFocus === plan) cameraForPinnedEdge(anchor, value)?.let { camera = it }
            }
    }
    // Only recalculate positions when accepted board state or active artwork changes.
    val settled =
        remember(game.board, lands, painted, skin) {
            buildMap {
                for (tile in game.board) {
                    val piece = tile.piece ?: continue
                    val at = painted.locate(tile.id, piece.connection, piece.anchor) ?: piece.anchor
                    val marks = lands[tile.id]?.visualMarks(skin, painted).orEmpty()
                    put(tile.cell, settledRole(at, marks))
                }
            }
        }
    val observedTargets by rememberUpdatedState(targets)
    var pressed by remember(seed, game.current, game.phase) { mutableStateOf<String?>(null) }
    val pulse = remember(seed) { Animatable(0f) }
    val motion =
        prefs.atmosphere &&
            android.provider.Settings.Global.getFloat(
                context.contentResolver,
                android.provider.Settings.Global.ANIMATOR_DURATION_SCALE,
                1f,
            ) > 0f
    LaunchedEffect(action?.id, legal, motion) {
        pulse.snapTo(0f)
        if (legal && motion && action?.anchor != null) {
            pulse.snapTo(1f)
            pulse.animateTo(0f, tween(150))
        }
    }
    LaunchedEffect(ids, skin, side, lands, game.deck) {
        if (series != null && game.deck == NEW_DECK && art.overview(series) != null) revision++
        for (id in ids) {
            val land = lands[id] ?: continue
            val key = Sprite(game.deck, skin, id, side)
            if (art.cached(key) == null) art.sprite(key, land)
            // The held preview may have populated the cache between composition
            // and this effect. Invalidate the observable map in either case.
            revision++
        }
    }
    LaunchedEffect(objectKeys) {
        for (key in objectKeys) {
            if (!art.objectReady(key)) art.loadObject(key)
            revision++
        }
    }
    val paint = remember { Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG) }
    val rolePaint = remember { Paint(Paint.ANTI_ALIAS_FLAG) }
    val mismatchOutline = remember {
        android.graphics.DashPathEffect(floatArrayOf(.095f, .052f), 0f)
    }
    val surface =
        remember(window) {
            Brush.radialGradient(
                listOf(Color(0xff3d5847), Color(0xff2a4437), Color(0xff193128)),
                center = Offset(window.width * .49f, window.height * .43f),
                radius = max(1f, max(window.width, window.height) * .72f),
            )
        }
    val reading = game.board.getOrNull(inspected)
    val turnDescription =
        if (game.finished) words("Final board", "Партия завершена")
        else words("Clan turn", "Ход клана") + " · " + game.players[game.current].name
    val boardDescription =
        when {
            reading != null -> words.placedTile(reading, lands[reading.id], game.players)
            game.finished || !legal -> turnDescription
            game.phase == "place" ->
                listOf(
                        turnDescription,
                        words.placement(selected, rotation, game.placements),
                        words.edges(lands[game.hand], rotation),
                    )
                    .filter { it.isNotEmpty() }
                    .joinToString(". ")
            action != null ->
                turnDescription +
                    ". " +
                    words.site(action, allMarkers.firstOrNull { it.option.id == action.id })
            else ->
                turnDescription +
                    ". " +
                    words(
                        "Choose a site or leave the tile empty",
                        "Выберите участок или оставьте тайл пустым",
                    )
        }
    Box(modifier.clip(RoundedCornerShape(14.dp)).background(Color(0xff294237))) {
        Canvas(
            Modifier.fillMaxSize()
                .testTag("native-board")
                .then(
                    if (keyboardFocus) Modifier.border(2.dp, Ember, RoundedCornerShape(14.dp))
                    else Modifier
                )
                .onFocusChanged { keyboardFocus = it.isFocused }
                .onKeyEvent { event ->
                    if (
                        event.type != KeyEventType.KeyDown ||
                            event.isCtrlPressed ||
                            event.isMetaPressed ||
                            event.isAltPressed
                    )
                        return@onKeyEvent false
                    val delta = if (event.isShiftPressed) -1 else 1
                    when (event.key) {
                        Key.N ->
                            stepDraft?.let {
                                it(delta)
                                true
                            } ?: false
                        Key.R ->
                            rotateDraft?.let {
                                it(delta)
                                true
                            } ?: false
                        Key.I -> inspectPlaced(delta)
                        else -> false
                    }
                }
                .focusable()
                .semantics {
                    contentDescription =
                        words(
                            "Board, placed tiles: ${game.board.size}",
                            "Поле, выложено тайлов: ${game.board.size}",
                        )
                    stateDescription =
                        listOfNotNull(roomStatus, boardDescription).joinToString(". ")
                    this[MapArtworkReady] = available
                    this[MapViewportGeometry] = viewport
                    customActions = buildList {
                        add(
                            CustomAccessibilityAction(words("Zoom in", "Увеличить")) {
                                cameraControl(1.25f)
                                true
                            }
                        )
                        add(
                            CustomAccessibilityAction(words("Zoom out", "Уменьшить")) {
                                cameraControl(.8f)
                                true
                            }
                        )
                        add(
                            CustomAccessibilityAction(words("Fit board", "Всё поле")) {
                                cameraControl(0f)
                                true
                            }
                        )
                        if (stepDraft != null)
                            add(
                                CustomAccessibilityAction(
                                    words("Next adjacent cell", "Следующая соседняя клетка")
                                ) {
                                    stepDraft(1)
                                    true
                                }
                            )
                        if (rotateDraft != null)
                            add(
                                CustomAccessibilityAction(
                                    words(
                                        "Rotate tile clockwise",
                                        "Повернуть тайл по часовой стрелке",
                                    )
                                ) {
                                    rotateDraft(1)
                                    true
                                }
                            )
                        if (rotateDraft != null)
                            add(
                                CustomAccessibilityAction(
                                    words(
                                        "Rotate tile counterclockwise",
                                        "Повернуть тайл против часовой стрелки",
                                    )
                                ) {
                                    rotateDraft(-1)
                                    true
                                }
                            )
                        if (game.board.isNotEmpty()) {
                            add(
                                CustomAccessibilityAction(
                                    words(
                                        "Read next placed tile",
                                        "Прочитать следующий выложенный тайл",
                                    )
                                ) {
                                    inspectPlaced(1)
                                }
                            )
                            add(
                                CustomAccessibilityAction(
                                    words(
                                        "Read previous placed tile",
                                        "Прочитать предыдущий выложенный тайл",
                                    )
                                ) {
                                    inspectPlaced(-1)
                                }
                            )
                        }
                    }
                }
                .onSizeChanged { window = it }
                .onGloballyPositioned { origin = it.positionInWindow() }
                .dragPlacement(
                    drag,
                    legal && game.phase == "place" && selected != null,
                    canStart = { at -> drag.viewport?.hit(at)?.first == selected?.cell },
                    onDrop = onStage,
                    generation = game.board,
                    afterDragPinch = { at, pan, z ->
                        drag.useCamera()
                        camera = zoomCamera(camera, at, pan, z, window, density, tilt)
                    },
                )
                .pointerInput(seed, window, tilt) {
                    detectTransformGestures { at, pan, z, _ ->
                        drag.useCamera()
                        camera = zoomCamera(camera, at, pan, z, window, density, tilt)
                    }
                }
                .pointerInput(seed, window, tilt, game.phase, game.current, legal) {
                    detectTapGestures(
                        onPress = { p ->
                            val map = drag.viewport
                            val location = map?.hit(origin + p)
                            if (legal && game.phase == "action" && map != null && location != null)
                                pressed =
                                    observedTargets
                                        .hit(
                                            location.first,
                                            location.second,
                                            map.camera.unit,
                                            map.tilt,
                                            density,
                                        )
                                        ?.option
                                        ?.id
                            try {
                                tryAwaitRelease()
                            } finally {
                                pressed = null
                            }
                        }
                    ) { p ->
                        drag.viewport?.hit(origin + p)?.let { (cell, anchor) ->
                            currentPick(cell, anchor, observedTargets)
                        }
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
                        val hovering = drag.pointer != null && drag.target == cell
                        val mismatch = hovering && Position(cell, rotation) !in game.placements
                        paint.color =
                            when {
                                mismatch -> 0x668d4d3e
                                hovering -> 0x88daa15b.toInt()
                                else -> 0x275cb685
                            }
                        c.drawRect(x + .03f, y + .03f, x + .97f, y + .97f, paint)
                        paint.style = Paint.Style.STROKE
                        paint.strokeWidth = .017f
                        paint.color =
                            when {
                                mismatch -> 0xffed9980.toInt()
                                hovering -> Ember.toArgb()
                                else -> 0xff87a78e.toInt()
                            }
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
                    paint.color = android.graphics.Color.WHITE
                    if (
                        !art.drawCurrent(
                            c,
                            Sprite(game.deck, skin, id, side),
                            lands[id],
                            RectF(-.492f, -.492f, .492f, .492f),
                            paint,
                        )
                    ) {
                        paint.color = 0xff9fa47a.toInt()
                        c.drawRect(-.49f, -.49f, .49f, .49f, paint)
                    }
                    c.restore()
                }
                for (t in visibleTiles) {
                    tile(t.id, t.cell, t.rotation)
                    val camp =
                        if (t.camp && series?.cold == true && t.id in painted)
                            art.objectImage(AtelierObject(CAMP_FRAME, side))
                        else null
                    if (camp != null)
                        drawAtelierBitmap(c, paint, camp, t.cell.x + .5f, t.cell.y + .5f, .984f)
                    else if (t.camp) {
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
                    val piece = t.piece
                    val badge = settled[t.cell]
                    val site =
                        if (series != null && t.id in painted && piece?.connection != null)
                            lands[t.id]?.atelierSites?.get(piece.connection)
                        else null
                    val token =
                        if (piece != null && site != null)
                            series?.token(piece.role, piece.player)?.let {
                                art.objectImage(AtelierObject(it, tokenSide))
                            }
                        else null
                    if (token != null && site != null) {
                        val at = site.onTile().rotated(t.rotation)
                        drawAtelierBitmap(
                            c,
                            paint,
                            token,
                            t.cell.x + at.x,
                            t.cell.y + at.y,
                            .984f * site.side,
                        )
                    } else if (piece != null && badge != null) {
                        val center = badge.center.rotated(t.rotation)
                        val start = badge.leadStart.rotated(t.rotation)
                        val radius = min(SETTLED_RADIUS, 16f * density / camera.unit)
                        drawRoleLeader(
                            c,
                            rolePaint,
                            t.cell,
                            start,
                            center,
                            radius,
                            0xff453c2c.toInt(),
                            min(.023f, 2f * density / camera.unit),
                        )
                        drawRoleMarker(
                            c,
                            rolePaint,
                            t.cell.x + center.x,
                            t.cell.y + center.y,
                            radius,
                            piece.role,
                            false,
                            ClanColors[piece.player].toArgb(),
                        )
                    }
                    if (t == game.latest && settling.value > 0f) {
                        paint.style = Paint.Style.STROKE
                        paint.strokeWidth = .045f
                        paint.color = Ember.copy(alpha = settling.value).toArgb()
                        c.drawRoundRect(
                            t.cell.x + .024f,
                            t.cell.y + .024f,
                            t.cell.x + .976f,
                            t.cell.y + .976f,
                            .04f,
                            .04f,
                            paint,
                        )
                    }
                }
                if (selected != null && game.hand != null) {
                    tile(game.hand, selected.cell, selected.rotation)
                    val fits = selected in game.placements
                    paint.style = Paint.Style.STROKE
                    paint.strokeWidth = .055f
                    paint.color = if (fits) Ember.toArgb() else 0xffed9980.toInt()
                    paint.pathEffect = if (fits) null else mismatchOutline
                    c.drawRect(
                        selected.cell.x + .025f,
                        selected.cell.y + .025f,
                        selected.cell.x + .975f,
                        selected.cell.y + .975f,
                        paint,
                    )
                    paint.pathEffect = null
                }
                if (legal)
                    for (cell in targets.chooser) {
                        val point = targets.chooserPoints[cell]
                        val x = cell.x + (point?.x ?: .5f)
                        val y = cell.y + (point?.y ?: .5f)
                        val radius =
                            if (point == null) .23f else min(.15f, 18f * density / camera.unit)
                        paint.style = Paint.Style.FILL
                        paint.color = Ink.toArgb()
                        c.drawCircle(x, y, radius, paint)
                        paint.color = Ember.toArgb()
                        val step = if (point == null) .11f else .48f * radius
                        val dot = if (point == null) .038f else .165f * radius
                        for (offset in -1..1) c.drawCircle(x + offset * step, y, dot, paint)
                    }
                if (legal)
                    for (m in markerLayout) {
                        val x = m.cell.x + m.point.x
                        val y = m.cell.y + m.point.y
                        val radius = (18f * density / camera.unit).coerceIn(.065f, .23f)
                        choiceLeaders[m.option.id]?.let { start ->
                            drawRoleLeader(
                                c,
                                rolePaint,
                                m.cell,
                                start,
                                m.point,
                                radius,
                                Ember.toArgb(),
                                min(.018f, 2f * density / camera.unit),
                            )
                        }
                        drawRoleMarker(
                            c,
                            rolePaint,
                            x,
                            y,
                            radius *
                                roleFeedbackScale(
                                    motion,
                                    pressed == m.option.id,
                                    action == m.option,
                                    pulse.value,
                                ),
                            m.option.role,
                            action == m.option || pressed == m.option.id,
                            illustration =
                                if (m.cell in illustratedCells)
                                    series?.token(m.option.role, game.current)?.let {
                                        art.objectImage(AtelierObject(it, tokenSide))
                                    }
                                else null,
                        )
                    }
                c.restore()
            }
        }
        if (legal)
            for (marker in markerLayout) {
                val tileRect = viewport.rect(marker.cell)
                val at =
                    Offset(
                        tileRect.left + marker.point.x * tileRect.width,
                        tileRect.top + marker.point.y * tileRect.height,
                    )
                if (viewport.bounds.contains(at)) {
                    val side = 48.dp
                    Box(
                        Modifier.absoluteOffset {
                                IntOffset(
                                    (at.x - origin.x - side.toPx() / 2f).roundToInt(),
                                    (at.y - origin.y - side.toPx() / 2f).roundToInt(),
                                )
                            }
                            .size(side)
                            .testTag("map-role-${marker.option.id}")
                            .semantics {
                                role = androidx.compose.ui.semantics.Role.RadioButton
                                this.selected = action?.id == marker.option.id
                                contentDescription = words.site(marker.option, marker)
                                onClick {
                                    currentPick(marker.cell, marker.point, targets)
                                    true
                                }
                            }
                    )
                }
            }
        val protectedCell =
            drag.target?.takeIf { it in positions }
                ?: selected?.cell
                ?: game.latest.cell.takeIf { legal && game.phase == "action" }
        val protected = protectedCell?.let(viewport::rect)
        val dock = boardCameraCorner(viewport.bounds, density, protected, toolbarBounds)
        if (dock != null)
            Surface(
                Modifier.align(
                        when (dock) {
                            CameraCorner.LowerLeft ->
                                androidx.compose.ui.AbsoluteAlignment.BottomLeft
                            CameraCorner.LowerRight ->
                                androidx.compose.ui.AbsoluteAlignment.BottomRight
                            CameraCorner.UpperLeft -> androidx.compose.ui.AbsoluteAlignment.TopLeft
                            CameraCorner.UpperRight ->
                                androidx.compose.ui.AbsoluteAlignment.TopRight
                        }
                    )
                    .padding(8.dp),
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
                            onClick = { cameraControl(factor) },
                            modifier =
                                Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                                    .testTag(tag)
                                    .semantics {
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
    var width by remember { mutableIntStateOf(0) }
    val skin = skinFor(game, prefs)
    val pixels = spriteSize(width.toFloat(), skin)
    val sprite = Sprite(game.deck, skin, id, pixels)
    val measured = width > 0
    var overviewReady by remember(art, game.deck, skin) { mutableStateOf(false) }
    val definition = art.currentDefinition(game.deck, id, land)
    val bitmap by
        key(game.deck, skin, id) {
            produceState<Bitmap?>(null, sprite, definition, measured) {
                if (measured && definition != null) {
                    val series = AtelierSeries.named(skin)
                    if (series != null && game.deck == NEW_DECK)
                        overviewReady = art.overview(series) != null
                    art.display(sprite)?.let { value = it }
                    value = art.sprite(sprite, definition)
                }
            }
        }
    Canvas(
        modifier
            .onSizeChanged { width = it.width }
            .clip(RoundedCornerShape(5.dp))
            .semantics {
                this[HandArtworkReady] = measured && bitmap != null && art.cached(sprite) != null
            }
            .background(Color(0xff9ca178))
    ) {
        // DrawScope already knows the real bounds on the very first frame; onSizeChanged and the
        // background decoder can catch up later. Rotation applies to either representation.
        val key = Sprite(game.deck, skin, id, spriteSize(size.width, skin))
        overviewReady // Invalidate this frame as soon as the sheet can cover the current hand.
        drawIntoCanvas { target ->
            val c = target.nativeCanvas
            c.save()
            c.rotate(90f * rotation, size.width / 2, size.height / 2)
            art.drawCurrent(
                c,
                key,
                definition,
                RectF(0f, 0f, size.width, size.height),
                Paint(Paint.FILTER_BITMAP_FLAG),
                bitmap,
            )
            c.restore()
        }
    }
}
