import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { generateKeyPairSync, randomBytes, sign } from "node:crypto";
import http from "node:http";
import http2 from "node:http2";
import https from "node:https";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const dotnet = process.argv[2] ?? "dotnet";
const port = Number(process.argv[3] ?? 5088);
const checkWeb = process.argv.includes("--web");
const checkHttp2 = process.argv.includes("--http2");
const checkPresentation = process.argv.includes("--presentation");
const origin = process.env.REMOTELINK_TEST_ORIGIN ?? "http://127.0.0.1:" + port;
const secure = origin.startsWith("https:");
const transport = secure ? https : http;
const assembly = process.env.REMOTELINK_ASSEMBLY ?? fileURLToPath(new URL("../windows-companion/bin/Debug/net10.0/RemoteLink.Companion.dll", import.meta.url));
const child = spawn(dotnet, [assembly, "--RemoteLink:Port=" + port], {
  stdio: ["pipe", "pipe", "inherit"], windowsHide: true,
  env: { ...process.env, RemoteLink__PauseMarkerPath: join(tmpdir(), "remotelink-test-pause-" + process.pid) },
});
let transcript = "";
child.stdout.on("data", (chunk) => { transcript += chunk; });

async function waitFor(pattern) {
  for (let attempt = 0; attempt < 150; attempt++) {
    const match = transcript.match(pattern);
    if (match) return match;
    if (child.exitCode !== null) throw new Error("Companion exited early");
    await new Promise((resolve) => setTimeout(resolve, 40));
  }
  throw new Error("Timed out waiting for companion output: " + pattern);
}

function request(path, { method = "GET", cookie, token, body, source = origin } = {}) {
  const headers = { Origin: source };
  if (cookie) headers.Cookie = cookie;
  if (token) headers.Authorization = "Bearer " + token;
  if (body) headers["Content-Type"] = "application/json";
  return fetch(origin + path, { method, headers, body: body && JSON.stringify(body),
    signal: AbortSignal.timeout(3000) });
}

function cookieFrom(response, name) {
  const value = response.headers.getSetCookie().find((header) => header.startsWith(name + "="));
  assert.ok(value);
  assert.match(value, /httponly/i);
  assert.match(value, /samesite=strict/i);
  return value.split(";")[0];
}

function upgrade(cookie, source = origin, ticket) {
  return new Promise((resolve, reject) => {
    const req = transport.get(origin + "/ws/v1/control", { headers: {
      Origin: source, ...(cookie ? { Cookie: cookie } : {}),
      ...(ticket ? { "Sec-WebSocket-Protocol": "remotelink.v1, ticket." + ticket } : {}),
      Upgrade: "websocket", Connection: "Upgrade", "Sec-WebSocket-Version": "13",
      "Sec-WebSocket-Key": randomBytes(16).toString("base64"),
    } });
    req.setTimeout(3000, () => req.destroy(new Error("Upgrade timed out")));
    req.on("error", reject);
    req.on("response", (response) => {
      response.resume();
      resolve({ code: response.statusCode });
    });
    req.on("upgrade", (response, socket, head) => {
      socket.on("error", (error) => {
        if (error.code !== "ECONNRESET") throw error;
      });
      resolve({ code: response.statusCode, socket, head });
    });
  });
}

function http2ConnectWithoutSession() {
  return new Promise((resolve, reject) => {
    const client = http2.connect(origin);
    const timeout = setTimeout(() => finish(new Error("HTTP/2 WebSocket check timed out")), 3000);
    let finished = false;
    function finish(error, status) {
      if (finished) return;
      finished = true;
      clearTimeout(timeout);
      client.close();
      if (error) reject(error);
      else resolve(status);
    }
    client.once("error", finish);
    client.once("remoteSettings", (settings) => {
      if (!settings.enableConnectProtocol)
        return finish(new Error("Server did not advertise HTTP/2 extended CONNECT"));
      const stream = client.request({
        ":method": "CONNECT", ":protocol": "websocket", ":path": "/ws/v1/control",
        ":authority": new URL(origin).host, origin, "sec-websocket-version": "13",
      });
      stream.once("error", finish);
      stream.once("response", (headers) => {
        stream.resume();
        stream.once("end", () => finish(null, headers[":status"]));
      });
      stream.end();
    });
  });
}

