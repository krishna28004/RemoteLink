const INPUT_CHANNEL = "remotelink.v1";
const MOTION_CHANNEL = "remotelink.motion.v1";
const MAX_BUFFERED_MOTION_BYTES = 1024;

// The Android flutter_webrtc plugin does not map maxPacketLifeTime on all
// versions. Accept either a zero-retransmit unordered channel or a short
// packet-lifetime unordered channel for pointer movement.
export function isMotionChannel(channel) {
  if (!channel || channel.ordered) return false;
  if (channel.maxRetransmits === 0 && channel.maxPacketLifeTime === null) return true;
  if (channel.maxRetransmits === null && channel.maxPacketLifeTime === null) return true;
  return Number.isInteger(channel.maxPacketLifeTime) &&
    channel.maxPacketLifeTime > 0 && channel.maxPacketLifeTime <= 100 &&
    channel.maxRetransmits === null;
}

export async function openControlPeer({
  origin, roomId, token, role, signal, relayOnly = false, onChannel, onMotionChannel,
  onState = () => {}, onStage = () => {}, onFailure = () => {},
  prepareAnswer = () => {}, fixedMedia = false,
}) {
  if (role !== "phone" && role !== "host") throw new Error("Invalid peer role.");
  if (!/^[a-f0-9]{32}$/i.test(roomId)) throw new Error("Invalid room ID.");
  const base = new URL(origin);
  if (base.protocol !== "https:" &&
      !(base.protocol === "http:" && ["127.0.0.1", "localhost"].includes(base.hostname))) {
    throw new Error("RemoteLink signaling requires HTTPS.");
  }
  const timeout = AbortSignal.timeout(60_000);
  const setup = AbortSignal.any([timeout, ...(signal ? [signal] : [])]);
  const roomPath = "/v1/rooms/" + roomId;
  const request = async (suffix, method = "GET") => {
    const result = await fetch(new URL(roomPath + suffix, base), {
      method, headers: { Authorization: "Bearer " + token }, signal: setup,
      cache: "no-store", redirect: "error",
    });
    if (!result.ok) throw new Error("Signaling request failed (" + result.status + ").");
    return result.json();
  };
  onStage("loading-ice");
  const [{ iceServers }, { ticket }] = await Promise.all([request("/ice"), request("/signal-ticket", "POST")]);
  const peer = new RTCPeerConnection({ iceServers, iceTransportPolicy: relayOnly ? "relay" : "all" });
  const address = new URL(roomPath + "/signal", base);
  address.protocol = base.protocol === "https:" ? "wss:" : "ws:";
  onStage("opening-signaling");
  const socket = new WebSocket(address, ["remotelink.signal.v1", "ticket." + ticket]);
  let closed = false;
  let established = false;
  let dataChannel;
  let motionChannel;
  let descriptionSent = false;
  let updatingLocalDescription = false;
  let descriptionWork = Promise.resolve();
  let candidatesSent = 0;
  const pendingCandidates = [];

  const send = message => socket.send(JSON.stringify(message));
  const sendCandidate = candidate => {
    if (socket.readyState !== WebSocket.OPEN || candidatesSent >= 64) return;
    send({ type: "candidate", candidate });
    candidatesSent++;
  };
  const sendDescription = async description => {
    updatingLocalDescription = true;
    candidatesSent = 0;
    await peer.setLocalDescription(description);
    send({ type: "description", description: peer.localDescription.toJSON() });
    descriptionSent = true;
    updatingLocalDescription = false;
    for (const candidate of pendingCandidates.splice(0)) sendCandidate(candidate);
  };
  const close = () => {
    if (closed) return;
    closed = true;
    signal?.removeEventListener("abort", abort);
    timeout.removeEventListener("abort", setupExpired);
    dataChannel?.close();
    motionChannel?.close();
    peer.close();
    socket.close();
  };
  const abort = () => fail(new Error("WebRTC setup cancelled."), "cancelled");
  const setupExpired = () => fail(new Error("WebRTC setup timed out."), "setup-timeout");
  const ready = Promise.withResolvers();
  const fail = (error, reason = "peer-operation") => {
    if (closed) return;
    onFailure(reason);
    ready.reject(error);
    close();
  };
  if (setup.aborted) {
    close();
    throw setup.reason;
  }
  signal?.addEventListener("abort", abort, { once: true });
  timeout.addEventListener("abort", setupExpired, { once: true });
  peer.addEventListener("icecandidate", ({ candidate }) => {
    if (!candidate || closed) return;
    if (!descriptionSent || updatingLocalDescription) {
      if (pendingCandidates.length < 64) pendingCandidates.push(candidate.toJSON());
      return;
    }
    try { sendCandidate(candidate.toJSON()); }
    catch (error) { fail(error); }
  });
  peer.addEventListener("negotiationneeded", () => {
    if (fixedMedia || role !== "host" || !descriptionSent || closed || socket.readyState !== WebSocket.OPEN) return;
    descriptionWork = descriptionWork.then(async () => {
      if (!closed) await sendDescription(await peer.createOffer());
    }).catch(fail);
  });
  peer.addEventListener("icegatheringstatechange", () => {
    if (peer.iceGatheringState === "complete") onStage("ice-gathered");
  });
  peer.addEventListener("connectionstatechange", () => {
    const state = peer.connectionState;
    onState(state);
    if (state === "failed") fail(new Error("WebRTC connection failed."), "peer-failed");
  });
  const attach = channel => {
    if (channel.label === MOTION_CHANNEL) {
      if (motionChannel || !onMotionChannel || !isMotionChannel(channel)) {
        channel.close();
        return;
      }
      motionChannel = channel;
      const opened = () => {
        try { onMotionChannel(channel); }
        catch (error) { fail(error); }
      };
      if (channel.readyState === "open") opened();
      else channel.addEventListener("open", opened, { once: true });
      return;
    }
    if (dataChannel || channel.label !== INPUT_CHANNEL || !channel.ordered ||
        channel.maxPacketLifeTime !== null || channel.maxRetransmits !== null) {
      channel.close();
      return;
    }
    dataChannel = channel;
    const opened = () => {
      timeout.removeEventListener("abort", setupExpired);
      try {
        onChannel(channel, peer);
        established = true;
        ready.resolve({ peer, close });
      } catch (error) { fail(error); }
    };
    if (channel.readyState === "open") opened();
    else channel.addEventListener("open", opened, { once: true });
    channel.addEventListener("close", () => fail(new Error("Control channel closed."), "control-channel-closed"), { once: true });
  };
  peer.addEventListener("datachannel", ({ channel }) => attach(channel));
  socket.addEventListener("error", () => {
    onStage("signaling-error");
    if (!established) fail(new Error("Could not reach WebRTC signaling."), "signaling-error");
  });
  socket.addEventListener("close", () => {
    onStage("signaling-closed");
    if (!established) fail(new Error("WebRTC signaling closed."), "signaling-closed");
  });
  socket.addEventListener("open", async () => {
    onStage("signaling-open");
    if (role !== "phone") return;
    try {
      attach(peer.createDataChannel(INPUT_CHANNEL));
      if (onMotionChannel) attach(peer.createDataChannel(MOTION_CHANNEL, {
        ordered: false, maxPacketLifeTime: 100,
      }));
      await sendDescription(await peer.createOffer());
    } catch (error) { fail(error); }
  });
  // Preserve the order of SDP and ICE even while browser APIs resolve asynchronously.
  let inbound = Promise.resolve();
  socket.addEventListener("message", ({ data }) => {
    inbound = inbound.then(async () => {
      if (closed) return;
      const message = JSON.parse(data);
      if (message.type === "description") {
        onStage(message.description.type === "offer" ? "offer-received" : "answer-received");
        await peer.setRemoteDescription(message.description);
        onStage("remote-description");
        if (role === "host" && message.description.type === "offer") {
          prepareAnswer(peer);
          await sendDescription(await peer.createAnswer());
          onStage("answer-sent");
        }
      } else if (message.type === "candidate") {
        await peer.addIceCandidate(message.candidate);
      }
    }).catch(fail);
  });
  return ready.promise;
}

