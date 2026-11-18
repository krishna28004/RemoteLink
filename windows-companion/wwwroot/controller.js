const pick = (name) => document.getElementById(name);
const status = pick("status");
const pairing = pick("pairing");
const confirmation = pick("confirmation");
const controller = pick("controller");
const connect = pick("connect");
const install = pick("install");
const keyboard = pick("keyboard");
const typing = pick("typing");
const text = pick("text");
const speed = pick("speed");
const pad = pick("pad");
const diagnostics = pick("diagnostics");
const invitation = new URLSearchParams(location.hash.slice(1)).get("pair");
if (location.protocol === "https:" && "serviceWorker" in navigator)
  navigator.serviceWorker.register("/sw.js").catch(() => {});
if (invitation) history.replaceState(null, "", location.pathname);

let socket;
let fallback = false;
let fallbackStarting = false;
let fallbackSending = false;
let fallbackQueue = [];
let opening = false;
let approved = false;
let sessionToken;
let ready = false;
let stopped = false;
let retry;
let heartbeat;
let backoff = 250;
let pongAt = 0;
let composing = false;
let rememberingFailed = false;
let installPrompt;
let lastControlDiagnosticAt = 0;
let controlFailureMessage;
let pingStarted = 0;
const measurements = { transport: "none", sessionStarted: 0, sessionEnded: 0, generated: 0, sent: 0,
  acknowledged: 0, coalesced: 0, droppedMotion: 0, queuePeak: 0, bufferPeak: 0,
  queueWait: [], rtt: [], processing: [], connectionDrops: 0,
  webSocketFailures: 0, lastDisconnect: "none" };
function sample(list, value) {
  if (!Number.isFinite(value) || value < 0) return;
  list.push(value);
  if (list.length > 120) list.shift();
}
function distribution(list) {
  if (!list.length) return "not measured";
  const sorted = [...list].sort((a, b) => a - b);
  const at = fraction => sorted[Math.min(sorted.length - 1, Math.ceil(sorted.length * fraction) - 1)].toFixed(1);
  return `median ${at(0.5)} ms · P95 ${at(0.95)} ms · max ${at(1)} ms`;
}
function beginMeasurement(transport) {
  Object.assign(measurements, { transport, sessionStarted: performance.now(), sessionEnded: 0, generated: 0,
    sent: 0, acknowledged: 0, coalesced: 0, droppedMotion: 0,
    queuePeak: 0, bufferPeak: 0, queueWait: [], rtt: [], processing: [] });
  pingStarted = 0;
}
setInterval(() => {
  const transport = ready ? measurements.transport : "disconnected";
  const elapsed = measurements.sessionStarted
    ? Math.floor(((ready ? performance.now() : measurements.sessionEnded || performance.now()) -
        measurements.sessionStarted) / 1000) : 0;
  if (ready && !fallback && socket)
    measurements.bufferPeak = Math.max(measurements.bufferPeak, socket.bufferedAmount);
  diagnostics.textContent = `Transport: ${transport}\n` +
    `${ready ? "Current" : "Last"} connection: ${elapsed} s; values below reset on each connection\n` +
    `Touch samples: ${measurements.generated}\nEvents sent: ${measurements.sent}\n` +
    `Motion coalesced: ${measurements.coalesced}\nMotion dropped: ${measurements.droppedMotion}\n` +
    (measurements.transport === "WebSocket"
      ? `WebSocket send buffer peak: ${measurements.bufferPeak} bytes\n` +
        `WebSocket heartbeat round trip: ${distribution(measurements.rtt)}\n`
      : `HTTPS accepted: ${measurements.acknowledged}\n` +
        `HTTPS queue: ${fallbackQueue.length} (peak ${measurements.queuePeak})\n` +
        `HTTPS queue wait: ${distribution(measurements.queueWait)}\n` +
        `HTTPS request round trip: ${distribution(measurements.rtt)}\n` +
        `HTTPS server input processing: ${distribution(measurements.processing)}\n`) +
    `Since page opened — connection drops: ${measurements.connectionDrops}; ` +
    `WebSocket startup failures: ${measurements.webSocketFailures}\n` +
    `Last unexpected disconnect: ${measurements.lastDisconnect}\n` +
    `Round trip does not measure finger-to-pointer latency.`;
}, 1000);
window.addEventListener("beforeinstallprompt", (event) => {
  event.preventDefault();
  installPrompt = event;
  install.hidden = false;
});
window.addEventListener("appinstalled", () => { install.hidden = true; installPrompt = undefined; });
install.addEventListener("click", async () => {
  if (!installPrompt) return;
  await installPrompt.prompt();
  installPrompt = undefined;
  install.hidden = true;
});

