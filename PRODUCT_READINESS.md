# Product readiness and milestone gates

[Current readiness and evidence](CURRENT_PRODUCT_READINESS.md) is the baseline. An implementation or build result only advances the relevant automated gate.

| Phase | Gate | Current position |
| --- | --- | --- |
| 0. Audit | Inventory current versions, runtime evidence, regressions and blockers | Baseline documented. |
| 1. Reliable connection | Same saved pairing controls an awake PC on LAN and mobile data, with recovery and measured timing | First route and retry changes implemented. Physical test and stable endpoints pending. |
| 2. Installation | Fresh user installs, updates, uninstalls and pairs without commands | Installer and first-run design pending. |
| 3. Presentation | Physical Android controls a real PowerPoint slide show, including safe laser cleanup | Protocol and test plan drafted. |
| 4. Screen View | Owner approves and phone renders desktop frames for five minutes | Windows capture and sender observed. Android gate pending. |
| 5. Deployment | Stable HTTPS/WSS and TURN in controlled beta, with rollback and forced-relay validation | Private loopback staging script available. Hosting and TURN still pending. |
| 6. Release | Signed reproducible packages and clean install/upgrade acceptance | Pending. |

The control-only release can proceed when its own connection and installation gates pass. Keep Screen View separately labeled until it passes its playback gate.

The Phase 1 code change is local and reviewable. Next physical test: use one phone approval, choose that saved PC on the same Wi-Fi, disconnect, select cellular, and reconnect from the same entry. Keep the service address stable throughout that test. For the subsequent restart case, reuse the same configured service origin. A Quick Tunnel address change prevents evaluation of restart without rescanning.
