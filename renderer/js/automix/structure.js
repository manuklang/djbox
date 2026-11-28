/*
 * Song structure analysis on top of the stored track analysis
 * (3-band waveform + beat grid): per-bar energy, intro / outro / breakdowns,
 * phrase-aligned mix points and an overall energy rating.
 */

const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

function percentile(arr, p) {
  if (!arr.length) return 0;
  const s = Array.from(arr).sort((a, b) => a - b);
  return s[Math.min(s.length - 1, Math.floor(p * s.length))];
}

/** Energy rating 1..10 from loudness (RMS) and the share of bass/high content. */
export function energyRating(analysis, bars) {
  const db = 20 * Math.log10(Math.max(1e-4, analysis.loudness || 0.1));
  let e = 1 + 9 * clamp((db + 26) / 16, 0, 1);
  if (bars) {
    const bassShare = bars.bass.filter(Boolean).length / Math.max(1, bars.bass.length);
    const highs = bars.high.reduce((a, b) => a + b, 0) / Math.max(1, bars.high.length);
    e = e * 0.7 + (bassShare * 6 + highs * 4) * 0.3 + 1;
  }
  return Math.round(clamp(e, 1, 10));
}

/**
 * @returns {{
 *  barLen:number, firstBeat:number, nBars:number,
 *  bars:{low:number[],mid:number[],high:number[],energy:number[],bass:boolean[]},
 *  introEnd:number, outroStart:number, breakdowns:{start:number,end:number}[],
 *  energy:number, barTime:(b:number)=>number, barAt:(t:number)=>number }}
 */
export function analyzeStructure(analysis) {
  const bpm = analysis.bpm || 120;
  const period = 60 / bpm;
  const barLen = period * 4;
  const fb = analysis.firstBeat || 0;
  const wf = analysis.waveform;
  const duration = analysis.duration || wf.low.length / wf.rate;
  const nBars = Math.max(1, Math.floor((duration - fb) / barLen));

  const low = [], mid = [], high = [];
  for (let k = 0; k < nBars; k++) {
    const b0 = Math.floor((fb + k * barLen) * wf.rate);
    const b1 = Math.min(wf.low.length, Math.floor((fb + (k + 1) * barLen) * wf.rate));
    let l = 0, m = 0, h = 0;
    const n = Math.max(1, b1 - b0);
    for (let i = b0; i < b1; i++) { l += wf.low[i]; m += wf.mid[i]; h += wf.high[i]; }
    low.push(l / n / 255); mid.push(m / n / 255); high.push(h / n / 255);
  }
  const pLow = Math.max(1e-3, percentile(low, 0.85));
  const pMid = Math.max(1e-3, percentile(mid, 0.85));
  const pHigh = Math.max(1e-3, percentile(high, 0.85));
  const nl = low.map((v) => v / pLow), nm = mid.map((v) => v / pMid), nh = high.map((v) => v / pHigh);
  const energy = nl.map((v, i) => 0.5 * v + 0.3 * nm[i] + 0.2 * nh[i]);
  const bass = nl.map((v) => v > 0.55);

  const bassCount = (a, b) => {
    let c = 0;
    for (let i = Math.max(0, a); i < Math.min(nBars, b); i++) if (bass[i]) c++;
    return c;
  };

  // intro: first 4-bar boundary from which the bass/kick runs for most of 8 bars
  let introEnd = 0;
  for (let k = 0; k < nBars; k += 4) {
    const win = Math.min(8, nBars - k);
    if (win > 0 && bassCount(k, k + win) >= Math.ceil(win * 0.75)) { introEnd = k; break; }
    introEnd = k + 4;
  }
  introEnd = Math.min(introEnd, Math.max(0, nBars - 4));

  // outro: last 4-bar boundary after which the bass mostly disappears
  let outroStart = nBars;
  for (let k = Math.floor(nBars / 4) * 4; k >= Math.max(introEnd + 8, 4); k -= 4) {
    const after = nBars - k;
    const before = bassCount(k - 8, k);
    if (after > 0 && bassCount(k, nBars) <= after * 0.34 && before >= 6) { outroStart = k; break; }
  }

  // breakdowns: runs of >= 4 bars without bass inside the main part
  const breakdowns = [];
  let run = -1;
  for (let k = introEnd; k <= Math.min(outroStart, nBars); k++) {
    const off = k < outroStart && !bass[k];
    if (off && run < 0) run = k;
    if (!off && run >= 0) { if (k - run >= 4) breakdowns.push({ start: run, end: k }); run = -1; }
  }

  const bars = { low: nl, mid: nm, high: nh, energy, bass };
  return {
    barLen, firstBeat: fb, nBars, bars, introEnd, outroStart, breakdowns,
    energy: energyRating(analysis, bars),
    barTime: (b) => fb + b * barLen,
    barAt: (t) => (t - fb) / barLen,
  };
}

// ---------- harmonic + tempo relations ----------

/** Camelot relation score: 3 same, 2 adjacent/relative, 1 energy-boost (+2), -2 clash. */
export function keyScore(a, b) {
  if (!a || !b) return 0;
  const na = parseInt(a, 10), nb = parseInt(b, 10);
  const la = a.slice(-1), lb = b.slice(-1);
  if (!na || !nb) return 0;
  const d = Math.min((na - nb + 12) % 12, (nb - na + 12) % 12);
  if (d === 0) return la === lb ? 3 : 2;
  if (la === lb && d === 1) return 2;
  if (la === lb && d === 2) return 1;
  if (la !== lb && d === 1) return 0.5; // diagonal move, usable
  return -2;
}

/** Tempo ratio target/source folded into half/double time, as a fraction (0.03 = 3 %). */
export function bpmDistance(fromBpm, toBpm) {
  if (!fromBpm || !toBpm) return 1;
  let r = fromBpm / toBpm;
  while (r > 1.45) r /= 2;
  while (r < 0.69) r *= 2;
  return Math.abs(r - 1);
}
