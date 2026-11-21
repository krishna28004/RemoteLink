# Presentation Mode repair

## Scope

This repair uses the existing approved control connection. Presentation controls send `present` messages with an action and a unique request ID. Windows routes them through the shared authorization pipeline to Microsoft PowerPoint desktop automation. Laser aiming uses bounded normalized `laser-position` messages. A browser presentation, PDF viewer, or LibreOffice is not supported by this PowerPoint integration.

## Findings and changes

- Tests used the obsolete `presentation` message type while Flutter sends `present`. Updated regression fixtures to exercise the actual wire protocol.
- The device-store test project omitted the presentation source files required by its linked HTTPS input pipeline. Added the missing references and restored an injected input callback for isolated authorization tests.
- Windows performed a second PowerPoint status operation after each command. This could replace the original failure reason and add up to four seconds before the phone's six-second acknowledgement timeout. Replies now use the status from the command itself.
- Failed laser COM operations fell back to the same laser-on message shortcut for both on and off. Removed that fallback. A foreground PowerPoint slide show now receives an explicit Ctrl+L (on) or Ctrl+A (off) chord through the existing Windows input mechanism, with key release on partial delivery.
- The live COM integration run failed at Start with `Open a PowerPoint presentation first` even though its test had created a deck. Commands now prefer scoped native input when the correct PowerPoint window is foreground, so normal presentation control does not depend on COM finding an active document. COM remains available when the foreground native path is inapplicable. Native acknowledgement confirms input delivery; visible slide effects still require physical verification.
- Laser aiming now checks the default input desktop before moving the cursor, matching the control input safety boundary.
- Android presentation commands now deliver Windows rejection reasons to the presentation screen instead of reducing them to a generic connection message.
- Hosted GitHub CI now builds the interactive PowerPoint test instead of trying to run it without Office and an interactive desktop.

## Simple usage

1. Start RemoteLink on Windows and connect the saved PC in the phone app.
2. Open the presentation in Microsoft PowerPoint desktop on Windows.
3. In the phone menu, open Presentation Mode and tap Start slide show.
4. Use Previous and Next. Enable Laser pointer and drag on its aiming pad while the slide show is foreground on Windows.
5. Tap End slide show when finished.

Use the same approved connection as the touchpad. No second QR is required for Presentation Mode. Existing temporary tunnel address changes still affect reconnection; this repair does not create stable cloud hosting.

## Validation

- Companion and tray Release builds passed during repair.
- Protocol checks passed: 31 parser cases and five input mapping checks.
- Device-store checks passed outside the sandbox, including presentation duplicate rejection, ordered commands, laser coordinate bounds, DPAPI identity persistence, revocation, replay rejection, HTTPS authorization, and LAN TLS identity continuity.
- A sandboxed PowerPoint integration run failed during COM application startup with `CO_E_SERVER_EXEC_FAILURE`. An unrestricted retry created the deck but failed Start with `Open a PowerPoint presentation first`. This is an actual failed integration result.
- Flutter analyze passed with no issues; all 20 Flutter tests passed, including presentation acknowledgement and laser coordinate tests.
- The computer-use helper timed out on app discovery on two attempts and again after a kernel reset. Visible PowerPoint testing could not be completed by the agent even after the user opened a presentation.
- The final companion Release build including native PowerPoint controls passed with zero warnings and errors. Android APK packaging is tracked separately until completion. Physical Android control of slides and laser is NOT TESTED after this repair.
- The companion and tray were published successfully and copied to `setup/Windows`. Protocol checks passed again after the final native-control edits.
- Android ARM64 release APK compilation succeeded at 36.6 MB. The existing build script verifies secure-storage plugin registration before copying the APK to the setup folder. This is a development-signed validation build, not a production release.
- Secure-storage registration verification completed successfully; the new APK is at `setup/RemoteLink Android.apk`. Updated workflow YAML parsed successfully. Physical slide control remains pending because computer-use discovery could not connect to the desktop.

The installed APK and Windows companion must both contain this repair. Source changes alone do not update either installed application.
