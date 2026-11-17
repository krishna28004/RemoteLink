import { openControlPeer, peerApprovalCode } from "./webrtc.mjs";

const bridge = chrome.webview;
const lifetime = new AbortController();
let reliable;
let authorized = false;

function stop() {
  if (lifetime.signal.aborted) return;
  lifetime.abort();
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
    bridge.postMessage(prefix + data);
  });
}

bridge.addEventListener("message", ({ data }) => {
  if (typeof data !== "string" || reliable?.readyState !== "open") return;
  if (data === '{"v":1,"type":"ready"}') authorized = true;
  reliable.send(data);
});
bridge.addEventListener("message", async function start({ data }) {
  if (!data || typeof data !== "object") return;
  bridge.removeEventListener("message", start);
  try {
    await openControlPeer({
      ...data, role: "host", signal: lifetime.signal,
      onChannel(channel, peer) {
        reliable = channel;
        listen(channel, "r:");
        peerApprovalCode(peer, "host", data.roomId)
          .then(code => bridge.postMessage("code:" + code)).catch(stop);
      },
      onMotionChannel(channel) { listen(channel, "m:"); },
    });
  } catch { stop(); }
});
bridge.postMessage("receiver-ready");
