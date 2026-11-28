/*
 * AlphaTheta / Pioneer DJ DDJ-GRV6 mapping.
 *
 * Message numbers follow the DDJ-GRV6 MIDI Message List (E1) as implemented by
 * the public Mixxx mapping (joergbeyer/dj-controller) and the GRV6 bridge in
 * mortalinstrument/xdj-rx3-pi4. DJBOX has two decks: controller decks 1 and 3
 * drive deck A, decks 2 and 4 drive deck B (so the DECK 1/3 and 2/4 switches
 * don't matter). Mixer channels 1 and 2 drive the A/B strips.
 *
 * Every entry can still be overridden with MIDI-Learn.
 */
import { registry } from '../ui/controls.js';
import { LOOP_SIZES } from '../engine/deck.js';
import { FX_BEATS } from '../engine/fx.js';

const DECK_FOR_CH = [0, 1, 0, 1];               // MIDI ch 1-4 -> deck A/B
const PAD_CH = { 0x7: [0, false], 0x8: [0, true], 0x9: [1, false], 0xa: [1, true], 0xb: [0, false], 0xc: [0, true], 0xd: [1, false], 0xe: [1, true] };
const BEATJUMP_PADS = [-1, 1, -2, 2, -4, 4, -8, 8];
const BEATLOOP_PADS = [1 / 4, 1 / 2, 1, 2, 4, 8, 16, 32];
// GRV6 Beat FX selector positions (0x20..0x2D) -> DJBOX effect types
const FX_FOR_SLOT = ['echo', 'echo', 'echo', 'echo', 'reverb', 'filter', 'flanger', 'flanger', 'filter', 'echo', 'echo', 'reverb', 'filter', 'flanger'];
const JOG_TICKS_PER_REV = 720;
const SEC_PER_REV = 1.8; // 33 1/3 rpm

export function isGRV6(name = '') { return /GRV6/i.test(name); }

export class DDJGRV6 {
  constructor(app, output, opts = {}) {
    this.app = app;
    this.out = output || null;
    this.invertTempo = !!opts.invertTempo;
    this.shift = [false, false, false, false];
    this.msb = new Map();
    this.hw = new Map();          // last hardware value per control (soft takeover)
    this.led = new Map();         // LED cache
    this.jog = [0, 1].map(() => ({ touch: false, vel: 0, last: 0, timer: null, bendTimer: null }));
    this.fxTarget = 'A';
    this.fxSlot = 0;
    this.lastLed = 0;
  }

  deck(i) { return this.app.decks[i]; }
  ui(i) { return this.app.deckUIs[i]; }
  press(id) { const c = registry.get(id); c?.press(); return c; }
  release(id) { registry.get(id)?.release(); }

  /** Soft takeover: only apply once the hardware value meets the software value. */
  takeover(id, hw, current) {
    const last = this.hw.get(id);
    this.hw.set(id, hw);
    if (Math.abs(hw - current) < 0.04) return true;
    if (last === undefined) return Math.abs(hw - current) < 0.15;
    if (Math.abs(last - current) < 0.04) return true;         // already picked up: follow
    return (last - current) * (hw - current) <= 0; // crossed over
  }

  setRange(id, v01) {
    const c = registry.get(id);
    if (!c) return;
    if (this.takeover(id, v01, c.get())) c.set(v01);
  }

  /** 14-bit CC helper: returns 0..1 or null while waiting for the LSB. */
  hires(status, cc, value) {
    if (cc < 0x20) { this.msb.set(`${status}:${cc}`, value); return value / 127; }
    const m = this.msb.get(`${status}:${cc - 0x20}`);
    if (m === undefined) return null;
    return ((m << 7) | value) / 16383;
  }

