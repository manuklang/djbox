/*
 * Deck controller (main thread). Wraps one deck-processor worklet node and
 * implements DJ transport logic: cue, hot cues, loops, beat jump, sync.
 */

export const HOTCUE_COLORS = ['#ff3b5c', '#ff9f1a', '#ffd60a', '#3ddc84', '#2ec5ff', '#5b6cff', '#c45bff', '#ff5bd1'];
export const LOOP_SIZES = [1 / 32, 1 / 16, 1 / 8, 1 / 4, 1 / 2, 1, 2, 4, 8, 16, 32, 64];
export const TEMPO_RANGES = [0.06, 0.1, 0.16, 0.5];

export class Deck extends EventTarget {
  constructor(engine, index) {
    super();
    this.engine = engine;
    this.index = index;
    this.name = 'AB'[index];
    this.ctx = engine.ctx;
    this.sr = this.ctx.sampleRate;
    this.node = new AudioWorkletNode(this.ctx, 'deck-processor', {
      numberOfInputs: 0,
      numberOfOutputs: 1,
      outputChannelCount: [2],
    });
    this.node.port.onmessage = (e) => this.onWorklet(e.data);
    this.channel = engine.addChannel(() => this.currentBpm());
    this.node.connect(this.channel.input);

    this.track = null;
    this.analysis = null;
    this.length = 0; // samples
    this.loading = false;

    this.playing = false;
    this.reportPos = 0;
    this.reportFrame = 0;
    this.reportRate = 0;

    this.pitch = 0; // -1..1 of range
    this.rangeIndex = 1;
    this.keylock = true;
    this.quantize = true;
    this.slip = false;
    this.syncOn = false;
    this.isMaster = false;
    this.cuePoint = 0;
    this.hotCues = new Array(8).fill(null);
    this.loop = { on: false, start: 0, end: 0, beats: 4 };
    this.loopSizeIndex = LOOP_SIZES.indexOf(4);
    this.jumpBeats = 4;
    this.cueHeld = false;
    this.cuePreviewing = false;
    this.bend = 0;
    this.send({ type: 'keylock', value: this.keylock });
  }

  send(m, transfer) { this.node.port.postMessage(m, transfer || []); }
  emit(type, detail) { this.dispatchEvent(new CustomEvent(type, { detail })); }

  onWorklet(m) {
    if (m.type === 'pos') {
      this.reportPos = m.pos;
      this.reportFrame = m.frame;
      this.reportRate = m.rate;
    } else if (m.type === 'ended') {
      this.playing = false;
      this.emit('state');
      this.emit('ended');
    }
  }

  // ---------- loading ----------
  async load(track, pcm, analysis) {
    this.pause();
    this.track = track;
    this.analysis = analysis;
    this.length = pcm.L.length;
    this.reportPos = 0;
    this.reportFrame = this.ctx.currentTime * this.sr;
    this.reportRate = 0;
    this.loop = { on: false, start: 0, end: 0, beats: LOOP_SIZES[this.loopSizeIndex] };
    this.send({ type: 'load', L: pcm.L, R: pcm.R }, [pcm.L.buffer, ...(pcm.R && pcm.R !== pcm.L ? [pcm.R.buffer] : [])]);
    this.hotCues = (track.hotCues || new Array(8).fill(null)).map((c) => (c ? { ...c } : null));
    while (this.hotCues.length < 8) this.hotCues.push(null);
    this.cuePoint = track.cue ?? (analysis ? Math.max(0, analysis.firstBeat) : 0);
    this.seekSeconds(this.cuePoint);
    // auto gain
    if (analysis && analysis.loudness) {
      const target = 0.2; // ~ -14 dBFS RMS
      const g = Math.max(0.35, Math.min(2.5, target / analysis.loudness));
      this.channel.set('autoGain', this.engine.autoGain === false ? 1 : g);
    } else {
      this.channel.set('autoGain', 1);
    }
    this.emit('loaded');
    this.emit('state');
  }

  unload() {
    this.pause();
    this.send({ type: 'unload' });
    this.track = null;
    this.analysis = null;
    this.length = 0;
    this.emit('loaded');
    this.emit('state');
  }

  get loaded() { return !!this.track && this.length > 0; }
  get duration() { return this.length / this.sr; }

  // ---------- position ----------
  /** Estimated playhead in samples, interpolated between worklet reports. */
  positionSamples() {
    if (!this.loaded) return 0;
    const now = this.ctx.currentTime * this.sr;
    let p = this.reportPos + (now - this.reportFrame) * this.reportRate;
    if (this.loop.on && this.reportRate > 0 && p >= this.loop.end && this.loop.end > this.loop.start) {
      p = this.loop.start + ((p - this.loop.start) % (this.loop.end - this.loop.start));
    }
    return Math.max(0, Math.min(this.length, p));
  }
  position() { return this.positionSamples() / this.sr; }

