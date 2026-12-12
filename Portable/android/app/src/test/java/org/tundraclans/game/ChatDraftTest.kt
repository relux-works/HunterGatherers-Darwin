package org.tundraclans.game

import org.junit.Assert.*
import org.junit.Test

class ChatDraftTest {
    private fun reply(id: String, member: String) =
        Message(4, id, "A", member, "text", "old", null, "", null)

    // Neither pending nor rejection delivers an event. Only the exact own
    // receipt clears an unchanged text/reply. Another edit must survive it.
    @Test
    fun onlyConfirmedUnchangedDraftClears() {
        val initial = ChatDraft("sent", 2).submitting("the-request")
        val recovered = ChatDraft.read(initial.encode())
        assertEquals(initial, recovered.acknowledged(emptyList(), "mine"))
        assertEquals(
            initial,
            recovered.acknowledged(listOf(reply("other-request", "mine")), "mine"),
        )
        assertEquals(
            initial,
            recovered.acknowledged(listOf(reply("the-request", "other-seat")), "mine"),
        )
        assertEquals(
            ChatDraft(),
            recovered.acknowledged(listOf(reply("the-request", "mine")), "mine"),
        )
        assertEquals(
            ChatDraft("new", 3),
            recovered
                .copy(text = "new", reply = 3)
                .acknowledged(listOf(reply("the-request", "mine")), "mine"),
        )
    }

    // Match canonical server text boundaries without silently dropping the draft.
    @Test
    fun textMatchesVisibleSingleLineRules() {
        assertEquals("é", nativeChatText("  e\u0301  "))
        assertEquals("🌲".repeat(280), nativeChatText("🌲".repeat(280)))
        for (raw in
            listOf(
                "First line\nSecond line",
                "a\u202Eb",
                "a\u0000b",
                "🌲".repeat(281),
                "   ",
            )) assertNull(nativeChatText(raw))
    }
}
