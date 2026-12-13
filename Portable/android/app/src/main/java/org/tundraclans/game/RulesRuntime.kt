package org.tundraclans.game

import com.dokar.quickjs.ModuleContent
import com.dokar.quickjs.ModuleLoader
import com.dokar.quickjs.QuickJs
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

internal const val CLASSIC = "hg-classic"
internal const val TUNDRA = "tundra-clans"
internal const val NEW_DECK = "new-horizons"
internal const val OLD_DECK = "ancient-trails"
internal val deckFiles = mapOf(NEW_DECK to "data/tiles.json", OLD_DECK to "data/tile_db.json")

internal fun obj(vararg values: Pair<String, Any?>) =
    JSONObject().apply {
        for ((key, value) in values) put(key, value ?: JSONObject.NULL)
    }

internal fun JSONArray.objects() = (0 until length()).map { getJSONObject(it) }

internal fun JSONObject.list(key: String) = optJSONArray(key)?.objects().orEmpty()

internal fun JSONObject.stringOrNull(key: String): String? =
    if (isNull(key)) null else getString(key)

internal data class Cell(val x: Int, val y: Int)

internal data class Position(val cell: Cell, val rotation: Int) {
    fun move() = obj("type" to "place", "x" to cell.x, "y" to cell.y, "rotation" to rotation)
}

internal data class Anchor(val x: Float, val y: Float) {
    fun rotated(turns: Int): Anchor =
        when (turns.mod(4)) {
            1 -> Anchor(1f - y, x)
            2 -> Anchor(1f - x, 1f - y)
            3 -> Anchor(y, 1f - x)
            else -> this
        }
}

internal data class Piece(
    val player: Int,
    val role: String,
    val anchor: Anchor,
    val connection: Int? = null,
)

internal data class Tile(
    val id: String,
    val cell: Cell,
    val rotation: Int,
    val piece: Piece?,
    val camp: Boolean,
)

internal data class Action(
    val id: String,
    val role: String,
    val cell: Cell?,
    val anchor: Anchor?,
    val connection: Int? = null,
) {
    fun move() = obj("type" to "action", "id" to id)
}

internal data class Player(val name: String, val score: Int, val figures: Int, val huts: Int)

internal data class Award(val reason: String, val points: Int, val players: List<Int>)

internal data class Game(
    val mode: String,
    val version: Int,
    val deck: String,
    val phase: String,
    val current: Int,
    val hand: String?,
    val remaining: Int,
    val bonus: Boolean,
    val board: List<Tile>,
    val players: List<Player>,
    val winners: List<Int>,
    val awards: List<Award>,
    val placements: List<Position>,
    val actions: List<Action>,
    val record: JSONObject,
) {
    val finished
        get() = phase == "finished"

    val latest
        get() = board.last()

    companion object {
        private fun JSONObject.cell() = Cell(getInt("x"), getInt("y"))

        private fun JSONObject.point() = Anchor(getDouble("x").toFloat(), getDouble("y").toFloat())

        fun parse(source: String, deck: String): Game =
            JSONObject(source).let { game ->
                Game(
                    game.getString("mode"),
                    game.getInt("version"),
                    deck,
                    game.getString("phase"),
                    game.getInt("current"),
                    game.stringOrNull("hand"),
                    game.getInt("remaining"),
                    game.getBoolean("bonus"),
                    game.list("board").map { tile ->
                        Tile(
                            tile.getString("id"),
                            tile.cell(),
                            tile.getInt("rotation"),
                            tile.optJSONObject("occupant")?.let { p ->
                                Piece(
                                    p.getInt("player"),
                                    p.getString("role"),
                                    p.getJSONObject("anchor").point(),
                                    p.optInt("connection", -1).takeIf { it >= 0 },
                                )
                            },
                            tile.optBoolean("winterCamp"),
                        )
                    },
                    game.list("players").map {
                        Player(
                            it.getString("name"),
                            it.getInt("score"),
                            it.getInt("meeples"),
                            it.getInt("huts"),
                        )
                    },
                    game.getJSONArray("winners").let { a -> (0 until a.length()).map(a::getInt) },
                    game.list("events").map { e ->
                        Award(
                            e.getString("reason"),
                            e.getInt("points"),
                            e.getJSONArray("players").let { a ->
                                (0 until a.length()).map(a::getInt)
                            },
                        )
                    },
                    game.list("placements").map { Position(it.cell(), it.getInt("rotation")) },
                    game.list("actions").map { a ->
                        Action(
                            a.getString("id"),
                            a.getString("role"),
                            if (a.has("x")) a.cell() else null,
                            a.optJSONObject("anchor")?.point(),
                            a.optInt("connection", -1).takeIf { it >= 0 },
                        )
                    },
                    game.getJSONObject("record").put("deck", deck),
                )
            }
    }
}

