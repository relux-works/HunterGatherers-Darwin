package org.tundraclans.game

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

@Composable
internal fun Guide(art: TileArt? = null, series: AtelierSeries? = null, close: () -> Unit) {
    val w = LocalWords.current
    Sheet(w("Field guide", "Полевой справочник"), close) {
        if (art != null && series != null) AtelierFieldNotes(art, series)
        Detail(
            w(
                "The valley grows with every tile. The clan with the highest final score wins; tied clans share victory.",
                "Долина растёт с каждым тайлом. Побеждает клан с наибольшим счётом. При равенстве победа общая.",
            )
        )
        for ((title, body) in
            listOf(
                w("1 · Join the land", "1 · Соедините земли") to
                    w(
                        "Tap a plus next to the board or drag your tile there. Drag the preview again to move it. Rotate either way until each edge matches, then confirm by the tile or below it.",
                        "Нажмите + рядом с полем или перетащите туда тайл. Потяните его снова, чтобы передвинуть. Совместите все края поворотом вправо или влево и подтвердите ход у тайла или под полем.",
                    ),
                w("2 · Choose a feature", "2 · Выберите занятие") to
                    w(
                        "Tap a marked site on the tile, or open its Role menu. Gatherers claim forests, fishers rivers, hunters meadows, and huts entire water systems. You can also pass. Crowded sites enlarge around the confirmation control. Manual zoom or the setting for crowded role choices keeps your chosen view.",
                        "Выберите знак на тайле или откройте меню ролей. Собиратели осваивают леса, рыбаки — реки, охотники — луга, а хижины — целые водные системы. Действие можно пропустить. Если участки рядом, поле увеличится у кнопки подтверждения. Сохраните свой масштаб вручную или отключите увеличение в настройках.",
                    ),
                w("3 · Score the valley", "3 · Освойте долину") to
                    w(
                        "Closed forests pay 2 per tile and 3 per mushroom. Completed rivers pay 1 per tile and fish, including the ending lakes. A menhir in a completed forest grants a bonus tile while the bonus deck lasts.",
                        "Замкнутый лес даёт 2 очка за тайл и 3 за гриб. Завершённая река даёт по 1 очку за тайл и за рыбу, включая рыбу в конечных озёрах. Менгир в завершённом лесу даёт дополнительный тайл, пока не закончилась колода.",
                    ),
                w("Winter camp", "Зимовье") to
                    w(
                        "In Tundra Clans your first legal hut is also your winter camp. Score one extra point per orthogonally adjacent tile at the end, up to four. HG Classic preserves the original rules.",
                        "В Tundra Clans первая хижина становится зимовьем. В конце оно приносит по очку за каждую соседнюю по стороне землю, максимум четыре. HG Classic сохраняет исходные правила.",
                    ),
                w("At the end", "В конце партии") to
                    w(
                        "A hut scores fish across its connected system. Hunters score mammoth 3, aurochs 2 and deer 1; each tiger cancels one deer unless there is wildfire. Tied majority shares the full area award.",
                        "Хижина получает очки за рыбу во всей связанной системе. Мамонт даёт охотнику 3 очка, тур — 2, олень — 1. Каждый тигр лишает луг одного оленя без защиты огнём. При равном большинстве кланы получают полную награду.",
                    ),
                w("Explore the board", "Осмотр поля") to
                    w(
                        "Drag to pan, pinch to zoom, or use the camera buttons. Tap a placed tile to inspect its animals and connected features. Your local match is updated after every accepted action.",
                        "Перетаскивайте поле, меняйте масштаб щипком или кнопками. Нажмите тайл, чтобы осмотреть животных и участки. Местная партия сохраняется после каждого принятого действия.",
                    ),
            )) {
            Text(title, color = Ember, fontWeight = FontWeight.Bold)
            Detail(body)
        }
        Text(
            w("Keyboard and TalkBack", "Клавиатура и TalkBack"),
            color = Ember,
            fontWeight = FontWeight.Bold,
        )
        Detail(
            w(
                "Focus the board. N selects the next adjacent cell, R rotates, and I reads a placed tile. Shift reverses each direction. Tab to the confirmation button to play. TalkBack offers the same choices in the board’s Actions menu.",
                "Переведите фокус на поле. N выбирает следующую соседнюю клетку, R поворачивает тайл, I читает выложенный тайл. Shift меняет направление. Для хода перейдите клавишей Tab к кнопке подтверждения. Эти же действия доступны в меню действий поля TalkBack.",
            )
        )
    }
}

