package org.tundraclans.game

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

internal data class Standing(val rank: Int, val seat: Int, val clan: Player)

/** Present competition ranks; a tie keeps the original seats and their colors. */
internal fun standings(players: List<Player>): List<Standing> {
    val seats = players.indices.sortedByDescending { players[it].score }
    return buildList {
        for ((index, seat) in seats.withIndex()) {
            val clan = players[seat]
            val previous = lastOrNull()
            val rank =
                if (previous != null && previous.clan.score == clan.score) previous.rank
                else index + 1
            add(Standing(rank, seat, clan))
        }
    }
}

@Composable
internal fun FinalStandings(players: List<Player>, winners: List<Int>) {
    val w = LocalWords.current
    val rows = remember(players) { standings(players) }
    val leaders = rows.filter { it.seat in winners }
    Detail(w("The valley is complete", "Долина собрана"))
    val names = leaders.joinToString { it.clan.name }
    val title =
        when (leaders.size) {
            0 -> w("Final scores", "Итоги партии")
            1 -> w("Victory · $names", "Победа · $names")
            else -> w("Tie · $names", "Ничья · $names")
        }
    Text(
        title,
        Modifier.testTag("result-title").semantics { heading() },
        color = Ember,
        fontFamily = DisplayFace,
        style = MaterialTheme.typography.headlineMedium,
    )
    Row(
        Modifier.fillMaxWidth().padding(top = 4.dp).clearAndSetSemantics {},
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            w("Rank", "Место"),
            Modifier.weight(.22f),
            color = Soft,
            style = MaterialTheme.typography.labelMedium,
        )
        Text(
            w("Clan", "Клан"),
            Modifier.weight(.54f),
            color = Soft,
            style = MaterialTheme.typography.labelMedium,
        )
        Text(
            w("Points", "Очки"),
            Modifier.weight(.24f),
            color = Soft,
            style = MaterialTheme.typography.labelMedium,
            textAlign = androidx.compose.ui.text.style.TextAlign.End,
        )
    }
    for (row in rows) {
        HorizontalDivider(color = Soft.copy(alpha = .22f))
        val name = row.clan.name
        val points = row.clan.score
        val spoken =
            w(
                "Rank ${row.rank}. $name. Points: $points.",
                "Место ${row.rank}. $name. Очки: $points.",
            )
        Row(
            Modifier.fillMaxWidth().testTag("final-seat-${row.seat}").clearAndSetSemantics {
                contentDescription = spoken
            },
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(row.rank.toString(), Modifier.weight(.22f), color = Paper)
            Row(
                Modifier.weight(.54f),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.size(10.dp).background(ClanColors[row.seat], CircleShape))
                Text(name, color = Paper, fontWeight = FontWeight.SemiBold)
            }
            Text(
                points.toString(),
                Modifier.weight(.24f),
                color = Ember,
                textAlign = androidx.compose.ui.text.style.TextAlign.End,
                fontWeight = FontWeight.Bold,
            )
        }
    }
}
