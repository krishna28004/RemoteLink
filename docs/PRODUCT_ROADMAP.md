# Roadmap

| Phase | Deliverable | Exit evidence |
| --- | --- | --- |
| 0 | Strategy, comparison, feasibility, stack and scope | Decisions and trade-offs recorded |
| 1 | Architecture, protocol, threat model and component boundaries | Internet relay and pairing constraints documented |
| 2 | Mobile and desktop screen specification | Connection and offline states designed |
| 3 | Repository, tooling and local companion foundation | Build plus local smoke check |
| 4 | Windows input, pairing and LAN browser controller | Real phone control on a local test connection |
| 5 | Hosted relay and outbound Windows connection | PC and phone connect from separate networks |
| 6 | Remote pairing, device identity and revocation | Approved phone can control only its paired PC |
| 7 | Reconnection, latency, diagnostics and security review | Mobile-data and network-change trials pass |
| 8 | Encryption and file-access design | Relay cannot read sensitive payloads before file transfer ships |
| 9 | Installer, release notes and documentation | Clean-machine remote install and manual sign-off |

The first remote milestone proves phone-on-mobile-data to PC-on-Wi-Fi control. LAN certificate work is a development experiment, not the product onboarding path. Record latency, bandwidth, relay cost and availability before choosing a production host.