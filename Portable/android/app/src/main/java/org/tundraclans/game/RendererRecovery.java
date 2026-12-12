package org.tundraclans.game;

/** A single automatic restart, followed by user-directed retries for a persistently failing renderer. */
final class RendererRecovery {
    static final long COOLDOWN_MS = 60_000L;
    private long lastRestart = -1;

    boolean shouldRestartAutomatically(long now) {
        if (lastRestart >= 0 && now - lastRestart < COOLDOWN_MS) return false;
        lastRestart = now;
        return true;
    }

    void userRequestedRestart(long now) {
        lastRestart = now;
    }
}
