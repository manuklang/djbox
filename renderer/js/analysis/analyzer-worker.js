/*
 * Track analysis worker: 3-band waveform, BPM + beat grid, musical key, loudness.
 * Input: { id, mono: Float32Array, sampleRate }
 */

const WF_RATE = 120; // waveform bins per second

if (typeof self !== 'undefined' && typeof self.postMessage === 'function') self.onmessage = (e) => {
  const { id, mono, sampleRate } = e.data;
  try {
    const result = analyze(mono, sampleRate);
    self.postMessage({ id, ok: true, result }, [result.waveform.low.buffer, result.waveform.mid.buffer, result.waveform.high.buffer]);
  } catch (err) {
    self.postMessage({ id, ok: false, error: String(err && err.stack || err) });
  }
};

function onePoleCoef(fc, sr) { return 1 - Math.exp((-2 * Math.PI * fc) / sr); }

export function analyze(x, sr) {
  const n = x.length;
  const duration = n / sr;

  // ---------- band split + waveform + onset envelope ----------
  const aLow = onePoleCoef(180, sr);
  const aHigh = onePoleCoef(2800, sr);
  let l1 = 0, l2 = 0, h1 = 0, h2 = 0;

  const binSize = sr / WF_RATE;
  const bins = Math.ceil(n / binSize);
  const wl = new Float32Array(bins), wm = new Float32Array(bins), wh = new Float32Array(bins);

  const fps = 200;
  const hop = sr / fps;
  const frames = Math.ceil(n / hop);
  const eLow = new Float32Array(frames), eHigh = new Float32Array(frames), eAll = new Float32Array(frames);

  let sumSq = 0;
  let peak = 0;
  for (let i = 0; i < n; i++) {
    const s = x[i];
    l1 += aLow * (s - l1); l2 += aLow * (l1 - l2);
    h1 += aHigh * (s - h1); h2 += aHigh * (h1 - h2);
    const low = l2;
    const high = s - h2;
    const mid = s - low - high;
    const b = (i / binSize) | 0;
    const al = Math.abs(low), am = Math.abs(mid), ah = Math.abs(high);
    if (al > wl[b]) wl[b] = al;
    if (am > wm[b]) wm[b] = am;
    if (ah > wh[b]) wh[b] = ah;
    const f = (i / hop) | 0;
    eLow[f] += low * low;
    eHigh[f] += high * high;
    eAll[f] += s * s;
    sumSq += s * s;
    const a = Math.abs(s);
    if (a > peak) peak = a;
  }
  const loudness = Math.sqrt(sumSq / Math.max(1, n));

  // normalise waveform with a shared factor so band balance is kept
  let mx = 1e-9;
  for (let i = 0; i < bins; i++) mx = Math.max(mx, wl[i], wm[i], wh[i]);
  const toU8 = (arr, gain) => {
    const out = new Uint8Array(arr.length);
    for (let i = 0; i < arr.length; i++) out[i] = Math.min(255, Math.round(Math.pow(arr[i] / mx * gain, 0.75) * 255));
    return out;
  };
  const waveform = { rate: WF_RATE, low: toU8(wl, 1), mid: toU8(wm, 1.15), high: toU8(wh, 1.6) };

  // ---------- onset strength ----------
  const onset = new Float32Array(frames);
  const onsetLow = new Float32Array(frames);
  let pl = 0, ph = 0;
  for (let i = 0; i < frames; i++) {
    const ll = Math.log(1e-9 + eLow[i]);
    const lh = Math.log(1e-9 + eHigh[i]);
    const dl = Math.max(0, ll - pl);
    const dh = Math.max(0, lh - ph);
    pl = ll; ph = lh;
    onsetLow[i] = dl;
    onset[i] = dl + 0.6 * dh;
  }
  // remove local mean
  const win = Math.round(fps * 0.3);
  const cs = new Float64Array(frames + 1);
  for (let i = 0; i < frames; i++) cs[i + 1] = cs[i] + onset[i];
  for (let i = 0; i < frames; i++) {
    const a = Math.max(0, i - win), b = Math.min(frames, i + win);
    const m = (cs[b] - cs[a]) / (b - a);
    onset[i] = Math.max(0, onset[i] - m);
  }
  // ignore silent frames
  let maxAll = 0;
  for (let i = 0; i < frames; i++) if (eAll[i] > maxAll) maxAll = eAll[i];
  const silence = maxAll * 1e-4;
  let firstSound = 0;
  for (let i = 0; i < frames; i++) { if (eAll[i] > silence) { firstSound = i / fps; break; } }
  for (let i = 0; i < frames; i++) if (eAll[i] < silence) onset[i] = 0;

  const { bpm, phaseFrames } = detectTempo(onset, fps);
  const periodFrames = (60 * fps) / bpm;
  const period = 60 / bpm;

  // downbeat: choose the beat (mod 4) with the strongest low-band onsets
  const barScore = [0, 0, 0, 0];
  const nBeats = Math.floor((frames - phaseFrames) / periodFrames);
  for (let k = 0; k < nBeats; k++) {
    const f = Math.round(phaseFrames + k * periodFrames);
    let v = 0;
    for (let j = -2; j <= 2; j++) v += onsetLow[f + j] || 0;
    barScore[k % 4] += v;
  }
  let bestBar = 0;
  for (let b = 1; b < 4; b++) if (barScore[b] > barScore[bestBar]) bestBar = b;
  let firstBeat = phaseFrames / fps + bestBar * period;
  while (firstBeat - 4 * period >= -1e-6) firstBeat -= 4 * period;

  // default cue: first beat at or after the start of the audio
  let cue = firstBeat;
  while (cue + period * 0.5 < firstSound) cue += period;

  const key = detectKey(x, sr);

  return { duration, bpm, firstBeat, cue, key: key.name, camelot: key.camelot, loudness, peak, waveform };
}