function http2Upgrade(cookie, ticket) {
  return new Promise((resolve, reject) => {
    const client = http2.connect(origin);
    const timeout = setTimeout(() => fail(new Error("Authenticated HTTP/2 WebSocket timed out")), 3000);
    let completed = false;
    function fail(error) {
      if (completed) return;
      completed = true;
      clearTimeout(timeout);
      client.destroy();
      reject(error);
    }
    client.once("error", fail);
    client.once("remoteSettings", (settings) => {
      if (!settings.enableConnectProtocol)
        return fail(new Error("Server did not advertise HTTP/2 extended CONNECT"));
      const stream = client.request({
        ":method": "CONNECT", ":protocol": "websocket", ":path": "/ws/v1/control",
        ":authority": new URL(origin).host, origin, cookie,
        "sec-websocket-version": "13",
        "sec-websocket-protocol": "remotelink.v1, ticket." + ticket,
      });
      const chunks = [];
      stream.on("data", chunk => chunks.push(chunk));
      stream.once("error", fail);
      stream.once("response", (headers) => {
        completed = true;
        clearTimeout(timeout);
        resolve({ code: headers[":status"], stream, client, head: () => Buffer.concat(chunks) });
      });
    });
  });
}

function expectFrame(socket, initial, pattern, sendPing = false) {
  return new Promise((resolve, reject) => {
    let data = Buffer.from(initial);
    const timer = setTimeout(() => {
      cleanup();
      reject(new Error("Expected frame " + pattern));
    }, 3000);
    function cleanup() {
      clearTimeout(timer);
      socket.removeListener("data", append);
    }
    function append(chunk) {
      data = Buffer.concat([data, chunk]);
      if (pattern.test(data.toString())) {
        cleanup();
        resolve();
      }
    }
    socket.on("data", append);
    append(Buffer.alloc(0));
    if (sendPing) sendControl(socket, { v: 1, type: "ping" });
  });
}

function sendControl(socket, command) {
  const payload = Buffer.from(JSON.stringify(command));
  assert.ok(payload.length <= 125);
  const mask = randomBytes(4);
  const masked = Buffer.from(payload.map((byte, i) => byte ^ mask[i % 4]));
  socket.write(Buffer.concat([Buffer.from([0x81, payload.length | 0x80]), mask, masked]));
}

