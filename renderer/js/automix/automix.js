/*
 * DJBOX Auto-Mix
 *
 * 1. Track selection: harmonic (Camelot), tempo (incl. half/double time) and
 *    energy flow, avoiding repeats; or playlist order.
 * 2. Transition planning from song structure: phrase-aligned mix-out point in
 *    the outgoing track's outro, mix-in point in the incoming intro so its bass
 *    entry lands on the bass swap, transition length 8/16/32 bars.
 * 3. Styles: "Bass-Swap-Blend" (long EQ blend), "Filter-Blend" (for key clashes)
 *    and "Echo-Out" (big tempo gaps or no outro).
 * 4. Execution beat-locked to the outgoing deck: the mixer knobs/faders are moved
 *    in real time (visible in the UI), tempo is synced and glided afterwards.
 */
import { analyzeStructure, keyScore, bpmDistance } from './structure.js';
import { registry } from '../ui/controls.js';

const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
const smooth = (t) => t * t * (3 - 2 * t);
/** ramp from v0 to v1 while p goes p0..p1 (smoothstep), constant outside */
const ramp = (p, p0, p1, v0, v1) => (p <= p0 ? v0 : p >= p1 ? v1 : v0 + (v1 - v0) * smooth((p - p0) / (p1 - p0)));

export const STYLE_NAMES = { blend: 'Bass-Swap-Blend', filter: 'Filter-Blend', echo: 'Echo-Out' };

export class AutoMix extends EventTarget {
  constructor(app) {
    super();
    this.app = app;
    this.enabled = false;
    this.mode = 'smart'; // 'smart' | 'list'
    this.state = 'off';  // off | starting | waiting | transition
    this.cur = null;
    this.next = null;
    this.plan = null;
    this.played = new Set();
    this.sent = new Map();
    this.maxBars = 32;   // can be lowered (tests / short sets)
    this.glide = null;
    this.timer = null;
    this.busy = false;
  }

  emit() { this.dispatchEvent(new Event('change')); }
  get decks() { return this.app.decks; }

  // ---------- public controls ----------
  async start() {
    if (this.enabled) return;
    this.enabled = true;
    this.state = 'starting';
    this.emit();
    this.app.engine.resume();
    let cur = this.decks.find((d) => d.playing && d.loaded);
    if (!cur) {
      cur = this.decks.find((d) => d.loaded) || null;
      if (!cur) {
        const t = this.pickNext(null);
        if (!t) { this.app.toast('Auto-Mix: keine analysierten Tracks in der aktuellen Liste'); this.stop(); return; }
        await this.app.loadTrack(t, 0);
        cur = this.decks[0];
      }
      if (!cur.loaded) { this.stop(); return; }
      this.neutral(cur, true);
      cur.seekSeconds(Math.max(0, cur.analysis?.cue ?? cur.cuePoint));
      cur.play();
    }
    this.app.setMaster(cur);
    this.cur = cur;
    if (cur.track) this.played.add(cur.track.id);
    this.state = 'waiting';
    this.timer = setInterval(() => this.tick(), 10);
    await this.prepareNext();
  }

  stop() {
    this.enabled = false;
    this.state = 'off';
    clearInterval(this.timer);
    this.timer = null;
    this.glide = null;
    for (const d of this.decks) { d.autoMark = null; }
    if (this.plan?.style === 'echo' && this.cur) this.cur.channel.fx.apply();
    this.plan = null;
    this.next = null;
    this.emit();
  }

  /** Start the transition at the next 4-bar boundary. */
  mixNow() {
    if (!this.enabled || this.state !== 'waiting' || !this.plan) return;
    const s = this.plan.sOut;
    const bar = s.barAt(this.cur.position());
    let outBar = Math.ceil((bar + 0.5) / 4) * 4;
    const maxL = Math.max(1, s.nBars - outBar);
    if (this.plan.style !== 'echo') this.plan.bars = Math.max(4, Math.min(this.plan.bars, 16, Math.floor(maxL / 4) * 4 || 4));
    this.setOutPoint(outBar);
    this.emit();
  }

  /** Replace the queued track with another candidate. */
  async skipNext() {
    if (!this.enabled || this.state !== 'waiting' || this.busy) return;
    const exclude = this.next?.track?.id;
    if (this.next) { this.next.unload(); }
    await this.prepareNext(exclude);
  }

  // ---------- track selection ----------
  candidates(exclude) {
    const loaded = new Set(this.decks.filter((d) => d.track).map((d) => d.track.id));
    const rows = this.app.libUI.rows.length ? this.app.libUI.rows : this.app.library.tracks;
    return rows.filter((t) => t.analyzed && t.bpm && !loaded.has(t.id) && !this.played.has(t.id) && t.id !== exclude && !t.error);
  }

