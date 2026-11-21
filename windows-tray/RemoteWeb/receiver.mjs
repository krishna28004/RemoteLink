import { openControlPeer, peerApprovalCode } from "./webrtc.mjs";

const bridge = chrome.webview;
const lifetime = new AbortController();
let reliable;
let authorized = false;
let peer;
let sharedStream;
let screenSender;
let captureStats;
let choosingScreen = false;
let captureGeneration = 0;

const screenStatus = document.querySelector("#screen-status");
const shareButton = document.querySelector("#share-screen");
const stopButton = document.querySelector("#stop-sharing");

function stopScreenShare() {
  ++captureGeneration;
  const stream = sharedStream;
  clearInterval(captureStats);
  sharedStream = undefined;
  if (stream) for (const track of stream.getTracks()) track.stop();
  if (screenSender && peer?.signalingState !== "closed") {
    void screenSender.replaceTrack(null).catch(() => {});
  }
  stopButton.disabled = true;
  shareButton.disabled = !authorized || !screenSender || choosingScreen;
  screenStatus.textContent = authorized
    ? "Not sharing. The PC owner can approve a screen share here."
    : "Waiting for an approved phone connection.";
  if (stream || choosingScreen) bridge.postMessage("screen-share-stopped");
}

function stop() {
  if (lifetime.signal.aborted) return;
  lifetime.abort();
  stopScreenShare();
  bridge.postMessage("closed");
}

function listen(channel, prefix) {
  if (prefix === "r:") channel.addEventListener("close", stop, { once: true });
  channel.addEventListener("message", ({ data }) => {
    if (lifetime.signal.aborted) return;
    if (typeof data !== "string" || data.length > 4096) { stop(); return; }
    if (!authorized) {
      if (prefix === "r:" && data.startsWith("proof:")) bridge.postMessage(data);
      return;
    }
    if (prefix === "r:") {
      let message;
      try { message = JSON.parse(data); } catch { stop(); return; }
      if (message.v === 1 && message.type === "screen-share-request") {
        screenStatus.textContent = "Your phone requested a live view. Approve it by choosing Share this PC screen below.";
        bridge.postMessage("screen-share-request");
        return;
      }
      if (message.v === 1 && message.type === "screen-share-stop") {
        stopScreenShare();
        return;
      }
    }
    bridge.postMessage(prefix + data);
  });
}

