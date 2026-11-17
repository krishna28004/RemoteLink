import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { generateKeyPairSync, randomBytes, sign } from "node:crypto";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

const dotnet = process.argv[2];
if (!dotnet) throw new Error("Usage: node scripts/RegistryApiCheck.mjs <dotnet.exe>");
const root = new URL("..", import.meta.url).pathname.replace(/^\//, "").replaceAll("%20", " ");
const work = await mkdtemp(join(tmpdir(), "remotelink-registry-api-"));
const origin = "http://127.0.0.1:5197";
const pcId = randomBytes(16).toString("hex").toUpperCase();
const phoneId = randomBytes(16).toString("hex").toUpperCase();
const pc = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
const phone = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
const pcPublic = pc.publicKey.export({ type: "spki", format: "der" }).toString("base64");
const phonePublic = phone.publicKey.export({ type: "spki", format: "der" }).toString("base64");
const child = spawn(dotnet, ["run", "--no-build", "--project", "remote-signaling/RemoteLink.Signaling.csproj"], {
  cwd: root,
  env: {
    ...process.env,
    RemoteLink__ProvisionKey: randomBytes(32).toString("hex"),
    RemoteLink__TurnSecret: randomBytes(32).toString("hex"),
    RemoteLink__TurnHost: "turn.example.test",
    RemoteLink__BrowserOrigin: origin,
    RemoteLink__SignalingPort: "5197",
    RemoteLink__EnableDesktopPilot: "true",
    RemoteLink__RegistryPath: join(work, "devices.json"),
  },
  stdio: "ignore",
});
try {
  let ready = false;
  for (let i = 0; i < 100; i++) {
    try { ready = (await fetch(origin + "/health")).ok; } catch {}
    if (ready) break;
    await new Promise(resolve => setTimeout(resolve, 200));
  }
  assert(ready, "signaling service did not start");
  const post = (path, body, token) => fetch(origin + path, {
    method: "POST", headers: { "Content-Type": "application/json", ...(token ? { Authorization: "Bearer " + token } : {}) },
    body: JSON.stringify(body),
  });
  const completePc = await post("/v1/devices/pc/challenge", { deviceId: pcId, publicKey: pcPublic });
  assert.equal(completePc.status, 200);
  const { nonce: pcNonce } = await completePc.json();
  const pcTranscript = `remotelink-pc-enroll-v1\n${pcId}\n${pcNonce}`;
  const pcSignature = sign("sha256", Buffer.from(pcTranscript), { key: pc.privateKey, dsaEncoding: "ieee-p1363" }).toString("base64");
  const pcLogin = await post("/v1/devices/pc/complete", { deviceId: pcId, nonce: pcNonce, signature: pcSignature });
  assert.equal(pcLogin.status, 200);
  const { credential: pcCredential } = await pcLogin.json();
  const openedRoom = await fetch(origin + "/v1/rooms", { method: "POST", headers: { Authorization: "Bearer " + pcCredential } });
  assert.equal(openedRoom.status, 200, "authenticated PC can create a pilot room");
  const deniedRoom = await fetch(origin + "/v1/rooms", { method: "POST" });
  assert.equal(deniedRoom.status, 401, "unauthenticated room creation is rejected");
  const bind = await post("/v1/devices/phone", { pcId, deviceId: phoneId, publicKey: phonePublic }, pcCredential);
  assert.equal(bind.status, 204);
  const phoneChallenge = await post("/v1/devices/phone/challenge", { pcId, deviceId: phoneId, publicKey: phonePublic });
  assert.equal(phoneChallenge.status, 200);
  const { nonce: phoneNonce } = await phoneChallenge.json();
  const phoneTranscript = `remotelink-phone-enroll-v1\n${pcId}:${phoneId}\n${phoneNonce}`;
  const phoneSignature = sign("sha256", Buffer.from(phoneTranscript), { key: phone.privateKey, dsaEncoding: "ieee-p1363" }).toString("base64");
  const phoneLogin = await post("/v1/devices/phone/complete", { pcId, deviceId: phoneId, nonce: phoneNonce, signature: phoneSignature });
  assert.equal(phoneLogin.status, 200);
  const { credential: phoneCredential } = await phoneLogin.json();
  const online = await fetch(origin + "/v1/devices/pc/" + pcId + "/presence", { headers: { Authorization: "Bearer " + phoneCredential } });
  assert.equal(online.status, 200);
  assert.equal((await online.json()).online, true);
  const revoke = await fetch(origin + "/v1/devices/phone/" + phoneId, { method: "DELETE", headers: { Authorization: "Bearer " + pcCredential } });
  assert.equal(revoke.status, 204);
  const afterRevoke = await post("/v1/devices/phone/challenge", { pcId, deviceId: phoneId, publicKey: phonePublic });
  assert.equal(afterRevoke.status, 401);
  console.log("RegistryApiCheck passed: PC enrollment, authenticated room creation, phone binding/login, presence and revocation.");
} finally {
  child.kill();
  await rm(work, { recursive: true, force: true });
}
