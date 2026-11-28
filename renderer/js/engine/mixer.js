import { FxUnit } from './fx.js';

const dbToGain = (db) => Math.pow(10, db / 20);

/** Maps an EQ knob 0..1 (0.5 = flat) to dB: full kill on the left, +6 dB on the right. */
export function eqKnobToDb(v) {
  if (v >= 0.5) return ((v - 0.5) / 0.5) * 6;
  const t = (0.5 - v) / 0.5; // 0..1
  if (t >= 0.98) return -60;
  return -Math.pow(t, 1.6) * 30;
}

/** Fader 0..1 -> gain with an audio taper. */
export function faderGain(v) {
  if (v <= 0) return 0;
  return Math.pow(v, 2.2);
}

export class Channel {
  constructor(engine, getBpm) {
    const ctx = engine.ctx;
    this.ctx = ctx;
    this.input = ctx.createGain(); // trim
    this.low = ctx.createBiquadFilter();
    this.mid = ctx.createBiquadFilter();
    this.high = ctx.createBiquadFilter();
    this.low.type = 'lowshelf'; this.low.frequency.value = 220;
    this.mid.type = 'peaking'; this.mid.frequency.value = 1100; this.mid.Q.value = 0.75;
    this.high.type = 'highshelf'; this.high.frequency.value = 3600;
    this.lp = ctx.createBiquadFilter();
    this.hp = ctx.createBiquadFilter();
    this.lp.type = 'lowpass'; this.lp.frequency.value = 22000; this.lp.Q.value = 0.7;
    this.hp.type = 'highpass'; this.hp.frequency.value = 10; this.hp.Q.value = 0.7;
    this.fx = new FxUnit(ctx, getBpm);
    this.pre = ctx.createGain();
    this.fader = ctx.createGain();
    this.xfade = ctx.createGain();
    this.cue = ctx.createGain();
    this.cue.gain.value = 0;

    this.input.connect(this.low).connect(this.mid).connect(this.high)
      .connect(this.lp).connect(this.hp).connect(this.fx.input);
    this.fx.output.connect(this.pre);
    this.pre.connect(this.fader).connect(this.xfade).connect(engine.masterBus);
    this.pre.connect(this.cue).connect(engine.cueBus);

    this.splitter = ctx.createChannelSplitter(2);
    this.meterL = ctx.createAnalyser();
    this.meterR = ctx.createAnalyser();
    this.meterL.fftSize = this.meterR.fftSize = 1024;
    this.pre.connect(this.splitter);
    this.splitter.connect(this.meterL, 0);
    this.splitter.connect(this.meterR, 1);
    this._buf = new Float32Array(1024);

    this.state = { trim: 0.5, autoGain: 1, high: 0.5, mid: 0.5, low: 0.5, filter: 0, fader: 1, cue: false };
    this.apply();
  }

  set(key, value) {
    this.state[key] = value;
    this.apply(key);
  }

  apply(key) {
    const t = this.ctx.currentTime;
    const s = this.state;
    const tc = 0.012;
    if (!key || key === 'trim' || key === 'autoGain') {
      // trim knob: -12..+12 dB
      const db = (s.trim - 0.5) * 24;
      this.input.gain.setTargetAtTime(dbToGain(db) * s.autoGain, t, tc);
    }
    if (!key || key === 'high') this.high.gain.setTargetAtTime(eqKnobToDb(s.high), t, tc);
    if (!key || key === 'mid') this.mid.gain.setTargetAtTime(eqKnobToDb(s.mid), t, tc);
    if (!key || key === 'low') this.low.gain.setTargetAtTime(eqKnobToDb(s.low), t, tc);
    if (!key || key === 'filter') {
      const v = s.filter;
      if (Math.abs(v) < 0.03) {
        this.lp.frequency.setTargetAtTime(22000, t, tc);
        this.hp.frequency.setTargetAtTime(10, t, tc);
        this.lp.Q.setTargetAtTime(0.7, t, tc);
        this.hp.Q.setTargetAtTime(0.7, t, tc);
      } else if (v < 0) {
        const f = 20000 * Math.pow(70 / 20000, Math.min(1, -v));
        this.lp.frequency.setTargetAtTime(f, t, tc);
        this.hp.frequency.setTargetAtTime(10, t, tc);
        this.lp.Q.setTargetAtTime(1.4, t, tc);
      } else {
        const f = 20 * Math.pow(9000 / 20, Math.min(1, v));
        this.hp.frequency.setTargetAtTime(f, t, tc);
        this.lp.frequency.setTargetAtTime(22000, t, tc);
        this.hp.Q.setTargetAtTime(1.4, t, tc);
      }
    }
    if (!key || key === 'fader') this.fader.gain.setTargetAtTime(faderGain(s.fader), t, tc);
    if (!key || key === 'cue') this.cue.gain.setTargetAtTime(s.cue ? 1 : 0, t, tc);
  }

  setXfadeGain(g) {
    this.xfade.gain.setTargetAtTime(g, this.ctx.currentTime, 0.008);
  }

  peak() {
    let pl = 0, pr = 0;
    this.meterL.getFloatTimeDomainData(this._buf);
    for (let i = 0; i < this._buf.length; i++) { const a = Math.abs(this._buf[i]); if (a > pl) pl = a; }
    this.meterR.getFloatTimeDomainData(this._buf);
    for (let i = 0; i < this._buf.length; i++) { const a = Math.abs(this._buf[i]); if (a > pr) pr = a; }
    return [pl, pr];
  }
}

/** Crossfader position -1..1 -> [gainA, gainB] for the given curve. */
export function crossfaderGains(x, curve) {
  const p = (x + 1) / 2; // 0..1
  if (curve === 'cut') {
    // scratch curve: both full except at the very ends
    const a = p > 0.96 ? Math.max(0, (1 - p) / 0.04) : 1;
    const b = p < 0.04 ? Math.max(0, p / 0.04) : 1;
    return [a, b];
  }
  if (curve === 'dip') {
    return [Math.cos(p * Math.PI / 2), Math.sin(p * Math.PI / 2)];
  }
  // smooth: full in the middle, fades over each half
  const a = p <= 0.5 ? 1 : Math.cos((p - 0.5) * Math.PI);
  const b = p >= 0.5 ? 1 : Math.cos((0.5 - p) * Math.PI);
  return [a, b];
}