  /** @returns {boolean} true when the message was handled */
  handle(status, d1, d2) {
    const type = status & 0xf0;
    const ch = status & 0x0f;
    const on = type === 0x90 && d2 > 0;
    if (type === 0x80) return this.handle(0x90 | ch, d1, 0);

    // ---------- deck buttons (ch 1-4, notes) ----------
    if (type === 0x90 && ch <= 3) {
      const di = DECK_FOR_CH[ch];
      const d = this.deck(di);
      const n = d.name;
      switch (d1) {
        case 0x3f: this.shift[ch] = on; return true;
        case 0x0b: if (on) this.press(`deck${n}.play`); return true;
        case 0x47: if (on) d.seekSeconds(0); return true;                      // SHIFT+PLAY: to start
        case 0x0c: on ? this.press(`deck${n}.cue`) : this.release(`deck${n}.cue`); return true;
        case 0x48: if (on) { d.pause(); d.seekSeconds(0); } return true;       // SHIFT+CUE: back to start
        case 0x58: if (on) this.app.toggleSync(d); return true;
        case 0x5c: if (on) this.app.setMaster(d); return true;                 // SHIFT+SYNC: master
        case 0x1a: if (on) this.press(`deck${n}.keylock`); return true;        // MASTER TEMPO
        case 0x60: if (on) this.press(`deck${n}.tempoRange`); return true;     // SHIFT+MASTER TEMPO: range
        case 0x10: if (on) d.loopIn(); return true;
        case 0x4c: if (on) d.autoLoop(4); return true;                         // SHIFT+LOOP IN: 4 beat
        case 0x11: if (on) d.loopOut(); return true;
        case 0x4d: if (on) d.reloop(); return true;
        case 0x50: if (on && d.loop.on) d.exitLoop(); return true;
        case 0x51: if (on) (d.loop.on ? d.resizeLoop(0.5) : this.callCue(d, -1)); return true; // CUE/LOOP CALL ◀
        case 0x53: if (on) (d.loop.on ? d.resizeLoop(2) : this.callCue(d, 1)); return true;    // CUE/LOOP CALL ▶
        case 0x3d: if (on) d.beatJump(-d.jumpBeats); return true;
        case 0x3e: if (on) d.beatJump(d.jumpBeats); return true;
        case 0x35: if (on) this.press(`deck${n}.quantize`); return true;
        case 0x54: if (on) this.press(`mixer${n}.cue`); return true;           // headphone CUE
        case 0x36: case 0x67: this.jogTouch(di, on); return true;
        default: return false;
      }
    }

    // ---------- deck + mixer CCs (ch 1-4) ----------
    if (type === 0xb0 && ch <= 3) {
      const di = DECK_FOR_CH[ch];
      const d = this.deck(di);
      const n = d.name;
      const mixerCh = ch <= 1; // only mixer channels 1/2 drive the two strips
      switch (d1) {
        case 0x00: case 0x20: {
          const v = this.hires(status, d1, d2);
          if (v === null || d1 === 0x00) return true; // apply with LSB (full resolution)
          let p = v * 2 - 1;                // top (0) = slower, like the hardware
          if (this.invertTempo) p = -p;
          if (this.takeover(`tempo${ch}`, (p + 1) / 2, (d.pitch + 1) / 2)) d.setPitch(p);
          return true;
        }
        case 0x22: this.jogTurn(di, d2 - 64, 'scratch'); return true;
        case 0x21: case 0x23: this.jogTurn(di, d2 - 64, 'bend'); return true;
        case 0x29: case 0x26: this.jogTurn(di, d2 - 64, 'search'); return true;
      }
      if (!mixerCh) return d1 === 0x04 || d1 === 0x07 || d1 === 0x0b || d1 === 0x0f || d1 === 0x13 || d1 >= 0x24;
      const key = { 0x04: 'trim', 0x07: 'high', 0x0b: 'mid', 0x0f: 'low', 0x13: 'fader' }[d1 & 0x1f];
      if (key) {
        const v = this.hires(status, d1, d2);
        if (v !== null) this.setRange(`mixer${n}.${key}`, v);
        return true;
      }
      return false;
    }

    // ---------- performance pads (ch 8-15) ----------
    if (type === 0x90 && PAD_CH[ch]) {
      const [di, shifted] = PAD_CH[ch];
      if (!on) return true;
      const d = this.deck(di);
      const pad = d1 & 0x07;
      const bank = d1 & 0xf8;
      if (bank === 0x00) { shifted ? d.deleteHotCue(pad) : d.hotCue(pad); }
      else if (bank === 0x20) d.beatJump(BEATJUMP_PADS[pad] * (shifted ? 4 : 1));
      else if (bank === 0x60) {
        const beats = BEATLOOP_PADS[pad];
        d.loopSizeIndex = LOOP_SIZES.indexOf(beats);
        d.autoLoop(beats);
      } else if (bank === 0x30) { shifted ? d.deleteHotCue(pad) : d.hotCue(pad); } // sampler mode -> cues
      else return false;
      this.ui(di).renderPads();
      return true;
    }

    // ---------- global mixer (ch 7) ----------
    if (type === 0xb0 && ch === 6) {
      if (d1 === 0x40) { // browse rotary, relative
        const delta = d2 < 64 ? d2 : d2 - 128;
        this.app.libUI.moveSelection(delta);
        return true;
      }
      const v = this.hires(status, d1, d2);
      const base = d1 & 0x1f;
      if (v === null) return true;
      if (base === 0x1f) { this.setRange('mixer.crossfader', v); return true; }
      if (base === 0x08) { this.setRange('master.volume', v); return true; }
      if (base === 0x0c) { this.setRange('phones.mix', v); return true; }
      if (base === 0x0d) { this.setRange('phones.volume', v); return true; }
      if (base === 0x17 || base === 0x18) { this.setRange(`mixer${'AB'[base - 0x17]}.filter`, v); return true; } // CFX / filter
      if (base === 0x19 || base === 0x1a) return true; // CFX ch 3/4
      return false;
    }
    if (type === 0x90 && ch === 6) {
      if (!on) return true;
      if (d1 >= 0x46 && d1 <= 0x49) { this.app.loadTrack(this.app.libUI.selectedTrack(), (d1 - 0x46) % 2); return true; }
      if (d1 === 0x41 || d1 === 0x42) { const t = this.app.libUI.selectedTrack(); if (t) this.app.loadTrack(t, null); return true; }
      if (d1 === 0x65 || d1 === 0x7a) return true;
      return false;
    }

    // ---------- Beat FX (ch 5) ----------
    if (ch === 4) {
      if (type === 0x90) {
        if (!on) return true;
        if (d1 >= 0x20 && d1 <= 0x2d) { this.fxSlot = d1 - 0x20; this.applyFx({ type: FX_FOR_SLOT[this.fxSlot] }); return true; }
        if (d1 >= 0x10 && d1 <= 0x1b) { this.fxTarget = { 0x10: 'A', 0x11: 'B', 0x12: 'A', 0x13: 'B' }[d1] || 'AB'; return true; }
        if (d1 === 0x47) { this.applyFx({ toggle: true }); return true; }
        if (d1 === 0x4a || d1 === 0x4b) { this.applyFx({ beatStep: d1 === 0x4a ? -1 : 1 }); return true; }
        return false;
      }
      if (type === 0xb0 && (d1 === 0x02 || d1 === 0x22)) {
        const v = this.hires(status, d1, d2);
        if (v !== null) this.applyFx({ amount: v });
        return true;
      }
    }
    return false;
  }

