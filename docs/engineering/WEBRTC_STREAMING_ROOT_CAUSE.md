# WebRTC streaming investigation

## Current implementation

Windows uses WebView2 `getDisplayMedia` in `windows-tray/RemoteWeb/receiver.mjs`, requiring a local Share action and system picker. Flutter offers a recvonly video transceiver before its initial offer. Windows answers with a sendonly slot and replaces its sender track after consent. Capture stop replaces the sender track with null; it does not close authorized input. This stable transceiver architecture was already present at this baseline.

Flutter initializes its renderer before negotiation, retains early video tracks, creates a stream for streamless tracks, and attaches only after authenticated Windows capture approval. Existing reliable-channel proof is independent of the optional motion channel. Prior race repairs must not be described as missing.

## Confirmed defects addressed here

1. Remote signaling onError reported a control failure even when the authenticated reliable DataChannel remained usable. Main interpreted this as disconnection and replaced healthy control. Signaling errors now leave healthy control/media intact; initialization failures still fail connection establishment.
2. `_sampleVideo` could label the view Live using cumulative framesReceived or framesDecoded counters from previous capture cycles. Receiving packets is not proof that Flutter displayed a new frame. Only the renderer's first-frame callback now sets visible playback; counters remain diagnostics.

These are real failure boundaries in source. Neither establishes the single cause of every historical blank-screen report. Current physical Windows-to-Android video failure is NOT REPRODUCED in this run. Codec, candidate pair, actual Windows capture frames, and physical Flutter rendering remain unverified until a consented real-device session is observed.

No screenshot polling, fake desktop frames, new capture backend, or silent capture was introduced. The browser media regression uses generated video strictly as an automated transport test; it is not product screen capture or physical Android proof.
