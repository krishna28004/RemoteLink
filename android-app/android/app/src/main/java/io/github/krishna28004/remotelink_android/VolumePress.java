package io.github.krishna28004.remotelink_android;

final class VolumePress {
    private int held;
    private long since;
    private boolean scrolling;
    boolean down(int direction, long time) {
        if (held != 0) return false;
        held = direction;
        since = time;
        return true;
    }
    int tick(long now) {
        // Bound a lost key-up. Only a new physical press can restart scrolling.
        if (now - since >= 30000) cancel();
        if (held == 0 || now - since < 450) return 0;
        scrolling = true;
        return held;
    }
    String release(int direction, long now) {
        if (held != direction) return null;
        String action = scrolling ? null : now - since >= 450 ?
            (held > 0 ? "up" : "down") : (held > 0 ? "left" : "right");
        cancel();
        return action;
    }
    void cancel() { held = 0; scrolling = false; }
}