  // ---------- tempo ----------
  get range() { return TEMPO_RANGES[this.rangeIndex]; }
  tempoRatio() { return 1 + this.pitch * this.range; }
  bpm() { return this.analysis?.bpm || 0; }
  currentBpm() { return this.bpm() * this.tempoRatio(); }

  setPitch(p, fromSync = false) {
    this.pitch = Math.max(-1, Math.min(1, p));
    if (!fromSync) this.pitchTouchedAt = performance.now();
    this.send({ type: 'tempo', value: this.tempoRatio() });
    if (!fromSync && this.syncOn && !this.isMaster) {
      // moving the pitch on a synced slave disables sync (like hardware)
      this.syncOn = false;
    }
    this.emit('tempo');
    this.emit('state');
  }
  setTempoRatio(r) {
    const needed = Math.abs(r - 1);
    while (needed > this.range && this.rangeIndex < TEMPO_RANGES.length - 1) this.rangeIndex++;
    this.setPitch((r - 1) / this.range, true);
  }
  cycleRange() {
    const ratio = this.tempoRatio();
    this.rangeIndex = (this.rangeIndex + 1) % TEMPO_RANGES.length;
    if (Math.abs(ratio - 1) > this.range) this.pitch = Math.sign(ratio - 1);
    else this.pitch = (ratio - 1) / this.range;
    this.send({ type: 'tempo', value: this.tempoRatio() });
    this.emit('tempo');
    this.emit('state');
  }
  resetTempo() { this.setPitch(0); }
  setKeylock(on) { this.keylock = on; this.send({ type: 'keylock', value: on }); this.emit('state'); }
  setBend(b) { this.bend = b; this.send({ type: 'bend', value: b }); }

  // ---------- transport ----------
  play() {
    if (!this.loaded) return;
    this.engine.resume();
    if (!this.playing) this.playStartedAt = performance.now();
    this.playing = true;
    this.send({ type: 'play' });
    this.emit('state');
    this.emit('play');
  }
  pause() {
    this.playing = false;
    this.send({ type: 'pause' });
    this.emit('state');
  }
  togglePlay() {
    if (this.cuePreviewing) { this.cuePreviewing = false; this.playing = true; this.emit('state'); return; }
    this.playing ? this.pause() : this.play();
  }

  seekSamples(s) {
    s = Math.max(0, Math.min(this.length - 1, s));
    this.reportPos = s;
    this.reportFrame = this.ctx.currentTime * this.sr;
    this.send({ type: 'seek', pos: s });
  }
  seekSeconds(t) { this.seekSamples(t * this.sr); }

  // ---------- beat grid ----------
  beatPeriod() { const b = this.bpm(); return b ? 60 / b : 0; } // track seconds
  firstBeat() { return this.analysis?.firstBeat || 0; }
  beatIndexAt(t) { const p = this.beatPeriod(); return p ? (t - this.firstBeat()) / p : 0; }
  nearestBeat(t) {
    const p = this.beatPeriod();
    if (!p) return t;
    return this.firstBeat() + Math.round((t - this.firstBeat()) / p) * p;
  }
  quantized(t) { return this.quantize && this.beatPeriod() ? this.nearestBeat(t) : t; }

  // ---------- cue (CDJ style) ----------
  cueDown() {
    if (!this.loaded) return;
    this.engine.resume();
    if (this.playing && !this.cuePreviewing) {
      this.pause();
      this.seekSeconds(this.cuePoint);
      return;
    }
    const pos = this.position();
    if (Math.abs(pos - this.cuePoint) < 0.02) {
      // preview from the cue point while held
      this.cueHeld = true;
      this.cuePreviewing = true;
      this.play();
    } else {
      this.setCuePoint(this.quantized(pos));
      this.seekSeconds(this.cuePoint);
    }
  }
  cueUp() {
    if (this.cuePreviewing && this.cueHeld) {
      this.cueHeld = false;
      if (this.cuePreviewing) {
        this.cuePreviewing = false;
        this.pause();
        this.seekSeconds(this.cuePoint);
      }
    }
    this.cueHeld = false;
  }
  setCuePoint(t) {
    this.cuePoint = t;
    if (this.track) this.track.cue = t;
    this.emit('cues');
  }