  pickNext(ref, exclude) {
    const list = this.candidates(exclude);
    if (!list.length) return null;
    if (this.mode === 'list' || !ref) {
      if (this.mode === 'list' && ref?.track) {
        const rows = this.app.libUI.rows;
        const i = rows.findIndex((t) => t.id === ref.track.id);
        for (let k = i + 1; k < rows.length; k++) if (list.includes(rows[k])) return rows[k];
      }
      if (!ref) {
        // open with a mid-energy track
        return [...list].sort((a, b) => Math.abs((a.energy || 5) - 5) - Math.abs((b.energy || 5) - 5))[0];
      }
      return list[0];
    }
    const refBpm = ref.currentBpm();
    const refKey = ref.analysis?.camelot || ref.track?.camelot;
    const refEnergy = ref.track?.energy || 5;
    const setPos = this.played.size;
    const target = clamp(refEnergy + (setPos % 4 === 3 ? -1 : 0.4), 1, 10); // gentle build with breathers
    let best = null, bestScore = -Infinity;
    for (const t of list) {
      const d = bpmDistance(refBpm, t.bpm);
      let s = 0;
      s += d < 0.06 ? 3 * (1 - d / 0.06) : d < 0.1 ? -1 : -5;
      s += keyScore(refKey, t.camelot) * 1.2;
      s -= Math.abs((t.energy || 5) - target) * 0.5;
      if (t.lastPlayed && Date.now() - t.lastPlayed < 3 * 3600e3) s -= 3;
      s += Math.random() * 0.4;
      if (s > bestScore) { bestScore = s; best = t; }
    }
    return best;
  }

  // ---------- planning ----------
  async prepareNext(exclude) {
    if (!this.enabled || this.busy) return;
    this.busy = true;
    try {
      const cur = this.cur;
      const nextDeck = this.decks.find((d) => d !== cur);
      const t = this.pickNext(cur, exclude);
      if (!t) { this.plan = null; this.next = null; this.app.toast('Auto-Mix: keine weiteren passenden Tracks – läuft aus'); this.emit(); return; }
      nextDeck.syncOn = false;
      await this.app.loadTrack(t, nextDeck.index);
      if (!this.enabled || !nextDeck.loaded || nextDeck.track?.id !== t.id) return;
      this.next = nextDeck;
      this.plan = this.makePlan(cur, nextDeck);
      this.prepareDeck();
      this.emit();
    } finally {
      this.busy = false;
    }
  }

  makePlan(cur, nxt) {
    const sOut = analyzeStructure(cur.analysis);
    const sIn = analyzeStructure(nxt.analysis);
    if (cur.track) cur.track.energy = cur.track.energy || sOut.energy;
    if (nxt.track) nxt.track.energy = nxt.track.energy || sIn.energy;
    const d = bpmDistance(cur.currentBpm(), nxt.bpm());
    const ks = keyScore(cur.analysis.camelot, nxt.analysis.camelot);
    let style = 'blend';
    if (d > 0.08) style = 'echo';
    else if (ks < 0) style = 'filter';

    const outroLen = sOut.nBars - sOut.outroStart;
    let bars;
    if (style === 'echo') bars = 3;
    else if (style === 'filter') bars = 8;
    else {
      const room = Math.max(sIn.introEnd, outroLen, 8);
      bars = room >= 32 && Math.abs(sIn.energy - sOut.energy) <= 2 ? 32 : room >= 16 ? 16 : 8;
    }
    bars = Math.min(bars, this.maxBars);

    // incoming: let its bass entry land on the swap point
    let swap = style === 'blend' ? 0.75 : style === 'filter' ? 0.75 : 0;
    let inBar = 0;
    if (style !== 'echo') {
      inBar = Math.max(0, Math.round((sIn.introEnd - bars * 0.75) / 4) * 4);
      swap = sIn.introEnd > inBar ? (sIn.introEnd - inBar) / bars : 0.5;
      swap = Math.round(swap * bars / 4) * 4 / bars;      // swap on a 4-bar phrase
      const hi = (bars - 4) / bars;                        // keep >= 4 bars to fade out
      swap = clamp(swap, Math.min(0.5, hi), hi);
    } else {
      inBar = sIn.introEnd > 32 ? Math.floor((sIn.introEnd - 16) / 4) * 4 : 0;
    }

    const plan = { style, bars, swap, inBar, sOut, sIn, bpmDist: d, keyScore: ks, outBar: 0, t0: 0, started: false, startOffsetBars: style === 'echo' ? 1 : 0, sync: style !== 'echo' || d < 0.03 };
    this.plan = plan;
    // outgoing: start at the outro so the transition ends with the track
    let outBar = style === 'echo'
      ? Math.max(4, Math.min(sOut.outroStart, sOut.nBars - bars) )
      : Math.min(sOut.outroStart, sOut.nBars - bars);
    outBar = Math.max(0, Math.floor(outBar / 4) * 4);
    this.setOutPoint(outBar);
    return plan;
  }

