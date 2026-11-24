import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import net from "node:net";

const assembly = process.argv[2] ?? "remote-signaling/bin/Release/net10.0/RemoteLink.Signaling.dll";
const root = await mkdtemp(join(tmpdir(), "remotelink-render-check-"));
const provisionKey = randomBytes(32).toString("hex");
let service;
let missingDatabase;
try {
  const port = await unusedPort();
  service = spawn("dotnet", [assembly], {
    windowsHide: true,
    stdio: ["ignore", "ignore", "pipe"],
    env: {
      ...process.env,
      ASPNETCORE_ENVIRONMENT: "Development",
      LOCALAPPDATA: root,
      RENDER: "true",
      PORT: String(port),
      RemoteLink__ProvisionKey: provisionKey,
      RemoteLink__RegistryPath: join(root, "devices.json")
    }
  });
  let serviceStderr = "";
  service.stderr.setEncoding("utf8");
  service.stderr.on("data", chunk => { serviceStderr += chunk; });

  const address = `http://127.0.0.1:${port}/health`;
  let health;
  const deadline = Date.now() + 15_000;
  while (Date.now() < deadline) {
    if (service.exitCode !== null) {
      throw new Error("Signaling process exited before the Render port health check: " +
        serviceStderr.replaceAll(provisionKey, "[redacted]").slice(-2500));
    }
    try {
      const response = await fetch(address, { signal: AbortSignal.timeout(1000) });
      if (response.ok) {
        health = await response.json();
        break;
      }
    } catch { /* Wait briefly for Kestrel startup. */ }
    await new Promise(resolve => setTimeout(resolve, 150));
  }
  assert.deepEqual(health, { status: "ready", registry: "ready", turnConfigured: false });
  console.log("PASS: service binds to Render PORT and reports healthy local registry");
  const stopped = once(service, "exit");
  service.kill();
  await stopped;
  service = undefined;

  missingDatabase = spawn("dotnet", [assembly], {
    windowsHide: true,
    stdio: ["ignore", "ignore", "pipe"],
    env: {
      ...process.env,
      ASPNETCORE_ENVIRONMENT: "Production",
      RENDER: "true",
      PORT: String(await unusedPort()),
      RemoteLink__ProvisionKey: provisionKey,
      RemoteLink__BrowserOrigin: "https://remotelink-check.onrender.com",
      RemoteLink__RequireSignalOrigin: "true"
    }
  });
  const missingDatabaseExit = once(missingDatabase, "exit");
  let stderr = "";
  missingDatabase.stderr.setEncoding("utf8");
  missingDatabase.stderr.on("data", chunk => { stderr += chunk; });
  let failTimeout;
  const [code] = await Promise.race([
    missingDatabaseExit,
    new Promise((_, reject) => { failTimeout = setTimeout(() => reject(new Error("Production validation process did not exit.")), 10_000); })
  ]);
  clearTimeout(failTimeout);
  assert.notEqual(code, 0, "Production must refuse ephemeral JSON-only registry configuration.");
  assert.match(stderr, /RemoteLink__RegistryConnectionString/);
  assert.doesNotMatch(stderr, /render-check-only-secret/);
  console.log("PASS: production startup fails closed without durable registry configuration");
  missingDatabase = undefined;
} finally {
  for (const child of [service, missingDatabase]) {
    if (child && child.exitCode === null) {
      const stopped = once(child, "exit");
      child.kill();
      await stopped;
    }
  }
  await rm(root, { recursive: true, force: true });
}

async function unusedPort() {
  const probe = net.createServer();
  await new Promise((resolve, reject) => {
    probe.once("error", reject);
    probe.listen(0, "127.0.0.1", resolve);
  });
  const { port } = probe.address();
  await new Promise(resolve => probe.close(resolve));
  return port;
}
