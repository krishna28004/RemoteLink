# RemoteLink video performance report

The automated browser test used two real Chromium WebRTC peers on this Windows PC and a 320 by 180 generated test track at 12 fps. It observed VP8, a connected peer, 27 received packets and five decoded frames in the first statistics sample. The browser reported 13 rendered video callbacks by the end of the stop-and-resume run. Control remained open and delivered a message after stopping video. These measurements apply only to the test fixture.

The Windows product reports capture track creation, sender attachment and the first encoded video packets, including the codec when available. The Flutter diagnostics report ICE and SDP state, processed ICE candidates, track and renderer readiness, codec, received bytes and frames, decoded and dropped frames, estimated FPS and request-to-first-frame duration. This duration includes owner approval time. Statistics are sampled on the existing heartbeat while sharing is active. The codec selected by Windows and the actual Android phone is unknown.

Actual Windows capture frame rate, on-device frame timing, selected pair, sustained bitrate, CPU, memory and Android battery remain unmeasured. Collect them during the five-minute same-Wi-Fi run. Use two byte-counter samples to estimate bitrate over a known interval. Do not compare cumulative bytes from two different sessions.
