package org.tundraclans.game

import java.text.Normalizer
import org.json.JSONObject

internal fun nativeChatText(raw: String): String? {
    val text =
        Normalizer.normalize(raw, Normalizer.Form.NFC).trim { it.isWhitespace() || it == '\uFEFF' }
    if (text.isEmpty() || text.codePointCount(0, text.length) > 280) return null
    for (c in text) {
        if (
            Character.isISOControl(c) ||
                c == '\u061c' ||
                c == '\u200e' ||
                c == '\u200f' ||
                c in '\u202a'..'\u202e' ||
                c in '\u2066'..'\u2069'
        )
            return null
    }
    return text
}

internal data class ChatDraft(
    val text: String = "",
    val reply: Int? = null,
    val submitted: String? = null,
    val submittedText: String = "",
    val submittedReply: Int? = null,
) {
    fun submitting(id: String) = copy(submitted = id, submittedText = text, submittedReply = reply)

    fun acknowledged(events: List<Message>, member: String): ChatDraft {
        if (submitted == null || events.none { it.id == submitted && it.member == member })
            return this
        return if (text == submittedText && reply == submittedReply) ChatDraft()
        else copy(submitted = null, submittedText = "", submittedReply = null)
    }

    fun encode() =
        obj(
                "text" to text,
                "reply" to reply,
                "id" to submitted,
                "sent" to submittedText,
                "sentReply" to submittedReply,
            )
            .toString()

    companion object {
        fun read(raw: String?) = runCatching {
            val v = JSONObject(requireNotNull(raw))
            ChatDraft(
                v.optString("text"),
                if (v.isNull("reply")) null else v.getInt("reply"),
                v.stringOrNull("id"),
                v.optString("sent"),
                if (v.isNull("sentReply")) null else v.getInt("sentReply"),
            )
        }
            .getOrDefault(ChatDraft())
    }
}
