package org.tundraclans.game

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

@Composable
internal fun Guide(close: () -> Unit) {
    val w = LocalWords.current
    Sheet(w("Field guide", "Полевой справочник"), close) {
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
                        "Tap a plus beside the board. Rotate the tile until every touching edge matches: river to river, forest to forest and meadow to meadow. Confirm placement.",
                        "Нажмите свободную клетку рядом с полем. Поверните тайл, чтобы все прилегающие стороны совпали: река с рекой, лес с лесом, луг с лугом. Подтвердите размещение.",
                    ),
                w("2 · Choose a feature", "2 · Выберите занятие") to
                    w(
                        "A number marks each available site on the new tile. Place one figure or leave the tile empty. Gatherers collect from forests, fishers from rivers, hunters from meadows. A hut lays claim to a water system.",
                        "Числа обозначают доступные участки на новом тайле. Оставьте фигуру или пропустите действие. Собиратели осваивают леса, рыбаки — реки, охотники — луга. Хижина осваивает целую водную систему.",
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
    }
}

@Composable
internal fun Settings(model: TableModel, game: Game?, close: () -> Unit, archive: () -> Unit) {
    val w = LocalWords.current
    val prefs = model.prefs
    val context = LocalContext.current
    var diagnostics by remember { mutableStateOf(false) }
    var license by remember { mutableStateOf<String?>(null) }
    val deck = game?.deck ?: prefs.deck
    Sheet(w("Settings", "Настройки"), close) {
        Detail(
            w(
                "Game by Ivan Oparin and Alesia Cherniavskaia",
                "Авторы игры — Ivan Oparin и Alesia Cherniavskaia",
            )
        )
        Text(w("Language", "Язык"), color = Paper, fontWeight = FontWeight.Bold)
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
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
        Toggle(w("Tabletop perspective", "Наклон игрового стола"), prefs.tilt) {
            model.updatePrefs(prefs.copy(tilt = it))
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
        Toggle(w("Use Trail Map in Tundra Clans", "Схема троп в Tundra Clans"), prefs.tundraMap) {
            model.updatePrefs(prefs.copy(tundraMap = it))
        }
        Text(
            w("HG Classic artwork", "Оформление HG Classic"),
            color = Paper,
            fontWeight = FontWeight.Bold,
        )
        if (deck == OLD_DECK)
            Detail(
                w(
                    "Ancient Trails uses its original map geometry.",
                    "Для Ancient Trails используется исходная схема местности.",
                )
            )
        Row(
            Modifier.horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            for (s in
                if (deck == OLD_DECK) listOf("trail-map")
                else listOf("woodcut", "living-ink", "scout-marks", "trail-map")) FilterChip(
                selected = if (deck == OLD_DECK) true else prefs.skin == s,
                onClick = { if (deck != OLD_DECK) model.updatePrefs(prefs.copy(skin = s)) },
                label = { Text(skinTitle(s)) },
                modifier = Modifier.testTag("skin-$s"),
            )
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
