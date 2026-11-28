// Generates synthetic test tracks with known tempo and key.
import fs from 'node:fs';
import path from 'node:path';

const SR = 44100;
const out = path.resolve('test-audio');
fs.mkdirSync(out, { recursive: true });

function aiff(file, L, R) {
  const n = L.length;
  const ssnd = 8 + n * 4;
  const b = Buffer.alloc(12 + 26 + 8 + ssnd);
  b.write('FORM', 0); b.writeUInt32BE(b.length - 8, 4); b.write('AIFF', 8);
  b.write('COMM', 12); b.writeUInt32BE(18, 16); b.writeUInt16BE(2, 20); b.writeUInt32BE(n, 22); b.writeUInt16BE(16, 26);
  // 44100 as 80-bit extended
  Buffer.from([0x40, 0x0e, 0xac, 0x44, 0, 0, 0, 0, 0, 0]).copy(b, 28);
  b.write('SSND', 38); b.writeUInt32BE(ssnd, 42); b.writeUInt32BE(0, 46); b.writeUInt32BE(0, 50);
  for (let i = 0; i < n; i++) {
    b.writeInt16BE(Math.round(Math.max(-1, Math.min(1, L[i])) * 32000), 54 + i * 4);
    b.writeInt16BE(Math.round(Math.max(-1, Math.min(1, R[i])) * 32000), 56 + i * 4);
  }
  fs.writeFileSync(path.join(out, file), b);
}

function wav(file, L, R) {
  const n = L.length;
  const b = Buffer.alloc(44 + n * 4);
  b.write('RIFF', 0); b.writeUInt32LE(36 + n * 4, 4); b.write('WAVE', 8);
  b.write('fmt ', 12); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(2, 22);
  b.writeUInt32LE(SR, 24); b.writeUInt32LE(SR * 4, 28); b.writeUInt16LE(4, 32); b.writeUInt16LE(16, 34);
  b.write('data', 36); b.writeUInt32LE(n * 4, 40);
  for (let i = 0; i < n; i++) {
    b.writeInt16LE(Math.round(Math.max(-1, Math.min(1, L[i])) * 32000), 44 + i * 4);
    b.writeInt16LE(Math.round(Math.max(-1, Math.min(1, R[i])) * 32000), 46 + i * 4);
  }
  fs.writeFileSync(path.join(out, file), b);
}

const midiHz = (m) => 440 * Math.pow(2, (m - 69) / 12);

function track({ bpm, seconds, offset, chord, bass, file, seed = 1, intro = 8, outro = 8 }) {
  const n = Math.floor(seconds * SR);
  const L = new Float32Array(n), R = new Float32Array(n);
  const beat = 60 / bpm;
  let rnd = seed;
  const rand = () => ((rnd = (rnd * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff) * 2 - 1;
  for (let i = 0; i < n; i++) {
    const t = i / SR - offset;
    if (t < 0) continue;
    const b = t / beat;
    const bi = Math.floor(b);
    const bt = (b - bi) * beat; // time since beat
    const bar = Math.floor(bi / 4);
    const totalBars = Math.floor((seconds - offset) / beat / 4);
    const main = bar >= intro && bar < totalBars - outro; // kick + bass only in the main part
    let s = 0;
    // kick on every beat, accented downbeat
    const kAmp = main ? (bi % 4 === 0 ? 1 : 0.8) : 0;
    s += kAmp * Math.sin(2 * Math.PI * (50 + 120 * Math.exp(-bt * 30)) * bt) * Math.exp(-bt * 9) * 0.7;
    // offbeat hihat
    const ht = ((b + 0.5) % 1) * beat;
    s += rand() * Math.exp(-ht * 60) * 0.18;
    // clap on 2 and 4
    if (main && bi % 2 === 1) s += rand() * Math.exp(-bt * 25) * 0.15;
    // bassline (root of chord) on offbeats
    const bassNote = bass[Math.floor(bi / 4) % bass.length];
    if (main) s += Math.sin(2 * Math.PI * midiHz(bassNote) * t) * 0.18 * (ht < beat * 0.45 ? 1 : 0.2);
    // pad chord
    const ch = chord[Math.floor(bi / 8) % chord.length];
    let pad = 0;
    for (const m of ch) pad += Math.sin(2 * Math.PI * midiHz(m) * t) + 0.3 * Math.sin(2 * Math.PI * midiHz(m) * 2 * t);
    s += pad * 0.035;
    L[i] = s;
    R[i] = s * 0.96 + rand() * 0.002;
  }
  wav(file, L, R);
  if (process.argv.includes('--aiff') || globalThis.__aiff) aiff(file.replace(/\.wav$/, '.aiff'), L, R);
  console.log('wrote', file);
}

// A minor (8A): Am, F, C, G
track({ bpm: 124, seconds: 70, offset: 0.35, file: 'Test Artist - Night Drive (124 Am).wav', seed: 3,
  chord: [[57, 60, 64], [50, 53, 57], [52, 56, 59], [57, 60, 64]], bass: [33, 38, 40, 33] });
// C major (8B) at 128
track({ bpm: 128, seconds: 60, offset: 0.0, file: 'Demo Crew - Sunrise (128 C).wav', seed: 7,
  chord: [[60, 64, 67], [65, 69, 72], [67, 71, 74], [60, 64, 67]], bass: [36, 41, 43, 36] });
// E minor (9A) at 174 (drum & bass)
globalThis.__aiff = true;
track({ bpm: 174, seconds: 50, offset: 0.12, file: 'Liquid Unit - Rain (174 Em).wav', seed: 11,
  chord: [[52, 55, 59], [57, 60, 64], [59, 63, 66], [52, 55, 59]], bass: [28, 33, 35, 28] });
