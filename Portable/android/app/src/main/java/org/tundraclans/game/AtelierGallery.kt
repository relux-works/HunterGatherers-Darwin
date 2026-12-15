package org.tundraclans.game

import android.graphics.Bitmap
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

internal fun NativePrefs.series(mode: String, deck: String): AtelierSeries? =
    if (deck != NEW_DECK) null else if (mode == CLASSIC) classicSeries else tundraSeries

@Composable
internal fun atelierObject(art: TileArt?, path: String?, pixels: Int): Bitmap? {
    if (path == null || art == null) return null
    val resource = AtelierObject(path, pixels)
    return key(art, resource) {
        produceState(art.objectImage(resource)) { value = art.loadObject(resource) }.value
    }
}

private const val GALLERY_TILE = "REG_RIVER_CURVE_NW_FOREST_ES_MENHIR_DEER_01"

@Composable
private fun AtelierSample(art: TileArt, series: AtelierSeries, pixels: Int, modifier: Modifier) {
    val sprite = Sprite(NEW_DECK, series.key, GALLERY_TILE, pixels)
    val cover =
        key(art, sprite) {
            produceState(art.cached(sprite)) {
                    val tile = art.definitions(NEW_DECK)[GALLERY_TILE] ?: return@produceState
                    value = art.sprite(sprite, tile)
                }
                .value
        }
    val token = atelierObject(art, series.token("fisher", 0), 96)
    BoxWithConstraints(modifier.background(Pine), contentAlignment = Alignment.Center) {
        val side = minOf(maxWidth, maxHeight)
        val tokenReady =
            token != null || art.objectReady(AtelierObject(series.token("fisher", 0)!!, 96))
        if (cover != null)
            Box(
                Modifier.size(side)
                    .then(
                        if (tokenReady) Modifier.testTag("atelier-preview-${series.key}")
                        else Modifier
                    )
            ) {
                Image(cover.asImageBitmap(), null, Modifier.fillMaxSize())
                val site = art.cachedDefinitions(NEW_DECK)?.get(GALLERY_TILE)?.atelierSites?.get(0)
                if (
                    token != null &&
                        site != null &&
                        !((series.key to GALLERY_TILE) in art.unavailableAtelier.value)
                ) {
                    Image(
                        token.asImageBitmap(),
                        null,
                        Modifier.absoluteOffset(
                                x = side * (site.center.x - site.side / 2),
                                y = side * (site.center.y - site.side / 2),
                            )
                            .size(side * site.side),
                    )
                }
            }
    }
}

