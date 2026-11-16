const pick = (name) => document.getElementById(name);
const status = pick("status");
const pairing = pick("pairing");
const confirmation = pick("confirmation");
const controller = pick("controller");
const connect = pick("connect");
const keyboard = pick("keyboard");
const typing = pick("typing");
const text = pick("text");
const speed = pick("speed");
const pad = pick("pad");
const invitation = new URLSearchParams(location.hash.slice(1)).get("pair");
if (invitation) history.replaceState(null, "", location.pathname);

let socket;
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

function show(message) {
  status.textContent = message;
}

function onReady(value) {
  ready = value;
  controller.hidden = !value;
  pairing.hidden = value || approved;
  if (!value) clearGesture();
}

function send(type, fields = {}) {
  if (!ready || socket?.readyState !== WebSocket.OPEN || socket.bufferedAmount > 4096) return false;
  socket.send(JSON.stringify({ v: 1, type, ...fields }));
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
    confirmation.textContent = "On the PC, type approve " + pending.confirmation + " after comparing this code.";
  }
  for (let count = 0; count < 120; count++) {
    const res = await request("/api/v1/pair/status", { method: "POST" });
    if (!res.ok) throw new Error("Pairing check failed");
    const { state, session } = await res.json();
    if (state !== "pending") {
      confirmation.hidden = true;
      if (state === "approved") {
        sessionToken = session;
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
  if (stopped || socket) return;
  try {
    const res = await request("/api/v1/session");
    if (stopped || socket) return;
    if (res.status === 401) {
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

function schedule(message = "Reconnecting…") {
  if (stopped || retry) return;
  show(message);
  retry = setTimeout(() => {
    retry = undefined;
    void reconnect();
  }, backoff + Math.random() * 150);
  backoff = Math.min(4000, backoff * 2);
}

async function openSocket() {
  if (socket || opening || stopped) return;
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
  show("Connecting…");
  current.addEventListener("message", (event) => {
    if (socket !== current) return;
    const message = JSON.parse(event.data);
    if (message.type === "ready") {
      backoff = 250;
      pongAt = performance.now();
      onReady(true);
      show("Connected");
      heartbeat = setInterval(() => {
        if (performance.now() - pongAt > 12000) {
          current.close();
        } else {
          send("ping");
        }
      }, 5000);
    } else if (message.type === "pong") {
      pongAt = performance.now();
    } else if (message.code === "input-unavailable") {
      show("Windows could not accept input");
    }
  });
  current.addEventListener("error", () => {
    if (socket === current) show("Control connection failed. Check the PC window.");
  });
  current.addEventListener("close", (event) => {
    if (socket !== current) return;
    clearInterval(heartbeat);
    socket = undefined;
    onReady(false);
    if (event.code === 1006) schedule("Control link failed. Check the PC window for the reason.");
    else if (approved) schedule("Control link closed. Reconnecting…");
    else show("Control link closed. Pair again.");
  });
}

async function start() {
  try {
    if (!invitation && (await request("/api/v1/session")).status === 204) {
      approved = true;
      openSocket();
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
    moveX -= Math.trunc(moveX);
    moveY -= Math.trunc(moveY);
  }
  const x = clamp(wheelX / 24, 16);
  const y = clamp(wheelY / 24, 16);
  if (x || y) {
    send("scroll", { x, y });
    wheelX %= 24;
    wheelY %= 24;
  }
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
  if (tapCandidate && performance.now() - point.time < 350) send("click", { button: "left" });
  tapCandidate = false;
});
pad.addEventListener("pointercancel", clearGesture);
pad.addEventListener("lostpointercapture", (event) => {
  if (pointers.has(event.pointerId)) clearGesture();
});

for (const button of document.querySelectorAll("[data-click]")) {
  button.addEventListener("click", () => send("click", { button: button.dataset.click }));
}
for (const button of document.querySelectorAll("[data-key]")) {
  button.addEventListener("click", () => send("key", { key: button.dataset.key }));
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
  if (ready && performance.now() - pongAt > 12000) socket?.close();
  else if (!socket) {
    clearTimeout(retry);
    retry = undefined;
    void reconnect();
  }
});
window.addEventListener("pagehide", () => {
  clearGesture();
  socket?.close();
});

void start();
