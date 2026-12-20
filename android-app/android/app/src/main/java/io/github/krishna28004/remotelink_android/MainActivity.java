package io.github.krishna28004.remotelink_android;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;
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
        new EventChannel(engine.getDartExecutor().getBinaryMessenger(), "remotelink/air/events")
            .setStreamHandler(new EventChannel.StreamHandler() {
                @Override public void onListen(Object args, EventChannel.EventSink sink) {
                    AirMouseService.setSink(sink);
                }
                @Override public void onCancel(Object args) { AirMouseService.setSink(null); }
            });
        new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "remotelink/air")
            .setMethodCallHandler((call, result) -> {
                if (call.method.equals("start")) {
                    if (!AirMouseService.hasGyroscope(this)) { result.success(false); return; }
                    if (android.os.Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
                        !getPreferences(MODE_PRIVATE).getBoolean("askedAirNotifications", false)) {
                        pendingAirStart = result;
                        getPreferences(MODE_PRIVATE).edit().putBoolean("askedAirNotifications", true).apply();
                        requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 4711);
                    } else startAir(result);
                } else if (call.method.equals("stop")) {
                    stopService(new Intent(this, AirMouseService.class));
                    result.success(true);
                } else result.notImplemented();
            });
        MethodChannel bluetooth = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "remotelink/mouse");
        if (android.os.Build.VERSION.SDK_INT >= 28) {
            mouse = new BluetoothMouse(this, bluetooth);
        }
        MethodChannel channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "remotelink/network");
        channel.setMethodCallHandler((call, result) -> {
                if (!call.method.equals("network")) { result.notImplemented(); return; }
                ConnectivityManager manager = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
                NetworkCapabilities c = manager.getNetworkCapabilities(manager.getActiveNetwork());
                if (c == null) { result.success("No active network"); return; }
                String type = c.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ? "Cellular" :
                    c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ? "Wi-Fi" : "Other";
                result.success(type + (c.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                    ? ": internet validated" : ": internet not validated"));
            });
        if (android.os.Build.VERSION.SDK_INT >= 24) {
            ConnectivityManager manager = getSystemService(ConnectivityManager.class);
            callback = new ConnectivityManager.NetworkCallback() {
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

    @Override protected void onStop() {
        if (mouse != null) mouse.stop();
        super.onStop();
    }

    @Override public boolean dispatchKeyEvent(KeyEvent event) {
        int key = event.getKeyCode();
        if (AirMouseService.isRunning() && (key == KeyEvent.KEYCODE_VOLUME_UP || key == KeyEvent.KEYCODE_VOLUME_DOWN)) {
            if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0)
                AirMouseService.click(key == KeyEvent.KEYCODE_VOLUME_UP ? "left" : "right");
            return true;
        }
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
        super.cleanUpFlutterEngine(engine);
    }
}
