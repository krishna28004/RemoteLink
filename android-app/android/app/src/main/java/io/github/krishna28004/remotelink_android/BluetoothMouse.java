package io.github.krishna28004.remotelink_android;

import android.Manifest;
import android.app.Activity;
import android.bluetooth.*;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import java.util.ArrayList;
import java.util.List;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

// Foreground-only Android HID Device. Windows receives standard mouse reports.
// Bluetooth bonds are independent of RemoteLink's network trust records.
final class BluetoothMouse {
    private static final int REQUEST_CONNECT = 5126;
    // Mouse, pointer, three buttons + padding, relative signed X/Y/wheel.
    private static final byte[] DESCRIPTOR = {
        5,1, 9,2, (byte)0xa1,1, 9,1, (byte)0xa1,0,
        5,9, 0x19,1, 0x29,3, 0x15,0, 0x25,1, 0x75,1, (byte)0x95,3, (byte)0x81,2,
        0x75,5, (byte)0x95,1, (byte)0x81,3,
        5,1, 9,0x30, 9,0x31, 9,0x38, 0x15,(byte)0x81, 0x25,127,
        0x75,8, (byte)0x95,3, (byte)0x81,6, (byte)0xc0, (byte)0xc0
    };
    private final Activity activity;
    private final MethodChannel channel;
    private final BluetoothAdapter adapter;
    private final List<BluetoothDevice> computers = new ArrayList<>();
    private final Handler timer = new Handler(Looper.getMainLooper());
    private MethodChannel.Result permission;
    private boolean pairing;
    private Session current;

    BluetoothMouse(Activity activity, MethodChannel channel) {
        this.activity = activity;
        this.channel = channel;
        BluetoothManager manager = activity.getSystemService(BluetoothManager.class);
        adapter = manager == null ? null : manager.getAdapter();
        channel.setMethodCallHandler(this::handle);
    }

