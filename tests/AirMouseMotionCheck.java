package io.github.krishna28004.remotelink_android;

public class AirMouseMotionCheck {
    public static void main(String[] args) {
        AirMouseMotion motion = new AirMouseMotion();
        long t = 1_000_000_000L;
        motion.update(t, 0, 0, 0, 0);
        for (int i = 0; i < 20; i++) {
            t += 20_000_000L;
            if (motion.update(t, .001f, .001f, 0, 0) != null)
                throw new AssertionError("Stationary jitter");
        }
        int[] delta = motion.update(t += 20_000_000L, 1, 1, 0, 0);
        if (delta == null || delta[0] >= 0 || delta[1] >= 0)
            throw new AssertionError("Portrait direction");
        if (motion.update(t + 1_000_000_000L, 10, 10, 0, 0) != null)
            throw new AssertionError("Resume must reset");
        AirMouseMotion landscape = new AirMouseMotion();
        landscape.update(t, 0, 0, 0, 1);
        delta = landscape.update(t + 20_000_000L, 1, 0, 0, 1);
        if (delta == null || delta[0] <= 0)
            throw new AssertionError("Landscape direction");
        System.out.println("PASS: Air Mouse motion checks");
    }
}