// A signaling server that substitutes either DTLS certificate changes this code.
// Both screens must show the same independently derived code before input is enabled.
export async function peerApprovalCode(peer, role, roomId) {
  const fingerprint = description => {
    const values = new Set([...description.sdp.matchAll(
      /^a=fingerprint:sha-256 ((?:[a-f0-9]{2}:){31}[a-f0-9]{2})\r?$/gim,
    )].map(match => match[1].toUpperCase()));
    if (values.size !== 1) throw new Error("Expected one WebRTC certificate fingerprint.");
    return [...values][0];
  };
  const local = fingerprint(peer.localDescription);
  const remote = fingerprint(peer.remoteDescription);
  const parts = role === "host" ? [local, remote] : [remote, local];
  const bytes = new TextEncoder().encode(["remotelink-control-v1", roomId, ...parts].join("\n"));
  const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  const digits = [...hash.slice(0, 10)].map(value => value.toString(16).padStart(2, "0")).join("").toUpperCase();
  return digits.match(/.{4}/g).join("-");
}

// Queue no extra movement while the network is backed up. This intentionally
// drops old relative deltas. Use the reliable channel for clicks and keys.
export function sendPointerMove(channel, dx, dy) {
  if (channel?.label !== MOTION_CHANNEL || channel.readyState !== "open" ||
      channel.bufferedAmount >= MAX_BUFFERED_MOTION_BYTES ||
      !Number.isInteger(dx) || !Number.isInteger(dy) ||
      Math.abs(dx) > 512 || Math.abs(dy) > 512 || (!dx && !dy)) return false;
  try {
    channel.send(JSON.stringify({ v: 1, type: "move", dx, dy }));
    return true;
  } catch (error) {
    if (error.name === "InvalidStateError" || error.name === "OperationError") return false;
    throw error;
  }
}

export async function controlPeerStats(peer) {
  const report = await peer.getStats();
  const transport = [...report.values()].find(stat => stat.type === "transport" && stat.selectedCandidatePairId);
  const pair = transport && report.get(transport.selectedCandidatePairId);
  if (!pair) return null;
  const local = report.get(pair.localCandidateId);
  const remote = report.get(pair.remoteCandidateId);
  return {
    path: local?.candidateType === "relay" || remote?.candidateType === "relay" ? "relay" : "direct",
    roundTripMs: typeof pair.currentRoundTripTime === "number" ? pair.currentRoundTripTime * 1000 : null,
    bytesSent: pair.bytesSent,
    bytesReceived: pair.bytesReceived,
  };
}
