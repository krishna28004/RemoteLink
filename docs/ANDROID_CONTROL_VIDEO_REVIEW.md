# Android control screen review

The 70-second Android recording shows the desktop preview, touchpad, and buttons moving together during touch input. The connected screen put all those controls in a vertical ListView. A raw pointer listener receives movement but does not claim the Flutter drag gesture from its scrollable parent. The new control screen gives the touchpad a fixed space for the viewport. Its keyboard, sensitivity, and diagnostics live in separate sheets.

The recording also shows the button labels wrapping and the tunnel address taking two lines. The fixed control row gives each action the same width and keeps labels on one line. The PC card truncates long saved names. The dark surface palette, desktop panel, teal touchpad outline, and corner power button follow the control concept. The desktop panel displays video only when frames arrive.

In the diagnostics frame, Android reported WebSocket, 70 pointer samples, 37 frames sent and accepted, 33 coalesced, and zero dropped. Heartbeat RTT was 122.9 ms median, 146.8 ms P95, and 211.4 ms max. This sample measures heartbeat round trips. The video does not show the Windows cursor, so visible desktop latency cannot be measured from it.

Refresh starts a new authenticated session using the saved PC. It cancels any scheduled retry, closes the old session, and keeps the pairing record. It still needs a reachable endpoint. A restarted Quick Tunnel may advertise a new address, which the phone cannot discover from the old record.

The recorded WebSocket controller does not carry video. For Desktop View, start the existing Windows WebRTC pilot, pair from that pilot's QR if the saved PC lacks its signaling settings, then use Refresh to open the WebRTC connection if first pairing comes up on WebSocket. Tap Request live screen, approve on Windows, and select the monitor or window. Existing WebRTC capture ends when the session ends. The updated Windows receiver also reports stop or cancellation to Android. A physical Android session is needed to verify capture, mobile-data traversal, and stop behavior.