    private boolean allowed() {
        return Build.VERSION.SDK_INT < 31 || activity.checkSelfPermission(
            Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED;
    }

    void onPermission(int code) {
        if (code != REQUEST_CONNECT || permission == null) return;
        MethodChannel.Result result = permission;
        permission = null;
        if (!allowed()) result.error("permission", null, null);
        else if (pairing) prepare(result);
        else list(result);
    }

    private void prepare(MethodChannel.Result result) {
        if (Build.VERSION.SDK_INT >= 31 && activity.checkSelfPermission(
                Manifest.permission.BLUETOOTH_ADVERTISE) != PackageManager.PERMISSION_GRANTED) {
            result.error("permission", null, null);
            return;
        }
        try {
            if (current != null) current.close("closed");
            current = new Session(null, result);
            current.start();
        } catch (RuntimeException e) {
            if (current != null) current.close("unsupported");
            else result.error("unsupported", null, null);
        }
    }

    private void list(MethodChannel.Result result) {
        try {
            computers.clear();
            if (!adapter.isEnabled()) { result.error("disabled", null, null); return; }
            List<String> names = new ArrayList<>();
            for (BluetoothDevice device : adapter.getBondedDevices()) {
                BluetoothClass kind = device.getBluetoothClass();
                if (kind != null && kind.getMajorDeviceClass() != BluetoothClass.Device.Major.COMPUTER
                    && kind.getMajorDeviceClass() != BluetoothClass.Device.Major.UNCATEGORIZED) continue;
                computers.add(device);
                String name = device.getName();
                names.add(name == null ? "Paired device" : name);
            }
            result.success(names);
        } catch (RuntimeException e) { result.error("unavailable", null, null); }
    }

    private void handle(MethodCall call, MethodChannel.Result result) {
        try {
            if (call.method.equals("stop")) { stop(); result.success(null); return; }
            if (adapter == null) { result.error("unsupported", null, null); return; }
            switch (call.method) {
                case "settings":
                    activity.startActivity(new Intent(Settings.ACTION_BLUETOOTH_SETTINGS));
                    result.success(null);
                    return;
                case "pair":
                    if (permission != null) { result.error("busy", null, null); return; }
                    pairing = true;
                    if (Build.VERSION.SDK_INT >= 31 && (!allowed() || activity.checkSelfPermission(
                            Manifest.permission.BLUETOOTH_ADVERTISE) != PackageManager.PERMISSION_GRANTED)) {
                        permission = result;
                        activity.requestPermissions(new String[]{Manifest.permission.BLUETOOTH_CONNECT,
                            Manifest.permission.BLUETOOTH_ADVERTISE}, REQUEST_CONNECT);
                    } else prepare(result);
                    return;
                case "list":
                    if (permission != null || (current != null && current.host != null)) { result.error("busy", null, null); return; }
                    pairing = false;
                    if (allowed()) list(result);
                    else {
                        permission = result;
                        activity.requestPermissions(new String[]{Manifest.permission.BLUETOOTH_CONNECT}, REQUEST_CONNECT);
                    }
                    return;
                case "connect":
                    int index = (Integer) call.arguments;
                    if ((current != null && (current.host != null || current.pending != null)) || index < 0 || index >= computers.size()
                        || computers.get(index).getBondState() != BluetoothDevice.BOND_BONDED) {
                        result.error("refresh", null, null);
                        return;
                    }
                    if (current != null) {
                        current.host = computers.get(index);
                        current.pending = result;
                        timer.postDelayed(current.timeout, 18000);
                        current.onAppStatusChanged(null, true);
                        return;
                    }
                    current = new Session(computers.get(index), result);
                    current.start();
                    return;
                case "report":
                    byte[] report = (byte[]) call.arguments;
                    if (current == null || current.host == null || current.pending != null || report.length != 4 ||
                        !current.hid.sendReport(current.host, 0, report)) {
                        result.error("disconnected", null, null);
                        return;
                    }
                    result.success(null);
                    return;
                default: result.notImplemented();
            }
        } catch (RuntimeException unavailable) {
            if (permission == result) permission = null;
            if (current != null && current.pending == result) current.close("unavailable");
            else result.error("unavailable", null, null);
        }
    }

    void stop() {
        if (current != null) current.close("closed");
        computers.clear();
    }

    void dispose() {
        stop();
        if (permission != null) permission.error("closed", null, null);
        permission = null;
        channel.setMethodCallHandler(null);
    }

    private final class Session extends BluetoothHidDevice.Callback implements BluetoothProfile.ServiceListener {
        BluetoothDevice host;
        MethodChannel.Result pending;
        BluetoothHidDevice hid;
        boolean registering;
        final Runnable timeout = () -> close("timeout");

        Session(BluetoothDevice host, MethodChannel.Result pending) {
            this.host = host;
            this.pending = pending;
        }

        void start() {
            timer.postDelayed(timeout, 18000);
            if (!adapter.getProfileProxy(activity, this, BluetoothProfile.HID_DEVICE)) close("unsupported");
        }

        @Override public void onServiceConnected(int profile, BluetoothProfile proxy) {
            if (current != this) { adapter.closeProfileProxy(profile, proxy); return; }
            hid = (BluetoothHidDevice) proxy;
            try {
                BluetoothHidDeviceAppSdpSettings sdp = new BluetoothHidDeviceAppSdpSettings(
                    "RemoteLink", "Touchpad", "RemoteLink", BluetoothHidDevice.SUBCLASS1_MOUSE, DESCRIPTOR);
                registering = hid.registerApp(sdp, null, null, activity.getMainExecutor(), this);
                if (!registering) close("unsupported");
            } catch (RuntimeException e) { close("unsupported"); }
        }

        @Override public void onServiceDisconnected(int profile) { close("disconnected"); }

        @Override public void onAppStatusChanged(BluetoothDevice plugged, boolean registered) {
            if (current != this) return;
            if (!registered) { close("unavailable"); return; }
            try {
                if (host == null) {
                    if (pending == null) return;
                    activity.startActivity(new Intent(BluetoothAdapter.ACTION_REQUEST_DISCOVERABLE)
                        .putExtra(BluetoothAdapter.EXTRA_DISCOVERABLE_DURATION, 120));
                    timer.removeCallbacks(timeout);
                    pending.success(null);
                    pending = null;
                    return;
                }
                int state = hid.getConnectionState(host);
                if (state == BluetoothProfile.STATE_CONNECTED) onConnectionStateChanged(host, state);
                else if (state != BluetoothProfile.STATE_CONNECTING && !hid.connect(host)) close("host-refused");
            } catch (RuntimeException e) { close("unavailable"); }
        }

        @Override public void onConnectionStateChanged(BluetoothDevice device, int state) {
            if (current != this) return;
            if (host == null) return; // Wait for explicit selection before sending any input.
            if (!host.equals(device)) {
                if (state == BluetoothProfile.STATE_CONNECTED) {
                    try { hid.disconnect(device); } catch (RuntimeException e) { close("unavailable"); }
                }
                return;
            }
            if (state == BluetoothProfile.STATE_CONNECTED && pending != null) {
                timer.removeCallbacks(timeout);
                pending.success(null);
                pending = null;
            } else if (state == BluetoothProfile.STATE_DISCONNECTED) close("disconnected");
        }

        void close(String reason) {
            if (current != this) return;
            current = null;
            timer.removeCallbacks(timeout);
            if (hid != null) {
                if (pending == null && host != null) {
                    try { hid.sendReport(host, 0, new byte[4]); } catch (RuntimeException ignored) {}
                }
                if (registering) {
                    try { hid.unregisterApp(); } catch (RuntimeException ignored) {}
                }
                try { adapter.closeProfileProxy(BluetoothProfile.HID_DEVICE, hid); } catch (RuntimeException ignored) {}
            }
            if (pending != null) pending.error(reason, null, null);
            else channel.invokeMethod("disconnected", null);
        }
    }
}
