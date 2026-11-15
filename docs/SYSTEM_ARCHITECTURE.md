# System architecture

The interactive Windows companion owns the local HTTPS endpoint, a same-origin controller, pairing and the single active control session. Browser input travels over an authenticated WebSocket. An allowlisted parser and session gate hand validated events to a Windows input adapter. The companion starts under the current user and does not impersonate or elevate.

Manual URL and QR carry the same stable address. Discover candidate host addresses on Windows and show the selected interface. Bind explicitly to the intended private interface. mDNS aliases are an optional compatibility experiment. A changed or unreachable address needs rediscovery.

Provision trust before opening a LAN control endpoint. For beta use a user-provided trusted certificate and matching hostname. Assess trust setup time and Android support before public distribution. The first host foundation listens only on loopback and exposes health, with input wiring added in Phase Four.
