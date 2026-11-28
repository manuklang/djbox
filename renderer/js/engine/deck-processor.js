/*
 * DJBOX deck playback processor (AudioWorklet).
 *
 * Holds the decoded PCM of one track and renders it at a variable rate.
 * Features: sample-accurate looping, declicked seeking, vinyl-style
 * scratching (signed velocity) and a WSOLA time-stretcher for key lock
 * (tempo change without pitch change).
 */

const GRAIN = 2048;           // WSOLA grain length (samples)
const HOP = GRAIN / 2;        // 50 % overlap -> periodic Hann sums to 1
const SEEK = 384;             // WSOLA search radius
const CORR = 192;             // correlation window length
const XFADE = 256;            // declick crossfade on seek

const WINDOW = new Float32Array(GRAIN);
for (let i = 0; i < GRAIN; i++) WINDOW[i] = 0.5 - 0.5 * Math.cos((2 * Math.PI * i) / GRAIN);

class DeckProcessor extends AudioWorkletProcessor {
  constructor() {
    super();
    this.L = null;
    this.R = null;
    this.len = 0;
    this.pos = 0;
    this.playing = false;
    this.tempo = 1;
    this.bend = 0;
    this.eff = 0;
    this.scratching = false;
    this.scratchVel = 0;
    this.loopOn = false;
    this.loopStart = 0;
    this.loopEnd = 0;
    this.keylock = false;
    this.grains = [];
    for (let i = 0; i < 4; i++) this.grains.push({ active: false, start: 0, idx: 0 });
    this.hopCounter = 0;
    this.lastGrainStart = 0;
    this.grainMode = false;
    this.fadeOld = -1;
    this.fadeN = 0;
    this.blockCount = 0;
    this.smooth = 1 - Math.exp(-1 / (sampleRate * 0.012));
    this.smoothFast = 1 - Math.exp(-1 / (sampleRate * 0.004));
    this.port.onmessage = (e) => this.onMessage(e.data);
  }

  onMessage(m) {
    switch (m.type) {
      case 'load':
        this.L = m.L;
        this.R = m.R || m.L;
        this.len = this.L.length;
        this.pos = 0;
        this.playing = false;
        this.eff = 0;
        this.loopOn = false;
        this.resetGrains();
        break;
      case 'unload':
        this.L = this.R = null;
        this.len = 0;
        this.playing = false;
        this.eff = 0;
        break;
      case 'play':
        this.playing = true;
        break;
      case 'pause':
        this.playing = false;
        break;
      case 'seek':
        this.seek(m.pos);
        break;
      case 'tempo':
        this.tempo = m.value;
        break;
      case 'bend':
        this.bend = m.value;
        break;
      case 'keylock':
        this.keylock = !!m.value;
        this.resetGrains();
        break;
      case 'scratch':
        this.scratching = !!m.active;
        this.scratchVel = m.velocity || 0;
        break;
      case 'loop':
        this.loopOn = !!m.on;
        if (m.start !== undefined) this.loopStart = m.start;
        if (m.end !== undefined) this.loopEnd = m.end;
        if (this.loopOn && m.jump && (this.pos >= this.loopEnd || this.pos < this.loopStart)) {
          this.seek(this.loopStart);
        }
        break;
    }
  }

  seek(p) {
    if (!this.L) return;
    const target = Math.max(0, Math.min(this.len - 1, p));
    if (this.eff !== 0 && !this.grainMode) {
      this.fadeOld = this.pos;
      this.fadeN = XFADE;
    }
    this.pos = target;
    if (this.grainMode) this.spawnGrain(target, false);
  }

  resetGrains() {
    for (const g of this.grains) g.active = false;
    this.hopCounter = 0;
    this.lastGrainStart = this.pos;
  }

  wrap(p) {
    if (this.loopOn && this.loopEnd > this.loopStart && p >= this.loopEnd) {
      const l = this.loopEnd - this.loopStart;
      p = this.loopStart + ((p - this.loopStart) % l);
    }
    return p;
  }

