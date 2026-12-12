package org.tundraclans.game

import java.util.Locale

internal data class MediaStat(val key: String, val type: String, val fields: Map<String, Any>)

internal data class AudioPathEvidence(val selected: Boolean, val packets: Long, val closed: Boolean)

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
    return AudioPathEvidence(selected, packets, closed)
}
