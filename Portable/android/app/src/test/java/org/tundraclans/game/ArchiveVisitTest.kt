package org.tundraclans.game

import org.junit.Assert.*
import org.junit.Test

class ArchiveVisitTest {
    // A user-launched visit survives Activity recreation in the same archive
    // process. A replacement process cannot silently repeat a failed visit.
    @Test
    fun onlyAnExplicitNewVisitCanEnterAfterProcessDeath() {
        val visit = ArchiveVisit.Owner()
        val first = Any()
        val next = Any()
        assertFalse(visit.claim(null))
        assertTrue(visit.claim(first))
        assertTrue(visit.claim(first))
        assertFalse(visit.claim(next))
        assertTrue(ArchiveVisit.Owner().claim(next))
    }
}
