package io.github.krishna28004.remotelink_android;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;
import android.media.AudioAttributes;
import android.media.SoundPool;
import android.os.SystemClock;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.content.Context;
import android.content.Intent;
import android.view.KeyEvent;
import android.content.pm.PackageManager;
import android.Manifest;
import io.flutter.plugin.common.EventChannel;

public class MainActivity extends FlutterActivity {
    private ConnectivityManager.NetworkCallback callback;
    private BluetoothMouse mouse;
    private SoundPool wheelAudio;
    private int tickId;
    private long lastTick;

    private void releaseWheelAudio() {
        tickId = 0;
        if (wheelAudio != null) wheelAudio.release();
        wheelAudio = null;
    }
    private MethodChannel.Result pendingAirStart;

    private void startAir(MethodChannel.Result result) {
        try {
            Intent intent = new Intent(this, AirMouseService.class);
            if (android.os.Build.VERSION.SDK_INT >= 26) startForegroundService(intent);
            else startService(intent);
            result.success(true);
        } catch (RuntimeException e) { result.success(false); }
    }

    @Override public void configureFlutterEngine(FlutterEngine engine) {
        super.configureFlutterEngine(engine);
        try {
            wheelAudio = new SoundPool.Builder().setMaxStreams(1)
                .setAudioAttributes(new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()).build();
            wheelAudio.setOnLoadCompleteListener((pool, id, status) -> {
                if (pool == wheelAudio && status == 0) tickId = id;
            });
            wheelAudio.load(this, R.raw.wheel_tick, 1);
        } catch (RuntimeException unavailable) {
            releaseWheelAudio();
        }
        new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "remotelink/wheel")
            .setMethodCallHandler((call, result) -> {
                if (!call.method.equals("tick")) { result.notImplemented(); return; }
                long now = SystemClock.elapsedRealtime();
                // Keep fast flicks quiet and never queue sound after the gesture.
                if (tickId != 0 && now - lastTick >= 38) {
                    lastTick = now;
                    wheelAudio.play(tickId, .12f, .12f, 1, 0, 1f);
                }
                result.success(null);
            });
        new EventChannel(engine.getDartExecutor().getBinaryMessenger(), "remotelink/air/events")
            .setStreamHandler(new EventChannel.StreamHandler() {
                @Override public void onListen(Object args, EventChannel.EventSink sink) {
                    AirMouseService.setSink(sink);
                }
                @Override public void onCancel(Object args) { AirMouseService.setSink(null); }
            });
        new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "remotelink/air")
            .setMethodCallHandler((call, result) -> {
                if (call.method.equals("buttonSettings")) {
                    try {
                        startActivity(new Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS));
                        result.success(true);
                    } catch (android.content.ActivityNotFoundException missing) { result.success(false); }
                } else if (call.method.equals("buttonsEnabled")) {
                    result.success(AirVolumeService.enabled());
                } else if (call.method.equals("start")) {
                    if (!AirMouseService.hasGyroscope(this)) { result.success(false); return; }
                    if (android.os.Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
                        !getPreferences(MODE_PRIVATE).getBoolean("askedAirNotifications", false)) {
                        pendingAirStart = result;
                        getPreferences(MODE_PRIVATE).edit().putBoolean("askedAirNotifications", true).apply();
                        requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 4711);
                    } else startAir(result);
                } else if (call.method.equals("stop")) {
                    // The session can end during the notification permission prompt.
                    if (pendingAirStart != null) {
                        pendingAirStart.success(false);
                        pendingAirStart = null;
                    }
                    stopService(new Intent(this, AirMouseService.class));
                    result.success(true);
                  } else if (call.method.equals("getSensitivity")) {
                      result.success((double) AirMouseService.sensitivity(this));
                  } else if (call.method.equals("setSensitivity")) {
                      if (!(call.arguments instanceof Number) ||
                          !Float.isFinite(((Number) call.arguments).floatValue())) {
                          result.error("invalid-sensitivity", "Expected a finite number.", null);
                          return;
                      }
                      AirMouseService.setSensitivity(this, ((Number) call.arguments).floatValue());
                      result.success(true);
                } else result.notImplemented();
            });
        MethodChannel bluetooth = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "remotelink/mouse");
        if (android.os.Build.VERSION.SDK_INT >= 28) {
            mouse = new BluetoothMouse(this, bluetooth);
        }
        MethodChannel channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "remotelink/network");
        channel.setMethodCallHandler((call, result) -> {
                if (!call.method.equals("network") && !call.method.equals("signal")) { result.notImplemented(); return; }
                ConnectivityManager manager = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
                NetworkCapabilities c = manager.getNetworkCapabilities(manager.getActiveNetwork());
                if (call.method.equals("signal")) {
                    // Read only the current transport and radio level. No scans or identifiers.
                    if (c == null) { result.success("Offline"); return; }
                    if (c.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) { result.success("VPN"); return; }
                    if (c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
                        int rssi = Integer.MIN_VALUE;
                        if (android.os.Build.VERSION.SDK_INT >= 29) rssi = c.getSignalStrength();
                        if (android.os.Build.VERSION.SDK_INT >= 31 &&
                                c.getTransportInfo() instanceof android.net.wifi.WifiInfo) {
                            int level = ((android.net.wifi.WifiInfo)c.getTransportInfo()).getRssi();
                            if (level > -127 && level < 0) rssi = level;
                        }
                        if ((rssi <= -127 || rssi >= 0) && android.os.Build.VERSION.SDK_INT < 31) {
                            try {
                                android.net.wifi.WifiManager wifi = (android.net.wifi.WifiManager)
                                    getApplicationContext().getSystemService(Context.WIFI_SERVICE);
                                android.net.wifi.WifiInfo info = wifi == null ? null : wifi.getConnectionInfo();
                                if (info != null) rssi = info.getRssi();
                            } catch (SecurityException unavailable) { /* No extra permission prompt. */ }
                        }
                        if (rssi > -127 && rssi < 0) result.success(rssi);
                        else result.success("Wi-Fi");
                    } else result.success(c.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
                            ? "Mobile data" : "Other");
                    return;
                }
                if (c == null) { result.success("No active network"); return; }
                String type = c.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ? "Cellular" :
                    c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ? "Wi-Fi" : "Other";
                result.success(type + (c.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                    ? ": internet validated" : ": internet not validated"));
            });
        if (android.os.Build.VERSION.SDK_INT >= 24) {
            ConnectivityManager manager = getSystemService(ConnectivityManager.class);
            callback = new ConnectivityManager.NetworkCallback() {
                @Override public void onLost(Network network) {
                    onAvailable(network); // Flutter re-reads the current route after a debounce.
                }
                @Override public void onAvailable(Network network) {
                    runOnUiThread(() -> {
                        if (callback == this) channel.invokeMethod("networkAvailable", null);
                    });
                }
            };
            try { manager.registerDefaultNetworkCallback(callback); }
            catch (RuntimeException unavailable) { callback = null; }
        }
    }

    @Override public void onRequestPermissionsResult(int code, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(code, permissions, results);
        if (code == 4711 && pendingAirStart != null) {
            MethodChannel.Result result = pendingAirStart;
            pendingAirStart = null;
            startAir(result);
            return;
        }
        if (mouse != null) mouse.onPermission(code);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (mouse != null) mouse.visibilityResult(request, result);
    }

    @Override protected void onStop() {
        if (mouse != null) mouse.background();
        super.onStop();
    }

    @Override public boolean dispatchKeyEvent(KeyEvent event) {
        if (AirMouseService.volume(event)) return true;
        return super.dispatchKeyEvent(event);
    }

    @Override public void cleanUpFlutterEngine(FlutterEngine engine) {
        stopService(new Intent(this, AirMouseService.class));
        if (mouse != null) {
            mouse.dispose();
            mouse = null;
        }
        if (callback != null) {
            getSystemService(ConnectivityManager.class).unregisterNetworkCallback(callback);
            callback = null;
        }
        releaseWheelAudio();
        super.cleanUpFlutterEngine(engine);
    }
}
