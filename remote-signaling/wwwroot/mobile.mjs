import { openControlPeer, peerApprovalCode, sendPointerMove } from "./webrtc.mjs";

if (location.protocol === "https:" && "serviceWorker" in navigator)
  navigator.serviceWorker.register("/sw.js").catch(() => {});

const status = document.getElementById("status");
const controls = document.getElementById("controls");
const pad = document.getElementById("pad");
const invite = new URLSearchParams(location.hash.slice(1));
if (location.hash) history.replaceState(null, "", location.pathname);
let roomId = invite.get("room");
let invitation = invite.get("invite");
let pcKey = invite.get("pc");
let pcId = invite.get("pcid");
let approvedReconnect = false;
const connectSaved = document.getElementById("connect-saved");
const lifetime = new AbortController();
let input;
let motion;
let heartbeat;
let pongAt = 0;
let pcReady = false;
let pcVerified = false;
let phoneCredential;
let authenticating = false;

function disconnect(text) {
  lifetime.abort();
  clearInterval(heartbeat);
  controls.hidden = true;
  status.textContent = text;
}

function showControlsWhenReady() {
  if (lifetime.signal.aborted || !pcReady || input?.readyState !== "open") return;
  controls.hidden = false;
  status.textContent = "Connected";
}

async function request(suffix, method, token) {
  const response = await fetch("/v1/rooms/" + roomId + suffix, {
    method, headers: { Authorization: "Bearer " + token },
    cache: "no-store", redirect: "error",
    signal: AbortSignal.any([lifetime.signal, AbortSignal.timeout(5000)]),
  });
  if (!response.ok) throw new Error("The pairing link expired or is unavailable.");
  return response.json();
}

