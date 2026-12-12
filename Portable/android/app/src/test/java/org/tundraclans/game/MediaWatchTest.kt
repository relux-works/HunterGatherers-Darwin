package org.tundraclans.game

import org.junit.Assert.*
import org.junit.Test

class MediaWatchTest {
    private fun report(
        t: Long,
        selected: Boolean = false,
        received: Long = 0,
        sent: Long = 0,
        stream: String = "stream",
    ) =
        AudioPathEvidence(
            selected,
            received,
            false,
            mapOf(stream to received),
            mapOf(stream to sent),
            t,
        )

    // A first or repeated nonzero counter is historical. New packets on the
    // same stream, including remote RTCP/consent counter deltas, are evidence.
    @Test
    fun onlyFreshDataOrSelectedTransportProvesPath() {
        val w = MediaWatch()
        assertEquals(MediaVerdict.WAITING, w.observe(0, mapOf("sub" to report(1, received = 100))))
        assertEquals(
            MediaVerdict.WAITING,
            w.observe(4_000, mapOf("sub" to report(2, received = 100))),
        )
        assertEquals(
            MediaVerdict.VERIFIED,
            w.observe(6_000, mapOf("sub" to report(3, received = 101))),
        )
        assertEquals(
            MediaVerdict.GRACE,
            w.observe(7_000, mapOf("sub" to report(4, received = 22, stream = "renegotiated"))),
        )
        assertEquals(
            MediaVerdict.VERIFIED,
            w.observe(10_000, mapOf("sub" to report(5, received = 23, stream = "renegotiated"))),
        )
        assertEquals(
            MediaVerdict.LOST,
            w.observe(90_000, mapOf("sub" to report(6, received = 23, stream = "renegotiated"))),
        )
    }

    // Outbound-only progress and missed/late samples buy bounded time after
    // confirmation. They cannot establish a listening path or extend it forever.
    @Test
    fun outboundRenegotiationHasBoundedGrace() {
        val w = MediaWatch()
        assertEquals(MediaVerdict.WAITING, w.observe(0, mapOf("pub" to report(1, sent = 1))))
        assertEquals(MediaVerdict.WAITING, w.observe(1_000, mapOf("pub" to report(2, sent = 3))))
        assertEquals(
            MediaVerdict.VERIFIED,
            w.observe(2_000, mapOf("pub" to report(3, selected = true, sent = 3))),
        )
        assertEquals(MediaVerdict.GRACE, w.observe(44_000, mapOf("pub" to report(4, sent = 20))))
        assertEquals(MediaVerdict.GRACE, w.observe(50_000, mapOf("pub" to null)))
        assertEquals(
            MediaVerdict.GRACE,
            w.observe(59_000, mapOf("pub" to report(3, selected = true))),
        )
        assertEquals(MediaVerdict.LOST, w.observe(80_000, mapOf("pub" to report(5, sent = 50))))
    }
}
