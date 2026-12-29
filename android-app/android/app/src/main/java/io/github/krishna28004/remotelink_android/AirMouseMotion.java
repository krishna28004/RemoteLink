package io.github.krishna28004.remotelink_android;

/** Integrates angular velocity into relative pointer movement. */
final class AirMouseMotion {
    private long lastTime;
    private int lastRotation = -1;
    private float smoothX, smoothY, remainderX, remainderY;
    private float sensitivity = 1f;

    void setSensitivity(float value) {
        if (Float.isFinite(value)) sensitivity = Math.max(.6f, Math.min(1.8f, value));
    }

    private void resetFilter() {
        lastTime = 0;
        smoothX = smoothY = remainderX = remainderY = 0;
    }

    int[] update(long now, float gx, float gy, float gz, int rotation) {
        if (!Float.isFinite(gx) || !Float.isFinite(gy) || !Float.isFinite(gz)) {
            resetFilter();
            return null;
        }
        if (lastTime == 0 || now <= lastTime || now - lastTime > 250_000_000L || rotation != lastRotation) {
            resetFilter();
            lastTime = now;
            lastRotation = rotation;
            return null;
        }
        float dt = Math.min(.05f, (now - lastTime) / 1_000_000_000f);
        lastTime = now;
        float x = gx, y = gy;
        switch (rotation) {
            case 1: x = gy; y = -gx; break;
            case 2: x = -gx; y = -gy; break;
            case 3: x = -gy; y = gx; break;
        }
        float yaw = y + .65f * gz;
        // A time constant gives the same filter response at different sensor rates.
        float alpha = (float) (1 - Math.exp(-dt / .045f));
        smoothX += alpha * (yaw - smoothX);
        smoothY += alpha * (x - smoothY);
        remainderX += -deadzone(smoothX) * dt * 850 * sensitivity;
        remainderY += -deadzone(smoothY) * dt * 850 * sensitivity;
        int dx = Math.max(-100, Math.min(100, (int) remainderX));
        int dy = Math.max(-100, Math.min(100, (int) remainderY));
        remainderX -= dx; remainderY -= dy;
        return dx == 0 && dy == 0 ? null : new int[]{dx, dy};
    }

    private static float deadzone(float value) {
        return Math.copySign(Math.max(0, Math.abs(value) - .025f), value);
    }
}