const post = (path, options = {}) => request(path, { ...options, method: "POST" });
let socket;
try {
  await waitFor(/Commands: pair/);
  assert.equal((await request("/health")).status, 200);
  if (checkHttp2) {
    assert.ok(secure, "HTTP/2 WebSocket check requires HTTPS");
    assert.equal(await http2ConnectWithoutSession(), 401);
  }
  if (!secure) {
    assert.equal((await post("/api/v1/device/session", { body: { id: "a" } })).status, 403);
    assert.equal((await post("/api/v1/device/register", { body: { name: "Phone" } })).status, 403);
  }
  if (checkWeb) {
    assert.match(await (await request("/")).text(), /<title>RemoteLink<\/title>/);
    assert.equal((await request("/controller.js")).status, 200);
    assert.equal((await request("/controller.css")).status, 200);
  }
  assert.equal((await upgrade("unpaired=y")).code, 401);
  child.stdin.write("pair\n");
  const [, invitation] = await waitFor(/#pair=([\dA-F]{48})/);
  assert.equal((await post("/api/v1/pair", { body: { invitation }, source: "https://other.example" })).status, 403);
  const pending = await post("/api/v1/pair", { body: { invitation } });
  assert.equal(pending.status, 200);
  const proof = cookieFrom(pending, "remotelink_pending");
  const { confirmation } = await pending.json();
  assert.equal((await post("/api/v1/pair", { body: { invitation } })).status, 400);
  let poll = await post("/api/v1/pair/status", { cookie: proof });
  assert.equal((await poll.json()).state, "pending");
  assert.equal((await upgrade(proof)).code, 401);
  child.stdin.write("approve " + confirmation + "\n");
  await waitFor(/Phone approved/);
  poll = await post("/api/v1/pair/status", { cookie: proof });
  const session = cookieFrom(poll, "remotelink_session");
  const { state: approvedState, session: browserSession } = await poll.json();
  assert.equal(approvedState, "approved");
  assert.equal(browserSession.length, 48);
  assert.equal((await request("/api/v1/session", { token: browserSession })).status, 204);
  let deviceId, privateKey;
  if (secure) {
    const keys = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
    privateKey = keys.privateKey;
    const publicKey = keys.publicKey.export({ type: "spki", format: "der" }).toString("base64");
    const registration = await post("/api/v1/device/register", {
      token: browserSession, body: { name: "Test Phone", publicKey },
    });
    assert.equal(registration.status, 200);
    ({ id: deviceId } = await registration.json());
  }
  assert.equal((await upgrade(session, "https://other.example")).code, 403);
  assert.equal((await upgrade(session)).code, 401);
  const ticketResponse = await post("/api/v1/control-ticket", { token: browserSession });
  assert.equal(ticketResponse.status, 200);
  const { ticket } = await ticketResponse.json();
  assert.equal((await upgrade(undefined, origin, ticket)).code, 401);
  assert.equal((await upgrade(session, origin, "0".repeat(48))).code, 401);
  const connection = await upgrade(session, origin, ticket);
  socket = connection.socket;
  assert.equal(connection.code, 101);
  await expectFrame(socket, connection.head, checkPresentation
    ? /"type":"ready","presentation":true,"presentationLaser":true/
    : /"type":"ready"/);
  if (checkPresentation) {
    const requestId = randomBytes(16).toString("hex");
    const result = expectFrame(socket, [], new RegExp(
      '"type":"presentation-result","requestId":"' + requestId + '","status":"accepted"'));
    // Turning off an idle laser confirms the command path without touching foreground input.
    sendControl(socket, { v: 1, type: "presentation", action: "laser-off", requestId });
    await result;
    console.log("PASS: approved WebSocket advertised the laser and acknowledged its toggle.");
  }
  await expectFrame(socket, [], /"type":"pong"/, true);
  const duplicateTicket = (await (await post("/api/v1/control-ticket", { token: browserSession })).json()).ticket;
  assert.equal((await upgrade(session, origin, duplicateTicket)).code, 409);
  socket.destroy();
  socket = undefined;
  assert.equal((await upgrade(undefined, origin, ticket)).code, 401);
  let resumed;
  for (let attempt = 0; attempt < 25; attempt++) {
    const freshTicket = (await (await post("/api/v1/control-ticket", { token: browserSession })).json()).ticket;
    resumed = await upgrade(session, origin, freshTicket);
    if (resumed.code === 101) break;
    await new Promise((resolve) => setTimeout(resolve, 40));
  }
  assert.equal(resumed.code, 101);
  socket = resumed.socket;
  const closed = new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error("Revoked socket stayed open")), 3000);
    socket.once("close", () => { clearTimeout(timer); resolve(); });
    socket.resume();
  });
  child.stdin.write("revoke\n");
  await waitFor(/Access revoked/);
  await closed;
  assert.equal((await request("/api/v1/session", { cookie: session })).status, 401);
  assert.equal((await upgrade(session)).code, 401);
  if (secure) {
    assert.equal(deviceId.length, 32);
    const challenge = await post("/api/v1/device/challenge", { body: { id: deviceId } });
    assert.equal(challenge.status, 200);
    const { nonce } = await challenge.json();
    const signature = sign("sha256", Buffer.from(deviceId + ":" + nonce),
      { key: privateKey, dsaEncoding: "ieee-p1363" }).toString("base64");
    const login = await post("/api/v1/device/session", { body: { id: deviceId, nonce, signature } });
    assert.equal(login.status, 200);
    const restoredCookie = cookieFrom(login, "remotelink_session");
    assert.equal((await post("/api/v1/device/session", { body: { id: deviceId, nonce, signature } })).status, 401);
    const { session: restored } = await login.json();
    assert.equal((await request("/api/v1/session", { token: restored })).status, 204);
    if (checkHttp2) {
      const response = await post("/api/v1/control-ticket", { token: restored });
      assert.equal(response.status, 200);
      const { ticket: h2Ticket } = await response.json();
      const h2 = await http2Upgrade(restoredCookie, h2Ticket);
      assert.equal(h2.code, 200);
      await expectFrame(h2.stream, h2.head(), /"type":"ready"/);
      await expectFrame(h2.stream, [], /"type":"pong"/, true);
      h2.stream.destroy();
      h2.client.close();
    }
    child.stdin.write("revoke-device " + deviceId + "\n");
    await waitFor(/Device revoked:/);
    assert.equal((await request("/api/v1/session", { token: restored })).status, 401);
    assert.equal((await post("/api/v1/device/challenge", { body: { id: deviceId } })).status, 401);
  }
  console.log("PASS: health, approval, one-use invitation, origin, WebSocket heartbeat, duplicate prevention, reconnect and revocation.");
  if (checkHttp2) console.log("PASS: HTTP/2 extended CONNECT rejected an unauthenticated request and accepted an approved session with ready/pong frames.");
} finally {
  socket?.destroy();
  child.kill();
}
