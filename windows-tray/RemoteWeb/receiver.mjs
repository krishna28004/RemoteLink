import { openControlPeer, peerApprovalCode } from "./webrtc.mjs";

const bridge = chrome.webview;
const lifetime = new AbortController();
let reliable;
let authorized = false;
let peer;
let sharedStream;
let screenSender;
let choosingScreen = false;
let captureGeneration = 0;

const screenStatus = document.querySelector("#screen-status");
const shareButton = document.querySelector("#share-screen");
const stopButton = document.querySelector("#stop-sharing");

function stopScreenShare() {
  ++captureGeneration;
  const stream = sharedStream;
  const sender = screenSender;
  sharedStream = undefined;
  screenSender = undefined;
  if (stream) for (const track of stream.getTracks()) track.stop();
  if (sender && peer && peer.signalingState !== "closed") peer.removeTrack(sender);
  stopButton.disabled = true;
  shareButton.disabled = !authorized || choosingScreen;
  screenStatus.textContent = authorized
    ? "Not sharing. The PC owner can approve a screen share here."
    : "Waiting for an approved phone connection.";
  if (stream) bridge.postMessage("screen-share-stopped");
}

function stop() {
  if (lifetime.signal.aborted) return;
  lifetime.abort();
  stopScreenShare();
  bridge.postMessage("closed");
}

function listen(channel, prefix) {
  channel.addEventListener("close", stop, { once: true });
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
  if (!authorized || !peer || sharedStream || choosingScreen) return;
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
    screenSender = peer.addTrack(videoTrack, sharedStream);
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
    shareButton.disabled = !authorized || Boolean(sharedStream) || lifetime.signal.aborted;
  }
});

stopButton.addEventListener("click", stopScreenShare);

bridge.addEventListener("message", ({ data }) => {
  if (typeof data !== "string" || reliable?.readyState !== "open") return;
  if (data === '{"v":1,"type":"ready"}') {
    authorized = true;
    shareButton.disabled = !peer || Boolean(sharedStream);
    screenStatus.textContent = "Approved phone connected. Screen sharing is off.";
  }
  reliable.send(data);
});
bridge.addEventListener("message", async function start({ data }) {
  if (!data || typeof data !== "object") return;
  bridge.removeEventListener("message", start);
  try {
    const session = await openControlPeer({
      ...data, role: "host", signal: lifetime.signal,
      onChannel(channel, peer) {
        reliable = channel;
        listen(channel, "r:");
        peerApprovalCode(peer, "host", data.roomId)
          .then(code => bridge.postMessage("code:" + code)).catch(stop);
      },
      onMotionChannel(channel) { listen(channel, "m:"); },
    });
    peer = session.peer;
    shareButton.disabled = !authorized || choosingScreen;
    if (authorized) screenStatus.textContent = "Approved phone connected. Screen sharing is off.";
  } catch { stop(); }
});
bridge.postMessage("receiver-ready");
