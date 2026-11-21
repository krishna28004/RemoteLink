import assert from "node:assert/strict";
import { generateKeyPairSync, randomBytes, sign } from "node:crypto";
import { spawn } from "node:child_process";
import { mkdtemp } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { once } from "node:events";
import http from "node:http";

const root = await mkdtemp(join(tmpdir(), "remotelink-signaling-"));
const provisionKey = randomBytes(32).toString("hex");
const instance = spawn("dotnet", [
  process.argv[2] ?? "remote-signaling/bin/Release/net10.0/RemoteLink.Signaling.dll"
], {
  windowsHide: true, stdio: "ignore",
  env: {
    ...process.env,
    LOCALAPPDATA: root,
    RemoteLink__SignalingPort: "5098",
    RemoteLink__EnableDesktopPilot: "true",
    RemoteLink__ProvisionKey: provisionKey,
    RemoteLink__RegistryPath: join(root, "registry.json")
  }
});
const base = "http://127.0.0.1:5098";
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
const sockets = [];

async function call(path, { method = "POST", token, body } = {}) {
  const response = await fetch(base + path, {
    method,
    headers: {
      ...(token && { Authorization: "Bearer " + token }),
      ...(body && { "Content-Type": "application/json" })
    },
    body: body && JSON.stringify(body)
  });
  assert(response.ok, method + " " + path.split("/").slice(0,4).join("/") + " returned " + response.status);
  if (response.status !== 204) return response.json();
}

function identity() {
  const { publicKey, privateKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  return {
    deviceId: randomBytes(16).toString("hex").toUpperCase(),
    publicKey: publicKey.export({ format: "der", type: "spki" }).toString("base64"),
    sign: text => sign("sha256", Buffer.from(text), {
      key: privateKey, dsaEncoding: "ieee-p1363"
    }).toString("base64")
  };
}

async function authenticate(kind, device, pcId) {
  const prefix = "/v1/devices/" + kind;
  const deviceFields = {
    deviceId: device.deviceId,
    ...(pcId && { pcId })
  };
  const { nonce } = await call(prefix + "/challenge", {
    body: { ...deviceFields, publicKey: device.publicKey }
  });
  const subject = pcId ? pcId + ":" + device.deviceId : device.deviceId;
  const { credential } = await call(prefix + "/complete", {
    body: {
      ...deviceFields,
      nonce,
      signature: device.sign("remotelink-" + kind + "-enroll-v1\n" + subject + "\n" + nonce)
    }
  });
  return credential;
}

async function connect(room, token) {
  const { ticket } = await call(room + "/signal-ticket", { token });
  const ws = new WebSocket(base.replace("http:", "ws:") + room + "/signal",
    ["remotelink.signal.v1", "ticket." + ticket]);
  sockets.push(ws);
  await once(ws, "open", { signal: AbortSignal.timeout(5000) });
  return ws;
}

try {
  for (let i = 0; ; i++) {
    if (instance.exitCode !== null) throw Error("Isolated signaling service exited");
    try { await call("/health", { method: "GET" }); break; }
    catch (error) { if (i === 150) throw error; await wait(200); }
  }
  const pc = identity();
  const phone = identity();
  const pcToken = await authenticate("pc", pc);
  await call("/v1/devices/phone", {
    token: pcToken, body: { pcId: pc.deviceId, deviceId: phone.deviceId, publicKey: phone.publicKey }
  });
  const phoneToken = await authenticate("phone", phone, pc.deviceId);
  await call("/v1/devices/pc/presence", { method: "PUT", token: pcToken, body: { online: true } });
  const requests = "/v1/connections/" + pc.deviceId;
  const request = await call(requests, { token: phoneToken });
  const room = await call("/v1/rooms", { token: pcToken });
  await call(requests + "/" + request.id + "/room", {
    method: "PUT", token: pcToken, body: { roomId: room.id, hostToken: room.hostToken }
  });
  const path = "/v1/rooms/" + room.id;
  const joined = await call(path + "/join", { token: room.invitation });
  const originTicket = (await call(path + "/signal-ticket", { token: room.hostToken })).ticket;
  const rejectedOrigin = await new Promise((resolve, reject) => {
    const request = http.request({
      host: "127.0.0.1", port: 5098, path: path + "/signal",
      headers: {
        Connection: "Upgrade", Upgrade: "websocket",
        "Sec-WebSocket-Version": "13",
        "Sec-WebSocket-Key": randomBytes(16).toString("base64"),
        "Sec-WebSocket-Protocol": "remotelink.signal.v1, ticket." + originTicket,
        Origin: "https://evil.example"
      }
    }, response => { resolve(response.statusCode); response.resume(); });
    request.on("error", reject);
    request.end();
  });
  assert.equal(rejectedOrigin, 403);
  const host = await connect(path, room.hostToken);
  const mobile = await connect(path, joined.phoneToken);
  const offer = once(host, "message", { signal: AbortSignal.timeout(5000) });
  mobile.send(JSON.stringify({ type: "description", description: { type: "offer", sdp: "v=0\r\n" } }));
  assert.equal(JSON.parse((await offer)[0].data).description.type, "offer");
  console.log("PASS: authenticated phone offer reached Windows");
  const answer = once(mobile, "message", { signal: AbortSignal.timeout(5000) });
  host.send(JSON.stringify({ type: "candidate", candidate: { candidate: "", sdpMid: "0", sdpMLineIndex: 0 } }));
  host.send(JSON.stringify({ type: "description", description: { type: "answer", sdp: "v=0\r\n" } }));
  assert.equal(JSON.parse((await answer)[0].data).description.type, "answer");
  console.log("PASS: authenticated signaling forwards SDP after Chromium's end-of-candidates marker");

  const revocationsBefore = await call("/v1/devices/pc/" + pc.deviceId + "/revocations",
    { method: "GET", token: pcToken });
  assert.deepEqual(revocationsBefore.phoneIds, []);
  const closed = Promise.all([
    once(host, "close", { signal: AbortSignal.timeout(5000) }),
    once(mobile, "close", { signal: AbortSignal.timeout(5000) })
  ]);
  const revoked = await fetch(base + "/v1/devices/phone/" + phone.deviceId, {
    method: "DELETE", headers: { Authorization: "Bearer " + pcToken }
  });
  assert.equal(revoked.status, 204);
  await closed;
  const revocations = await call("/v1/devices/pc/" + pc.deviceId + "/revocations",
    { method: "GET", token: pcToken });
  assert(revocations.phoneIds.includes(phone.deviceId));
  const roomAfterRevoke = await fetch(base + path, {
    headers: { Authorization: "Bearer " + room.hostToken }
  });
  assert.equal(roomAfterRevoke.status, 404);
  const reconnect = await fetch(base + requests, {
    method: "POST", headers: { Authorization: "Bearer " + phoneToken }
  });
  assert.equal(reconnect.status, 401);
  console.log("PASS: revocation closed the active room and rejected the revoked phone");

  const secondPc = identity();
  await authenticate("pc", secondPc);
  const revokedPc = await fetch(base + "/v1/devices/pc/" + secondPc.deviceId, {
    method: "DELETE", headers: { Authorization: "Bearer " + provisionKey }
  });
  assert.equal(revokedPc.status, 204);
  const revokedPcChallenge = await fetch(base + "/v1/devices/pc/challenge", {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ deviceId: secondPc.deviceId, publicKey: secondPc.publicKey })
  });
  assert.equal(revokedPcChallenge.status, 401);
  console.log("PASS: operator PC revocation is durable and rejects re-enrollment");
} finally {
  for (const socket of sockets) socket.close();
  instance.kill();
}
