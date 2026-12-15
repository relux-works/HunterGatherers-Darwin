package org.tundraclans.game

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.IntSize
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
        seed: String? = null,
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
                    const [dir, seed] = process.argv.slice(1);
                    const s=createRoomServer({dist:dir, dataDir:dir+'/rooms', pollMs:80,
                      gameSeed:seed ? () => seed : undefined});
                    s.listen(0,'127.0.0.1',()=>console.log(s.address().port));
                    """
                        .trimIndent(),
                    fixture.absolutePath,
                    seed.orEmpty(),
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

    // Both seats receive the same eight lake sites. At each measured portrait board height,
    // automatic framing leaves room for them without moving the clicked toolbar or the draft.
    @Test
    fun threeArmLakeOnACompactSharedTable() =
        withServer(seed = "android-water-162") { url, room ->
            val host = room(Disk())
            val guest = room(Disk())
            host.open(url, "Cedar", TUNDRA, null)
            guest.open(url, "Willow", TUNDRA, host.view.value!!.code)
            host.view.first { it?.players?.size == 2 }
            host.command("start")
            val staged = host.view.value!!.game!!
            val cell = Cell(0, -1)
            host.command(
                "move",
                staged.placements.single { it.cell == cell && it.rotation == 0 }.move(),
            )
            val game = guest.view.first { it?.game?.phase == "action" }!!.game!!
            val density = Density(1.25f)
            val window = Rect(0f, 0f, 480f, 960f)
            for ((top, height) in listOf(96f to 501, 66f to 519)) {
                val map =
                    BoardViewport(
                        Offset(13f, top),
                        IntSize(454, height),
                        Camera(unit = 133.53f),
                        1f,
                    )
                val drag = DraftDrag().apply { viewport = map }
                val basic = placementToolbarFrame(cell, drag, window, density, staged.board)!!
                val normal = ConfirmedAnchor(cell, map, basic, 6.25f)
                assertTrue(cameraForPinnedEdge(normal, 272.5f)!!.unit < 170f * density.density)
                val toolbar =
                    placementToolbarFrame(cell, drag, window, density, staged.board, true)!!
                val anchor = ConfirmedAnchor(cell, map, toolbar, 6.25f)
                val sites = markers(game)
                val focus = focusForRoleSites(anchor, sites, density.density)!!
                assertEquals(map.camera, drag.viewport!!.camera)
                assertTrue(focus.camera.unit / density.density in 170f..220f)
                val focused = map.copy(camera = focus.camera)
                val tile = focused.rect(cell)
                assertFalse(tile.overlaps(toolbar))
                assertEquals(tile.width, tile.intersect(map.bounds).width, .01f)
                assertEquals(tile.height, tile.intersect(map.bounds).height, .01f)
                assertNotNull(boardCameraCorner(map.bounds, density.density, tile, toolbar))
                val visible = roleTargets(sites, focus.camera.unit, map.tilt, density.density)
                assertEquals(8, visible.sites.size)
                assertTrue(visible.chooser.isEmpty())
                drag.roleFocus = focus
                drag.viewport = focused
                assertEquals(
                    toolbar,
                    placementToolbarFrame(cell, drag, window, density, game.board),
                )
                drag.useCamera()
                drag.viewport = map
                assertEquals(
                    basic,
                    placementToolbarFrame(cell, drag, window, density, staged.board, true),
                )
            }
            val pass = game.actions.single { it.role == "pass" }.move()
            val refused = runCatching { guest.command("move", pass) }.exceptionOrNull()
            assertTrue(refused is RoomFailure)
            assertEquals(1, guest.view.value!!.game!!.record.getJSONArray("moves").length())
            host.command("move", pass)
            val next = guest.view.first { it?.game?.current == 1 }!!.game!!
            assertEquals(2, next.record.getJSONArray("moves").length())
            assertEquals(host.view.value!!.game!!.board, next.board)
        }

    // Both clients restore the actual Woodcut regression turn through the room authority.
    // The guest cannot place the fisher for the host, and no display offsets enter the record.
    @Test
    fun archivedRiverKeepsItsFisherIdentityAcrossSeats() =
        withServer(seed = "8") { url, room ->
            val host = room(Disk())
            val mirror = Disk()
            val guest = room(mirror)
            host.open(url, "Cedar", CLASSIC, null)
            guest.open(url, "Ember", CLASSIC, host.view.value!!.code)
            host.view.first { it?.players?.size == 2 }
            host.command("start")
            val before = host.view.value!!.game!!
            assertEquals("REG_RIVER_STRAIGHT_NS_FOREST_W_E_DEER_02", before.hand)
            val position = before.placements.single { it.cell == Cell(0, 1) && it.rotation == 1 }
            host.command("move", position.move())
            val choice =
                guest.view
                    .first { it?.game?.phase == "action" }!!
                    .game!!
                    .actions
                    .single { it.id == "fisher:0" }
            assertTrue(
                runCatching { guest.command("move", choice.move()) }.exceptionOrNull()
                    is RoomFailure
            )
            assertEquals(1, guest.view.value!!.game!!.record.getJSONArray("moves").length())
            host.command("move", choice.move())
            val accepted = guest.view.first { it?.game?.current == 1 }!!.game!!
            val occupied = accepted.board.single { it.cell == position.cell }
            assertEquals(1, occupied.rotation)
            assertEquals(0, occupied.piece!!.connection)
            assertEquals(choice.anchor, occupied.piece!!.anchor)
            guest.stop()
            val restored = room(Disk(mirror.value))
            restored.resume()
            assertEquals(
                accepted.board,
                restored.view.first { it?.connected == true }!!.game!!.board,
            )
        }

    // Two independent seats can use different local illustrations for the same authoritative
    // first hand and accepted fisher. Neither local skin choice is serialized or sent as a move.
    @Test
    fun separateIllustrationsShareTheSameConfirmedTable() =
        withServer(seed = "7") { url, room ->
            val a =
                NativePrefs(
                    "en",
                    TUNDRA,
                    NEW_DECK,
                    "woodcut",
                    false,
                    false,
                    false,
                    true,
                    "",
                    false,
                    false,
                    tundraSeries = AtelierSeries.Summer,
                    classicSeries = AtelierSeries.Aurora,
                )
            val b = a.copy(tundraSeries = AtelierSeries.Ochre, classicSeries = AtelierSeries.Snow)
            for (mode in listOf(TUNDRA, CLASSIC)) {
                val host = room(Disk())
                val guest = room(Disk())
                host.open(url, "Cedar", mode, null)
                guest.open(url, "Ember", mode, host.view.value!!.code)
                host.view.first { it?.players?.size == 2 }
                host.command("start")
                val opening = host.view.value!!.game!!
                val remote = guest.view.first { it?.game != null }!!.game!!
                assertEquals(opening.record.toString(), remote.record.toString())
                assertEquals(if (mode == TUNDRA) "summer" else "aurora", skinFor(opening, a))
                assertEquals(if (mode == TUNDRA) "ochre" else "snow", skinFor(remote, b))
                val draft = opening.placements.single { it.cell == Cell(0, -1) && it.rotation == 2 }
                assertTrue(
                    runCatching { guest.command("move", draft.move()) }.exceptionOrNull()
                        is RoomFailure
                )
                host.command("move", draft.move())
                host.command(
                    "move",
                    host.view.value!!.game!!.actions.single { it.id == "fisher:0" }.move(),
                )
                val accepted = guest.view.first { it?.game?.current == 1 }!!.game!!
                assertEquals(2, accepted.record.getJSONArray("moves").length())
                assertEquals(0, accepted.latest.piece!!.connection)
                assertEquals(2, accepted.latest.rotation)
                assertEquals(host.view.value!!.game!!.board, accepted.board)
                host.stop()
                guest.stop()
            }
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
