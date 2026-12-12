package org.tundraclans.game;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;
import org.junit.Test;

public final class RendererRecoveryTest {
    // The first loss gets one automatic recovery; a sequence of rapid failures cannot create a loop.
    @Test public void recurringRendererFailureWaitsForThePlayer() {
        RendererRecovery recovery = new RendererRecovery();
        assertTrue(recovery.shouldRestartAutomatically(100));
        assertFalse(recovery.shouldRestartAutomatically(101));
        assertFalse(recovery.shouldRestartAutomatically(100 + RendererRecovery.COOLDOWN_MS - 1));
        assertTrue(recovery.shouldRestartAutomatically(100 + RendererRecovery.COOLDOWN_MS));
    }

    // A user-triggered retry starts its own cooldown even after the initial cooldown has expired.
    @Test public void manualRetryDoesNotImmediatelyTriggerAnotherAutomaticRestart() {
        RendererRecovery recovery = new RendererRecovery();
        recovery.userRequestedRestart(5 * RendererRecovery.COOLDOWN_MS);
        assertFalse(recovery.shouldRestartAutomatically(5 * RendererRecovery.COOLDOWN_MS + 1));
        assertTrue(recovery.shouldRestartAutomatically(6 * RendererRecovery.COOLDOWN_MS));
    }
}
