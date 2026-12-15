package org.tundraclans.game

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlin.math.roundToInt

private enum class DraftIcon {
    Left,
    Right,
    Confirm,
}

@Composable
private fun DraftGlyph(icon: DraftIcon, tint: androidx.compose.ui.graphics.Color) {
    Canvas(Modifier.size(24.dp).clearAndSetSemantics {}) {
        fun x(n: Float) = n * size.width / 24f
        val style =
            androidx.compose.ui.graphics.drawscope.Stroke(
                width = x(2.15f),
                cap = androidx.compose.ui.graphics.StrokeCap.Round,
                join = androidx.compose.ui.graphics.StrokeJoin.Round,
            )
        val path = androidx.compose.ui.graphics.Path()
        when (icon) {
            DraftIcon.Left,
            DraftIcon.Right -> {
                fun px(a: Float) = x(if (icon == DraftIcon.Left) 24f - a else a)
                path.moveTo(px(15.4f), x(19.2f))
                path.cubicTo(px(9f), x(22.8f), px(3f), x(17.5f), px(4.4f), x(11.4f))
                path.cubicTo(px(5.8f), x(5.0f), px(14.8f), x(3.2f), px(19.5f), x(10.2f))
                path.moveTo(px(19.5f), x(5f))
                path.lineTo(px(19.5f), x(10.2f))
                path.lineTo(px(14.2f), x(10.2f))
                drawPath(path, tint, style = style)
            }
            DraftIcon.Confirm -> {
                path.moveTo(x(4.5f), x(12.5f))
                path.lineTo(x(9.4f), x(17.2f))
                path.lineTo(x(19.6f), x(6.6f))
                drawPath(path, tint, style = style)
            }
        }
    }
}

@Composable
private fun PlacementTool(
    icon: DraftIcon,
    description: String,
    tag: String,
    enabled: Boolean,
    action: () -> Unit,
) {
    IconButton(
        onClick = action,
        enabled = enabled,
        modifier = Modifier.size(48.dp).testTag(tag).semantics { contentDescription = description },
    ) {
        val confirm = icon == DraftIcon.Confirm && enabled
        Box(
            Modifier.size(35.dp)
                .background(if (confirm) Ember else Pine, RoundedCornerShape(50))
                .border(
                    1.dp,
                    if (confirm) Ember else Soft.copy(alpha = if (enabled) .62f else .2f),
                    RoundedCornerShape(50),
                ),
            contentAlignment = Alignment.Center,
        ) {
            DraftGlyph(icon, if (confirm) Ink else if (enabled) Ember else Soft.copy(alpha = .45f))
        }
    }
}

@Composable
internal fun PlacementHand(
    game: Game,
    prefs: NativePrefs,
    land: Land?,
    art: TileArt,
    rotation: Int,
    largePane: Boolean,
    enabled: Boolean,
    drag: DraftDrag,
    onStage: (Cell) -> Unit,
    rotate: (Int) -> Unit,
    next: () -> Unit,
    inspect: () -> Unit,
) {
    val w = LocalWords.current
    val hand: @Composable (Dp) -> Unit = { side ->
        HandTile(
            game,
            prefs,
            land,
            art,
            rotation,
            Modifier.size(side)
                .border(1.dp, Ember.copy(alpha = .46f), RoundedCornerShape(6.dp))
                .testTag("hand-tile")
                .dragPlacement(drag, enabled, { true }, onStage, generation = game.board)
                .clickable(onClick = inspect)
                .semantics {
                    contentDescription =
                        w(
                            "Tile in hand. Drag to an adjacent empty square, or inspect.",
                            "Тайл в руке. Перетащите на соседнюю свободную клетку или осмотрите.",
                        )
                    stateDescription =
                        listOf(w.rotation(rotation), w.edges(land, rotation))
                            .filter { it.isNotEmpty() }
                            .joinToString(". ")
                },
        )
    }
    val left: @Composable () -> Unit = {
        PlacementTool(DraftIcon.Left, w("Rotate left", "Повернуть влево"), "rotate-left", enabled) {
            rotate(-1)
        }
    }
    val right: @Composable () -> Unit = {
        PlacementTool(DraftIcon.Right, w("Rotate right", "Повернуть вправо"), "rotate", enabled) {
            rotate(1)
        }
    }
    val info: @Composable () -> Unit = {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            Box(Modifier.size(11.dp).background(ClanColors[game.current], RoundedCornerShape(50)))
            Text(
                game.players[game.current].name,
                fontFamily = DisplayFace,
                fontWeight = FontWeight.SemiBold,
                style = MaterialTheme.typography.titleLarge,
                color = Paper,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Detail(
            if (game.bonus) w("Menhir bonus", "Бонус менгира")
            else
                w(
                    "Tile in hand · ${game.remaining} left",
                    "Тайл в руке · осталось ${game.remaining}",
                )
        )
    }
    val advance: @Composable () -> Unit = {
        TextButton(
            onClick = next,
            enabled = enabled,
            modifier = Modifier.heightIn(min = 48.dp).testTag("next-cell"),
        ) {
            Text(w("Next cell", "Другая клетка"), color = if (enabled) Ember else Soft)
        }
    }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val tabletHandSize = (maxWidth - 100.dp).coerceIn(124.dp, 152.dp)
        val fitsSideControls = maxWidth >= 224.dp
        if (largePane) {
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                info()
                if (fitsSideControls) {
                    Row(
                        Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceEvenly,
                    ) {
                        left()
                        hand(tabletHandSize)
                        right()
                    }
                    advance()
                } else {
                    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                        hand(128.dp)
                    }
                    FlowRow {
                        left()
                        right()
                        advance()
                    }
                }
            }
        } else {
            val side = if (maxWidth < 310.dp) 96.dp else 110.dp
            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(9.dp),
            ) {
                hand(side)
                Column(Modifier.weight(1f)) {
                    info()
                    FlowRow(verticalArrangement = Arrangement.Center) {
                        left()
                        right()
                        advance()
                    }
                }
            }
        }
    }
}

