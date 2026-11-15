# Competitor analysis

Product capabilities come from official documentation and project READMEs. Reliability observations come from support pages and individual reports. There are no comparative measurements yet. Store prices depend on region, so compare access models at this stage.

| Product | Setup and capability | Limits and evidence |
| --- | --- | --- |
| Unified Remote | Desktop server plus mobile app, Wi-Fi and supported Bluetooth, pointer, keyboard and many specialized remotes | Basic tier with one-time platform upgrade. Vendor documents stale addresses, discovery and firewall failures. |
| KDE Connect | Free, open-source companions, pairing, virtual touchpad, keyboard, media and file sharing | Documentation describes LAN and firewall requirements. User reports describe intermittent pointer stutter. |
| Remote Mouse | Desktop helper and phone app, pointer and keyboard, QR or manual IP, supported Bluetooth | Free download with in-app purchases. Its FAQ offers workarounds for network and firewall failures. |
| Remote Touchpad | Open-source controller that uses a phone browser and QR or URL | Scan and control already exists. Treat setup time as a head-to-head comparison. |
| Beckon | Open-source Android and desktop apps, QR pairing, encrypted Wi-Fi control, Bluetooth HID on supported Android devices | Closest privacy and pairing competitor. Test reliability and field compatibility directly. |

Five opportunities to validate:

1. Restore the existing session after Android backgrounding. Measure time to the first usable input after returning.
2. Release or avoid persistent pressed states across network interruption. Interrupt a drag or modifier sequence and inspect desktop state.
3. Explain whether a connection failed due to reachability, missing approval or a revoked session. Give a concrete next step for each.
4. Make an install-free Android controller work with one PC approval. Measure initial install-to-click time and include certificate trust setup.
5. Preserve composed and pasted text from Android keyboards. Test Hindi with Gboard, emoji and a browser search field alongside standard Windows text editors.
6. Keep the host lightweight. Compare idle RAM and CPU and record pointer responsiveness with the same workload.

Sources: [Unified Remote](https://unifiedremote.com/features), [Unified Remote troubleshooting](https://help.unifiedremote.com/article/8-troubleshoot-connection-problems), [KDE Connect](https://kdeconnect.kde.org/), [KDE Wiki](https://userbase.kde.org/KDEConnect), [KDE user report](https://discuss.kde.org/t/kde-connect-remote-input-is-very-laggy-and-choppy/18390), [Remote Mouse FAQ](https://remotemouse.net/faq), [Remote Mouse listing](https://play.google.com/store/apps/details?id=com.hungrybolo.remotemouseandroid), [Remote Touchpad](https://github.com/Unrud/remote-touchpad), [Beckon](https://github.com/omsingh02/beckon).