@Composable
internal fun AtelierEntry(model: TableModel, mode: String, open: () -> Unit) {
    val words = LocalWords.current
    val selected = model.prefs.series(mode, NEW_DECK)
    Surface(
        onClick = open,
        color = Pine,
        shape = RoundedCornerShape(12.dp),
        border = BorderStroke(1.dp, Soft.copy(alpha = .46f)),
        modifier = Modifier.fillMaxWidth().testTag("atelier-gallery"),
    ) {
        Row(
            Modifier.padding(9.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            AtelierSample(
                model.art,
                selected ?: AtelierSeries.Summer,
                96,
                Modifier.size(54.dp).clip(RoundedCornerShape(6.dp)),
            )
            Column(Modifier.weight(1f)) {
                Text(
                    words("Illustrated New Horizons", "Иллюстрации для Новых горизонтов"),
                    color = Paper,
                    fontFamily = DisplayFace,
                    style = MaterialTheme.typography.titleMedium,
                )
                Text(
                    selected?.title(words) ?: words("Choose a collection", "Выбрать серию"),
                    color = Ember,
                    style = MaterialTheme.typography.bodyMedium,
                )
            }
        }
    }
}

@Composable
internal fun AtelierGallery(
    model: TableModel,
    initialMode: String,
    fixedMode: Boolean,
    close: () -> Unit,
) {
    val words = LocalWords.current
    var mode by rememberSaveable(initialMode) { mutableStateOf(initialMode) }
    val current = model.prefs.series(mode, NEW_DECK)
    fun choose(series: AtelierSeries?) {
        val prefs = model.prefs
        model.updatePrefs(
            if (mode == CLASSIC) prefs.copy(classicSeries = series)
            else prefs.copy(tundraSeries = series)
        )
    }
    Sheet(words("Illustrated New Horizons", "Иллюстрации для Новых горизонтов"), close) {
        if (!fixedMode) {
            FlowRow(
                modifier = Modifier.selectableGroup(),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                for ((id, title) in listOf(TUNDRA to "Tundra Clans", CLASSIC to "HG Classic")) {
                    FilterChip(
                        selected = mode == id,
                        onClick = { mode = id },
                        label = { Text(title) },
                        modifier = Modifier.heightIn(min = 48.dp).testTag("atelier-mode-$id"),
                    )
                }
            }
        } else Text(if (mode == CLASSIC) "HG Classic" else "Tundra Clans", color = Ember)
        BoxWithConstraints(Modifier.fillMaxWidth().selectableGroup()) {
            val columns = if (maxWidth < 274.dp || LocalDensity.current.fontScale >= 1.6f) 1 else 2
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (pair in AtelierSeries.entries.chunked(columns)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        for (series in pair) {
                            val selected = current == series
                            Surface(
                                shape = RoundedCornerShape(12.dp),
                                color = if (selected) Pine else Night,
                                border =
                                    BorderStroke(
                                        if (selected) 2.dp else 1.dp,
                                        if (selected) Ember else Soft.copy(alpha = .45f),
                                    ),
                                modifier =
                                    Modifier.weight(1f)
                                        .selectable(selected, role = Role.RadioButton) {
                                            choose(series)
                                        }
                                        .testTag("atelier-${series.key}"),
                            ) {
                                val caption: @Composable () -> Unit = {
                                    Row(
                                        Modifier.fillMaxWidth().padding(4.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Text(
                                            series.title(words),
                                            Modifier.weight(1f),
                                            fontFamily = DisplayFace,
                                            color = Paper,
                                            style = MaterialTheme.typography.titleMedium,
                                            fontWeight =
                                                if (selected) FontWeight.Bold
                                                else FontWeight.Medium,
                                        )
                                        if (selected)
                                            Text(
                                                "✓",
                                                Modifier.clearAndSetSemantics {},
                                                color = Ember,
                                            )
                                    }
                                }
                                if (columns == 1)
                                    Row(
                                        Modifier.padding(7.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(9.dp),
                                    ) {
                                        AtelierSample(
                                            model.art,
                                            series,
                                            216,
                                            Modifier.size(82.dp).clip(RoundedCornerShape(6.dp)),
                                        )
                                        Box(Modifier.weight(1f)) { caption() }
                                    }
                                else
                                    Column(
                                        Modifier.padding(7.dp),
                                        verticalArrangement = Arrangement.spacedBy(5.dp),
                                    ) {
                                        AtelierSample(
                                            model.art,
                                            series,
                                            216,
                                            Modifier.fillMaxWidth()
                                                .height(122.dp)
                                                .clip(RoundedCornerShape(6.dp)),
                                        )
                                        caption()
                                    }
                            }
                        }
                    }
                }
            }
        }
        if (current != null) {
            TextButton(
                onClick = { choose(null) },
                modifier = Modifier.heightIn(min = 48.dp).testTag("atelier-original"),
            ) {
                Text(
                    words("Return to previous artwork", "Вернуть прежнее оформление"),
                    color = Ember,
                )
            }
        }
    }
}

@Composable
internal fun AtelierFieldNotes(art: TileArt, series: AtelierSeries) {
    val w = LocalWords.current
    val predator =
        when (series) {
            AtelierSeries.Summer -> w("Tiger", "Тигр")
            AtelierSeries.Ochre -> w("Leopard", "Леопард")
            AtelierSeries.Snow -> w("Snow leopard", "Ирбис")
            AtelierSeries.Aurora -> w("Lynx", "Рысь")
        }
    val fish =
        when (series) {
            AtelierSeries.Summer ->
                w("Crucian carp", "Карась") to w("Brown trout", "Ручьевая форель")
            AtelierSeries.Ochre -> w("Tilapia", "Тиляпия") to w("Barbel", "Усач")
            AtelierSeries.Snow -> w("Whitefish", "Сиг") to w("Salmon", "Лосось")
            AtelierSeries.Aurora -> w("Char", "Голец") to w("Taimen", "Таймень")
        }
    Text(
        series.title(w),
        fontFamily = DisplayFace,
        color = Paper,
        style = MaterialTheme.typography.titleLarge,
    )
    val items =
        listOf(
                "deer" to w("Deer · 1", "Олень · 1"),
                "aurochs" to w("Aurochs · 2", "Тур · 2"),
                "mammoth" to w("Mammoth · 3", "Мамонт · 3"),
                "tiger" to predator,
                "fish" to fish.first,
                "riverfish" to fish.second,
            )
            .map { (key, title) -> "wildlife/${series.key}-$key.svg" to title } +
            listOf("menhir" to w("Menhir", "Менгир"), "mushrooms" to w("Mushrooms", "Грибы")).map {
                (key, title) ->
                "marks/${if(series.cold) "cold" else "warm"}-$key.svg" to title
            }
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        for ((path, title) in items) {
            val image = atelierObject(art, path, 96)
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                image?.let { Image(it.asImageBitmap(), null, Modifier.size(38.dp)) }
                Text(title, color = Paper, style = MaterialTheme.typography.bodyMedium)
            }
        }
    }
}