internal fun placementToolbarFrame(
    cell: Cell?,
    drag: DraftDrag,
    root: Rect,
    density: Density,
    tiles: List<Tile>,
    reserveForRoles: Boolean = false,
    preferredRoleWidthDp: Float = 0f,
): Rect? {
    val map = drag.viewport ?: return null
    val pinned = drag.roleFocus?.anchor ?: drag.pendingRole
    if (
        pinned != null &&
            pinned.cell == cell &&
            pinned.viewport.bounds == map.bounds &&
            pinned.controls.intersect(map.bounds.intersect(root)) == pinned.controls
    )
        return pinned.controls
    val tile = cell?.let(map::rect) ?: return null
    val size = with(density) { Size(202.dp.roundToPx().toFloat(), 48.dp.roundToPx().toFloat()) }
    val initialDock = boardCameraCorner(map.bounds, density.density, tile, null)
    val gap = with(density) { 5.dp.toPx() }
    val occupied = tiles.map { map.rect(it.cell) }
    fun frame(workspace: Size, fits: (Rect) -> Boolean): Rect? =
        placementToolbarOrigin(
                tile,
                map.bounds,
                root,
                size,
                gap,
                occupied,
                workspace,
            ) { strip ->
                (initialDock == null ||
                    boardCameraCorner(map.bounds, density.density, tile, strip) != null) &&
                    fits(strip)
            }
            ?.let { Rect(it, size) }
    val adjacent = frame(Size.Zero) { true } ?: return null
    if (!reserveForRoles || drag.manualCamera) return adjacent

    // Three rows and columns accommodate a lake's eight sites at the normal 48dp target size.
    val base = maxOf(170f, 144f / map.tilt)
    for (width in listOf(maxOf(base, preferredRoleWidthDp), base).distinct()) {
        val working = width * density.density + 1f
        fun leavesRoom(strip: Rect): Boolean {
            val pose = cameraForPinnedEdge(ConfirmedAnchor(cell, map, strip, gap), working)
            return pose != null && pose.unit >= working - .01f
        }
        if (leavesRoom(adjacent)) return adjacent
        frame(Size.Zero, ::leavesRoom)?.let {
            return it
        }
        frame(Size(working, working * map.tilt), ::leavesRoom)?.let {
            return it
        }
    }
    return adjacent
}

/**
 * Window-relative by design: the same anchor works when the board is beside the hand or above it.
 * Camera movement never follows a pointer drop.
 */
