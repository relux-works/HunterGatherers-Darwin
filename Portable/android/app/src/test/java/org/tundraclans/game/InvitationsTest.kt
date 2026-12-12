package org.tundraclans.game

import org.junit.Assert.*
import org.junit.Test

class InvitationsTest {
    // Both formats fill the same endpoint and room, including a server subpath.
    @Test
    fun browserAndAppLinksRoundTrip() {
        val invite = NativeInvite("https://example.org/north/table/", "ABCD29")
        assertEquals(invite, NativeInvite.read("https://example.org/north/table/?room=abcd29"))
        assertEquals(invite, NativeInvite.read(invite.appLink))
        assertEquals(
            "https://example.org/",
            NativeInvite.read("https://example.org?room=ABCD29")?.endpoint,
        )
    }

    // Ambiguous rooms, credentials, cleartext external URLs or other schemes
    // must not become admission requests.
    @Test
    fun rejectsAmbiguityAndCredentials() {
        for (raw in
            listOf(
                "http://example.org/?room=ABCD29",
                "https://user:pass@example.org/?room=ABCD29",
                "https://example.org/?room=ABCD29&room=ZZZZ29",
                "https://example.org/?room=short",
                "tundraclans://other?server=https%3A%2F%2Fexample.org&room=ABCD29",
                "tundraclans://join?server=https%3A%2F%2Fexample.org%2F%3Ftoken%3Ddiscard&room=ABCD29",
                "content://example.org/?room=ABCD29",
                "javascript:void(0)",
                "https://example.org/?room=ABCD29#fragment",
            )) assertNull(raw, NativeInvite.read(raw))
    }
}
