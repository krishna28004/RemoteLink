# Product security model

The PC owner authorizes initial pairing. The short-lived QR conveys a temporary entitlement and public identity details. Windows protects its identity using DPAPI. Android persists device credentials in secure storage. Each connection uses a fresh signed challenge and a newly issued session. Input remains constrained to the defined command parser. Optional capture requires a local owner action and ends when the session closes.

The signaling browser origin is explicitly configured and the WebView2 origin is accepted only in desktop mode. Native clients can omit Origin and must still present a valid one-use ticket. The service does not infer trusted origins from Host or forwarded headers. Local HTTPS uses the saved certificate where available. Logs omit credentials, text, SDP and screen content.

Production must validate proxy trust, apply ingress and TURN resource limits, secure device registry backups, document revocation propagation and session lifetime, and keep the Windows input listener private. No desktop unlock or password collection belongs in the product.