  // 4-point Hermite interpolation
  read(buf, p) {
    const i = Math.floor(p);
    if (i < 1 || i >= this.len - 2) {
      if (i < 0 || i >= this.len) return 0;
      return buf[i];
    }
    const f = p - i;
    const xm1 = buf[i - 1], x0 = buf[i], x1 = buf[i + 1], x2 = buf[i + 2];
    const c1 = 0.5 * (x1 - xm1);
    const c2 = xm1 - 2.5 * x0 + 2 * x1 - 0.5 * x2;
    const c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1);
    return ((c3 * f + c2) * f + c1) * f + x0;
  }

  readInt(buf, p) {
    p = this.wrap(p);
    const i = p | 0;
    return i >= 0 && i < this.len ? buf[i] : 0;
  }

  spawnGrain(target, search) {
    let start = target;
    if (search) {
      // WSOLA: find the offset around the target that best continues the previous grain
      const natural = this.lastGrainStart + HOP;
      const L = this.L;
      let best = 0, bestScore = -Infinity;
      for (let d = -SEEK; d <= SEEK; d += 8) {
        let s = 0;
        const base = target + d;
        for (let j = 0; j < CORR; j += 3) {
          s += this.readInt(L, natural + j) * this.readInt(L, base + j);
        }
        if (s > bestScore) { bestScore = s; best = d; }
      }
      // refine
      const coarse = best;
      for (let d = coarse - 7; d <= coarse + 7; d++) {
        let s = 0;
        const base = target + d;
        for (let j = 0; j < CORR; j += 2) {
          s += this.readInt(L, natural + j) * this.readInt(L, base + j);
        }
        if (s > bestScore) { bestScore = s; best = d; }
      }
      start = target + best;
    }
    let slot = this.grains.find((g) => !g.active);
    if (!slot) {
      // steal the oldest grain
      slot = this.grains.reduce((a, b) => (a.idx > b.idx ? a : b));
    }
    slot.active = true;
    slot.start = Math.max(0, start);
    slot.idx = 0;
    this.lastGrainStart = slot.start;
    this.hopCounter = HOP;
  }

  process(_inputs, outputs) {
    const out = outputs[0];
    const oL = out[0];
    const oR = out[1] || out[0];
    const n = oL.length;
    if (!this.L) {
      oL.fill(0);
      if (oR !== oL) oR.fill(0);
      return true;
    }

    const L = this.L, R = this.R;
    for (let i = 0; i < n; i++) {
      let target;
      if (this.scratching) target = this.scratchVel;
      else target = this.playing ? this.tempo + this.bend : 0;
      this.eff += (target - this.eff) * (this.scratching ? this.smoothFast : this.smooth);
      if (!this.playing && !this.scratching && Math.abs(this.eff) < 1e-4) this.eff = 0;

      const eff = this.eff;
      const useGrains = this.keylock && !this.scratching && eff > 0.2 && Math.abs(eff - 1) > 0.002;
      if (useGrains !== this.grainMode) {
        this.grainMode = useGrains;
        this.resetGrains();
        if (useGrains) this.spawnGrain(this.pos, false);
        else {
          this.fadeOld = -1;
        }
      }

      let l = 0, r = 0;
      if (eff !== 0) {
        if (useGrains) {
          if (this.hopCounter <= 0) this.spawnGrain(this.pos, true);
          this.hopCounter--;
          for (const g of this.grains) {
            if (!g.active) continue;
            const w = WINDOW[g.idx];
            const p = this.wrap(g.start + g.idx);
            l += w * this.read(L, p);
            r += w * this.read(R, p);
            g.idx++;
            if (g.idx >= GRAIN) g.active = false;
          }
        } else {
          l = this.read(L, this.pos);
          r = this.read(R, this.pos);
          if (this.fadeN > 0) {
            const t = this.fadeN / XFADE;
            l = l * (1 - t) + this.read(L, this.fadeOld) * t;
            r = r * (1 - t) + this.read(R, this.fadeOld) * t;
            this.fadeOld += eff;
            this.fadeN--;
          }
        }

        this.pos += eff;
        if (this.loopOn && this.loopEnd > this.loopStart) {
          if (eff > 0 && this.pos >= this.loopEnd) {
            this.pos -= this.loopEnd - this.loopStart;
          } else if (eff < 0 && this.pos < this.loopStart && this.pos > this.loopStart - 4096) {
            this.pos += this.loopEnd - this.loopStart;
          }
        }
        if (this.pos < 0) {
          this.pos = 0;
          if (!this.scratching) this.eff = 0;
        }
        if (this.pos >= this.len - 1) {
          this.pos = this.len - 1;
          this.playing = false;
          this.eff = 0;
          this.port.postMessage({ type: 'ended' });
        }
      }
      oL[i] = l;
      oR[i] = r;
    }

    if ((++this.blockCount & 1) === 0) {
      this.port.postMessage({ type: 'pos', pos: this.pos, frame: currentFrame + n, rate: this.eff, playing: this.playing });
    }
    return true;
  }
}

registerProcessor('deck-processor', DeckProcessor);

/* Recorder: forwards the master signal as interleaved PCM chunks. */
class RecorderProcessor extends AudioWorkletProcessor {
  constructor() {
    super();
    this.on = false;
    this.buf = new Float32Array(8192 * 2);
    this.fill = 0;
    this.port.onmessage = (e) => {
      if (e.data.type === 'start') { this.on = true; this.fill = 0; }
      if (e.data.type === 'stop') { this.flush(); this.on = false; this.port.postMessage({ type: 'stopped' }); }
    };
  }
  flush() {
    if (this.fill > 0) {
      this.port.postMessage({ type: 'chunk', data: this.buf.slice(0, this.fill) });
      this.fill = 0;
    }
  }
  process(inputs) {
    if (!this.on) return true;
    const inp = inputs[0];
    const l = inp[0], r = inp[1] || inp[0];
    if (!l) return true;
    for (let i = 0; i < l.length; i++) {
      this.buf[this.fill++] = l[i];
      this.buf[this.fill++] = r[i];
    }
    if (this.fill >= this.buf.length) this.flush();
    return true;
  }
}

registerProcessor('recorder-processor', RecorderProcessor);
