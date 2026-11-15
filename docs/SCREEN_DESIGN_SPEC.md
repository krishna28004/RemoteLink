# Screen design specification

| Surface | Content and primary action | States |
| --- | --- | --- |
| Welcome | Open the companion on Windows and scan its QR. Use a manual address if needed. | New, saved reachable address, unreachable |
| Device entry | Display target host and invitation status. | Valid, expired, certificate failure, unavailable |
| Pairing | Show pending approval and a cancel action. | Pending, approved, denied, timeout |
| Controller | Top connected bar, large pad, left/right controls and keyboard toggle. | Ready, reconnecting, locked, revoked |
| Keyboard | Native text field, send action, Esc/Tab/Enter/Backspace and a shortcuts drawer. | Editing, IME composing, sent, connection lost |
| Settings | Sensitivity, current PC address, forget and disconnect. | Connected, offline |
| Diagnostics | App/protocol version, last connection result and copyable redacted details. | Available, offline |
| Windows companion | Pair action, QR/address, pending request, approve/deny, connection, revoke and startup preference. | Closed pairing window, awaiting, connected, LAN setup error |

The bottom buttons stay accessible in landscape. Use the viewport resize to keep the keyboard panel visible. A reconnect banner reserves space without moving the touch surface mid-gesture. Review the shipped UI on a physical phone when Phase Five implements it.
