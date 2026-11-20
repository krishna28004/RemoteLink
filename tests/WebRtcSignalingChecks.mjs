import assert from "node:assert/strict";
import { generateKeyPairSync, randomBytes, sign } from "node:crypto";
import { spawn } from "node:child_process";
import { mkdtemp } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { once } from "node:events";
import { request as httpRequest } from "node:http";

const root = await mkdtemp(join(tmpdir(), "remotelink-signaling-"));
const instance = spawn("dotnet", [
  process.argv[2] ?? "remote-signaling/bin/Release/net10.0/RemoteLink.Signaling.dll"
], {
  windowsHide: true, stdio: "ignore",
  env: {
    ...process.env,
    LOCALAPPDATA: root,
    RemoteLink__SignalingPort: "5098",
    RemoteLink__EnableDesktopPilot: "true",
    RemoteLink__ProvisionKey: randomBytes(32).toString("hex"),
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

function rejectedUpgrade(room, headers) {
  return new Promise((resolve, reject) => {
    const request = httpRequest(base + room + "/signal", {
      headers: {
        Connection: "Upgrade",
        Upgrade: "websocket",
        "Sec-WebSocket-Key": randomBytes(16).toString("base64"),
        "Sec-WebSocket-Version": "13",
        ...headers
      }
    }, response => {
      response.resume();
      resolve(response.statusCode);
    });
    request.on("upgrade", (_, socket) => {
      socket.destroy();
      reject(new Error("Unexpected WebSocket upgrade"));
    });
    request.on("error", reject);
    request.setTimeout(5000, () => request.destroy(new Error("Upgrade timed out")));
    request.end();
  });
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
    catch (error) { if (i === 30) throw error; await wait(200); }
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
  assert.equal(await rejectedUpgrade(path, {
    Origin: "https://unlisted.example",
    Host: "unlisted.example",
    "X-Forwarded-Host": "unlisted.example",
    "X-Forwarded-Proto": "https"
  }), 403);
  assert.equal(await rejectedUpgrade(path, { Origin: base }), 401);
  assert.equal(await rejectedUpgrade(path, {}), 401);
  console.log("PASS: browser origin allowlist and mandatory session tickets");
  const joined = await call(path + "/join", { token: room.invitation });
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
} finally {
  for (const socket of sockets) socket.close();
  instance.kill();
}
