# Roadmap

| Phase | Deliverable | Exit evidence |
| --- | --- | --- |
| 0 | Strategy, comparison, feasibility, stack and scope | Decisions and trade-offs recorded |
| 1 | Architecture, protocol, threat model and component boundaries | Pairing and transport constraints documented |
| 2 | Mobile and desktop screen/interaction specification | States and real-device design checks listed |
| 3 | Repository, tooling, basic host and CI foundation | Build plus local smoke check |
| 4 | Windows companion, explicit pairing, session validation and Windows input | Positive/negative integration checks and PC input trial |
| 5 | Browser controller and QR entry | Real phone movement, click, scroll and keyboard trial |
| 6 | Heartbeats, reconnection and failure diagnosis | Network and power-state matrix |
| 7 | Security and resource review | Documented abuse review and measured latency, CPU, RAM |
| 8 | Cross-device qualification | Hardware, keyboard and browser coverage |
| 9 | Installer, release notes and documentation | Clean-machine install and manual sign-off |

Order the first real-device experiment around trust, install-to-first-click time, and reconnect. Upgrade or change the mobile transport before broader UI investment if that experiment fails. Record estimates as targets until measured.
