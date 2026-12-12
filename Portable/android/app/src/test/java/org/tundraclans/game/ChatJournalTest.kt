package org.tundraclans.game

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ChatJournalTest {
    private fun event(seq: Int, id: String = "id-$seq") =
        obj(
            "seq" to seq,
            "id" to id,
            "memberId" to "a",
            "name" to "A",
            "type" to "text",
            "text" to "m$seq",
        )

    private fun history(head: Int, first: Int, reset: Boolean, vararg events: JSONObject) =
        obj(
            "version" to 1,
            "first" to first,
            "head" to head,
            "reset" to reset,
            "events" to JSONArray(events.toList()),
        )

    // A receipt beyond a missing event is displayable, but it does not skip
    // that missing event in the next poll. Later receipts survive an older
    // in-flight snapshot only within the same epoch.
    @Test
    fun contiguousCursorAndEpochReset() {
        val s = JSONObject()
        val journal = ChatJournal()
        val observed = journal.stamp
        journal.receipt(s, "one", event(2))
        assertEquals(0, s.getInt("chatHead"))
        journal.history(s, "one", -1, observed, history(1, 1, false, event(1)))
        assertEquals(listOf(1, 2), s.list("events").map { it.getInt("seq") })
        assertEquals(2, s.getInt("chatHead"))
        s.put("chatRead", 2)
        journal.history(s, "two", -1, observed, history(0, 1, true))
        assertTrue(s.list("events").isEmpty())
        assertEquals(0, s.getInt("chatHead"))
        assertEquals(0, s.getInt("chatRead"))
    }

    // A reset can replace a legitimately rolled-back sequence number; a
    // malformed partial delta must leave the entire durable projection intact.
    @Test
    fun invalidDeltaDoesNotPartiallyWrite() {
        val s = JSONObject()
        val journal = ChatJournal()
        journal.history(s, "one", -1, 0, history(2, 1, true, event(1), event(2)))
        journal.history(s, "two", -1, 0, history(1, 1, true, event(1, "replacement")))
        assertEquals("replacement", s.list("events").single().getString("id"))
        val before = s.toString()
        assertTrue(
            runCatching {
                journal.history(s, "two", 1, 0, history(4, 1, false, event(2), event(4)))
            }
                .isFailure
        )
        assertEquals(before, s.toString())
    }
}
