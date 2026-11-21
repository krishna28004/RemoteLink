import assert from "node:assert/strict";
import { isMotionChannel } from "../remote-signaling/webrtc.mjs";

const cases = [
  [{ ordered: false, maxRetransmits: 0, maxPacketLifeTime: null }, true, "Android zero-retransmit unordered"],
  [{ ordered: false, maxRetransmits: null, maxPacketLifeTime: 100 }, true, "browser 100 ms lifetime unordered"],
  [{ ordered: false, maxRetransmits: null, maxPacketLifeTime: null }, true, "plugin fallback unordered"],
  [{ ordered: true, maxRetransmits: 0, maxPacketLifeTime: null }, false, "ordered channel rejected"],
  [{ ordered: false, maxRetransmits: 3, maxPacketLifeTime: null }, false, "retransmitting channel rejected"],
  [{ ordered: false, maxRetransmits: null, maxPacketLifeTime: 500 }, false, "long-lived channel rejected"],
  [{ ordered: false, maxRetransmits: 0, maxPacketLifeTime: 100 }, false, "ambiguous configuration rejected"]
];

for (const [channel, expected, name] of cases) {
  assert.equal(isMotionChannel(channel), expected, name);
}
console.log("PASS: motion-channel validation accepts both supported Android/browser configurations");
