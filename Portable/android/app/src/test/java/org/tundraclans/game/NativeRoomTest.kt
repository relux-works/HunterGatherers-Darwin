package org.tundraclans.game

import java.io.File
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import okhttp3.OkHttpClient
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class NativeRoomTest {
    private val portable =
        generateSequence(File(System.getProperty("user.dir"))) { it.parentFile }
            .first { File(it, "engine/index.js").isFile }

    private class Disk(var value: String? = null) : SeatStorage {
        override fun read() = value

        override fun write(value: String): Boolean {
            this.value = value
            return true
        }

        override fun clear(): Boolean {
            value = null
            return true
        }
    }

    private fun withServer(
        http: OkHttpClient = OkHttpClient(),
        check: suspend (String, (Disk) -> NativeRoom) -> Unit,
    ) = runBlocking {
        val fixture = Files.createTempDirectory("tundra-native-room").toFile()
        val data = File(fixture, "data").apply { mkdir() }
        File(portable.parentFile, "Specs/tile_db_new.json").copyTo(File(data, "tiles.json"))
        val process =
            ProcessBuilder(
                    "node",
                    "--input-type=module",
                    "-e",
                    """
                    import {createRoomServer} from './scripts/server.mjs';
                    const dir=process.argv[1]; const s=createRoomServer({dist:dir,dataDir:dir+'/rooms',pollMs:80});
                    s.listen(0,'127.0.0.1',()=>console.log(s.address().port));
                    """
                        .trimIndent(),
                    fixture.absolutePath,
                )
                .directory(portable)
                .redirectError(File(fixture, "server.log"))
                .start()
        val dispatch = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
        val scope = CoroutineScope(SupervisorJob() + dispatch)
        val workers = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
        val engines = mutableListOf<RulesRuntime>()
        fun room(disk: Disk): NativeRoom {
            val engine =
                RulesRuntime(workers) { name ->
                    when (name) {
                        "data/tiles.json" -> File(data, "tiles.json")
                        "native/table.js" ->
                            File(portable, "android/app/src/main/assets/native/table.js")
                        else -> File(portable, name)
                    }.readText()
                }
            engines += engine
            return NativeRoom(disk, RoomBackend(http), engine, scope, { throw it })
        }
        try {
            withTimeout(45_000) {
                val port =
                    withContext(Dispatchers.IO) {
                        process.inputStream.bufferedReader().readLine()?.toInt()
                            ?: error("No server port")
                    }
                val endpoint = "http://127.0.0.1:$port/"
                withContext(dispatch) { check(endpoint, ::room) }
            }
        } finally {
            scope.cancel()
            for (engine in engines) engine.close()
            workers.close()
            dispatch.close()
            process.destroy()
            if (!process.waitFor(5, java.util.concurrent.TimeUnit.SECONDS))
                process.destroyForcibly()
            fixture.deleteRecursively()
        }
    }

    // Two independent clients speak the shipping Node server's protocol, including
    // invalid out-of-turn rejection, replay, chat and recovery of a damaged mirror.
    @Test
    fun crossPlatformWireAndRecovery() = withServer { endpoint, room ->
        val host = room(Disk())
        val guestDisk = Disk()
        val guest = room(guestDisk)
        host.open(endpoint, "Willow", TUNDRA, null)
        val code = host.view.value!!.code
        guest.open(endpoint, "Alder", TUNDRA, code)
        host.view.first { it?.players?.size == 2 }
        host.command("start")
        val original = guest.view.first { it?.game != null }!!.game!!
        val forbidden = runCatching {
            guest.command("move", original.placements.first().move())
        }
            .exceptionOrNull()
        assertTrue(forbidden is RoomFailure)
        assertEquals(1, guest.view.value!!.game!!.board.size)
        host.command("move", host.view.value!!.game!!.placements.first().move())
        host.command(
            "move",
            host.view.value!!.game!!.actions.first { it.role == "pass" }.move(),
        )
        val confirmed = guest.view.first { it?.game?.current == 1 }!!
        assertEquals(host.view.value!!.game!!.board, confirmed.game!!.board)
        // The incompatible draft is rejected before the first durable or
        // network side effect. A valid neighbouring message then succeeds.
        assertTrue(runCatching { guest.send("text", "First line\nSecond line") }.isFailure)
        assertFalse(guest.view.value!!.pendingChat)
        assertFalse(JSONObject(guestDisk.value!!).has("outgoing"))
        host.send("text", "Meet at the river")
        guest.view.first {
            it?.messages?.any { m -> m.text == "Meet at the river" } == true
        }
        guest.send("reaction", reaction = "thanks")
        host.view.first { it?.messages?.any { m -> m.reaction == "thanks" } == true }
        host.send("pin", point = confirmed.game.board.first().cell)
        guest.view.first { it?.messages?.any { m -> m.point == Cell(0, 0) } == true }
        guest.stop()
        val goodCopy = guestDisk.value!!
        val healthy = room(Disk(goodCopy))
        healthy.resume()
        assertEquals(
            confirmed.game.board,
            healthy.view.first { it?.connected == true }!!.game!!.board,
        )
        healthy.stop()
        // Damage only the optional replay mirror. The genuine saved
        // credential must still recover the authenticated server game.
        guestDisk.value =
            JSONObject(goodCopy)
                .apply {
                    getJSONObject("last").getJSONObject("record").put("version", 999999)
                }
                .toString()
        val restored = room(guestDisk)
        restored.resume()
        val back = restored.view.first { it?.connected == true }!!
        assertEquals(confirmed.seat, back.seat)
        assertEquals(confirmed.game.board, back.game!!.board)
        assertTrue(back.messages.any { it.point == Cell(0, 0) })
        restored.forget()
        assertNull(guestDisk.value)
        assertTrue(host.view.value!!.game!!.board.isNotEmpty())
        host.stop()
    }

    // Hold a real GET response collected before a POST succeeds. Even when
    // going offline immediately afterwards, its old empty result cannot erase
    // the acknowledged event from durable storage.
    @Test
    fun oldFullReadPreservesConcurrentReceipt() {
        val snapshot = CountDownLatch(1)
        val deliver = CountDownLatch(1)
        val second = CountDownLatch(1)
        val unblock = CountDownLatch(1)
        val http =
            OkHttpClient.Builder()
                .addInterceptor { chain ->
                    val request = chain.request()
                    if (
                        request.method == "GET" &&
                            request.url.encodedPath.endsWith("/chat") &&
                            request.url.queryParameter("after") != "-1"
                    ) {
                        second.countDown()
                        unblock.await(8, TimeUnit.SECONDS)
                    }
                    val response = chain.proceed(request)
                    if (
                        request.method == "GET" &&
                            request.url.encodedPath.endsWith("/chat") &&
                            request.url.queryParameter("after") == "-1"
                    ) {
                        snapshot.countDown()
                        deliver.await(8, TimeUnit.SECONDS)
                    }
                    response
                }
                .build()
        try {
            withServer(http) { endpoint, room ->
                val disk = Disk()
                val host = room(disk)
                host.open(endpoint, "Willow", TUNDRA, null)
                assertTrue(withContext(Dispatchers.IO) { snapshot.await(6, TimeUnit.SECONDS) })
                host.send("text", "Confirmed before old poll")
                assertEquals(1, host.view.value!!.messages.size)
                deliver.countDown()
                assertTrue(withContext(Dispatchers.IO) { second.await(6, TimeUnit.SECONDS) })
                host.stop()
                val saved = JSONObject(disk.value!!)
                assertEquals(
                    "Confirmed before old poll",
                    saved.getJSONArray("events").getJSONObject(0).getString("text"),
                )
                assertEquals(1, saved.getInt("chatHead"))
            }
        } finally {
            deliver.countDown()
            unblock.countDown()
        }
    }

    // Production addresses must be HTTPS; debug permits only literal test loopback
    // and strips incidental query strings before deriving room request URLs.
    @Test
    fun endpointBoundaries() {
        assertTrue(runCatching { RoomBackend.base("http://example.org") }.isFailure)
        assertTrue(runCatching { RoomBackend.base("https://person:pass@example.org") }.isFailure)
        assertEquals(
            "https://example.org/table/",
            RoomBackend.base("https://example.org/table?temporary=1").toString(),
        )
        assertEquals("http://127.0.0.1:8081/", RoomBackend.base("http://127.0.0.1:8081").toString())
    }
}