function show(message) {
  status.textContent = message;
}

function onReady(value) {
  if (!value && ready) measurements.sessionEnded = performance.now();
  ready = value;
  controller.hidden = !value;
  pairing.hidden = value || approved;
  if (!value) clearGesture();
}

function send(type, fields = {}) {
  if (!ready) return false;
  if (fallback) {
    const message = { v: 1, type, ...fields };
    Object.defineProperty(message, "queuedAt", { value: performance.now() });
    const last = fallbackQueue.at(-1);
    if (type === "move" && last?.type === "move" &&
        Math.abs(last.dx + message.dx) <= 512 && Math.abs(last.dy + message.dy) <= 512) {
      last.dx += message.dx;
      last.dy += message.dy;
      measurements.coalesced++;
    } else {
      if (fallbackQueue.length >= 64) {
        if (type === "move") { measurements.droppedMotion++; return false; }
        const staleMove = fallbackQueue.findIndex(item => item.type === "move");
        if (staleMove < 0) { show("Input queue busy. Try that action again."); return false; }
        fallbackQueue.splice(staleMove, 1);
        measurements.droppedMotion++;
      }
      fallbackQueue.push(message);
      measurements.queuePeak = Math.max(measurements.queuePeak, fallbackQueue.length);
    }
    void drainFallback();
    return true;
  }
  if (socket?.readyState !== WebSocket.OPEN || socket.bufferedAmount > 4096) {
    if (type === "move") measurements.droppedMotion++;
    else show("Input connection busy. Try that action again.");
    return false;
  }
  socket.send(JSON.stringify({ v: 1, type, ...fields }));
  measurements.sent++;
  measurements.bufferPeak = Math.max(measurements.bufferPeak, socket.bufferedAmount);
  return true;
}

const request = (path, options = {}) => {
  const headers = new Headers(options.headers);
  if (sessionToken) headers.set("Authorization", "Bearer " + sessionToken);
  return fetch(path, { ...options, headers, credentials: "same-origin", cache: "no-store", signal: AbortSignal.timeout(5000) });
};

async function pair() {
  if (invitation) {
    const res = await request("/api/v1/pair", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ invitation }),
    });
    if (!res.ok) {
      show("Pairing link expired or unavailable");
      return;
    }
    const pending = await res.json();
    confirmation.hidden = false;
    confirmation.textContent = "Compare this code with the pairing request on your PC: " + pending.confirmation;
  }
  for (let count = 0; count < 120; count++) {
    const res = await request("/api/v1/pair/status", { method: "POST" });
    if (!res.ok) throw new Error("Pairing check failed");
    const { state, session } = await res.json();
    if (state !== "pending") {
      confirmation.hidden = true;
      if (state === "approved") {
        sessionToken = session;
        if (location.protocol === "https:" && window.isSecureContext) {
          try { await registerTrustedDevice(); }
          catch { rememberingFailed = true; }
        }
        approved = true;
        openSocket();
      } else {
        show("Open a fresh pairing link from your PC");
      }
      return;
    }
    show("Waiting for approval");
    await new Promise((resolve) => setTimeout(resolve, 1000));
  }
  confirmation.hidden = true;
  show("Pairing timed out");
}

async function reconnect() {
  if (stopped || socket || fallback || fallbackStarting) return;
  try {
    const res = await request("/api/v1/session");
    if (stopped || socket) return;
    if (res.status === 401) {
      if (await resumeTrustedDevice()) return;
      approved = false;
      onReady(false);
      show("PC no longer recognizes this phone. Create a new pair link.");
      return;
    }
    if (!res.ok) throw new Error("Session check failed");
    approved = true;
    openSocket();
  } catch {
    schedule("Can't reach the PC. Check Wi-Fi and the address.");
  }
}

function deviceDatabase() {
  return new Promise((resolve, reject) => {
    const opening = indexedDB.open("remotelink", 1);
    opening.onupgradeneeded = () => opening.result.createObjectStore("identity");
    opening.onsuccess = () => resolve(opening.result);
    opening.onerror = () => reject(opening.error);
  });
}

