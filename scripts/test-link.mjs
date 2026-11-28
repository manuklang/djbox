// Tests DJBOX's Ableton Link implementation over the real network protocol.
//  1. Always: two independent DJBOX peers (discovery, session join, tempo, phase, bye-bye).
//  2. Optional interop with Ableton's reference peer (LinkHutSilent from the Link SDK):
//       LINKHUT=/path/to/LinkHutSilent node scripts/test-link.mjs
import { spawn } from 'node:child_process';
import { LinkPeer, nowMicros } from '../main/link.mjs';

let fail = 0;
const check = (ok, msg) => { console.log(`${ok ? 'OK  ' : 'FAIL'} ${msg}`); if (!ok) fail++; };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const waitFor = async (fn, ms = 4000) => { const t0 = Date.now(); while (Date.now() - t0 < ms) { if (fn()) return true; await sleep(20); } return false; };
const phaseDiff = (a, b) => ((((a - b) % 4) + 6) % 4) - 2; // wrap to [-2, 2)

// ---------- 1. DJBOX <-> DJBOX ----------
{
  const a = new LinkPeer({ bpm: 124 });
  await a.start();
  a.forceBeatAt(1.25);
  await sleep(1200); // a's session is older
  const b = new LinkPeer({ bpm: 140 });
  await b.start();
  check(await waitFor(() => a.numPeers() === 1 && b.numPeers() === 1, 6000), `peers discover each other (${a.numPeers()}/${b.numPeers()})`);
  check(await waitFor(() => b.sessionId.equals(a.sessionId) && Math.abs(b.bpm - 124) < 1e-3, 4000), `newer peer joins the older session and adopts 124 BPM (${b.bpm})`);
  await sleep(200);
  const t = nowMicros();
  const d = phaseDiff(b.beatAt(t), a.beatAt(t));
  check(Math.abs(d) < 0.01, `beat phase identical after clock measurement (${(d * 60000 / 124).toFixed(2)} ms)`);
  b.setTempo(128.5);
  check(await waitFor(() => Math.abs(a.bpm - 128.5) < 1e-3, 2000), `tempo change propagates (${a.bpm})`);
  await sleep(100);
  const t2 = nowMicros();
  const d2 = phaseDiff(b.beatAt(t2), a.beatAt(t2));
  check(Math.abs(d2) < 0.01, `phase continuous across tempo change (${(d2 * 60000 / 128.5).toFixed(2)} ms)`);
  b.stop();
  check(await waitFor(() => a.numPeers() === 0, 3000), 'bye-bye removes the peer immediately');
  a.stop();
  await sleep(200);
}

// ---------- 2. optional: interop with Ableton's LinkHutSilent ----------
const bin = process.env.LINKHUT;
if (!bin) {
  console.log('(LINKHUT not set – interop test with Ableton reference peer skipped)');
} else {
  const hut = spawn(bin, [], { stdio: ['pipe', 'pipe', 'inherit'] });
  let last = null, buf = '';
  hut.stdout.on('data', (chunk) => {
    buf += chunk.toString();
    const parts = buf.split(/[\r\n]/);
    buf = parts.pop();
    for (const line of parts) {
      const m = line.match(/^(yes|no)\s*\|\s*(\d+)\s*\|\s*([\d.]+)\s*\|.*\|\s*([\d.]+)\s*\|\s*(-?[\d.]+)\s*\|/);
      if (m) last = { t: nowMicros(), enabled: m[1] === 'yes', peers: +m[2], bpm: +m[4], beats: +m[5] };
    }
  });
  const key = (k) => hut.stdin.write(k);
  await waitFor(() => last);
  if (last && !last.enabled) { key('a'); await waitFor(() => last.enabled); }
  check(!!last?.enabled, `LinkHut running (${last?.bpm} BPM)`);
  await sleep(1500);
  const peer = new LinkPeer({ bpm: 133 });
  await peer.start();
  check(await waitFor(() => last.peers >= 1 && peer.numPeers() >= 1, 6000), `DJBOX and LinkHut see each other (${last.peers}/${peer.numPeers()})`);
  check(await waitFor(() => Math.abs(peer.bpm - last.bpm) < 0.01, 4000), `DJBOX adopts the LinkHut session tempo (${peer.bpm.toFixed(2)})`);
  await sleep(300);
  const ph = async () => { const ds = []; for (let i = 0; i < 21; i++) { await sleep(51); ds.push(phaseDiff(peer.beatAt(last.t), last.beats)); } return ds.sort((x, y) => x - y)[10]; };
  const m1 = await ph();
  check(Math.abs(m1) < 0.06, `beat phase matches LinkHut (${(m1 * 60000 / peer.bpm).toFixed(1)} ms, print jitter included)`);
  key('e');
  check(await waitFor(() => last.bpm > 120.5 && Math.abs(peer.bpm - last.bpm) < 0.01, 3000), `LinkHut tempo change arrives (${peer.bpm.toFixed(2)})`);
  peer.setTempo(126.5);
  check(await waitFor(() => Math.abs(last.bpm - 126.5) < 0.01, 3000), `DJBOX tempo change arrives at LinkHut (${last.bpm})`);
  await sleep(400);
  const m2 = await ph();
  check(Math.abs(m2) < 0.06, `phase still aligned after tempo change (${(m2 * 60000 / peer.bpm).toFixed(1)} ms)`);
  peer.stop();
  check(await waitFor(() => last.peers === 0, 3000), 'LinkHut drops DJBOX after bye-bye');
  key('q');
  setTimeout(() => hut.kill(), 300);
  await sleep(500);
}
process.exit(fail ? 1 : 0);
