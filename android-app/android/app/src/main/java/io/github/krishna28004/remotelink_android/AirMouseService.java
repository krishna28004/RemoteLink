package io.github.krishna28004.remotelink_android;

import android.app.*;
import android.content.Context;
import android.content.Intent;
import android.hardware.*;
import android.view.KeyEvent;
import android.os.*;
import android.view.WindowManager;
import io.flutter.plugin.common.EventChannel;
import java.util.HashMap;
import java.util.Map;

/** Sensor and volume handling while the user explicitly enables Air Mouse. */
public final class AirMouseService extends Service implements SensorEventListener {
    private static EventChannel.EventSink sink;
    private static volatile boolean running;
    private final VolumePress buttons = new VolumePress();
    private static AirMouseService current;
    private static final Handler main = new Handler(Looper.getMainLooper());
    private SensorManager sensors;
    private PowerManager.WakeLock wakeLock;
    private final Runnable repeat = new Runnable() {
        @Override public void run() {
            if (!running || current != AirMouseService.this) return;
            int step = buttons.tick(SystemClock.uptimeMillis());
            if (step == 0) return;
            emit("scroll", step);
            main.postDelayed(this, 105);
        }
    };
    private final AirMouseMotion motion = new AirMouseMotion();
    private final Runnable expire = () -> stopSelf();
    static void setSink(EventChannel.EventSink value) {
        sink = value;
        if (value != null) emit("status", running ? "running" : "stopped");
    }
    static boolean isRunning() { return running; }
    static float sensitivity(Context context) {
        return context.getSharedPreferences("air_mouse", Context.MODE_PRIVATE).getFloat("sensitivity", 1f);
    }
    static void setSensitivity(Context context, float value) {
        if (!Float.isFinite(value)) return;
        value = Math.max(.6f, Math.min(1.8f, value));
        context.getSharedPreferences("air_mouse", Context.MODE_PRIVATE).edit().putFloat("sensitivity", value).apply();
        if (current != null) current.motion.setSensitivity(value);
    }
    static boolean hasGyroscope(android.content.Context context) {
        return context.getSystemService(SensorManager.class).getDefaultSensor(Sensor.TYPE_GYROSCOPE) != null;
    }
    private static void emit(String type, Object value) {
        if (sink == null) return;
        Map<String,Object> event = new HashMap<>();
        event.put("type", type); event.put("value", value);
        sink.success(event);
    }
    static void cancelVolume() {
        if (current == null) return;
        current.buttons.cancel();
        main.removeCallbacks(current.repeat);
    }
    static boolean volume(KeyEvent event) {
        int code = event.getKeyCode();
        if (!running || current == null || sink == null ||
            (code != KeyEvent.KEYCODE_VOLUME_UP && code != KeyEvent.KEYCODE_VOLUME_DOWN)) return false;
        int direction = code == KeyEvent.KEYCODE_VOLUME_UP ? 1 : -1;
        if (event.isCanceled()) cancelVolume();
        else if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0 &&
                 current.buttons.down(direction, event.getEventTime())) {
            main.removeCallbacks(current.repeat);
            main.postAtTime(current.repeat, event.getEventTime() + 450);
        } else if (event.getAction() == KeyEvent.ACTION_UP) {
            String result = current.buttons.release(direction, event.getEventTime());
            if ("up".equals(result) || "down".equals(result)) emit("scroll", direction);
            else if (result != null) emit("click", result);
        }
        return true;
    }
    @Override public IBinder onBind(Intent intent) { return null; }
    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null && "stop".equals(intent.getAction())) {
            stopSelf(); return START_NOT_STICKY;
        }
        if (running) return START_NOT_STICKY;
        try {
            String channel = "air_mouse";
            if (Build.VERSION.SDK_INT >= 26) {
                getSystemService(NotificationManager.class).createNotificationChannel(
                    new NotificationChannel(channel, "Air Mouse", NotificationManager.IMPORTANCE_LOW));
            }
            int pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE;
            PendingIntent stop = PendingIntent.getService(this, 1,
                new Intent(this, AirMouseService.class).setAction("stop"), pendingFlags);
            PendingIntent open = PendingIntent.getActivity(this, 2,
                new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), pendingFlags);
            Notification.Builder builder = Build.VERSION.SDK_INT >= 26 ?
                new Notification.Builder(this, channel) : new Notification.Builder(this);
            startForeground(4711, builder.setSmallIcon(android.R.drawable.ic_menu_compass)
                .setContentTitle("RemoteLink Air Mouse")
                .setContentText("Tap +/− to click · Hold to scroll")
                .setContentIntent(open).setOngoing(true)
                .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Stop", stop).build());
            sensors = getSystemService(SensorManager.class);
            Sensor gyro = sensors.getDefaultSensor(Sensor.TYPE_GYROSCOPE);
            if (gyro == null || !sensors.registerListener(this, gyro, SensorManager.SENSOR_DELAY_GAME)) {
                stopSelf(); return START_NOT_STICKY;
            }
            wakeLock = getSystemService(PowerManager.class).newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK, "RemoteLink:AirMouse");
            wakeLock.acquire(2 * 60 * 60 * 1000L);
            motion.setSensitivity(sensitivity(this));
            running = true;
            current = this;
            AirVolumeService.update();
            main.postDelayed(expire, 2 * 60 * 60 * 1000L);
            emit("status", "running");
        } catch (RuntimeException failure) {
            emit("status", "unavailable");
            stopSelf();
        }
        return START_NOT_STICKY;
    }
    @Override public void onSensorChanged(SensorEvent event) {
        if (!running) return;
        int rotation = getSystemService(WindowManager.class).getDefaultDisplay().getRotation();
        int[] delta = motion.update(event.timestamp, event.values[0], event.values[1], event.values[2], rotation);
        if (delta != null && sink != null) {
            Map<String,Object> value = new HashMap<>();
            value.put("dx", delta[0]); value.put("dy", delta[1]);
            emit("move", value);
        }
    }
    @Override public void onAccuracyChanged(Sensor sensor, int accuracy) {}
    @Override public void onDestroy() {
        cancelVolume();
        running = false;
        AirVolumeService.update();
        if (current == this) current = null;
        main.removeCallbacks(expire);
        if (sensors != null) sensors.unregisterListener(this);

        if (wakeLock != null && wakeLock.isHeld()) wakeLock.release();
        emit("status", "stopped");
        stopForeground(true);
        super.onDestroy();
    }
}