async function storedIdentity(value) {
  const db = await deviceDatabase();
  try {
    return await new Promise((resolve, reject) => {
      const transaction = db.transaction("identity", value === undefined ? "readonly" : "readwrite");
      const request = value === undefined ? transaction.objectStore("identity").get("current") :
        value === null ? transaction.objectStore("identity").delete("current") :
          transaction.objectStore("identity").put(value, "current");
      if (value === undefined) request.onsuccess = () => resolve(request.result);
      else transaction.oncomplete = () => resolve(undefined);
      request.onerror = () => reject(request.error);
      transaction.onerror = () => reject(transaction.error);
    });
  } finally { db.close(); }
}

const base64 = (data) => btoa(String.fromCharCode(...new Uint8Array(data)));

async function registerTrustedDevice() {
  const keys = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, false, ["sign", "verify"]);
  const publicKey = base64(await crypto.subtle.exportKey("spki", keys.publicKey));
  const response = await request("/api/v1/device/register", {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ name: "Phone", publicKey }),
  });
  if (!response.ok) throw new Error("Device registration failed");
  const { id } = await response.json();
  await storedIdentity({ id, privateKey: keys.privateKey });
}

async function resumeTrustedDevice() {
  if (location.protocol !== "https:" || !window.isSecureContext) return false;
  let saved;
  try { saved = await storedIdentity(); }
  catch { return false; }
  if (!saved?.id || !saved?.privateKey) return false;
  const challenge = await request("/api/v1/device/challenge", {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ id: saved.id }),
  });
  if (challenge.status === 401) { await storedIdentity(null); return false; }
  if (!challenge.ok) throw new Error("Device challenge failed");
  const { nonce } = await challenge.json();
  const signature = base64(await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" }, saved.privateKey,
    new TextEncoder().encode(saved.id + ":" + nonce)));
  const response = await request("/api/v1/device/session", {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ id: saved.id, nonce, signature }),
  });
  if (response.status === 401) {
    await storedIdentity(null);
    return false;
  }
  if (response.status === 423) {
    schedule("PC paused. Waiting for Resume…");
    return true;
  }
  if (!response.ok) throw new Error("Device session failed");
  ({ session: sessionToken } = await response.json());
  approved = true;
  openSocket();
  return true;
}

function schedule(message = "Reconnecting…") {
  if (stopped || retry) return;
  show(controlFailureMessage ?? message);
  retry = setTimeout(() => {
    retry = undefined;
    void reconnect();
  }, backoff + Math.random() * 150);
  backoff = Math.min(4000, backoff * 2);
}

async function reportControlFailure() {
  if (Date.now() - lastControlDiagnosticAt < 30000) return;
  lastControlDiagnosticAt = Date.now();
  try {
    const response = await request("/api/v1/control-diagnostic", { method: "POST" });
    if (socket || ready) return;
    if (response.ok) {
      controlFailureMessage = window.isSecureContext
        ? "HTTPS reached the PC, but the secure control socket failed. Check Connection Details on the PC."
        : "Android does not trust this HTTPS certificate. Install the RemoteLink test CA as a CA certificate, then reopen the app.";
    } else {
      controlFailureMessage = "The PC rejected the connection diagnostic. Open Connection Details on the PC.";
    }
  } catch {
    controlFailureMessage = "The phone could not reach the PC over HTTPS. Check Wi-Fi, address, and certificate trust.";
  }
  if (!socket && !ready) show(controlFailureMessage);
}

async function startFallback() {
  if (fallback || fallbackStarting || stopped) return;
  fallbackStarting = true;
  show("Trying HTTPS control…");
  try {
    const response = await request("/api/v1/control-http/start", { method: "POST" });
    if (!response.ok) throw new Error("HTTPS control start failed");
    if (stopped) {
      void request("/api/v1/control-http/stop", { method: "POST" }).catch(() => {});
      return;
    }
    clearTimeout(retry);
    retry = undefined;
    fallback = true;
    fallbackQueue = [];
    backoff = 250;
    pongAt = performance.now();
    controlFailureMessage = undefined;
    beginMeasurement("HTTPS requests");
    onReady(true);
    show(rememberingFailed ? "Connected over HTTPS. This phone was not saved; pair again next time." : "Connected over HTTPS");
    heartbeat = setInterval(() => {
      if (performance.now() - pongAt > 12000) {
        stopFallback("HTTPS heartbeat timed out");
        schedule("HTTPS control interrupted. Reconnecting…");
      } else if (!fallbackQueue.length) send("ping");
    }, 5000);
  } catch {
    void reportControlFailure();
    schedule("Secure control connection failed. Reconnecting…");
  } finally {
    fallbackStarting = false;
  }
}