function detectTempo(onset, fps) {
  const N = onset.length;
  const minBpm = 60, maxBpm = 200;
  const minLag = Math.floor((60 * fps) / maxBpm), maxLag = Math.ceil((60 * fps) / minBpm);
  const acf = new Float32Array(maxLag + 2);
  for (let lag = minLag; lag <= maxLag + 1; lag++) {
    let s = 0;
    for (let i = lag; i < N; i++) s += onset[i] * onset[i - lag];
    acf[lag] = s / (N - lag);
  }
  const acfAt = (lag) => {
    const i = Math.floor(lag), f = lag - i;
    if (i < minLag || i + 1 > maxLag + 1) return 0;
    return acf[i] * (1 - f) + acf[i + 1] * f;
  };

  // coarse search with octave preference around ~122 BPM
  let best = 120, bestScore = -Infinity;
  for (let bpm = 70; bpm <= 180; bpm += 0.1) {
    const lag = (60 * fps) / bpm;
    let s = acfAt(lag) + 0.5 * acfAt(lag * 2 <= maxLag ? lag * 2 : lag) + 0.25 * acfAt(lag / 2 >= minLag ? lag / 2 : lag);
    const oct = Math.log2(bpm / 122);
    s *= Math.exp(-0.5 * (oct / 0.9) ** 2);
    if (s > bestScore) { bestScore = s; best = bpm; }
  }

  // fine search: comb alignment over the whole track
  const comb = (bpm) => {
    const P = (60 * fps) / bpm;
    const steps = 48;
    let bestPh = 0, bestS = -Infinity;
    for (let k = 0; k < steps; k++) {
      const ph = (k / steps) * P;
      let s = 0;
      for (let t = ph; t < N - 1; t += P) {
        const i = t | 0, f = t - i;
        s += onset[i] * (1 - f) + onset[i + 1] * f;
      }
      if (s > bestS) { bestS = s; bestPh = ph; }
    }
    return { s: bestS, ph: bestPh };
  };
  let fine = best, fineScore = -Infinity, finePh = 0;
  for (let bpm = best - 0.6; bpm <= best + 0.6; bpm += 0.02) {
    const r = comb(bpm);
    if (r.s > fineScore) { fineScore = r.s; fine = bpm; finePh = r.ph; }
  }
  // snap to integer when close (most electronic music)
  let bpm = Math.abs(fine - Math.round(fine)) < 0.08 ? Math.round(fine) : Math.round(fine * 100) / 100;

  // precise phase for the final bpm
  const P = (60 * fps) / bpm;
  let bestPh = finePh % P, bestS = -Infinity;
  for (let k = 0; k < 200; k++) {
    const ph = (k / 200) * P;
    let s = 0;
    for (let t = ph; t < N - 1; t += P) {
      const i = t | 0, f = t - i;
      s += onset[i] * (1 - f) + onset[i + 1] * f;
    }
    if (s > bestS) { bestS = s; bestPh = ph; }
  }
  return { bpm, phaseFrames: bestPh };
}

