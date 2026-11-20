# WebRTC stability report

The prior missing-offer failure and input-channel race have separate evidence. See the [failure diagnosis](REMOTELINK_VIDEO_FAILURE_DIAGNOSIS.md) and [video matrix](REMOTELINK_VIDEO_TEST_MATRIX.md). At 23:46 IST on 20 November, a Windows run recorded a successful direct peer, capture, video/VP8 encoding and sent packets. Neither Android's first rendered frame nor continuous five-minute playback was recorded. A later window failed during WebView2 initialization with COM 8007139F.

Chromium-generated video was received and restarted on an automated local test without dropping the control DataChannel. That establishes peer media behavior in the browser fixture. The desktop path still requires owner consent, a successful Windows capture source and a Flutter renderer. The current milestone keeps video optional and exposes a separate connection action.

Physical acceptance: pair and connect, request screen view, approve the Windows picker, verify initial and continuously changing Android frames for five minutes, stop and restart sharing, and interrupt the network. Record codec, route type, first-frame time and whether input continues.