async function drainFallback() {
  if (fallbackSending || !fallback) return;
  fallbackSending = true;
  try {
    while (fallback && fallbackQueue.length) {
      const message = fallbackQueue.shift();
      sample(measurements.queueWait, performance.now() - message.queuedAt);
      const started = performance.now();
      measurements.sent++;
      const response = await request("/api/v1/control-http/input", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify(message),
      });
      if (response.status === 423) {
        show("Windows could not accept input");
        continue;
      }
      if (!response.ok) throw new Error("HTTPS input failed");
      measurements.acknowledged++;
      sample(measurements.rtt, performance.now() - started);
      const serverTiming = /^input;dur=([0-9.]+)$/.exec(response.headers.get("Server-Timing") ?? "");
      if (serverTiming) sample(measurements.processing, Number(serverTiming[1]));
      pongAt = performance.now();
    }
  } catch {
    stopFallback("HTTPS request failed");
    if (!stopped) schedule("HTTPS control interrupted. Reconnecting…");
  } finally {
    fallbackSending = false;
  }
}

function stopFallback(reason) {
  if (!fallback) return;
  if (reason) {
    measurements.connectionDrops++;
    measurements.lastDisconnect = reason;
  }
  fallback = false;
  fallbackQueue = [];
  clearInterval(heartbeat);
  onReady(false);
  void request("/api/v1/control-http/stop", { method: "POST" }).catch(() => {});
}

async function openSocket() {
  if (socket || opening || stopped || fallback) return;
  opening = true;
  let ticket;
  try {
    const response = await request("/api/v1/control-ticket", { method: "POST" });
    if (response.status === 401) {
      approved = false;
      onReady(false);
      show("Phone session was not saved. Open a fresh pairing link.");
      return;
    }
    if (!response.ok) throw new Error("Ticket request failed");
    ({ ticket } = await response.json());
  } catch {
    schedule("Could not prepare the control link. Reconnecting…");
    return;
  } finally {
    opening = false;
  }
  if (socket || stopped) return;
  const url = new URL("/ws/v1/control", location.href);
  url.protocol = location.protocol === "https:" ? "wss:" : "ws:";
  const current = new WebSocket(url, ["remotelink.v1", "ticket." + ticket]);
  socket = current;
  let connected = false;
  show("Connecting…");
  current.addEventListener("message", (event) => {
    if (socket !== current) return;
    const message = JSON.parse(event.data);
    if (message.type === "ready") {
      connected = true;
      controlFailureMessage = undefined;
      backoff = 250;
      pongAt = performance.now();
      beginMeasurement("WebSocket");
      onReady(true);
      show(rememberingFailed ? "Connected. This phone was not saved; pair again next time." : "Connected");
      heartbeat = setInterval(() => {
        if (performance.now() - pongAt > 12000) {
          current.close();
        } else {
          if (!pingStarted && send("ping")) pingStarted = performance.now();
        }
      }, 2000);
    } else if (message.type === "pong") {
      pongAt = performance.now();
      if (pingStarted) sample(measurements.rtt, pongAt - pingStarted);
      pingStarted = 0;
    } else if (message.code === "input-unavailable") {
      show("Windows could not accept input");
    }
  });
  current.addEventListener("close", (event) => {
    if (socket !== current) return;
    if (!stopped && connected) {
      measurements.connectionDrops++;
      measurements.lastDisconnect = `WebSocket closed (${event.code}` +
        (event.reason ? `: ${event.reason.slice(0, 40)}` : "") + ")";
    } else if (!stopped && event.code === 1006) measurements.webSocketFailures++;
    clearInterval(heartbeat);
    socket = undefined;
    onReady(false);
    if (event.code === 1006) {
      if (!connected) void startFallback();
      else schedule("Control link closed. Reconnecting…");
    }
    else if (approved) schedule("Control link closed. Reconnecting…");
    else show("Control link closed. Pair again.");
  });
}

async function start() {
  try {
    if (!invitation && (await request("/api/v1/session")).status === 204) {
      approved = true;
      openSocket();
    } else if (!invitation && await resumeTrustedDevice()) {
      return;
    } else {
      await pair();
    }
  } catch {
    show("Could not reach the PC. Reload to retry.");
  }
}

const pointers = new Map();
let tapCandidate = false;
let moveX = 0;
let moveY = 0;
let wheelX = 0;
let wheelY = 0;
let frame;
let lastFlush = -Infinity;
const clamp = (value, max) => Math.max(-max, Math.min(max, Math.trunc(value)));