// ---------- key detection ----------
// key profiles (Sha'ath / KeyFinder), well suited to electronic music
const MAJOR = [7.24, 3.5, 3.58, 2.85, 5.82, 4.56, 2.45, 6.99, 3.39, 4.56, 4.07, 4.46];
const MINOR = [7.0, 3.14, 4.36, 5.4, 3.67, 4.09, 3.91, 6.2, 3.63, 2.87, 5.35, 3.83];
const NAMES = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];

export function camelotFor(pc, minor) {
  const major = minor ? (pc + 3) % 12 : pc;
  const num = (((major * 7) % 12) + 7) % 12 + 1;
  return `${num}${minor ? 'A' : 'B'}`;
}

function fft(re, im) {
  const n = re.length;
  for (let i = 1, j = 0; i < n; i++) {
    let bit = n >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) { [re[i], re[j]] = [re[j], re[i]]; [im[i], im[j]] = [im[j], im[i]]; }
  }
  for (let len = 2; len <= n; len <<= 1) {
    const ang = (-2 * Math.PI) / len;
    const wr = Math.cos(ang), wi = Math.sin(ang);
    for (let i = 0; i < n; i += len) {
      let cr = 1, ci = 0;
      for (let j = 0; j < len / 2; j++) {
        const ar = re[i + j], ai = im[i + j];
        const br = re[i + j + len / 2] * cr - im[i + j + len / 2] * ci;
        const bi = re[i + j + len / 2] * ci + im[i + j + len / 2] * cr;
        re[i + j] = ar + br; im[i + j] = ai + bi;
        re[i + j + len / 2] = ar - br; im[i + j + len / 2] = ai - bi;
        const t = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = t;
      }
    }
  }
}

function detectKey(x, sr) {
  const factor = Math.max(1, Math.round(sr / 5512));
  const dsr = sr / factor;
  const m = Math.floor(x.length / factor);
  const d = new Float32Array(m);
  for (let i = 0; i < m; i++) {
    let s = 0;
    const o = i * factor;
    for (let j = 0; j < factor; j++) s += x[o + j];
    d[i] = s / factor;
  }
  const N = 8192, H = 4096;
  const re = new Float64Array(N), im = new Float64Array(N);
  const hann = new Float64Array(N);
  for (let i = 0; i < N; i++) hann[i] = 0.5 - 0.5 * Math.cos((2 * Math.PI * i) / N);
  // bin -> pitch class map
  const pcOf = new Int8Array(N / 2).fill(-1);
  for (let k = 1; k < N / 2; k++) {
    const f = (k * dsr) / N;
    if (f < 38 || f > 1800) continue;
    const midi = 69 + 12 * Math.log2(f / 440);
    const r = Math.round(midi);
    if (Math.abs(midi - r) > 0.35) continue;
    pcOf[k] = ((r % 12) + 12) % 12;
  }
  const chroma = new Float64Array(12);
  for (let o = 0; o + N <= m; o += H) {
    let energy = 0;
    for (let i = 0; i < N; i++) { re[i] = d[o + i] * hann[i]; im[i] = 0; energy += re[i] * re[i]; }
    if (energy < 1e-6) continue;
    fft(re, im);
    const c = new Float64Array(12);
    let tot = 0;
    for (let k = 1; k < N / 2; k++) {
      const pc = pcOf[k];
      if (pc < 0) continue;
      const mag = Math.sqrt(re[k] * re[k] + im[k] * im[k]);
      c[pc] += mag;
      tot += mag;
    }
    if (tot <= 0) continue;
    for (let p = 0; p < 12; p++) chroma[p] += c[p] / tot;
  }
  const corr = (a, b) => {
    let ma = 0, mb = 0;
    for (let i = 0; i < 12; i++) { ma += a[i]; mb += b[i]; }
    ma /= 12; mb /= 12;
    let num = 0, da = 0, db = 0;
    for (let i = 0; i < 12; i++) { num += (a[i] - ma) * (b[i] - mb); da += (a[i] - ma) ** 2; db += (b[i] - mb) ** 2; }
    return num / Math.sqrt(da * db + 1e-12);
  };
  let best = { s: -Infinity, pc: 0, minor: false };
  for (let pc = 0; pc < 12; pc++) {
    const rot = new Float64Array(12);
    for (let i = 0; i < 12; i++) rot[i] = chroma[(i + pc) % 12];
    const sM = corr(rot, MAJOR), sm = corr(rot, MINOR);
    if (sM > best.s) best = { s: sM, pc, minor: false };
    if (sm > best.s) best = { s: sm, pc, minor: true };
  }
  return { name: NAMES[best.pc] + (best.minor ? 'm' : ''), camelot: camelotFor(best.pc, best.minor), pc: best.pc, minor: best.minor };
}
