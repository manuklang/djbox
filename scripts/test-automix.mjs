// Tests structure detection and Auto-Mix transition planning on the synthetic tracks.
import fs from 'node:fs';
import path from 'node:path';
import { analyze } from '../renderer/js/analysis/analyzer-worker.js';
import { analyzeStructure, keyScore, bpmDistance } from '../renderer/js/automix/structure.js';
import { AutoMix } from '../renderer/js/automix/automix.js';

if (!fs.existsSync('test-audio')) await import('./make-test-audio.mjs');
const readWav = (f) => {
  const b = fs.readFileSync(path.join('test-audio', f));
  const n = (b.length - 44) / 4, mono = new Float32Array(n);
  for (let i = 0; i < n; i++) mono[i] = (b.readInt16LE(44 + i * 4) + b.readInt16LE(46 + i * 4)) / 65536;
  return analyze(mono, b.readUInt32LE(24));
};
let fail = 0;
const check = (ok, msg) => { console.log(`${ok ? 'OK  ' : 'FAIL'} ${msg}`); if (!ok) fail++; };

const A = readWav('Test Artist - Night Drive (124 Am).wav');
const B = readWav('Demo Crew - Sunrise (128 C).wav');
const C = readWav('Liquid Unit - Rain (174 Em).wav');
for (const [name, a] of [['Night Drive', A], ['Sunrise', B], ['Rain', C]]) {
  const s = analyzeStructure(a);
  console.log(`  ${name}: bars=${s.nBars} intro→${s.introEnd} outro@${s.outroStart} energy=${s.energy} breakdowns=${JSON.stringify(s.breakdowns)}`);
  check(s.introEnd === 8, `${name}: intro detected (8 bars)`);
  check(s.outroStart >= s.nBars - 9 && s.outroStart <= s.nBars - 6, `${name}: outro detected near the last 8 bars`);
}
check(keyScore('8A', '8B') === 2 && keyScore('8A', '9A') === 2 && keyScore('8A', '3B') === -2, 'Camelot relations');
check(Math.abs(bpmDistance(124, 128) - 0.03125) < 1e-6 && bpmDistance(87, 174) < 1e-9, 'tempo distance incl. half/double time');

// planner with mock decks
const mockDeck = (a, track, pos = 5) => ({
  analysis: a, track, name: 'A', index: 0, autoMark: null,
  bpm: () => a.bpm, currentBpm: () => a.bpm, tempoRatio: () => 1, position: () => pos,
});
const am = new AutoMix({ decks: [] });
am.cur = mockDeck(A, { energy: 6 });
am.next = mockDeck(B, { energy: 6 });
let p = am.makePlan(am.cur, am.next);
console.log('  plan A→B', { style: p.style, bars: p.bars, swap: p.swap, outBar: p.outBar, inBar: p.inBar, sync: p.sync });
check(p.style === 'blend', '124 Am → 128 C: bass-swap blend (compatible key, 3 % tempo)');
check(p.outBar % 4 === 0 && p.outBar + p.bars <= p.sOut.nBars, 'mix-out is phrase aligned and fits before the track ends');
check(p.sync, 'incoming deck is tempo-synced');
const swapBarIn = p.inBar + p.bars * p.swap;
check(Math.abs(swapBarIn - p.sIn.introEnd) <= 4, `bass swap lands on the incoming bass entry (bar ${swapBarIn} vs ${p.sIn.introEnd})`);
am.next = mockDeck(C, { energy: 7 });
p = am.makePlan(am.cur, am.next);
console.log('  plan A→C', { style: p.style, bars: p.bars, sync: p.sync });
check(p.style === 'echo' && !p.sync, '124 → 174 BPM: echo-out without sync');
// curves: blend automation values at key points
am.next = mockDeck(B, { energy: 6 });
p = am.makePlan(am.cur, am.next);
const log = new Map();
am.setCtl = (d, k, v) => log.set(`${d === am.cur ? 'out' : 'in'}.${k}`, v);
am.cur.channel = am.next.channel = { fx: {} };
am.automate(0.01, 0, p.bars * 4);
check(log.get('in.low') === 0 && log.get('out.low') === 0.5 && log.get('in.fader') < 0.1, 'start: incoming bass killed, fader down; outgoing full');
am.automate(p.swap + 2 / (p.bars * 4), 0, p.bars * 4);
check(log.get('in.low') === 0.5 && log.get('out.low') === 0, 'after swap: basses exchanged');
am.automate(1, 0, p.bars * 4);
check(log.get('out.fader') === 0 && log.get('out.filter') > 0.3, 'end: outgoing faded out with high-pass');
process.exit(fail ? 1 : 0);
