package org.tundraclans.game

import org.junit.Assert.*
import org.junit.Test

class MediaEvidenceTest {
    @Test
    fun selectedPairsAndReceivedAudioAreDistinctFromSignalling() {
        // A joined participant, pending pair, or historical closed transport must
        // not show "listening". A selected succeeded pair (with or without an
        // optional DTLS field) is usable even before a remote speaker appears.
        val pair =
            MediaStat("p", "candidate-pair", mapOf("state" to "succeeded", "nominated" to true))
        fun result(vararg rows: MediaStat) = audioPathEvidence(rows.toList())
        assertFalse(result().selected)
        assertFalse(result(pair.copy(fields = mapOf("state" to "in-progress"))).selected)
        assertFalse(
            result(pair, MediaStat("t", "transport", mapOf("dtlsState" to "connecting"))).selected
        )
        assertTrue(
            result(pair, MediaStat("t", "transport", mapOf("selectedCandidatePairId" to "p")))
                .selected
        )
        assertTrue(
            result(
                    pair,
                    MediaStat(
                        "t",
                        "transport",
                        mapOf("selectedCandidatePairId" to "p", "dtlsState" to "connected"),
                    ),
                )
                .selected
        )
        val closed =
            result(
                pair,
                MediaStat(
                    "t",
                    "transport",
                    mapOf("selectedCandidatePairId" to "p", "dtlsState" to "closed"),
                ),
            )
        assertTrue(closed.closed)
        assertFalse(closed.selected)
        assertEquals(
            19L,
            result(MediaStat("a", "inbound-rtp", mapOf("kind" to "audio", "packetsReceived" to 19)))
                .packets,
        )
        assertEquals(
            0L,
            result(MediaStat("v", "inbound-rtp", mapOf("kind" to "video", "packetsReceived" to 19)))
                .packets,
        )
    }
}
