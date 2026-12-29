package io.github.krishna28004.remotelink_android;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.AccessibilityServiceInfo;
import android.view.KeyEvent;
import android.view.accessibility.AccessibilityEvent;

// Opt-in hardware key filter. Never request window content or accessibility events.
public final class AirVolumeService extends AccessibilityService {
    private static AirVolumeService service;
    static boolean enabled() { return service != null; }
    static void update() {
        if (service == null) return;
        AccessibilityServiceInfo info = service.getServiceInfo();
        if (info == null) return;
        if (AirMouseService.isRunning()) info.flags |= AccessibilityServiceInfo.FLAG_REQUEST_FILTER_KEY_EVENTS;
        else info.flags &= ~AccessibilityServiceInfo.FLAG_REQUEST_FILTER_KEY_EVENTS;
        service.setServiceInfo(info);
    }
    @Override protected void onServiceConnected() { service = this; update(); }
    @Override protected boolean onKeyEvent(KeyEvent e) { return AirMouseService.volume(e); }
    @Override public void onAccessibilityEvent(AccessibilityEvent e) {}
    @Override public void onInterrupt() { AirMouseService.cancelVolume(); }
    @Override public void onDestroy() {
        if (service == this) { service = null; AirMouseService.cancelVolume(); }
        super.onDestroy();
    }
}
