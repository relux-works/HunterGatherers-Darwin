package org.tundraclans.game

import java.util.Locale

internal data class MediaStat(val key: String, val type: String, val fields: Map<String, Any>)

internal data class AudioPathEvidence(
    val selected: Boolean,
    val packets: Long,
    val closed: Boolean,
    val received: Map<String, Long> = emptyMap(),
    val sent: Map<String, Long> = emptyMap(),
    val timestamp: Long = 0,
    val observed: Boolean = true,
)

internal enum class MediaVerdict {
    WAITING,
    VERIFIED,
    GRACE,
    LOST,
}

/**
 * RTC reports are independent by PeerConnection and SSRC. A previously nonzero counter, an
 * unanswered sample, or sending packets without a remote response cannot by itself establish an
 * audio path.
 */
internal class MediaWatch {
    private val counts =
        object : LinkedHashMap<String, Long>(64, .75f, true) {
            override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Long>?) =
                size > 512
        }
    private val stamps = mutableMapOf<String, Long>()
    private var proved: Long? = null
    private var lastSend: Long? = null

    fun observe(now: Long, samples: Map<String, AudioPathEvidence?>): MediaVerdict {
        var observed = false
        var selected = false
        var received = false
        var sending = false
        for ((direction, sample) in samples) {
            if (
                sample == null || !sample.observed || sample.timestamp <= (stamps[direction] ?: -1L)
            )
                continue
            stamps[direction] = sample.timestamp
            observed = true
            // A closed transport can still report historical media counters.
            if (sample.closed) continue
            selected = selected || sample.selected
            fun advance(key: String, value: Long): Boolean {
                val old = counts.put("$direction/$key", value)
                return old != null && value > old
            }
            for ((key, value) in sample.received) if (advance("r/$key", value)) received = true
            for ((key, value) in sample.sent) if (advance("s/$key", value)) sending = true
        }
        if (sending) lastSend = now
        if (selected || received) {
            proved = now
            return MediaVerdict.VERIFIED
        }
        val age = now - (proved ?: return MediaVerdict.WAITING)
        if (age <= 35_000) return MediaVerdict.GRACE
        // During renegotiation there may be no selected-pair row while local
        // RTP is progressing. Give RTCP/remote receipts time to arrive; the
        // maximum remains bounded even for a continuously sending dead path.
        if (age <= 75_000 && (!observed || lastSend?.let { now - it <= 18_000 } == true))
            return MediaVerdict.GRACE
        return MediaVerdict.LOST
    }
}

/**
 * RTC implementations may omit the transport row or DTLS field. A listed candidate alone proves
 * nothing: it must be selected/succeeded or carry RTP.
 */
internal fun audioPathEvidence(rows: List<MediaStat>): AudioPathEvidence {
    fun MediaStat.field(name: String) = fields[name]?.toString()?.lowercase(Locale.ROOT)
    val pairs = rows.filter { it.type == "candidate-pair" }.associateBy { it.key }
    val transports = rows.filter { it.type == "transport" }
    val terminal = setOf("failed", "closed", "disconnected")
    fun MediaStat.closed() = field("dtlsState") in terminal || field("iceState") in terminal
    val closed = transports.isNotEmpty() && transports.all { it.closed() }
    val selected =
        transports.any { t ->
            val pair = pairs[t.fields["selectedCandidatePairId"]?.toString()]
            val dtls = t.field("dtlsState")
            !t.closed() &&
                (dtls == null || dtls == "connected") &&
                pair?.field("state") == "succeeded"
        } ||
            !closed &&
                (transports.isEmpty() ||
                    transports.any {
                        !it.closed() && it.field("dtlsState") in listOf(null, "connected")
                    }) &&
                transports.none { it.fields["selectedCandidatePairId"] != null } &&
                pairs.values.any {
                    it.field("state") == "succeeded" &&
                        (it.field("nominated") == "true" || it.field("selected") == "true")
                }
    val packets =
        rows
            .filter {
                it.type == "inbound-rtp" &&
                    (it.field("kind") == "audio" || it.field("mediaType") == "audio")
            }
            .sumOf { (it.fields["packetsReceived"] as? Number)?.toLong() ?: 0L }
    val received = mutableMapOf<String, Long>()
    val sent = mutableMapOf<String, Long>()
    val byId = rows.associateBy { it.key }
    for (row in rows) {
        fun number(key: String, target: MutableMap<String, Long>) {
            val n = (row.fields[key] as? Number)?.toLong() ?: return
            if (n >= 0) target[row.key + "/" + key] = n
        }
        val local = byId[row.fields["localId"]?.toString()]
        val audio =
            row.field("kind") == "audio" ||
                row.field("mediaType") == "audio" ||
                local?.field("kind") == "audio"
        when (row.type) {
            "inbound-rtp" ->
                if (audio) {
                    number("packetsReceived", received)
                    number("bytesReceived", received)
                }
            "outbound-rtp" ->
                if (audio) {
                    number("packetsSent", sent)
                    number("bytesSent", sent)
                }
            "remote-inbound-rtp" ->
                if (audio) {
                    number("packetsReceived", received)
                    number("reportsReceived", received)
                    number("roundTripTimeMeasurements", received)
                }
            "transport" -> if (!row.closed()) number("bytesReceived", received)
            "candidate-pair" ->
                if (
                    row.field("state") == "succeeded" &&
                        (row.field("nominated") == "true" || row.field("selected") == "true")
                ) {
                    number("responsesReceived", received)
                    number("bytesReceived", received)
                }
        }
    }
    return AudioPathEvidence(
        selected,
        packets,
        closed,
        received,
        sent,
        observed =
            rows.any {
                it.type in setOf("transport", "candidate-pair", "inbound-rtp", "outbound-rtp")
            },
    )
}