  setOutPoint(outBar) {
    const p = this.plan;
    const s = p.sOut;
    const now = s.barAt(this.cur.position());
    if (outBar < now + 0.5) outBar = Math.ceil((now + 0.5) / 4) * 4; // already past: next 4-bar boundary
    const maxBars = Math.max(1, Math.floor(s.nBars - outBar));
    if (p.style !== 'echo' && p.bars > maxBars) p.bars = Math.max(4, Math.floor(maxBars / 4) * 4);
    p.outBar = outBar;
    p.t0 = s.barTime(outBar);
    this.cur.autoMark = { from: p.t0, to: s.barTime(outBar + p.bars), swap: s.barTime(outBar + p.bars * p.swap) };
    if (this.next) {
      const si = p.sIn;
      const inStart = si.barTime(p.inBar);
      this.next.autoMark = { from: inStart, to: si.barTime(p.inBar + p.bars - p.startOffsetBars), swap: si.barTime(p.inBar + (p.bars * p.swap)) };
    }
  }

  prepareDeck() {
    const p = this.plan, n = this.next;
    n.pause();
    n.seekSeconds(Math.max(0, p.sIn.barTime(p.inBar)));
    this.sent.clear();
    if (p.sync) {
      this.app.setMaster(this.cur);
      n.syncTo(this.cur);
      n.syncOn = true;
    } else {
      n.syncOn = false;
      n.setPitch(0, true);
    }
    // pre-state of the incoming channel
    const set = (k, v) => this.setCtl(n, k, v);
    if (p.style === 'blend') { set('fader', 0); set('low', 0); set('mid', 0.15); set('high', 0.2); set('filter', 0); }
    else if (p.style === 'filter') { set('fader', 0); set('low', 0); set('mid', 0.5); set('high', 0.5); set('filter', -0.75); }
    else { set('fader', 1); set('low', 0.5); set('mid', 0.5); set('high', 0.5); set('filter', 0); }
    n.emit('state');
  }

  // ---------- control helpers ----------
  setCtl(deck, key, v) {
    const id = `mixer${deck.name}.${key}`;
    const c = registry.get(id);
    if (!c) return;
    const v01 = key === 'filter' ? (v + 1) / 2 : v;
    const last = this.sent.get(id);
    if (last !== undefined && Math.abs(last - v01) < 0.003) return;
    this.sent.set(id, v01);
    c.set(v01);
  }

  neutral(deck, faderUp = true) {
    for (const [k, v] of [['low', 0.5], ['mid', 0.5], ['high', 0.5], ['filter', 0]]) this.setCtl(deck, k, v);
    if (faderUp) this.setCtl(deck, 'fader', 1);
  }

  setFx(deck, { type, beats, amount, on }) {
    const fx = deck.channel.fx;
    const ui = this.app.deckUIs[deck.index];
    if (type) { fx.setType(type); ui.el.fxType.value = type; }
    if (beats) { fx.setBeats(beats); ui.el.fxBeats.textContent = beats >= 1 ? String(beats) : `1/${Math.round(1 / beats)}`; }
    if (amount !== undefined) { fx.setAmount(amount); ui.fxKnob.set(amount); }
    if (on !== undefined && fx.on !== on) { fx.setOn(on); ui.el.fxOn.classList.toggle('active', on); }
  }

  // ---------- realtime ----------
  tick() {
    if (!this.enabled) return;
    const cur = this.cur;
    if (this.glide) this.runGlide();
    if (!cur?.loaded || !this.plan || !this.next?.loaded) {
      if (this.state === 'waiting' && cur && !cur.playing && cur.loaded && cur.position() >= cur.duration - 0.1) this.stop();
      return;
    }
    const p = this.plan;
    const pos = cur.position();
    const period = cur.beatPeriod();
    const beats = (pos - p.t0) / period;
    const totalBeats = p.bars * 4;

    if (this.state === 'waiting') {
      if (!cur.playing) return;
      if (beats >= 0) {
        this.state = 'transition';
        p.started = false;
        if (p.style === 'echo') this.setFx(cur, { type: 'echo', beats: 0.5, amount: 0.35, on: true });
        this.emit();
      } else return;
    }

    if (this.state === 'transition') {
      const prog = clamp(beats / totalBeats, 0, 1);
      if (!p.started && beats >= p.startOffsetBars * 4) {
        p.started = true;
        this.next.play();
        if (p.sync) this.next.alignPhase(cur);
      }
      this.automate(prog, beats, totalBeats);
      p.progress = prog;
      if (prog >= 1 || !cur.playing) this.finish();
    }
  }

