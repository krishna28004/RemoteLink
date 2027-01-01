import { spawn } from "node:child_process";
import { mkdtemp, readFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
// Requires a private JSON array of RTCIceServer entries with temporary TURN credentials.
if (!process.env.REMOTELINK_ICE_FILE) {
  console.error("Set REMOTELINK_ICE_FILE to a private temporary ICE configuration file.");
  process.exit(2);
}
let iceServers;
try { iceServers = JSON.parse(await readFile(process.env.REMOTELINK_ICE_FILE,"utf8")); }
catch { console.error("Cannot read the private ICE configuration."); process.exit(2); }
if (!Array.isArray(iceServers) || !iceServers.some(s =>
  [s.urls].flat().some(u=>typeof u==="string" && /^turns?:/.test(u)) && s.username && s.credential)) {
  console.error("A TURN server with temporary credentials is required.");
  process.exit(2);
}
const profile = await mkdtemp(join(tmpdir(), "remotelink-edge-"));
const edge = spawn("C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe", [
  "--headless=new", "--remote-debugging-port=0", "--no-first-run",
  "--user-data-dir=" + profile, "about:blank"
], {windowsHide:true, stdio:"ignore"});
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
let socket;
try {
  let port;
  for (let n=0; n<100 && !port; n++) {
    try { port = (await readFile(join(profile,"DevToolsActivePort"),"utf8")).split("\n")[0]; } catch {}
    if (!port) await wait(150);
  }
  if (!port) throw Error("Edge test debugger failed to start");
  const pages = await fetch("http://127.0.0.1:" + port + "/json/list").then(r=>r.json());
  const page = pages.find(p=>p.type==="page" && p.url==="about:blank");
  socket = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((resolve,reject)=>{
    socket.addEventListener("open",resolve,{once:true});
    socket.addEventListener("error",reject,{once:true});
  });
  const run = async (iceServers) => {
    const assert = (value, reason) => { if (!value) throw Error(reason); };
    const awaitCondition = async (condition, reason) => {
      for (let n=0; n<400; n++) {
        if (condition()) return;
        await new Promise(resolve=>setTimeout(resolve,50));
      }
      throw Error(reason);
    };
    const phone = new RTCPeerConnection({iceServers,iceTransportPolicy:"relay"});
    const host = new RTCPeerConnection({iceServers,iceTransportPolicy:"relay"});
    const control = phone.createDataChannel("remotelink.v1");
    let hostControl;
    let lastMessage;
    host.ondatachannel = ({channel}) => {
      hostControl=channel;
      channel.onmessage=event=>lastMessage=event.data;
    };
    phone.addTransceiver("video",{direction:"recvonly"});
    const video = document.createElement("video");
    video.muted = true;
    video.autoplay = true;
    await awaitCondition(()=>document.body!=null,"browser test document did not load");
    document.body.append(video);
    let trackEvents = 0;
    let frames = 0;
    let streamless = false;
    phone.ontrack = ({track,streams}) => {
      trackEvents++;
      streamless = streams.length === 0;
      video.srcObject = streams[0] ?? new MediaStream([track]);
      const frame = () => { frames++; video.requestVideoFrameCallback(frame); };
      video.requestVideoFrameCallback(frame);
    };
    const gather = async peer => awaitCondition(()=>peer.iceGatheringState==="complete", "ICE gather timed out");
    await phone.setLocalDescription(await phone.createOffer());
    await gather(phone);
    await host.setRemoteDescription(phone.localDescription);
    const slot = host.getTransceivers().find(t=>t.receiver.track.kind==="video");
    assert(slot, "offered transceiver absent");
    slot.direction="sendonly";
    slot.sender.setStreams(new MediaStream());
    await host.setLocalDescription(await host.createAnswer());
    await gather(host);
    await phone.setRemoteDescription(host.localDescription);
    await awaitCondition(()=>control.readyState==="open" && hostControl?.readyState==="open", "control did not open");
    assert(trackEvents===1 && frames===0, "receiver should have one dormant track");
    const canvas = document.createElement("canvas");
    canvas.width=320;
    canvas.height=180;
    const ctx=canvas.getContext("2d");
    let step=0;
    const draw = () => { ctx.fillStyle=step++%2 ? "blue" : "green"; ctx.fillRect(0,0,320,180); };
    draw();
    const painter=setInterval(draw,80);
    try {
      const source=canvas.captureStream(12).getVideoTracks()[0];
      await slot.sender.replaceTrack(source);
      await awaitCondition(()=>frames>=5, "no decoded/rendered RTP frames");
      const firstFrames=frames;
      const stats=await phone.getStats();
      // Verify the selected pair on the receiving peer without exposing addresses.
      const transport=[...stats.values()].find(s=>s.type==="transport" && s.selectedCandidatePairId);
      const pair=stats.get(transport?.selectedCandidatePairId);
      const local=stats.get(pair?.localCandidateId);
      const remote=stats.get(pair?.remoteCandidateId);
      assert(local?.candidateType==="relay" && remote?.candidateType==="relay", "selected pair is not relay-only");
      const inbound=[...stats.values()].find(r=>r.type==="inbound-rtp" && r.kind==="video");
      const codec=stats.get(inbound.codecId)?.mimeType;
      await slot.sender.replaceTrack(null);
      source.stop();
      control.send("control-after-stop");
      await awaitCondition(()=>lastMessage==="control-after-stop","control stopped with media");
      const second=canvas.captureStream(12).getVideoTracks()[0];
      await slot.sender.replaceTrack(second);
      await awaitCondition(()=>frames>=firstFrames+8,"video did not resume");
      assert(trackEvents===1,"media restart created another receiver track");
      const beforeRestart=frames;
      phone.restartIce();
      const restartOffer=await phone.createOffer({iceRestart:true});
      await phone.setLocalDescription(restartOffer);
      await new Promise(resolve=>setTimeout(resolve,200));
      await gather(phone);
      await host.setRemoteDescription(restartOffer);
      await host.setLocalDescription(await host.createAnswer());
      await new Promise(resolve=>setTimeout(resolve,200));
      await gather(host);
      await phone.setRemoteDescription(host.localDescription);
      await awaitCondition(()=>phone.connectionState==="connected","ICE restart did not reconnect");
      await awaitCondition(()=>frames>=beforeRestart+5,"video did not survive ICE restart");
      control.send("control-after-ice-restart");
      await awaitCondition(()=>lastMessage==="control-after-ice-restart","control lost after ICE restart");
      second.stop();
      return {relayOnly:true, protocol:local.protocol, codec, firstFrames, totalFrames:frames, packetsReceived:inbound.packetsReceived, framesDecoded:inbound.framesDecoded, peer:phone.connectionState, control:control.readyState, iceRestart:true, streamless};
    } finally { clearInterval(painter); phone.close(); host.close(); }
  };
  const result = await new Promise((resolve,reject)=>{
    const timer = setTimeout(()=>reject(Error("WebRTC browser harness timed out")),90000);
    socket.addEventListener("message",({data})=>{
      const msg=JSON.parse(data);
      if (msg.id!==1) return;
      clearTimeout(timer);
      if (msg.result?.exceptionDetails) reject(Error(msg.result.exceptionDetails.exception?.description ?? "Browser test failed"));
      else resolve(msg.result?.result?.value);
    });
    socket.send(JSON.stringify({id:1,method:"Runtime.evaluate",params:{expression:"(" + run.toString() + ")(" + JSON.stringify(iceServers) + ")",awaitPromise:true,returnByValue:true}}));
  });
  if (!result) throw Error("No results returned");
  console.log(JSON.stringify(result));
} finally { socket?.close(); edge.kill(); }