async function connect() {
  if (!/^[a-f0-9]{32}$/i.test(roomId ?? "") || !/^[a-f0-9]{64}$/i.test(invitation ?? "")) return;
  if (!pcKey || pcKey.length > 256 || !/^[a-f0-9]{32}$/i.test(pcId ?? ""))
    throw new Error("Use the pairing link shown by the Windows RemoteLink app.");
  const hostKey = await crypto.subtle.importKey("spki", decode(pcKey),
    { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
  const identity = await loadIdentity();
  const { phoneToken, code } = await request("/join", "POST", invitation);
  status.textContent = approvedReconnect ? "Authenticating with your approved PC…" :
    "Compare this code on your PC and approve: " + code;
  const expiresAt = performance.now() + 120_000;
  while (!(await request("", "GET", phoneToken)).approved) {
    if (performance.now() >= expiresAt) throw new Error("Approval timed out. Open a new pairing link.");
    await new Promise(resolve => setTimeout(resolve, 800));
  }
  status.textContent = "Connecting to your PC…";
  await openControlPeer({
    origin: location.origin, roomId, token: phoneToken, role: "phone", signal: lifetime.signal,
    onMotionChannel(channel) {
      motion = channel;
      channel.addEventListener("close", () => {
        if (motion === channel) motion = undefined;
        // Movement can fall back to the reliable channel; do not end the
        // authenticated control session when the optional channel closes.
      });
      showControlsWhenReady();
    },
    onChannel(channel, peer) {
      input = channel;
      const code = peerApprovalCode(peer, "phone", roomId);
      code.catch(() => disconnect("Could not verify the WebRTC connection."));
      let challengeReceived = false;
      channel.addEventListener("close", () => {
        if (!lifetime.signal.aborted) disconnect("Connection lost. Open a fresh pairing link.");
      });
      channel.addEventListener("message", ({ data }) => {
        let message;
        try { message = JSON.parse(data); } catch { return; }
        if (message.v !== 1) return;
        if (message.type === "challenge" && !challengeReceived) {
          challengeReceived = true;
          replyToChallenge(channel, hostKey, identity, message, code)
            .catch(() => disconnect("Could not verify the PC identity."));
          return;
        }
        if (message.type === "ready") {
          if (!pcVerified || pcReady || authenticating) return;
          authenticating = true;
          authenticatePhone(identity).then(async credential => {
            phoneCredential = credential;
            await rememberPc({ pcId, pcKey });
            const presence = await fetch("/v1/devices/pc/" + pcId + "/presence", {
              headers: { Authorization: "Bearer " + phoneCredential }, cache: "no-store",
              signal: AbortSignal.any([lifetime.signal, AbortSignal.timeout(5000)]),
            });
            if (!presence.ok || !(await presence.json()).online) throw new Error("Your PC is offline.");
            pcReady = true;
            pongAt = performance.now();
            showControlsWhenReady();
            heartbeat = setInterval(() => {
              if (performance.now() - pongAt > 12_000) disconnect("The PC stopped responding. Open a fresh pairing link.");
              else send("ping");
            }, 4000);
          }).catch(error => disconnect(error.message));
        } else if (message.type === "pong") pongAt = performance.now();
        else if (message.code === "input-unavailable") status.textContent = "Windows could not accept input.";
      });
    },
  });
}

const decode = value => Uint8Array.from(atob(value), char => char.charCodeAt(0));
const encode = value => btoa(String.fromCharCode(...new Uint8Array(value)));

async function loadIdentity() {
  const db = await new Promise((resolve, reject) => {
    const request = indexedDB.open("remotelink-remote", 1);
    request.onupgradeneeded = () => request.result.createObjectStore("identity");
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
  try {
    const generate = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, false, ["sign", "verify"]);
    const candidate = {
      privateKey: generate.privateKey,
      publicKey: encode(await crypto.subtle.exportKey("spki", generate.publicKey)),
      deviceId: [...crypto.getRandomValues(new Uint8Array(16))].map(value => value.toString(16).padStart(2, "0")).join("").toUpperCase(),
    };
    return await new Promise((resolve, reject) => {
      // One read/write transaction keeps simultaneous launches on the same key.
      const transaction = db.transaction("identity", "readwrite");
      const store = transaction.objectStore("identity");
      const get = store.get("phone");
      let identity;
      get.onsuccess = () => {
        identity = get.result ?? candidate;
        if (!get.result) store.put(identity, "phone");
      };
      transaction.oncomplete = () => resolve(identity);
      transaction.onabort = () => reject(transaction.error);
    });
  } finally { db.close(); }
}

async function rememberedPc() {
  const db = await identityDatabase();
  try {
    return await new Promise((resolve, reject) => {
      const tx = db.transaction("identity", "readonly");
      const request = tx.objectStore("identity").get("pc");
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
  } finally { db.close(); }
}

async function rememberPc(value) {
  const db = await identityDatabase();
  try {
    await new Promise((resolve, reject) => {
      const tx = db.transaction("identity", "readwrite");
      tx.objectStore("identity").put(value, "pc");
      tx.oncomplete = resolve;
      tx.onerror = () => reject(tx.error);
    });
  } finally { db.close(); }
}

function identityDatabase() {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open("remotelink-remote", 1);
    request.onupgradeneeded = () => request.result.createObjectStore("identity");
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

async function connectRememberedPc() {
  connectSaved.hidden = true;
  const saved = await rememberedPc();
  if (!saved || !/^[a-f0-9]{32}$/i.test(saved.pcId) || !saved.pcKey) throw new Error("Pair this phone once with your PC.");
  pcId = saved.pcId;
  pcKey = saved.pcKey;
  const identity = await loadIdentity();
  const credential = await authenticatePhone(identity);
  const response = await fetch("/v1/connections/" + pcId, {
    method: "POST", headers: { Authorization: "Bearer " + credential }, cache: "no-store",
    signal: AbortSignal.any([lifetime.signal, AbortSignal.timeout(5000)]),
  });
  if (response.status === 503) throw new Error("Your PC is offline or remote access is closed.");
  if (!response.ok) throw new Error("The PC did not accept the connection request.");
  const { id } = await response.json();
  status.textContent = "Waiting for your PC…";
  for (let attempt = 0; attempt < 60; attempt++) {
    const pending = await fetch("/v1/connections/" + pcId + "/" + id, {
      headers: { Authorization: "Bearer " + credential }, cache: "no-store",
      signal: AbortSignal.any([lifetime.signal, AbortSignal.timeout(5000)]),
    });
    if (!pending.ok) throw new Error("The PC connection request expired.");
    const result = await pending.json();
    if (result.state === "ready") {
      roomId = result.roomId;
      invitation = result.invitation;
      approvedReconnect = true;
      await connect();
      return;
    }
    await new Promise(resolve => setTimeout(resolve, 1500));
  }
  throw new Error("The PC did not respond. Check that RemoteLink is running on Windows.");
}

async function replyToChallenge(channel, hostKey, identity, message, codePromise) {
  if (!/^[a-f0-9]{64}$/i.test(message.nonce ?? "") || typeof message.signature !== "string" ||
      message.signature.length > 128) throw new Error("Invalid PC proof.");
  const code = await codePromise;
  const transcript = role => new TextEncoder().encode(["remotelink-" + role + "-v1", roomId, code, message.nonce].join("\n"));
  const algorithm = { name: "ECDSA", hash: "SHA-256" };
  if (!await crypto.subtle.verify(algorithm, hostKey, decode(message.signature), transcript("host")))
    throw new Error("PC signature did not match this connection.");
  const signature = encode(await crypto.subtle.sign(algorithm, identity.privateKey, transcript("phone")));
  if (lifetime.signal.aborted || channel.readyState !== "open") return;
  pcVerified = true;
  status.textContent = "If your PC asks, enter this connection code: " + code;
  channel.send("proof:" + JSON.stringify({ deviceId: identity.deviceId, publicKey: identity.publicKey, signature }));
}

async function authenticatePhone(identity) {
  const transcriptBase = "remotelink-phone-enroll-v1\n" + pcId + ":" + identity.deviceId + "\n";
  const challengeResponse = await fetch("/v1/devices/phone/challenge", {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ pcId, deviceId: identity.deviceId, publicKey: identity.publicKey }),
    cache: "no-store", signal: AbortSignal.any([lifetime.signal, AbortSignal.timeout(5000)]),
  });
  if (!challengeResponse.ok) throw new Error("This phone is not approved by this PC.");
  const { nonce } = await challengeResponse.json();
  if (!/^[A-F0-9]{64}$/.test(nonce ?? "")) throw new Error("The PC sent an invalid sign-in challenge.");
  const signature = encode(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, identity.privateKey,
    new TextEncoder().encode(transcriptBase + nonce)));
  const completion = await fetch("/v1/devices/phone/complete", {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ pcId, deviceId: identity.deviceId, nonce, signature }),
    cache: "no-store", signal: AbortSignal.any([lifetime.signal, AbortSignal.timeout(5000)]),
  });
  if (!completion.ok) throw new Error("The phone could not authenticate to this PC.");
  const response = await completion.json();
  if (!/^[A-F0-9]{64}$/.test(response.credential ?? "")) throw new Error("The PC sent invalid sign-in credentials.");
  return response.credential;
}

function send(type, fields = {}) {
  if (input?.readyState === "open" && input.bufferedAmount < 4096)
    input.send(JSON.stringify({ v: 1, type, ...fields }));
}

let point;
let pendingX = 0;
let pendingY = 0;
let frame;
let lastFrame = -Infinity;
const clamp = value => Math.max(-512, Math.min(512, Math.trunc(value)));

function flush(now) {
  if (now - lastFrame < 16) {
    frame = requestAnimationFrame(flush);
    return;
  }
  frame = undefined;
  lastFrame = now;
  const dx = clamp(pendingX);
  const dy = clamp(pendingY);
  pendingX = pendingY = 0;
  if (dx || dy) {
    if (!sendPointerMove(motion, dx, dy)) send("move", { dx, dy });
  }
}

pad.addEventListener("pointerdown", event => {
  if (point || event.button !== 0) return;
  point = { id: event.pointerId, x: event.clientX, y: event.clientY };
  pad.setPointerCapture(event.pointerId);
});
pad.addEventListener("pointermove", event => {
  if (point?.id !== event.pointerId) return;
  pendingX += event.clientX - point.x;
  pendingY += event.clientY - point.y;
  point.x = event.clientX;
  point.y = event.clientY;
  if (frame === undefined) frame = requestAnimationFrame(flush);
});
for (const name of ["pointerup", "pointercancel", "lostpointercapture"]) {
  pad.addEventListener(name, event => { if (point?.id === event.pointerId) point = undefined; });
}
for (const button of document.querySelectorAll("[data-click]")) {
  button.addEventListener("click", () => send("click", { button: button.dataset.click }));
}
for (const button of document.querySelectorAll("[data-scroll]")) {
  button.addEventListener("click", () => send("scroll", { x: 0, y: Number(button.dataset.scroll) }));
}
const keyboard = document.getElementById("keyboard");
keyboard.addEventListener("submit", event => {
  event.preventDefault();
  const field = document.getElementById("typing");
  if (field.value) send("text", { text: field.value });
  field.value = "";
});
document.getElementById("disconnect").addEventListener("click", () => disconnect("Disconnected."));
window.addEventListener("pagehide", () => disconnect("Disconnected."));
if (roomId) {
  connect().catch(error => {
    if (!lifetime.signal.aborted) disconnect(error.message);
  });
} else {
  rememberedPc().then(saved => {
    if (!saved) return;
    status.textContent = "Your paired PC is saved. Tap Connect when it is online.";
    connectSaved.hidden = false;
  }).catch(() => { status.textContent = "Pair this phone once with your PC."; });
  connectSaved.addEventListener("click", () => {
    connectRememberedPc().catch(error => {
      if (!lifetime.signal.aborted) {
        status.textContent = error.message;
        connectSaved.hidden = false;
      }
    });
  });
}
