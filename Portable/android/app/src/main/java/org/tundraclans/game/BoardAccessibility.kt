package org.tundraclans.game

import androidx.compose.ui.semantics.SemanticsPropertyKey

// Rendering tests wait for actual tile sprites. This technical signal is
// intentionally independent of the player's spoken board state.
internal val MapArtworkReady = SemanticsPropertyKey<Boolean>("MapArtworkReady")
internal val HandArtworkReady = SemanticsPropertyKey<Boolean>("HandArtworkReady")

internal fun Words.cell(cell: Cell): String =
    invoke("Column ${cell.x}, row ${cell.y}", "Столбец ${cell.x}, строка ${cell.y}")

internal fun Words.edges(land: Land?, rotation: Int): String {
    if (land == null || land.edges.size != 4) return ""
    val directions =
        listOf(
            invoke("Top", "Сверху"),
            invoke("right", "справа"),
            invoke("bottom", "снизу"),
            invoke("left", "слева"),
        )
    return directions
        .mapIndexed { side, direction ->
            val terrain =
                when (land.edges[(side - rotation).mod(4)]) {
                    "RIVER" -> invoke("river", "река")
                    "FOREST" -> invoke("forest", "лес")
                    "GRASS" -> invoke("meadow", "луг")
                    else -> invoke("unknown terrain", "неизвестная местность")
                }
            "$direction — $terrain"
        }
        .joinToString(", ")
}

internal fun Words.rotation(turns: Int): String =
    invoke("Rotation ${turns.mod(4) * 90}°", "Поворот ${turns.mod(4) * 90}°")

internal fun Words.placement(selected: Position?, rotation: Int, legal: List<Position>): String {
    if (selected == null)
        return invoke("No cell selected", "Клетка не выбрана") + ". " + this.rotation(rotation)
    val verdict =
        if (selected in legal) invoke("Fits here", "Подходит")
        else if (legal.none { it.cell == selected.cell })
            invoke("No rotation fits here", "Ни один поворот не подходит")
        else invoke("Doesn’t fit here", "Не подходит")
    return cell(selected.cell) + ". " + this.rotation(rotation) + ". " + verdict
}

internal fun Words.placementHint(
    selected: Position?,
    rotation: Int,
    legal: List<Position>,
): String =
    when {
        selected == null -> this.rotation(rotation)
        selected in legal -> invoke("Edges match", "Края совпадают")
        legal.none { it.cell == selected.cell } ->
            invoke("Try another square", "Выберите другую клетку")
        else -> invoke("Rotate or move the tile", "Поверните или переместите тайл")
    }

private fun Words.featureArea(marker: Marker): String {
    val x =
        when {
            marker.origin.x < .37f -> -1
            marker.origin.x > .63f -> 1
            else -> 0
        }
    val y =
        when {
            marker.origin.y < .37f -> -1
            marker.origin.y > .63f -> 1
            else -> 0
        }
    return when (y * 3 + x) {
        -4 -> invoke("upper left", "вверху слева")
        -3 -> invoke("top", "вверху")
        -2 -> invoke("upper right", "вверху справа")
        -1 -> invoke("left", "слева")
        0 -> invoke("center", "центр")
        1 -> invoke("right", "справа")
        2 -> invoke("lower left", "внизу слева")
        3 -> invoke("bottom", "внизу")
        else -> invoke("lower right", "внизу справа")
    }
}

internal fun Words.choiceLabel(option: Action, marker: Marker?, sites: List<Marker>): String {
    val role = role(option.role)
    if (marker == null || sites.count { it.option.role == option.role } <= 1) return role
    val area = featureArea(marker)
    val repeated = sites.any {
        it.option.id != option.id && it.option.role == option.role && featureArea(it) == area
    }
    return if (repeated) "$role · $area · ${marker.number}" else "$role · $area"
}

internal fun Words.site(option: Action, marker: Marker?): String {
    if (marker == null) return role(option.role)
    return listOf(
            invoke("Site ${marker.number}", "Участок ${marker.number}"),
            role(option.role),
            cell(marker.cell),
            featureArea(marker),
        )
        .joinToString(". ")
}

internal fun Words.placedTile(tile: Tile, land: Land?, players: List<Player>): String = buildList {
    add(cell(tile.cell))
    add(rotation(tile.rotation))
    edges(land, tile.rotation).takeIf { it.isNotEmpty() }?.let(::add)
    if (land != null) {
        val fish = land.features.sumOf { it.fish }
        val mushrooms = land.features.sumOf { it.mushrooms }
        if (fish > 0) add(invoke("Fish: $fish", "Рыба: $fish"))
        if (mushrooms > 0) add(invoke("Mushrooms: $mushrooms", "Грибы: $mushrooms"))
        if (land.features.any { it.stone }) add(invoke("Menhir", "Менгир"))
        for ((animal, count) in
            land.features.flatMap { it.animals }.groupingBy { it }.eachCount()) {
            val name =
                when (animal) {
                    "MAMMOTH" -> invoke("Mammoth", "Мамонт")
                    "AUROCHS" -> invoke("Aurochs", "Тур")
                    "TIGER" -> invoke("Tiger", "Тигр")
                    "DEER" -> invoke("Deer", "Олень")
                    else -> continue
                }
            add("$name × $count")
        }
    }
    if (tile.piece == null) add(invoke("No figure", "Без фигуры"))
    tile.piece?.let { piece ->
        players.getOrNull(piece.player)?.let { player ->
            add(player.name + " · " + role(piece.role))
        }
    }
    if (tile.camp) add(invoke("Winter camp", "Зимовье"))
}
    .joinToString(". ")