@Composable
internal fun PlacementOverlay(
    game: Game,
    prefs: NativePrefs,
    art: TileArt,
    hand: Land?,
    rotation: Int,
    active: Boolean,
    selected: Position?,
    choice: Action?,
    drag: DraftDrag,
    root: Rect,
    frame: Rect?,
    trayVisible: Boolean,
    rotate: (Int) -> Unit,
    confirmPlacement: () -> Unit,
    choose: (Action) -> Unit,
    confirmChoice: () -> Unit,
    displayedSites: List<Marker>,
) {
    val w = LocalWords.current
    val density = LocalDensity.current
    if (!active && frame == null) return
    val pointer = drag.pointer
    if (active && pointer != null && game.phase == "place") {
        // Lift the carried illustration slightly so the target square remains visible.
        val side =
            with(density) {
                (drag.viewport?.camera?.unit ?: 96.dp.toPx()).toDp().coerceIn(84.dp, 126.dp)
            }
        val px = with(density) { side.toPx() }
        HandTile(
            game,
            prefs,
            hand,
            art,
            rotation,
            Modifier.absoluteOffset {
                    IntOffset(
                        (pointer.x - root.left - px * .5f).roundToInt(),
                        (pointer.y - root.top - px * 1.12f).roundToInt(),
                    )
                }
                .size(side)
                .shadow(8.dp, RoundedCornerShape(6.dp))
                .alpha(.86f)
                .clearAndSetSemantics {},
        )
        return
    }
    val acting = game.phase == "action"
    val cell = if (acting) game.latest.cell else selected?.cell ?: return
    val at = frame?.topLeft ?: return
    var menu by remember(cell, game.phase) { mutableStateOf(false) }
    Surface(
        Modifier.absoluteOffset {
                IntOffset((at.x - root.left).roundToInt(), (at.y - root.top).roundToInt())
            }
            .size(202.dp, 48.dp)
            .testTag("tile-tools"),
        color = Night,
        border = BorderStroke(1.dp, Ember.copy(alpha = .78f)),
        shape = RoundedCornerShape(12.dp),
        shadowElevation = 4.dp,
    ) {
        Row(
            Modifier.fillMaxSize(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (!acting) {
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    PlacementTool(
                        DraftIcon.Left,
                        w("Rotate preview left", "Повернуть тайл на поле влево"),
                        "preview-left",
                        active,
                    ) {
                        rotate(-1)
                    }
                }
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    PlacementTool(
                        DraftIcon.Confirm,
                        w("Place this tile", "Положить этот тайл"),
                        if (trayVisible) "preview-place" else "place",
                        active && selected in game.placements,
                        confirmPlacement,
                    )
                }
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    PlacementTool(
                        DraftIcon.Right,
                        w("Rotate preview right", "Повернуть тайл на поле вправо"),
                        "preview-right",
                        active,
                    ) {
                        rotate(1)
                    }
                }
            } else {
                val sites = remember(displayedSites) { displayedSites.associateBy { it.option.id } }
                val pass = game.actions.firstOrNull { it.role == "pass" }
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    if (game.actions.any { it.role != "pass" }) {
                        TextButton(
                            onClick = { menu = true },
                            enabled = active,
                            contentPadding = PaddingValues(horizontal = 4.dp),
                            modifier =
                                Modifier.fillMaxWidth()
                                    .height(48.dp)
                                    .testTag("preview-sites")
                                    .semantics {
                                        contentDescription = w("Choose a role", "Выбрать роль")
                                    },
                        ) {
                            Text(
                                w("Role", "Роль"),
                                color = Paper,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                style = MaterialTheme.typography.labelLarge,
                            )
                            Text(" ▾", color = Ember, modifier = Modifier.clearAndSetSemantics {})
                        }
                        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                            for (option in game.actions.filter { it.role != "pass" }) {
                                val marker = sites[option.id]
                                val title = w.choiceLabel(option, marker, displayedSites)
                                DropdownMenuItem(
                                    text = { Text(title) },
                                    leadingIcon = {
                                        RoleIcon(
                                            option.role,
                                            choice?.id == option.id,
                                            art,
                                            AtelierSeries.named(skinFor(game, prefs)),
                                            game.current,
                                        )
                                    },
                                    modifier =
                                        Modifier.testTag(
                                                if (trayVisible) "preview-action-${option.id}"
                                                else "action-${option.id}"
                                            )
                                            .semantics {
                                                role = Role.RadioButton
                                                this.selected = choice?.id == option.id
                                                stateDescription = w.site(option, marker)
                                            },
                                    onClick = {
                                        menu = false
                                        choose(option)
                                    },
                                )
                            }
                        }
                    }
                }
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    TextButton(
                        onClick = { pass?.let(choose) },
                        enabled = active && pass != null,
                        contentPadding = PaddingValues(0.dp),
                        modifier =
                            Modifier.size(48.dp)
                                .testTag(if (trayVisible) "preview-pass" else "action-pass")
                                .semantics {
                                    this.selected = choice != null && choice == pass
                                },
                    ) {
                        Text(w("Pass", "Пас"), color = if (choice == pass) Ember else Paper)
                    }
                }
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    PlacementTool(
                        DraftIcon.Confirm,
                        w("Confirm piece or pass", "Подтвердить фигуру или пас"),
                        if (trayVisible) "preview-confirm" else "confirm-action",
                        active && choice != null && choice in game.actions,
                        confirmChoice,
                    )
                }
            }
        }
    }
}
