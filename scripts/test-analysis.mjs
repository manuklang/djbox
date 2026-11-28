// Verifies BPM / beat grid / key detection on the synthetic test tracks.
import fs from 'node:fs';
import path from 'node:path';
import { analyze } from '../renderer/js/analysis/analyzer-worker.js';

if (!fs.existsSync('test-audio')) await import('./make-test-audio.mjs');

function readWav(file) {
  const b = fs.readFileSync(file);
  const sr = b.readUInt32LE(24);
  const n = (b.length - 44) / 4;
  const mono = new Float32Array(n);
  for (let i = 0; i < n; i++) mono[i] = (b.readInt16LE(44 + i * 4) + b.readInt16LE(46 + i * 4)) / 65536;
  return { mono, sr };
}

const expect = [
  ['Test Artist - Night Drive (124 Am).wav', 124, '8A', 0.35],
  ['Demo Crew - Sunrise (128 C).wav', 128, '8B', 0],
  ['Liquid Unit - Rain (174 Em).wav', 174, '9A', 0.12],
];
let fail = 0;
for (const [f, bpm, cam, offset] of expect) {
  const { mono, sr } = readWav(path.join('test-audio', f));
  const t0 = performance.now();
  const r = analyze(mono, sr);
  const ms = Math.round(performance.now() - t0);
  const period = 60 / r.bpm;
  let gridErr = ((r.firstBeat - offset) / period) % 1;
  if (gridErr > 0.5) gridErr -= 1;
  if (gridErr < -0.5) gridErr += 1;
  const gridMs = Math.abs(gridErr * period * 1000);
  const okBpm = Math.abs(r.bpm - bpm) < 0.05;
  const okKey = r.camelot === cam;
  const okGrid = gridMs < 15;
  if (!okBpm || !okKey || !okGrid) fail++;
  console.log(`${okBpm && okKey && okGrid ? 'OK  ' : 'FAIL'} ${f}: bpm=${r.bpm} (exp ${bpm}) key=${r.key}/${r.camelot} (exp ${cam}) grid=${gridMs.toFixed(1)}ms firstBeat=${r.firstBeat.toFixed(3)} cue=${r.cue.toFixed(3)} ${ms}ms`);
}
process.exit(fail ? 1 : 0);