shareButton.addEventListener("click", async () => {
  if (!authorized || !peer || !screenSender || sharedStream || choosingScreen) return;
  const generation = ++captureGeneration;
  choosingScreen = true;
  shareButton.disabled = true;
  screenStatus.textContent = "Choose the screen or window to share in the Windows picker.";
  try {
    const selectedStream = await navigator.mediaDevices.getDisplayMedia({
      audio: false,
      video: {
        width: { ideal: 1280, max: 1280 },
        height: { ideal: 720, max: 720 },
        frameRate: { ideal: 12, max: 15 },
      },
    });
    if (lifetime.signal.aborted || generation !== captureGeneration) {
      for (const track of selectedStream.getTracks()) track.stop();
      return;
    }
    sharedStream = selectedStream;
    const [videoTrack] = sharedStream.getVideoTracks();
    if (!videoTrack) throw new Error("No screen video track was selected.");
    videoTrack.addEventListener("ended", stopScreenShare, { once: true });
    bridge.postMessage("rtc-stage:capture-track");
    let baselinePackets;
    try {
      const reports = await screenSender.getStats();
      baselinePackets = [...reports.values()].find(r => r.type === "outbound-rtp" && r.kind === "video")?.packetsSent ?? 0;
    } catch { /* The video can start even when the statistics are unavailable. */ }
    if (lifetime.signal.aborted || generation !== captureGeneration) return;
    await screenSender.replaceTrack(videoTrack);
    if (lifetime.signal.aborted || generation !== captureGeneration) return;
    try {
      const params = screenSender.getParameters();
      if (params.encodings.length) {
        params.encodings[0].maxBitrate = 1_500_000;
        await screenSender.setParameters(params);
      }
    } catch {
      // The browser can still adapt bitrate when this limit is unsupported.
    }
    if (lifetime.signal.aborted || generation !== captureGeneration) return;
    bridge.postMessage("rtc-stage:video-source-attached");
    if (baselinePackets !== undefined) captureStats = setInterval(async () => {
      try {
        const stats = await screenSender.getStats();
        if (generation !== captureGeneration) return;
        const outbound = [...stats.values()].find(r => r.type === "outbound-rtp" && r.kind === "video");
        if (outbound?.framesEncoded > 0 && outbound?.packetsSent > baselinePackets) {
          const codec = stats.get(outbound.codecId)?.mimeType ?? "";
          bridge.postMessage("video-sending:" + (/^video\/[a-z0-9.-]+$/i.test(codec) ? codec : "unknown"));
          clearInterval(captureStats);
          const transport = stats.get(outbound.transportId);
          const pair = stats.get(transport?.selectedCandidatePairId);
          const local = stats.get(pair?.localCandidateId)?.candidateType;
          const remote = stats.get(pair?.remoteCandidateId)?.candidateType;
          if (transport?.dtlsState === "connected") bridge.postMessage("rtc-stage:dtls-connected");
          if (local && remote) bridge.postMessage("rtc-stage:path-" + (local === "relay" || remote === "relay" ? "relay" : "direct"));
        }
      } catch { /* Stats are optional, especially during shutdown. */ }
    }, 1000);
    stopButton.disabled = false;
    screenStatus.textContent = "Sharing the selected screen with the approved phone.";
    bridge.postMessage("screen-share-started");
  } catch (error) {
    if (lifetime.signal.aborted || generation !== captureGeneration) return;
    stopScreenShare();
    bridge.postMessage("screen-share-unavailable");
    screenStatus.textContent = error?.name === "NotAllowedError"
      ? "Screen sharing was cancelled or denied on this PC."
      : "Could not start screen sharing. Check the WebView2 screen-capture permission.";
  } finally {
    choosingScreen = false;
    shareButton.disabled = !authorized || !screenSender || Boolean(sharedStream) || lifetime.signal.aborted;
  }
});

stopButton.addEventListener("click", stopScreenShare);

bridge.addEventListener("message", ({ data }) => {
  if (typeof data !== "string" || reliable?.readyState !== "open") return;
  try {
    const frame = JSON.parse(data);
    if (frame?.type === "ready") {
      authorized = true;
      shareButton.disabled = !peer || !screenSender || Boolean(sharedStream);
      screenStatus.textContent = screenSender
        ? "Approved phone connected. Screen sharing is off."
        : "Control connected. This client did not offer desktop view; use the RemoteLink Android app for screen sharing.";
    }
  } catch {
    // Forward only valid control frames; the companion validates all input.
    return;
  }
  reliable.send(data);
});
bridge.addEventListener("message", async function start({ data }) {
  if (!data || typeof data !== "object") return;
  bridge.removeEventListener("message", start);
  try {
    const session = await openControlPeer({
      ...data, role: "host", signal: lifetime.signal, fixedMedia: true,
      prepareAnswer(connection) {
        // The phone offers one receive-only video slot. Reserve its sender in
        // the first answer and attach a real source only after owner consent.
        const video = connection.getTransceivers().find(t => t.receiver.track.kind === "video");
        if (!video || screenSender) return;
        video.direction = "sendonly";
        video.sender.setStreams(new MediaStream());
        screenSender = video.sender;
      },
      onStage(stage) { bridge.postMessage("rtc-stage:" + stage); },
      onFailure(reason) { bridge.postMessage("rtc-failure:" + reason); },
      onState(state) { bridge.postMessage("rtc-stage:peer-" + state); },
      onChannel(channel, peer) {
        reliable = channel;
        listen(channel, "r:");
        peerApprovalCode(peer, "host", data.roomId)
          .then(code => bridge.postMessage("code:" + code)).catch(stop);
      },
      onMotionChannel(channel) { listen(channel, "m:"); },
    });
    peer = session.peer;
    shareButton.disabled = !authorized || !screenSender || choosingScreen;
    if (authorized) {
      screenStatus.textContent = screenSender
        ? "Approved phone connected. Screen sharing is off."
        : "Control connected. This client did not offer desktop view; use the RemoteLink Android app for screen sharing.";
    }
  } catch { bridge.postMessage("rtc-setup-failed"); stop(); }
});
bridge.postMessage("receiver-ready");