/** Callers supply only structured commands, and the loader admits only packaged modules. */
internal class RulesRuntime(
    private val worker: CoroutineDispatcher,
    private val installTileDefinitions: (deck: String, document: String) -> Unit = { _, _ -> },
    private val asset: (String) -> String,
) {
    private var runtime: QuickJs? = null
    private val catalogs = mutableSetOf<String>()
    private val decksByLane = mutableMapOf<String, String>()
    private val localSlot = AtomicReference("local")
    private val staged = AtomicReference<String?>(null)

    private fun slot(lane: String) =
        when (lane) {
            "local" -> localSlot.get()
            "import" -> if (localSlot.get() == "local") "import" else "local"
            else -> lane
        }

    private suspend fun initialized(): QuickJs {
        runtime?.let {
            return it
        }
        val loader = ModuleLoader { name, _ ->
            if (name.startsWith("engine/") && name.endsWith(".js") && ".." !in name)
                ModuleContent.Source(asset(name))
            else null
        }
        val js = QuickJs.create(worker, loader)
        try {
            js.evaluate<Any?>(
                asset("native/table.js"),
                filename = "native/table.js",
                asModule = true,
            )
            runtime = js
            return js
        } catch (e: Throwable) {
            js.close()
            throw e
        }
    }

    suspend fun create(
        lane: String,
        mode: String,
        deck: String,
        names: List<String>,
        seed: String,
    ): Game =
        call(
            lane,
            "create",
            deck,
            obj("mode" to mode, "deck" to deck, "players" to JSONArray(names), "seed" to seed),
        )

    suspend fun restore(lane: String, record: JSONObject): Game {
        val deck = record.optString("deck", NEW_DECK)
        return call(lane, "restore", deck, obj("deck" to deck, "record" to record))
    }

    suspend fun move(lane: String, move: JSONObject): Game =
        withContext(worker) { call(lane, "move", decksByLane.getValue(slot(lane)), move) }

    private suspend fun call(
        lane: String,
        command: String,
        deck: String,
        argument: JSONObject,
    ): Game =
        withContext(worker) {
            require(lane == "local" || lane == "online" || lane == "import")
            val destination = slot(lane)
            if (lane == "import") staged.set(null)
            val catalogPath = deckFiles.getValue(deck)
            val js = initialized()
            if (deck !in catalogs) {
                val document = asset(catalogPath)
                installTileDefinitions(deck, document)
                js.evaluate<Any?>("nativeCatalog(${JSONObject.quote(deck)}, $document)")
                catalogs.add(deck)
            }
            val payload = JSONObject.quote(argument.toString())
            val text =
                js.evaluate<String>(
                    "nativeTable(${JSONObject.quote(destination)}, ${JSONObject.quote(command)}, JSON.parse($payload))"
                )
            Game.parse(text, deck).also {
                decksByLane[destination] = deck
                if (lane == "import") staged.set(destination)
            }
        }

    // Validation fills the inactive local slot. After the disk commit, swapping
    // a handle makes the exact validated table live without a second JS replay.
    fun adoptImport() {
        localSlot.set(staged.getAndSet(null) ?: error("No validated import"))
    }

    suspend fun close() =
        withContext(worker) {
            runtime?.close()
            runtime = null
            catalogs.clear()
            decksByLane.clear()
        }
}