  applyFx({ type, toggle, beatStep, amount }) {
    for (const n of this.fxTarget) {
      const i = 'AB'.indexOf(n);
      const fx = this.deck(i).channel.fx;
      const ui = this.ui(i);
      if (type) { fx.setType(type); ui.el.fxType.value = type; }
      if (toggle) this.press(`deck${n}.fxOn`);
      if (beatStep) this.press(`deck${n}.${beatStep < 0 ? 'fxBeatDown' : 'fxBeatUp'}`);
      if (amount !== undefined) { const c = registry.get(`deck${n}.fxAmount`); c?.set(amount); }
    }
    void FX_BEATS;
  }

  callCue(d, dir) {
    const pos = d.position();
    const pts = [d.cuePoint, ...d.hotCues.filter(Boolean).map((c) => c.t)].sort((a, b) => a - b);
    const target = dir < 0 ? [...pts].reverse().find((t) => t < pos - 0.05) : pts.find((t) => t > pos + 0.05);
    if (target !== undefined) d.seekSeconds(target);
  }

  // ---------- jog wheels ----------
  jogTouch(di, on) {
    const j = this.jog[di];
    const d = this.deck(di);
    j.touch = on;
    if (!d.loaded) return;
    if (on) { j.vel = 0; j.last = performance.now(); d.send({ type: 'scratch', active: true, velocity: 0 }); }
    else { clearTimeout(j.timer); d.send({ type: 'scratch', active: false }); }
  }

