package org.tundraclans.game

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import androidx.test.core.app.ApplicationProvider
import com.caverock.androidsvg.SVG
import java.io.File
import java.io.StringWriter
import javax.xml.parsers.DocumentBuilderFactory
import javax.xml.transform.TransformerFactory
import javax.xml.transform.dom.DOMSource
import javax.xml.transform.stream.StreamResult
import kotlin.math.*
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.w3c.dom.Element

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35])
class AtelierInkTest {
    // Render only the untouched source's scoring groups and definitions, independently of
    // the protection-box metadata. The token bitmap stays upright in every quarter turn.
    @Test
    fun physicalTokensAvoidScoringPaintInAllFourCollections() = runBlocking {
        val app: Application = ApplicationProvider.getApplicationContext()
        val art = TileArt(app.assets)
        val lands = art.definitions(NEW_DECK)
        val parser =
            DocumentBuilderFactory.newInstance()
                .apply { isNamespaceAware = true }
                .newDocumentBuilder()
        val serializer = TransformerFactory.newInstance().newTransformer()
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        var cases = 0
        var covering = 0
        var overlappingPixels = 0
        var active = 0
        var activeCovered = 0
        var groups = 0
        var compact = 0
        var broadFallback = 0
        val failures = mutableListOf<String>()
        for (series in AtelierSeries.entries) {
            val tokens =
                AtelierSeries.roles.associateWith { role ->
                    art.loadObject(AtelierObject(series.token(role, 0)!!, 100))!!
                }
            for (land in lands.values) {
                val doc =
                    app.assets.open("atelier/${series.key}/${land.id}.svg").use { parser.parse(it) }
                val root = doc.documentElement
                for (i in root.childNodes.length - 1 downTo 0) {
                    val child = root.childNodes.item(i)
                    if (
                        child !is Element ||
                            (child.localName != "defs" && child.getAttribute("id") != "scoring")
                    )
                        root.removeChild(child)
                }
                val stripped =
                    StringWriter()
                        .also { serializer.transform(DOMSource(doc), StreamResult(it)) }
                        .toString()
                val svg = SVG.getFromString(stripped)
                val painted = mapOf(land.id to land.atelierSites.mapValues { it.value.onTile() })
                val marks = land.visualMarks(series.key, painted)
                val probe = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888)
                svg.renderToCanvas(Canvas(probe).apply { scale(96 / 400f, 96 / 400f) })
                val probeInk = IntArray(96 * 96)
                probe.getPixels(probeInk, 0, 96, 0, 0, 96, 96)
                probe.recycle()
                for (q in 0..3) {
                    val cell = Cell(0, 0)
                    val markers =
                        land.atelierSites.flatMap { (connection, site) ->
                            val roles =
                                when (site.type) {
                                    "RIVER_SEGMENT" -> listOf("fisher", "hut")
                                    "FOREST" -> listOf("gatherer")
                                    else -> listOf("hunter")
                                }
                            roles.map { role ->
                                val at = site.onTile().rotated(q)
                                Marker(
                                    Action("$role:$connection", role, cell, at, connection),
                                    connection,
                                    cell,
                                    at,
                                    at,
                                )
                            }
                        }
                    val turned = marks.map { it.rotated(q) }
                    for (width in listOf(171f, 193f, 218f)) for (tilt in listOf(1f, .8f)) {
                        val targets =
                            roleTargets(
                                markers,
                                width,
                                tilt,
                                1f,
                                mapOf(cell to turned),
                                setOf(cell),
                            )
                        groups++
                        if (cell in targets.chooser) {
                            compact++
                            if (width == 218f && tilt == 1f) broadFallback++
                            val pos = targets.chooserPoints.getValue(cell)
                            assertTrue(
                                turned.all { it.clearance(pos) + .002f >= min(.15f, 18f / width) }
                            )
                        } else {
                            assertEquals(
                                markers.map { it.option.id }.toSet(),
                                targets.sites.map { it.option.id }.toSet(),
                            )
                            for ((index, one) in targets.sites.withIndex()) {
                                assertTrue(
                                    one.point.x * width >= 23.99f &&
                                        (1 - one.point.x) * width >= 23.99f
                                )
                                assertTrue(
                                    one.point.y * width * tilt >= 23.99f &&
                                        (1 - one.point.y) * width * tilt >= 23.99f
                                )
                                for (other in targets.sites.drop(index + 1)) assertTrue(
                                    abs(one.point.x - other.point.x) * width >= 47.99f ||
                                        abs(one.point.y - other.point.y) * width * tilt >= 47.99f
                                )
                            }
                        }
                        for (m in
                            targets.sites.filter { m ->
                                turned.any { it.clearance(m.point) * width < 19.4f }
                            }) {
                            active++
                            val printed =
                                (0 until 96 * 96).count { i ->
                                    if (Color.alpha(probeInk[i]) < 128) false
                                    else {
                                        val p =
                                            Anchor(
                                                    .008f + .984f * (i % 96 + .5f) / 96,
                                                    .008f + .984f * (i / 96 + .5f) / 96,
                                                )
                                                .rotated(q)
                                        hypot(p.x - m.point.x, p.y - m.point.y) * width < 19.4f
                                    }
                                }
                            if (printed > 0) {
                                activeCovered++
                                if (failures.size < 12)
                                    failures +=
                                        "choice ${series.key} ${land.id} q=$q w=$width tilt=$tilt ${m.option.id} pixels=$printed"
                            }
                        }
                    }
                }
                for (side in listOf(48, 96)) {
                    val score = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
                    svg.renderToCanvas(Canvas(score).apply { scale(side / 400f, side / 400f) })
                    val raw = IntArray(side * side)
                    score.getPixels(raw, 0, side, 0, 0, side, side)
                    val layer = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
                    val canvas = Canvas(layer)
                    val placed = IntArray(side * side)
                    for (site in land.atelierSites.values) for (q in 0..3) {
                        val roles =
                            when (site.type) {
                                "RIVER_SEGMENT" -> listOf("fisher", "hut")
                                "FOREST" -> listOf("gatherer")
                                else -> listOf("hunter")
                            }
                        val at = site.center.rotated(q)
                        val half = side * site.side / 2
                        val box =
                            RectF(
                                at.x * side - half,
                                at.y * side - half,
                                at.x * side + half,
                                at.y * side + half,
                            )
                        for (role in roles) {
                            layer.eraseColor(Color.TRANSPARENT)
                            canvas.drawBitmap(tokens.getValue(role), null, box, paint)
                            layer.getPixels(placed, 0, side, 0, 0, side, side)
                            var overlap = 0
                            for (y in
                                max(0, box.top.toInt()) until
                                    min(side, ceil(box.bottom).toInt())) for (x in
                                max(0, box.left.toInt()) until min(side, ceil(box.right).toInt())) {
                                val source =
                                    when (q) {
                                        0 -> y * side + x
                                        1 -> (side - 1 - x) * side + y
                                        2 -> (side - 1 - y) * side + (side - 1 - x)
                                        else -> x * side + (side - 1 - y)
                                    }
                                if (
                                    Color.alpha(placed[y * side + x]) >= 128 &&
                                        Color.alpha(raw[source]) >= 128
                                )
                                    overlap++
                            }
                            cases++
                            if (overlap > 0) {
                                covering++
                                overlappingPixels += overlap
                                if (failures.size < 12)
                                    failures +=
                                        "${series.key} ${land.id} $role q=$q side=$side pixels=$overlap"
                            }
                        }
                    }
                    score.recycle()
                    layer.recycle()
                }
            }
        }
        val report =
            "cases=$cases collisions=$covering pixels=$overlappingPixels activeEnvelopeContacts=$active activeInkContacts=$activeCovered groups=$groups compactChoosers=$compact broadFallback=$broadFallback\n" +
                failures.joinToString("\n")
        val dir = File("build/reports/atelier").apply { mkdirs() }
        File(dir, "ink-sweep.txt").writeText(report + "\n")
        assertEquals(15648, cases)
        assertEquals(report, 0, covering)
        assertEquals(report, 0, activeCovered)
    }
}
