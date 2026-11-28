/* Decoding + analysis client. */
import { isAiff, aiffToWav } from './aiff.js';

let worker = null;
let seq = 0;
const pending = new Map();

function getWorker() {
  if (!worker) {
    worker = new Worker(new URL('./analyzer-worker.js', import.meta.url), { type: 'module' });
    worker.onmessage = (e) => {
      const p = pending.get(e.data.id);
      if (!p) return;
      pending.delete(e.data.id);
      e.data.ok ? p.resolve(e.data.result) : p.reject(new Error(e.data.error));
    };
  }
  return worker;
}

/** Decodes an encoded audio file into planar Float32 channels at the context rate. */
export async function decode(ctx, arrayBuffer) {
  if (isAiff(arrayBuffer)) arrayBuffer = aiffToWav(arrayBuffer);
  let buf;
  try {
    buf = await ctx.decodeAudioData(arrayBuffer);
  } catch {
    throw new Error('Format konnte nicht dekodiert werden (unterstützt: MP3, WAV, AIFF, FLAC, AAC/M4A, OGG/Opus)');
  }
  const L = new Float32Array(buf.length);
  buf.copyFromChannel(L, 0);
  let R = L;
  if (buf.numberOfChannels > 1) {
    R = new Float32Array(buf.length);
    buf.copyFromChannel(R, 1);
  }
  return { L, R, sampleRate: buf.sampleRate, length: buf.length };
}

export function downmix(pcm) {
  if (pcm.R === pcm.L) return pcm.L.slice();
  const m = new Float32Array(pcm.length);
  for (let i = 0; i < m.length; i++) m[i] = (pcm.L[i] + pcm.R[i]) * 0.5;
  return m;
}

export function analyzePcm(pcm) {
  const mono = downmix(pcm);
  const id = ++seq;
  return new Promise((resolve, reject) => {
    pending.set(id, { resolve, reject });
    getWorker().postMessage({ id, mono, sampleRate: pcm.sampleRate }, [mono.buffer]);
  });
}

// ---------- (de)serialisation for persistent storage ----------
function u8ToB64(u8) {
  let s = '';
  const chunk = 0x8000;
  for (let i = 0; i < u8.length; i += chunk) s += String.fromCharCode.apply(null, u8.subarray(i, i + chunk));
  return btoa(s);
}
function b64ToU8(b64) {
  const s = atob(b64);
  const u8 = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) u8[i] = s.charCodeAt(i);
  return u8;
}

export const ANALYSIS_VERSION = 2;

export function serializeAnalysis(a) {
  return {
    v: ANALYSIS_VERSION,
    duration: a.duration, bpm: a.bpm, firstBeat: a.firstBeat, cue: a.cue,
    key: a.key, camelot: a.camelot, loudness: a.loudness, peak: a.peak,
    waveform: { rate: a.waveform.rate, low: u8ToB64(a.waveform.low), mid: u8ToB64(a.waveform.mid), high: u8ToB64(a.waveform.high) },
  };
}

export function deserializeAnalysis(o) {
  if (!o || o.v !== ANALYSIS_VERSION) return null;
  return {
    ...o,
    waveform: { rate: o.waveform.rate, low: b64ToU8(o.waveform.low), mid: b64ToU8(o.waveform.mid), high: b64ToU8(o.waveform.high) },
  };
}
