package org.tundraclans.game

import io.livekit.android.room.participant.ParticipantTrackPermission
import java.lang.reflect.InvocationTargetException
import livekit.LivekitRtc
import org.junit.Assert.*
import org.junit.Test

class LiveKitPermissionWireTest {
    // Exercise the real pinned SDK's internal protobuf conversion exactly as
    // its signalling client does. A placeholder SID must not reach the wire.
    @Test
    fun identityOnlyRosterUsesCanonicalWireDefault() {
        val convert =
            ParticipantTrackPermission::class
                .java
                .declaredMethods
                .single {
                    it.name.startsWith("toProto") && it.parameterCount == 0
                }
                .apply { isAccessible = true }
        val identity = "test-member"
        val permission = publisherPermissions(setOf(identity)).single()
        val actual = convert.invoke(permission) as LivekitRtc.TrackPermission
        val expected =
            LivekitRtc.TrackPermission.newBuilder()
                .setParticipantIdentity(identity)
                .setAllTracks(true)
                .build()
        assertArrayEquals(expected.toByteArray(), actual.toByteArray())
        assertEquals("", actual.participantSid)
        // 2.32.0's nullable default is forwarded to the Java SID setter.
        // Keep this version-specific control separate from the valid path.
        val witness = runCatching {
            convert.invoke(
                ParticipantTrackPermission(participantIdentity = identity, allTracksAllowed = true)
            )
        }
            .exceptionOrNull()
        assertTrue(witness is InvocationTargetException && witness.cause is NullPointerException)
    }
}