  jogTurn(di, ticks, mode) {
    const d = this.deck(di);
    const j = this.jog[di];
    if (!d.loaded || !ticks) return;
    const now = performance.now();
    if (mode === 'search') { d.seekSeconds(d.position() + ticks * 0.04); return; }
    if (mode === 'scratch' && j.touch) {
      const dt = Math.max(2, Math.min(40, now - j.last)) / 1000;
      j.last = now;
      const inst = (ticks / JOG_TICKS_PER_REV) * SEC_PER_REV / dt;
      j.vel = j.vel * 0.55 + inst * 0.45;
      d.send({ type: 'scratch', active: true, velocity: Math.max(-8, Math.min(8, j.vel)) });
      clearTimeout(j.timer);
      j.timer = setTimeout(() => { if (j.touch) { j.vel = 0; d.send({ type: 'scratch', active: true, velocity: 0 }); } }, 30);
      return;
    }
    // pitch bend (outer ring / vinyl mode off)
    if (d.playing) {
      d.setBend(Math.max(-0.3, Math.min(0.3, ticks * 0.012)));
      clearTimeout(j.bendTimer);
      j.bendTimer = setTimeout(() => d.setBend(0), 70);
    } else {
      d.seekSeconds(d.position() + ticks * 0.004);
    }
  }

  // ---------- LED feedback ----------
  send(status, d1, value) {
    if (!this.out) return;
    const k = (status << 8) | d1;
    if (this.led.get(k) === value) return;
    this.led.set(k, value);
    try { this.out.send([status, d1, value]); } catch { /* port gone */ }
  }

  /** Called from the app's animation loop. */
  updateLeds() {
    if (!this.out) return;
    const now = performance.now();
    if (now - this.lastLed < 30) return;
    this.lastLed = now;
    const blink = Math.floor(now / 250) % 2 === 0;
    this.app.decks.forEach((d, di) => {
      for (const ch of [di, di + 2]) {
        const st = 0x90 + ch;
        const atCue = d.loaded && !d.playing && Math.abs(d.position() - d.cuePoint) < 0.02;
        this.send(st, 0x0b, d.playing ? 0x7f : (d.loaded && blink && !atCue ? 0x7f : 0));
        this.send(st, 0x0c, atCue || (d.cuePreviewing) ? 0x7f : (d.loaded && !d.playing && blink ? 0x7f : 0));
        this.send(st, 0x58, d.syncOn ? 0x7f : 0);
        this.send(st, 0x5c, d.isMaster ? 0x7f : 0);
        this.send(st, 0x1a, d.keylock ? 0x7f : 0);
        this.send(st, 0x10, d.loop.on ? 0x7f : (d.loop.pendingIn && blink ? 0x7f : 0));
        this.send(st, 0x11, d.loop.on ? 0x7f : 0);
        this.send(st, 0x4d, d.loop.on ? 0x7f : 0);
        this.send(st, 0x54, d.channel.state.cue ? 0x7f : 0);
        this.send(st, 0x35, d.quantize ? 0x7f : 0);
      }
      // pads (hot cue + beat loop banks), normal and shift channels
      for (const pc of [0x97 + 2 * di, 0x98 + 2 * di, 0x9b + 2 * di, 0x9c + 2 * di]) {
        for (let p = 0; p < 8; p++) {
          this.send(pc, 0x00 + p, d.hotCues[p] ? 0x7f : 0);
          this.send(pc, 0x60 + p, d.loop.on && Math.abs(d.loop.beats - BEATLOOP_PADS[p]) < 1e-6 ? 0x7f : 0);
        }
      }
      // load LED + VU meter (5 steps: -24/-18/-12/-6/0 dBFS)
      this.send(0x9f, di, d.loaded ? 0x7f : 0);
      const [l, r] = d.channel.peak();
      const db = 20 * Math.log10(Math.max(l, r) + 1e-9);
      let vu = 0;
      for (const [th, val] of [[0, 0x77], [-6, 0x65], [-12, 0x57], [-18, 0x41], [-24, 0x26]]) { if (db >= th) { vu = val; break; } }
      this.send(0xb0 + di, 0x02, vu);
    });
  }

  allOff() {
    if (!this.out) return;
    for (const [k] of this.led) { try { this.out.send([k >> 8, k & 0xff, 0]); } catch { /* ignore */ } }
    this.led.clear();
  }
}
