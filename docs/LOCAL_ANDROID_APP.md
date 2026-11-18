# Local Android app and remembered pairing

The first local milestone uses an installable Android home-screen app served by the Windows companion. It needs **trusted HTTPS on the same Wi-Fi** so Android can keep a non-exportable device key. The earlier temporary HTTP test proves the controls but does not save trusted phone identity. This is a PWA, not a native APK.

## One-time setup

1. Exit any older RemoteLink tray and stop the PowerShell LAN test with Ctrl+C. Open `artifacts/tray-local-pwa/Open RemoteLink.vbs` on Windows.
2. Use the existing LAN certificate in `Documents/RemoteLink-LAN-Test`. Enter its password once if requested. Its public CA must be installed and trusted on Android. Keep the `.pfx` private on the PC.
3. Put Android and Windows on the same Wi-Fi. Open `https://PC_WIFI_IP:5078/health` on Android. Continue only if it says `ready` **without a certificate warning**. If the PC's Wi-Fi IP changed, the old certificate will not match; regenerate the test certificate for the current IP before pairing.
4. Right-click the RemoteLink tray icon and choose **Pair Device**. Open its link once on Android. Compare the code and approve on Windows. The Android page should show **Connected** without “This phone was not saved”.
5. On the Android page, tap **Install RemoteLink** when offered, or use Chrome's menu **Install app / Add to Home screen**. Close the browser, then open the RemoteLink icon. It should authenticate with its saved P-256 key and reconnect without another pairing link or PC approval.

The Windows tray must stay running and the PC must be awake. The same HTTPS origin is required for the phone's saved browser key. In the Windows tray, **Approved Devices** lists locally approved phones and can revoke one. Revocation must prevent the saved phone from reconnecting.

## Verification still needed on the actual phone

Confirm: initial pairing, home-screen installation, close/reopen without a link, pointer/click/scroll/keyboard input, pause/resume, and revocation. The code and package build are not a substitute for this phone test. The LAN controller cannot connect over mobile data by itself; use the temporary [Cloudflare Quick Tunnel pilot](CLOUDFLARE_QUICK_TUNNEL_PILOT.md) for a cross-network experiment. It does not provide TURN or a stable cloud service. A native Android APK remains future work and does not block this local test.
