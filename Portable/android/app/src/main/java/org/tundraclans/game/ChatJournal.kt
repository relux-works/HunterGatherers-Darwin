package org.tundraclans.game

import org.json.JSONArray
import org.json.JSONObject

/**
 * Reconciles concurrent POST receipts and GETs on a single native seat. The display can include
 * verified receipts ahead of a gap; the GET cursor advances only across a contiguous sequence.
 */
internal class ChatJournal {
    private data class Receipt(val stamp: Long, val epoch: String, val event: JSONObject)

    private val receipts = ArrayDeque<Receipt>()
    var stamp = 0L
        private set

    fun clear() {
        receipts.clear()
        stamp = 0
    }

    private fun validate(e: JSONObject) {
        require(
            e.getInt("seq") > 0 &&
                e.getString("id").isNotEmpty() &&
                e.getString("memberId").isNotEmpty()
        )
        e.getString("name")
        if (e.has("replyTo")) require(e.getInt("replyTo") in 1 until e.getInt("seq"))
        when (e.getString("type")) {
            "text" -> e.getString("text")
            "pin" -> {
                e.getInt("x")
                e.getInt("y")
            }
            "reaction" ->
                require(e.getString("reaction") in setOf("hello", "nice", "thanks", "wait"))
            else -> throw IllegalArgumentException("Invalid chat event")
        }
    }

    private fun put(s: JSONObject, base: Int, events: List<JSONObject>) {
        val ordered = events.associateBy { it.getInt("seq") }.toSortedMap()
        var contiguous = base
        while (contiguous < Int.MAX_VALUE && ordered.containsKey(contiguous + 1)) contiguous++
        s.put("events", JSONArray(ordered.values.toList().takeLast(160)))
            .put("chatHead", contiguous)
    }

    fun receipt(s: JSONObject, epoch: String, e: JSONObject) {
        validate(e)
        receipts.addLast(Receipt(++stamp, epoch, e))
        while (receipts.size > 160) receipts.removeFirst()
        put(s, s.optInt("chatHead"), s.list("events") + e)
    }

    fun history(s: JSONObject, epoch: String, requested: Int, observed: Long, reply: JSONObject) {
        require(reply.getInt("version") == 1)
        val head = reply.getInt("head")
        require(head >= 0)
        val reset = requested < 0 || reply.optBoolean("reset")
        val incoming = reply.getJSONArray("events").objects()
        val start = if (reset) reply.getInt("first") else requested + 1
        incoming.forEachIndexed { i, e ->
            validate(e)
            require(e.getInt("seq") == start + i)
        }
        require(
            if (incoming.isEmpty()) reset || head == requested
            else incoming.last().getInt("seq") == head
        )
        val later =
            receipts
                .filter {
                    it.epoch == epoch && it.stamp > observed && it.event.getInt("seq") > head
                }
                .map { it.event }
        val previous = if (reset) emptyList() else s.list("events")
        put(s, head, previous + incoming + later)
        s.put("chatEpoch", epoch)
        if (reset) s.put("chatRead", minOf(s.optInt("chatRead"), s.getInt("chatHead")))
    }
}
