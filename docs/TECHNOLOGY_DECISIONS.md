# Technology decisions

Qualitative design estimates for one touchpad screen and one Windows companion. Ratings compare implementation fit and need benchmarking.

| Choice | Performance | Complexity | Memory | Compatibility | Security | Maintenance | Growth |
| --- | --- | --- | --- | --- | --- | --- | --- |
| DOM + TypeScript | Direct event handling | Low | Small baseline | Android browsers | Browser TLS | Few dependencies | Good for controller |
| React + TypeScript PWA | Good with refs | Medium | Runtime overhead | HTTPS for install | Browser TLS | Strong component tooling | Good for many views |
| Flutter Web | Benchmark startup and input | Medium | Rendering runtime | Browser plus SDK | Browser TLS | Dart build step | Strong if native app follows |
| .NET/Kestrel | Async sockets | Low | Runtime baseline | Supported Windows editions | Built-in TLS and hosting | Managed code and Win32 interop | Good for additional features |
| Rust Windows host | Small native footprint likely | Higher | Low baseline | Requires Windows packaging work | Mature TLS libraries | More platform integration work | Viable if profiling justifies |
| WSS | Persistent ordered frames | Low | One socket per session | Broad browser support | TLS plus authentication | Standard stack | Fits duplex sessions |
| HTTPS per input | Connection reuse but request overhead | Low initially | More per-event processing | Broad | TLS plus authentication | Good for pairing | Poor fit for dense input |
| UDP / WebRTC | Can avoid ordered delivery stalls | High | Depends on stack | Raw UDP unavailable in browsers | More pairing/transport work | More failure modes | Revisit only after measurements |

Select a plain DOM controller, a C# ASP.NET Core host, HTTPS for pairing and WSS for control. Start with TypeScript when the mobile implementation needs shared types. Ship frontend assets with the host. Start with one session and JSON, coalesce pointer deltas before sending, and profile before adopting binary data. Use .NET 10 LTS for the foundation and record the actual Windows smoke-test result separately from Microsoft's support policy. Final production support follows supported Windows editions. [Windows .NET support](https://learn.microsoft.com/en-us/dotnet/core/install/windows)
