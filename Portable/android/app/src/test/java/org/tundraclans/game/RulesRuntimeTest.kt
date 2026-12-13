package org.tundraclans.game

import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class RulesRuntimeTest {
    private val portable =
        File(System.getProperty("user.dir")).let {
            generateSequence(it) { dir -> dir.parentFile }
                .first { dir -> File(dir, "engine/index.js").exists() }
        }

    // A cold catalog held on the rules worker cannot expose a playable local or shared hand.
    // Each deck is installed once across create, import and online restore; turns reuse it.
    @Test
    fun firstPlayableProjectionIncludesTheInstalledDeck() = runBlocking {
        val executor = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
        val waiting = CountDownLatch(1)
        val release = CountDownLatch(1)
        val installed = mutableListOf<String>()
        var rejectOldOnce = true
        val runtime =
            RulesRuntime(
                executor,
                { deck, document ->
                    val expected = if (deck == NEW_DECK) "tile_db_new.json" else "tile_db.json"
                    assertEquals(File(portable.parentFile, "Specs/$expected").readText(), document)
                    waiting.countDown()
                    check(release.await(15, TimeUnit.SECONDS))
                    if (deck == OLD_DECK && rejectOldOnce) {
                        rejectOldOnce = false
                        throw IllegalArgumentException("held catalog rejected")
                    }
                    installed.add(deck)
                },
            ) { name ->
                when (name) {
                    "data/tiles.json" -> File(portable.parentFile, "Specs/tile_db_new.json")
                    "data/tile_db.json" -> File(portable.parentFile, "Specs/tile_db.json")
                    "native/table.js" ->
                        File(portable, "android/app/src/main/assets/native/table.js")
                    else -> File(portable, name)
                }.readText()
            }
        try {
            val first =
                async(Dispatchers.Default) {
                    runtime.create(
                        "local",
                        TUNDRA,
                        NEW_DECK,
                        listOf("Cedar", "Ember"),
                        "android-water-162",
                    )
                }
            assertTrue(waiting.await(15, TimeUnit.SECONDS))
            assertFalse(first.isCompleted)
            release.countDown()
            val local = first.await()
            assertEquals("REG_LAKE_NWS_TIGER_01", local.hand)
            val online = runtime.restore("online", local.record)
            assertEquals(local.placements, online.placements)
            val guestTurn = runtime.move("online", online.placements.first().move())
            assertEquals(2, guestTurn.board.size)
            val old =
                javaClass.getResourceAsStream("/archive-0.1.0.json")!!.bufferedReader().use {
                    it.readText()
                }
            val failure = runCatching {
                runtime.restore("import", JSONObject(old))
            }.exceptionOrNull()
            assertEquals("held catalog rejected", failure?.message)
            assertEquals(2, runtime.move("local", local.placements.first().move()).board.size)
            assertEquals(OLD_DECK, runtime.restore("import", JSONObject(old)).deck)
            assertEquals(listOf(NEW_DECK, OLD_DECK), installed)
        } finally {
            release.countDown()
            runtime.close()
            executor.close()
        }
    }

    // Both rule packs and historical catalogs run inside the real QuickJS host
    // with an independent WebView-free JVM binary. Illegal coordinates cannot
    // partially advance a turn; exported intents reconstruct the same next player.
    @Test
    fun packsReplayAndRejectIllegalMoves() = runBlocking {
        val executor = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
        val runtime =
            RulesRuntime(executor) { path ->
                val file =
                    when (path) {
                        "data/tiles.json" -> File(portable.parentFile, "Specs/tile_db_new.json")
                        "data/tile_db.json" -> File(portable.parentFile, "Specs/tile_db.json")
                        "native/table.js" ->
                            File(portable, "android/app/src/main/assets/native/table.js")
                        else -> File(portable, path)
                    }
                file.readText()
            }
        try {
            for ((pack, deck) in
                listOf(TUNDRA to NEW_DECK, CLASSIC to NEW_DECK, CLASSIC to OLD_DECK)) {
                val start =
                    runtime.create("local", pack, deck, listOf("Ива", "O'Brien"), "native-test")
                assertEquals(1, start.board.size)
                assertTrue(start.placements.isNotEmpty())
                val error = runCatching {
                    runtime.move("local", Position(Cell(0, 0), 0).move())
                }
                    .exceptionOrNull()
                assertNotNull(error)
                val placed = runtime.move("local", start.placements.first().move())
                assertEquals(2, placed.board.size)
                val next = runtime.move("local", placed.actions.first { it.role == "pass" }.move())
                val restored = runtime.restore("online", JSONObject(next.record.toString()))
                assertEquals(next.board, restored.board)
                assertEquals(next.players, restored.players)
                assertEquals(next.current, restored.current)
                assertEquals(next.placements, restored.placements)
                assertEquals(2, restored.record.getJSONArray("moves").length())
            }
            val archived =
                javaClass.getResourceAsStream("/archive-0.1.0.json")!!.bufferedReader().use {
                    it.readText()
                }
            val staged = runtime.restore("import", JSONObject(archived))
            assertEquals(OLD_DECK, staged.deck)
            runtime.adoptImport()
            val fromArchive = runtime.move("local", staged.placements.first().move())
            assertEquals("Birch", fromArchive.players.first().name)
            assertEquals(3, fromArchive.board.size)
        } finally {
            runtime.close()
            executor.close()
        }
    }
}
