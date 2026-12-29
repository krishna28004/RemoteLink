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
    private static final int VISIBILITY = 5127;
    private Session visibility;
    private final android.content.SharedPreferences preferences;

    private boolean preferred(BluetoothDevice device) {
        return device.getAddress().equals(preferences.getString("offlinePc", null));
    }

    // Never choose by display name or list order, and never try an unbonded device.
    private boolean available() {
        if (!allowed() || !adapter.isEnabled() || !preferences.contains("offlinePc")) return false;
        for (BluetoothDevice device : adapter.getBondedDevices()) {
            if (preferred(device)) return true;
        }
        preferences.edit().remove("offlinePc").apply();
        return false;
    }

    void background() {
        if (visibility == null && permission == null) stop();
    }

    void visibilityResult(int request, int result) {
        if (request != VISIBILITY) return;
        Session owner = visibility;
        visibility = null;
        if (owner == null || owner != current || owner.pending == null) return;
        if (result <= 0) { owner.close("visibility-denied"); return; }
        timer.removeCallbacks(owner.timeout);
        owner.pending.success(null);
        owner.pending = null;
    }
    private Session current;

    BluetoothMouse(Activity activity, MethodChannel channel) {
        this.activity = activity;
        preferences = activity.getSharedPreferences("bluetooth_mouse", Activity.MODE_PRIVATE);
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
            // While discovery is visible keep already rendered row indices stable.
            if (current == null) computers.clear();
            if (!adapter.isEnabled()) { result.error("disabled", null, null); return; }
            List<String> names = new ArrayList<>();
            for (BluetoothDevice device : adapter.getBondedDevices()) {
                BluetoothClass kind = device.getBluetoothClass();
                if (kind != null && kind.getMajorDeviceClass() != BluetoothClass.Device.Major.COMPUTER
                    && kind.getMajorDeviceClass() != BluetoothClass.Device.Major.UNCATEGORIZED) continue;
                if (!computers.contains(device)) computers.add(device);
            }
            for (BluetoothDevice device : computers) {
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
                case "available":
                    result.success(available());
                    return;
                case "preferred":
                    result.success(current != null && current.pending == null && current.host != null && preferred(current.host));
                    return;
                case "remember":
                    if (current == null || current.pending != null || current.host == null ||
                        current.host.getBondState() != BluetoothDevice.BOND_BONDED) {
                        result.error("disconnected", null, null);
                        return;
                    }
                    if (Boolean.TRUE.equals(call.arguments)) {
                        preferences.edit().putString("offlinePc", current.host.getAddress()).apply();
                    } else if (preferred(current.host)) {
                        preferences.edit().remove("offlinePc").apply();
                    }
                    result.success(null);
                    return;
                case "connectSaved":
                    if (current != null || permission != null || !available()) {
                        result.error("refresh", null, null);
                        return;
                    }
                    for (BluetoothDevice device : adapter.getBondedDevices()) {
                        if (!preferred(device)) continue;
                        current = new Session(device, result);
                        current.start();
                        return;
                    }
                    result.error("refresh", null, null);
                    return;
                case "permissions":
                    activity.startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        android.net.Uri.parse("package:" + activity.getPackageName())));
                    result.success(null);
                    return;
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
                        current.connectSelected();
                        return;
                    }
                    current = new Session(computers.get(index), result);
                    current.start();
                    return;
                case "retryHost":
                    if (current == null || !current.waitingForWindows) {
                        result.error("closed", null, null);
                        return;
                    }
                    current.connectSelected();
                    result.success(null);
                    return;
                case "report":
                    byte[] report = (byte[]) call.arguments;
                    if (current == null || current.host == null || current.pending != null || report.length != 4 ||
                        current.host.getBondState() != BluetoothDevice.BOND_BONDED ||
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
        if (permission != null) permission.error("closed", null, null);
        permission = null;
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
        boolean waitingForWindows;
        final Runnable suggestSetup = this::waitForWindows;

        // A previous phone bond can predate HID registration. Keep the SDP
        // record alive while Windows installs its mouse driver. No input yet.
        void waitForWindows() {
            if (current != this || pending == null || host == null || waitingForWindows) return;
            waitingForWindows = true;
            timer.removeCallbacks(timeout);
            timer.postDelayed(timeout, 120000);
            channel.invokeMethod("windowsSetup", null);
        }

        void connectSelected() {
            if (current != this || host == null || pending == null || hid == null) return;
            try {
                if (host.getBondState() != BluetoothDevice.BOND_BONDED) { close("refresh"); return; }
                int state = hid.getConnectionState(host);
                if (state == BluetoothProfile.STATE_CONNECTED) onConnectionStateChanged(host, state);
                else if (state != BluetoothProfile.STATE_CONNECTING && !hid.connect(host)) waitForWindows();
                if (pending != null && !waitingForWindows) timer.postDelayed(suggestSetup, 6000);
            } catch (SecurityException e) { close("permission"); }
            catch (RuntimeException e) { close("unavailable"); }
        }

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
                    if (pending == null || visibility != null) return;
                    visibility = this;
                    timer.removeCallbacks(timeout);
                    timer.postDelayed(timeout, 60000);
                    activity.startActivityForResult(new Intent(BluetoothAdapter.ACTION_REQUEST_DISCOVERABLE)
                        .putExtra(BluetoothAdapter.EXTRA_DISCOVERABLE_DURATION, 120), VISIBILITY);
                    return;
                }
                connectSelected();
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
                String name;
                try {
                    if (device.getBondState() != BluetoothDevice.BOND_BONDED) { close("refresh"); return; }
                    name = device.getName();
                } catch (SecurityException denied) { close("permission"); return; }
                timer.removeCallbacks(timeout);
                timer.removeCallbacks(suggestSetup);
                waitingForWindows = false;
                pending.success(name == null ? "Paired PC" : name);
                pending = null;
            } else if (state == BluetoothProfile.STATE_DISCONNECTED) {
                if (pending != null) waitForWindows();
                else close("disconnected");
            }
        }

        void close(String reason) {
            if (current != this) return;
            current = null;
            if (visibility == this) visibility = null;
            timer.removeCallbacks(suggestSetup);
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
