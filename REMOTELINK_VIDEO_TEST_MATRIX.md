# RemoteLink video test matrix

| Scenario | Result | Evidence or remaining dependency |
| --- | --- | --- |
| Windows desktop picker and real capture | Not tested | Windows owner must choose a display in an approved interactive session. |
| Browser video sender and receiver | Passed, automated | Real local ICE, DTLS, RTP, VP8 and browser frame callbacks using generated test media. |
| Video stop and restart on same peer | Passed, automated | No new track event. Control message delivered after detach and frames resumed after reattach. |
| Flutter physical track, decode and texture | Not tested | ADB listed no connected Android device. |
| Same Wi-Fi, five minutes, desktop and all input | Not tested | Requires phone and active Windows desktop. Confirm motion, clicks, scroll and keyboard during capture. |
| Phone background and foreground | Not tested | Requires physical Android. |
| Network interruption and fresh peer | Not tested | Requires physical phone and controlled interruption. |
| Change resolution or monitor | Not tested | Requires owner-selected Windows capture. Confirm current display changes and switch monitors with a new share. |
| Windows lock, sleep, wake, revocation | Not tested | Requires active physical session. Verify capture and input end, then sign in and reconnect. |
| CPU, RAM and battery | Not measured | Requires sustained physical capture. |
| Mobile data and TURN video | Not tested | Separate milestone. No deployed TURN relay verified for this pilot. |

Run the isolated media test with node tests/WebRtcMediaChecks.mjs on Windows with Edge and Node 24. Use the setup folder for the physical test. Install the updated APK as an update, launch Start RemoteLink.cmd, use the saved PC if the service addresses are unchanged or scan the current pilot QR if they changed, and request the live screen. On Windows, click Share this PC screen and select the desktop. Keep both devices on the same Wi-Fi for this first test.

The Windows tray and signaling release builds passed with zero warnings or errors. Flutter analysis passed and all ten Flutter tests passed. The Windows protocol suite passed 22 input cases and five mapping checks. The authenticated WebSocket loopback regression failed on the old server and passed on the corrected one. To repeat it, build the signaling service in Release, then run node tests/WebRtcSignalingChecks.mjs with local port 5098 free.
The ARM64 Android release build passed. The build script verified secure-storage plugin registration in the APK and copied it to the setup folder.