function clearGesture() {
  if (frame !== undefined) cancelAnimationFrame(frame);
  frame = undefined;
  pointers.clear();
  tapCandidate = false;
  moveX = moveY = wheelX = wheelY = 0;
}

function flush(now) {
  if (now !== undefined && now - lastFlush < 16) {
    frame = requestAnimationFrame(flush);
    return;
  }
  if (frame !== undefined) cancelAnimationFrame(frame);
  frame = undefined;
  lastFlush = now ?? performance.now();
  const dx = clamp(moveX, 512);
  const dy = clamp(moveY, 512);
  if (dx || dy) {
    send("move", { dx, dy });
    // Keep the unsent remainder when a large relative movement is clamped.
    moveX -= dx;
    moveY -= dy;
  }
  const x = clamp(wheelX / 24, 16);
  const y = clamp(wheelY / 24, 16);
  if (x || y) {
    send("scroll", { x, y });
    wheelX %= 24;
    wheelY %= 24;
  }
  if ((Math.abs(moveX) >= 1 || Math.abs(moveY) >= 1) && ready)
    frame = requestAnimationFrame(flush);
}

pad.addEventListener("pointerdown", (event) => {
  if (!ready || event.button !== 0 || pointers.size >= 2) return;
  if (!pointers.size) {
    clearGesture();
    tapCandidate = true;
  } else {
    tapCandidate = false;
    moveX = moveY = 0;
  }
  pad.setPointerCapture(event.pointerId);
  const { clientX: x, clientY: y } = event;
  pointers.set(event.pointerId, { x, y, startX: x, startY: y, time: performance.now() });
});

pad.addEventListener("pointermove", (event) => {
  const point = pointers.get(event.pointerId);
  if (!point) return;
  measurements.generated++;
  const dx = event.clientX - point.x;
  const dy = event.clientY - point.y;
  point.x = event.clientX;
  point.y = event.clientY;
  if (Math.hypot(point.x - point.startX, point.y - point.startY) > 8) tapCandidate = false;
  if (pointers.size === 2) {
    wheelX -= dx / 2;
    wheelY += dy / 2;
  } else if (!tapCandidate) {
    moveX += dx * Number(speed.value);
    moveY += dy * Number(speed.value);
  }
  if (frame === undefined) frame = requestAnimationFrame(flush);
});

pad.addEventListener("pointerup", (event) => {
  const point = pointers.get(event.pointerId);
  if (!point) return;
  flush();
  pointers.delete(event.pointerId);
  if (tapCandidate && performance.now() - point.time < 350 && !send("click", { button: "left" }))
    show("Tap was not sent. Try again.");
  tapCandidate = false;
});
pad.addEventListener("pointercancel", clearGesture);
pad.addEventListener("lostpointercapture", (event) => {
  if (pointers.has(event.pointerId)) clearGesture();
});

for (const button of document.querySelectorAll("[data-click]")) {
  button.addEventListener("click", () => {
    if (!send("click", { button: button.dataset.click })) show("Click was not sent. Try again.");
  });
}
for (const button of document.querySelectorAll("[data-key]")) {
  button.addEventListener("click", () => {
    if (!send("key", { key: button.dataset.key })) show("Key was not sent. Try again.");
  });
}
keyboard.addEventListener("click", () => {
  typing.hidden = !typing.hidden;
  keyboard.setAttribute("aria-expanded", String(!typing.hidden));
  if (!typing.hidden) text.focus();
});
text.addEventListener("compositionstart", () => { composing = true; });
text.addEventListener("compositionend", () => { composing = false; });
typing.addEventListener("submit", (event) => {
  event.preventDefault();
  if (!composing && text.value && send("text", { text: text.value })) text.value = "";
});

pick("disconnect").addEventListener("click", () => {
  stopped = true;
  clearTimeout(retry);
  retry = undefined;
  socket?.close();
  stopFallback();
  onReady(false);
  connect.hidden = false;
  show("Disconnected");
});
connect.addEventListener("click", () => {
  stopped = false;
  connect.hidden = true;
  void reconnect();
});
document.addEventListener("visibilitychange", () => {
  clearGesture();
  if (document.hidden || stopped || !approved) return;
  if (ready && performance.now() - pongAt > 12000) {
    socket?.close();
    if (fallback) { stopFallback("App resumed after stale connection"); schedule(); }
  }
  else if (!socket && !fallback) {
    clearTimeout(retry);
    retry = undefined;
    void reconnect();
  }
});
window.addEventListener("pagehide", () => {
  clearGesture();
  socket?.close();
  stopFallback();
});

void start();