  // ---------- hot cues ----------
  hotCue(i) {
    if (!this.loaded) return;
    this.engine.resume();
    const c = this.hotCues[i];
    if (!c) {
      const t = this.quantized(this.position());
      this.hotCues[i] = { t, color: HOTCUE_COLORS[i] };
      this.persistCues();
      return;
    }
    if (this.loop.on && (c.t < this.loop.start / this.sr || c.t >= this.loop.end / this.sr)) this.exitLoop();
    this.seekSeconds(c.t);
    if (!this.playing) this.play();
  }
  deleteHotCue(i) {
    this.hotCues[i] = null;
    this.persistCues();
  }
  persistCues() {
    if (this.track) this.track.hotCues = this.hotCues.map((c) => (c ? { ...c } : null));
    this.emit('cues');
  }

  // ---------- loops ----------
  loopBeatsSamples(beats) { return beats * this.beatPeriod() * this.sr; }

  autoLoop(beats = LOOP_SIZES[this.loopSizeIndex]) {
    if (!this.loaded || !this.beatPeriod()) return;
    if (this.loop.on && Math.abs(this.loop.beats - beats) < 1e-9) { this.exitLoop(); return; }
    const pos = this.position();
    let start = pos;
    if (this.quantize) {
      const unit = this.beatPeriod() * Math.min(1, beats);
      start = this.firstBeat() + Math.floor((pos - this.firstBeat()) / unit + 1e-6) * unit;
    }
    const s = Math.max(0, start * this.sr);
    this.setLoop(s, s + this.loopBeatsSamples(beats), beats);
  }
  setLoop(start, end, beats) {
    this.loop = { on: true, start, end, beats };
    this.send({ type: 'loop', on: true, start, end, jump: true });
    this.emit('loop');
  }
  loopIn() {
    if (!this.loaded) return;
    const t = this.quantized(this.position());
    this.loop = { on: false, start: t * this.sr, end: 0, beats: 0, pendingIn: true };
    this.emit('loop');
  }
  loopOut() {
    if (!this.loaded) return;
    const t = this.quantized(this.position()) * this.sr;
    if (this.loop.start != null && t > this.loop.start + 64) {
      const beats = this.beatPeriod() ? (t - this.loop.start) / this.sr / this.beatPeriod() : 0;
      this.setLoop(this.loop.start, t, beats);
    }
  }
  exitLoop() {
    this.loop.on = false;
    this.send({ type: 'loop', on: false });
    this.emit('loop');
  }
  reloop() {
    if (this.loop.on) { this.exitLoop(); return; }
    if (this.loop.end > this.loop.start) {
      this.loop.on = true;
      this.send({ type: 'loop', on: true, start: this.loop.start, end: this.loop.end });
      this.seekSamples(this.loop.start);
      if (!this.playing) this.play();
      this.emit('loop');
    }
  }
  resizeLoop(factor) {
    const idx = Math.max(0, Math.min(LOOP_SIZES.length - 1, this.loopSizeIndex + (factor > 1 ? 1 : -1)));
    this.loopSizeIndex = idx;
    if (this.loop.on) {
      const len = (this.loop.end - this.loop.start) * factor;
      if (len < 32) return;
      const end = this.loop.start + len;
      this.loop.end = end;
      this.loop.beats *= factor;
      this.send({ type: 'loop', on: true, start: this.loop.start, end, jump: true });
    }
    this.emit('loop');
  }

  beatJump(beats) {
    if (!this.loaded || !this.beatPeriod()) return;
    const d = beats * this.beatPeriod() * this.sr;
    if (this.loop.on) {
      this.loop.start += d;
      this.loop.end += d;
      this.send({ type: 'loop', on: true, start: this.loop.start, end: this.loop.end });
      this.emit('loop');
    }
    this.seekSamples(this.positionSamples() + d);
  }

  // ---------- sync ----------
  syncTo(master) {
    if (!this.loaded || !master?.loaded || !this.bpm() || !master.bpm()) return false;
    let target = master.currentBpm();
    const mine = this.bpm();
    // handle half/double time
    while (target / mine > 1.45) target /= 2;
    while (target / mine < 0.69) target *= 2;
    this.setTempoRatio(target / mine);
    this.alignPhase(master);
    return true;
  }
  phase() {
    const b = this.beatIndexAt(this.position());
    return b - Math.floor(b);
  }
  phaseError(master) {
    // in beats, -0.5..0.5 (positive: this deck is behind)
    const ratio = master.currentBpm() / this.currentBpm();
    let mp = master.phase();
    // if bpm doubled/halved, compare on the slower grid
    if (ratio > 1.45 || ratio < 0.69) mp = (master.beatIndexAt(master.position()) / (ratio > 1 ? 2 : 0.5)) % 1;
    let d = mp - this.phase();
    if (d > 0.5) d -= 1;
    if (d < -0.5) d += 1;
    return d;
  }
  alignPhase(master) {
    if (!master?.loaded || !master.bpm()) return;
    const d = this.phaseError(master);
    this.seekSeconds(this.position() + d * this.beatPeriod());
  }
}
