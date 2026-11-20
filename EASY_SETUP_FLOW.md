# Easy setup flow

Target Windows flow: install from a signed wizard, start the tray, open the welcome flow and scan an Android download QR that contains only the official download page. After installation, open Pair Device and scan a separate short-lived QR. Compare the code and approve from Windows. The saved entry should authenticate again on subsequent connections without another approval.

Current development flow: use the existing setup folder and the Windows launcher, then install the Android candidate and approve its QR. Temporary tunnel hostnames change on restart. This is a development dependency.

Installer acceptance includes fresh install, startup choice, version display, repair, upgrade retaining device approvals, clean uninstall, WebView2/runtime prerequisites, and a sanitized diagnostics export. Measure a self-contained Windows publish and choose the install scope before selecting its default. The consumer path should keep signing secrets and infrastructure settings with the publisher.
