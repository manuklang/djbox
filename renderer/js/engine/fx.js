/*
 * Beat-synced FX unit, inserted per channel.
 * input -> dry -> output
 * input -> send -> effect -> wet -> output
 * Turning an echo/reverb off only closes the send so tails ring out.
 */

export const FX_TYPES = [
  { id: 'echo', name: 'Echo' },
  { id: 'reverb', name: 'Reverb' },
  { id: 'flanger', name: 'Flanger' },
  { id: 'filter', name: 'LFO Filter' },
];

export const FX_BEATS = [0.125, 0.25, 0.5, 0.75, 1, 2, 4, 8];

function impulse(ctx, seconds = 2.8, decay = 3.2) {
  const len = Math.floor(ctx.sampleRate * seconds);
  const buf = ctx.createBuffer(2, len, ctx.sampleRate);
  for (let c = 0; c < 2; c++) {
    const d = buf.getChannelData(c);
    for (let i = 0; i < len; i++) {
      d[i] = (Math.random() * 2 - 1) * Math.pow(1 - i / len, decay);
    }
  }
  return buf;
}

export class FxUnit {
  constructor(ctx, getBpm) {
    this.ctx = ctx;
    this.getBpm = getBpm;
    this.input = ctx.createGain();
    this.output = ctx.createGain();
    this.dry = ctx.createGain();
    this.send = ctx.createGain();
    this.wet = ctx.createGain();
    this.send.gain.value = 0;
    this.wet.gain.value = 0;
    this.input.connect(this.dry).connect(this.output);
    this.input.connect(this.send);
    this.wet.connect(this.output);

    this.type = 'echo';
    this.beats = 0.5;
    this.amount = 0.5;
    this.on = false;
    this.nodes = null;
    this.build();
  }

  beatSeconds() {
    const bpm = this.getBpm() || 120;
    return (60 / bpm) * this.beats;
  }

  build() {
    const ctx = this.ctx;
    if (this.nodes) {
      this.send.disconnect();
      this.nodes.all.forEach((n) => { try { n.disconnect(); } catch { /* noop */ } });
      this.nodes.stop?.();
    }
    const all = [];
    const mk = (n) => (all.push(n), n);
    let nodes = { all };

    if (this.type === 'echo') {
      const delay = mk(ctx.createDelay(8));
      const fb = mk(ctx.createGain());
      const hp = mk(ctx.createBiquadFilter());
      const lp = mk(ctx.createBiquadFilter());
      hp.type = 'highpass'; hp.frequency.value = 180;
      lp.type = 'lowpass'; lp.frequency.value = 6500;
      fb.gain.value = 0.5;
      this.send.connect(delay);
      delay.connect(hp).connect(lp).connect(fb).connect(delay);
      delay.connect(this.wet);
      nodes.delay = delay;
      nodes.fb = fb;
    } else if (this.type === 'reverb') {
      const conv = mk(ctx.createConvolver());
      conv.buffer = impulse(ctx);
      const pre = mk(ctx.createDelay(1));
      pre.delayTime.value = 0.02;
      this.send.connect(pre).connect(conv).connect(this.wet);
    } else if (this.type === 'flanger') {
      const delay = mk(ctx.createDelay(0.05));
      delay.delayTime.value = 0.004;
      const fb = mk(ctx.createGain());
      fb.gain.value = 0.6;
      const lfo = mk(ctx.createOscillator());
      const depth = mk(ctx.createGain());
      lfo.type = 'triangle';
      depth.gain.value = 0.0032;
      lfo.connect(depth).connect(delay.delayTime);
      lfo.start();
      this.send.connect(delay);
      delay.connect(fb).connect(delay);
      delay.connect(this.wet);
      nodes.lfo = lfo;
      nodes.stop = () => { try { lfo.stop(); } catch { /* noop */ } };
    } else if (this.type === 'filter') {
      const f = mk(ctx.createBiquadFilter());
      f.type = 'bandpass';
      f.Q.value = 4;
      f.frequency.value = 1200;
      const lfo = mk(ctx.createOscillator());
      const depth = mk(ctx.createGain());
      lfo.type = 'sine';
      depth.gain.value = 1000;
      lfo.connect(depth).connect(f.frequency);
      lfo.start();
      const boost = mk(ctx.createGain());
      boost.gain.value = 2.2;
      this.send.connect(f).connect(boost).connect(this.wet);
      nodes.lfo = lfo;
      nodes.stop = () => { try { lfo.stop(); } catch { /* noop */ } };
    }
    this.nodes = nodes;
    this.apply(true);
  }

  setType(t) {
    if (t === this.type) return;
    this.type = t;
    this.build();
  }

  /** Echo-out: stop feeding the effect and cut the dry signal; the echoes keep ringing. */
  echoOut() {
    this.cutDry = true;
    this.apply();
  }

  setBeats(b) { this.beats = b; this.updateTiming(); }
  setAmount(a) { this.amount = a; this.apply(); }
  setOn(on) { this.on = on; if (!on) this.cutDry = false; this.apply(); }

  updateTiming() {
    const t = this.ctx.currentTime;
    const s = this.beatSeconds();
    if (this.nodes?.delay && this.type === 'echo') {
      this.nodes.delay.delayTime.setTargetAtTime(Math.min(7.9, s), t, 0.05);
    }
    if (this.nodes?.lfo) {
      // one LFO cycle per (beats * 4) for flanger, per beats*2 for filter
      const cycle = this.type === 'flanger' ? s * 4 : s * 2;
      this.nodes.lfo.frequency.setTargetAtTime(1 / Math.max(0.05, cycle), t, 0.05);
    }
  }

  apply(instant = false) {
    const t = this.ctx.currentTime;
    const tc = instant ? 0.001 : 0.02;
    const a = this.amount;
    const ringOut = this.type === 'echo' || this.type === 'reverb';
    let dry = 1, wet = 0, send = 0;
    if (this.on) {
      send = 1;
      if (this.type === 'echo') { wet = a * 0.9; if (this.nodes.fb) this.nodes.fb.gain.setTargetAtTime(0.3 + a * 0.4, t, tc); }
      if (this.type === 'reverb') wet = a * 1.1;
      if (this.type === 'flanger') { wet = a; dry = 1 - a * 0.5; }
      if (this.type === 'filter') { wet = a; dry = 1 - a; }
    } else if (ringOut) {
      wet = a * 0.9;
    }
    if (this.cutDry) { dry = 0; send = 0; }
    this.dry.gain.setTargetAtTime(dry, t, this.cutDry ? 0.008 : tc);
    this.send.gain.setTargetAtTime(send, t, this.cutDry ? 0.008 : tc);
    this.wet.gain.setTargetAtTime(wet, t, ringOut ? 0.02 : tc);
    this.updateTiming();
  }
}