  automate(p, beats, total) {
    const plan = this.plan, A = this.cur, B = this.next;
    const sw = plan.swap, oneBeat = 1 / total;
    const set = (d, k, v) => this.setCtl(d, k, v);
    if (plan.style === 'blend') {
      set(B, 'fader', ramp(p, 0, 0.18, 0, 1));
      set(B, 'high', ramp(p, 0, sw, 0.2, 0.5));
      set(B, 'mid', ramp(p, 0.1, sw, 0.15, 0.5));
      set(B, 'low', ramp(p, sw, sw + oneBeat, 0, 0.5));
      set(A, 'low', ramp(p, sw, sw + oneBeat, 0.5, 0));
      set(A, 'mid', p < sw ? ramp(p, 0.3, sw, 0.5, 0.36) : ramp(p, sw, 1, 0.36, 0.12));
      set(A, 'high', p < sw ? ramp(p, sw * 0.6, sw, 0.5, 0.42) : ramp(p, sw, 1, 0.42, 0.18));
      set(A, 'filter', ramp(p, sw + (1 - sw) * 0.3, 1, 0, 0.35));
      set(A, 'fader', ramp(p, sw + (1 - sw) * 0.5, 1, 1, 0));
    } else if (plan.style === 'filter') {
      set(B, 'fader', ramp(p, 0, 0.15, 0, 1));
      set(B, 'filter', ramp(p, 0, sw, -0.75, 0));
      set(B, 'low', ramp(p, sw, sw + oneBeat, 0, 0.5));
      set(A, 'filter', ramp(p, 0.2, 1, 0, 0.65));
      set(A, 'low', ramp(p, sw, sw + oneBeat, 0.5, 0));
      set(A, 'fader', ramp(p, 0.8, 1, 1, 0));
    } else {
      // echo out: build the echo for one bar, then cut the dry signal and let it ring
      const fx = A.channel.fx;
      fx.setAmount(ramp(p, 0, 1 / 3, 0.35, 0.85));
      if (beats >= 4 && !plan.echoCut) { plan.echoCut = true; fx.echoOut(); }
      set(A, 'filter', ramp(p, 1 / 3, 1, 0, 0.4));
    }
  }

  finish() {
    const A = this.cur, B = this.next, p = this.plan;
    A.pause();
    if (p.style === 'echo') { this.setFx(A, { on: false }); A.channel.fx.apply(); }
    this.sent.clear();
    this.neutral(A, true);
    this.neutral(B, true);
    A.autoMark = null;
    B.autoMark = null;
    A.syncOn = false;
    B.syncOn = false;
    B.setBend(0);
    this.app.setMaster(B);
    // glide back to the track's own tempo when the difference is small
    const r = B.tempoRatio();
    if (Math.abs(r - 1) > 0.003 && Math.abs(r - 1) < 0.045) {
      this.glide = { deck: B, from: r, startBeat: B.beatIndexAt(B.position()), beats: 64 };
    }
    if (B.track) this.played.add(B.track.id);
    this.cur = B;
    this.next = null;
    this.plan = null;
    this.state = 'waiting';
    this.emit();
    // free the old deck and queue the following track
    setTimeout(() => this.enabled && this.prepareNext(), 400);
  }

  runGlide() {
    const g = this.glide;
    if (!g.deck.playing || this.state === 'transition') return;
    const t = clamp((g.deck.beatIndexAt(g.deck.position()) - g.startBeat) / g.beats, 0, 1);
    g.deck.setTempoRatio(g.from + (1 - g.from) * smooth(t));
    if (t >= 1) { g.deck.setTempoRatio(1); this.glide = null; }
  }

  /** Human readable status for the UI. */
  status() {
    if (!this.enabled) return { text: 'Aus' };
    if (this.state === 'starting') return { text: 'Startet …' };
    if (!this.plan || !this.next) return { text: this.busy ? 'Wähle nächsten Track …' : 'Spielt – keine weiteren Tracks', next: null };
    const p = this.plan;
    const t = this.next.track;
    const info = `${STYLE_NAMES[p.style]} · ${p.bars} Takte`;
    if (this.state === 'transition') return { text: `Übergang ${Math.round((p.progress || 0) * 100)} %`, info, next: t, progress: p.progress || 0 };
    const secs = (p.t0 - this.cur.position()) / this.cur.tempoRatio();
    const m = Math.floor(Math.max(0, secs) / 60), s = Math.floor(Math.max(0, secs) % 60);
    return { text: `Mix in ${m}:${String(s).padStart(2, '0')}`, info, next: t, progress: 0 };
  }
}
