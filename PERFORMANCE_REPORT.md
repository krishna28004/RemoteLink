# Product performance report

Engineering targets are a local connection typically within 2 seconds and a remote connection typically within 5 seconds on healthy networks. Acceptance requires repeated physical trials. Current route time limits are failure bounds. They do not imply target attainment.

Connection details now records saved-PC attempt duration, route-relative authentication and session-ready timings. Discovery time remains unavailable because automatic discovery is not implemented. First accepted Windows input, end-to-end pointer latency and handoff time still need measurements. In the next device run record at least ten trials per route and report median, p95, failures, path and network.

See [pointer measurements](POINTER_PERFORMANCE_REPORT.md) and [video measurements](REMOTELINK_VIDEO_PERFORMANCE_REPORT.md) for earlier evidence and its scope. Windows logs confirm actual VP8 transmission in one direct session. Physical FPS, CPU, RAM, mobile battery and first-frame timing remain open.
