# Next Development Plan

This plan continues the validation milestone without adding unrelated features.

## 1. Complete physical LAN acceptance (blocked on Android handset)

- Install the `0.2.0+2` ARM64 APK over the previous local build without clearing app data.
- Scan the current Windows tray QR, approve once, confirm **My PCs**, then force-stop/reopen and reconnect.
- Verify pointer, left/right/repeated clicks, click while moving, two-finger vertical scroll, text, Enter/Backspace/Escape/Tab, arrows, navigation, and F1–F12.
- Ctrl/Alt/Shift are currently unsupported in the protocol and UI; assess and design their safe press/release semantics as a separate input change after this validation gate.
- Revoke from Windows and confirm the active connection ends and the phone cannot obtain another session.
- Capture the Android status and Windows Connection Details on failure; redact invitation QR and tokens.

## 2. Fix only reproduced integration defects

- Preserve the existing certificate validation, device authorization, and input pipeline.
- Add no certificate bypass or alternate authorization path.
- After a fix, rerun Flutter analysis/tests, Windows input/device tests, pairing/registry integration, and repeat the affected physical-phone case.

## 3. Measure native pointer behavior

- Add bounded, privacy-safe metrics only after pairing succeeds: active transport, touch samples, sent/received/coalesced/dropped motion, queue, connection drops, round-trip and server-processing distributions.
- Run at least 60 seconds of movement; separate transport/server timing from actual visual pointer latency.
- Compare to the user’s historical PWA baseline under the same LAN conditions.

## 4. Exercise local recovery/security cases

- Force-stop/reopen the Android app, restart the Windows companion, interrupt Wi-Fi, and test Windows sleep/wake.
- Test invalid credentials, expired session, replay, and revocation during an active session on a real device.
- Keep automated results separate from physical results.

## 5. Proceed to remote connectivity only after local acceptance

- Connect the Flutter app to the existing authenticated presence/signaling APIs and existing WebRTC protocol; do not create a second backend.
- Validate Android WebRTC DataChannel into the existing authorized Windows input receiver.
- Deploy no public service until separately approved. Current public signaling, production HTTPS, and reachable TURN are unavailable, so different-network/mobile-data acceptance remains blocked by infrastructure.

## 6. Cross-network connection from Wi-Fi and mobile data

- After local Flutter acceptance, connect the existing Android app and Windows companion to the existing authenticated signaling/presence design.
- Use WebRTC direct connectivity with the configured TURN fallback, fresh session credentials, and authenticated outbound PC presence.
- Add network-change handling and ICE restart/reconnect. A phone changing networks can briefly disconnect while its path is renegotiated; “stay connected” should mean automatic recovery, not a promise of zero interruption or zero latency.
- Use the prepared temporary Cloudflare Quick Tunnel for the next cross-network pilot. A permanent signaling/presence and TURN deployment still needs a selected provider and explicit approval.
- Complete physical tests with the phone on mobile data and the PC on Wi-Fi, then test forced TURN separately. No public signaling or reachable TURN is currently deployed.

## 7. Sleep, wake, and locked-screen behavior

- Add a small **Sleep PC** action at a corner of the connected controller, behind a confirmation step. The Windows companion should accept only a narrowly defined, authenticated sleep action; do not add shell or arbitrary command execution. Close the active input lease before sleeping.
- Wake must be a separate Wake-on-LAN path. A sleeping PC cannot receive an app command through its stopped companion. Wake requires a supported NIC/system state and a device on the PC’s LAN (router WOL or an always-on trusted LAN relay); this is a network/hardware requirement, not something TURN alone supplies. Verify the laptop BIOS, adapter, and Wi-Fi/Ethernet support first. Microsoft notes WoL depends on both NIC and system power-management support and varies by sleep state.
- Do not store or transmit the Windows account password in RemoteLink or inject it into the logon screen. The existing Windows input path rejects non-default input desktops; Windows protects the logon/secure desktop from ordinary application input. After wake, require a supported Windows sign-in method, or separately evaluate a properly secured Remote Desktop workflow.
- Test sleep/wake only after local control and remote session recovery pass; a successful sleep action intentionally ends the control connection until the PC wakes and reconnects.

## 8. Productize after validated operation

- Replace the developer-path VBS package with a portable signed Windows installer.
- Establish stable Android release signing and an update path.
- Measure Android/Windows CPU, RAM, startup, and battery under a controlled session before claiming lightweight operation.

## Current gate

The user has physically verified the prior Flutter same-Wi-Fi pairing and control path. The new remote WebRTC client passed Flutter analysis, 7 Flutter tests, and an ARM64 release build. Windows tray, companion, and signaling builds passed; registry, DPAPI/device-store, input-protocol, and loopback pairing/WebSocket regressions also passed. The source-current APK and developer tray package are preserved under `artifacts/`.

The next gate is manual infrastructure setup: provide a reachable HTTPS signaling origin and coturn relay (deployment remains unapproved), configure that origin in the normal Windows tray, create a fresh QR, and test on the Android phone. Then verify actual Windows pointer input and candidate type on mobile data, followed by forced TURN. No physical remote connection has been established or claimed.
