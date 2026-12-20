package io.github.krishna28004.remotelink_android;

/** Integrates angular velocity into relative pointer movement. */
final class AirMouseMotion {
    private long lastTime;
    private float smoothX, smoothY, remainderX, remainderY;

    int[] update(long now, float gx, float gy, float gz, int rotation) {
        if (lastTime == 0 || now <= lastTime || now - lastTime > 250_000_000L) {
            lastTime = now;
            smoothX = smoothY = remainderX = remainderY = 0;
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
        smoothX = .65f * smoothX + .35f * yaw;
        smoothY = .65f * smoothY + .35f * x;
        remainderX += (Math.abs(smoothX) < .025f ? 0 : -smoothX) * dt * 850;
        remainderY += (Math.abs(smoothY) < .025f ? 0 : -smoothY) * dt * 850;
        int dx = Math.max(-100, Math.min(100, (int) remainderX));
        int dy = Math.max(-100, Math.min(100, (int) remainderY));
        remainderX -= dx; remainderY -= dy;
        return dx == 0 && dy == 0 ? null : new int[]{dx, dy};
    }
}
