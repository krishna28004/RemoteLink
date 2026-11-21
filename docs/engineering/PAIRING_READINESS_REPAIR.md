# Pairing readiness repair

## Observed failure

The user received the tray's generic companion-not-ready refusal on Pair Device. During diagnosis, the actual managed HTTPS endpoint passed strict certificate-name and CA validation, and process inspection identified its companion child under the running setup tray. A certificate failure alone therefore did not explain this report.

`TrayContext.PairDevice` rejected requests whenever its cached `url` was null. That value depended on a one-time `Controller:` startup message; there was no readiness replay command or queued pairing action. Clicking before readiness always failed instead of completing once ready. Existing logs did not establish why the original click occurred without a cached address, so the precise historical timing is not claimed as reproduced.

## Changes

- Queue Pair Device during startup and display a preparation window. Request readiness from the actual owned companion; automatically request the QR after it responds.
- Add a `status` console command that reports the controller only after the companion command loop has started with the server.
- Bound startup and pairing waits, support cancellation, and ignore pairing responses after cancellation/timeout.
- Tag child output with a host generation so messages left over from a prior process cannot alter the current URL/state.
- Enable tray-owned companion shutdown when its standard-input pipe closes. Standalone companion behavior remains opt-in through configuration. This prevents an abandoned tray child from continuing to hold the port after its owner exits.
- Add a local `--pair` tray startup path for exercising the startup race with the real UI.

## Validation

- Companion/tray Release builds and publish succeeded.
- Real managed HTTPS, IP-name and persisted-CA validation passed.
- Actual child stdin/stdout tests passed: initial readiness, replayed readiness, secure certificate-pinned invitation, and clean shutdown when the control pipe closed. No invitation or private key values were printed.
- The setup package was built in an isolated checkout of `04e7c24` plus this repair, excluding unrelated concurrent WebRTC edits. The isolated command-pipe regression passed.
- The replaced setup executable was launched with pairing requested immediately. Windows process metadata reported its actual main window as `Pair Device`, confirming the real dialog was created. The computer-use inventory did not expose that window, so screenshot-based QR layout/scannability was not independently inspected.
- Physical Android scanning/approval is not verified by this desktop smoke test.

No TLS validation, device authentication, input lease, trusted-device data, or Windows approval requirement was removed. Unrelated working-tree edits were preserved.