@Composable
internal fun Settings(model: TableModel, game: Game?, close: () -> Unit, archive: () -> Unit) {
    val w = LocalWords.current
    val prefs = model.prefs
    val context = LocalContext.current
    var diagnostics by remember { mutableStateOf(false) }
    var license by remember { mutableStateOf<String?>(null) }
    var gallery by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    val activeTable = model.page == Page.LOCAL_TABLE || model.page == Page.ONLINE_TABLE
    val deck = if (activeTable) game?.deck ?: prefs.deck else prefs.deck
    val mode = if (activeTable) game?.mode ?: prefs.mode else prefs.mode
    if (gallery) {
        AtelierGallery(model, mode, activeTable) { gallery = false }
        return
    }
    Sheet(w("Settings", "Настройки"), close) {
        Detail(
            w(
                "Game by Ivan Oparin and Alesia Cherniavskaia",
                "Авторы игры — Ivan Oparin и Alesia Cherniavskaia",
            )
        )
        Text(w("Language", "Язык"), color = Paper, fontWeight = FontWeight.Bold)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            for ((k, t) in
                listOf(
                    "system" to w("System", "Система"),
                    "ru" to "Русский",
                    "en" to "English",
                )) FilterChip(
                selected = prefs.language == k,
                onClick = { model.updatePrefs(prefs.copy(language = k)) },
                label = { Text(t) },
                modifier = Modifier.testTag("lang-$k"),
            )
        }
        Text(
            if (deck == OLD_DECK) w("Ancient Trails artwork", "Оформление древних троп")
            else w("HG Classic artwork", "Оформление HG Classic"),
            color = Paper,
            fontWeight = FontWeight.Bold,
        )
        val early = deck == OLD_DECK
        val appearance = if (early) earlySkin(prefs.earlyArtwork) else prefs.skin
        FlowRow(
            Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            for (s in
                if (early) listOf(FIRST_LIGHT, TRAIL_MAP)
                else listOf("woodcut", "living-ink", "scout-marks", TRAIL_MAP)) {
                val name =
                    when {
                        s == FIRST_LIGHT -> w("First Light", "Первый свет")
                        early && s == TRAIL_MAP -> w("Trail Map", "Карта троп")
                        else -> skinTitle(s)
                    }
                FilterChip(
                    selected = appearance == s && (early || prefs.classicSeries == null),
                    leadingIcon =
                        if (early) {
                            { EarlyArtworkSample(model.art, s) }
                        } else null,
                    onClick = {
                        model.updatePrefs(
                            if (early) prefs.copy(earlyArtwork = s)
                            else prefs.copy(skin = s, classicSeries = null)
                        )
                    },
                    label = { Text(name) },
                    modifier = Modifier.testTag("skin-$s"),
                )
            }
        }
        if (!activeTable || deck == NEW_DECK) AtelierEntry(model, mode) { gallery = true }
        Toggle(w("Tabletop perspective", "Наклон игрового стола"), prefs.tilt) {
            model.updatePrefs(prefs.copy(tilt = it))
        }
        Toggle(
            w("Enlarge crowded role choices", "Увеличивать тесные участки для фигур"),
            prefs.roleZoom,
        ) {
            model.updatePrefs(prefs.copy(roleZoom = it))
        }
        Toggle(w("Turn hints", "Подсказки хода"), prefs.hints) {
            model.updatePrefs(prefs.copy(hints = it))
        }
        Toggle(w("Tactile feedback", "Тактильный отклик"), prefs.haptics) {
            model.updatePrefs(prefs.copy(haptics = it))
        }
        Toggle(w("Wooden tile sound", "Звук деревянного тайла"), prefs.sound) {
            model.updatePrefs(prefs.copy(sound = it))
        }
        Toggle(w("Atmospheric light in camp", "Свет над долиной в лагере"), prefs.atmosphere) {
            model.updatePrefs(prefs.copy(atmosphere = it))
        }
        Toggle(
            w("Use Trail Map in Tundra Clans", "Схема троп в Tundra Clans"),
            prefs.tundraMap && prefs.tundraSeries == null,
        ) {
            model.updatePrefs(prefs.copy(tundraMap = it, tundraSeries = null))
        }
        Detail(
            w(
                "Both decks and all original skins are installed with the app and available without internet.",
                "Обе колоды и исходные оформления входят в приложение и доступны без интернета.",
            )
        )
        TextButton(
            onClick = { diagnostics = !diagnostics },
            modifier = Modifier.testTag("diagnostics"),
        ) {
            Text(w("Match diagnostics", "Сведения о партии"))
        }
        if (diagnostics)
            Detail(
                buildString {
                    append("Android · ").append(BuildConfig.VERSION_NAME)
                    game?.let {
                        append("\n")
                            .append(modeTitle(it.mode))
                            .append(" v")
                            .append(it.version)
                            .append(" · ")
                            .append(deckTitle(it.deck))
                        append("\n")
                            .append(w("Placed", "На поле"))
                            .append(": ")
                            .append(it.board.size)
                            .append(" · ")
                            .append(w("Remaining", "Осталось"))
                            .append(": ")
                            .append(it.remaining)
                        append("\n")
                            .append(
                                if (model.page == Page.ONLINE_TABLE)
                                    w("Server-confirmed room", "Подтверждённое поле комнаты")
                                else if (model.saved)
                                    w("Local save written", "Местная партия записана")
                                else w("In memory only", "Только в памяти")
                            )
                    }
                }
            )
        Secondary(
            w("Previous version & import", "Архив и перенос сохранений"),
            {
                close()
                archive()
            },
            "settings-archive",
        )
        TextButton(onClick = { license = "licences/ANDROID-NOTICES.txt" }) {
            Text(w("Android library notices", "Лицензии библиотек Android"))
        }
        TextButton(onClick = { license = "visuals/fonts/cormorantgaramond-OFL.txt" }) {
            Text("Cormorant Garamond · SIL OFL")
        }
        for (file in
            listOf(
                "WEBRTC-NOTICES.txt",
                "QuickJS-LICENSE.txt",
                "c-vector-LICENSE.txt",
                "LiveKit-FFI-NOTICE.txt",
                "AudioSwitch-LICENSE.txt",
                "Apache-2.0.txt",
            )) {
            TextButton(onClick = { license = "licences/" + file }) {
                Text(file.removeSuffix(".txt"))
            }
        }
    }
    license?.let { file ->
        val lines by
            produceState<List<String>>(emptyList(), file) {
                value =
                    kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                        context.assets.open(file).bufferedReader().use { it.readLines() }
                    }
            }
        Sheet(w("License", "Лицензия"), { license = null }) {
            LazyColumn(Modifier.fillMaxWidth().height(340.dp)) {
                items(lines) { line -> Detail(line.ifEmpty { " " }) }
            }
        }
    }
}

@Composable
private fun Toggle(text: String, value: Boolean, change: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(text, Modifier.weight(1f), color = Paper)
        Switch(checked = value, onCheckedChange = change)
    }
}
