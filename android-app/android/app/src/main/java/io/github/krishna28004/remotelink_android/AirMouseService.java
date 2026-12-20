package io.github.krishna28004.remotelink_android;

import android.app.*;
import android.content.Intent;
import android.hardware.*;
import android.media.VolumeProvider;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.*;
import android.view.WindowManager;
import io.flutter.plugin.common.EventChannel;
import java.util.HashMap;
import java.util.Map;

/** Sensor and volume handling while the user explicitly enables Air Mouse. */
public final class AirMouseService extends Service implements SensorEventListener {
    private static EventChannel.EventSink sink;
    private static volatile boolean running;
    private static long lastClick;
    private static final Handler main = new Handler(Looper.getMainLooper());
    private SensorManager sensors;
    private PowerManager.WakeLock wakeLock;
    private MediaSession media;
    private final AirMouseMotion motion = new AirMouseMotion();
    private final Runnable expire = () -> stopSelf();
    static void setSink(EventChannel.EventSink value) {
        sink = value;
        if (value != null) emit("status", running ? "running" : "stopped");
    }
    static boolean isRunning() { return running; }
    static boolean hasGyroscope(android.content.Context context) {
        return context.getSystemService(SensorManager.class).getDefaultSensor(Sensor.TYPE_GYROSCOPE) != null;
    }
    private static void emit(String type, Object value) {
        if (sink == null) return;
        Map<String,Object> event = new HashMap<>();
        event.put("type", type); event.put("value", value);
        sink.success(event);
    }
    static void click(String button) {
        main.post(() -> {
            if (!running || SystemClock.elapsedRealtime() - lastClick < 200) return;
            lastClick = SystemClock.elapsedRealtime();
            emit("click", button);
        });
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
                .setContentText("Volume up: left click · Volume down: right click")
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
            media = new MediaSession(this, "RemoteLink Air Mouse");
            media.setPlaybackToRemote(new VolumeProvider(VolumeProvider.VOLUME_CONTROL_RELATIVE, 100, 50) {
                @Override public void onAdjustVolume(int direction) {
                    if (direction > 0) click("left");
                    if (direction < 0) click("right");
                }
            });
            media.setPlaybackState(new PlaybackState.Builder()
                .setState(PlaybackState.STATE_PLAYING, PlaybackState.PLAYBACK_POSITION_UNKNOWN, 1f).build());
            media.setActive(true);
            running = true;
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
        running = false;
        main.removeCallbacks(expire);
        if (sensors != null) sensors.unregisterListener(this);
        if (media != null) { media.setActive(false); media.release(); media = null; }
        if (wakeLock != null && wakeLock.isHeld()) wakeLock.release();
        emit("status", "stopped");
        stopForeground(true);
        super.onDestroy();
    }
}
