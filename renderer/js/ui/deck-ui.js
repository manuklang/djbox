import { Knob, Fader, bindButton } from './controls.js';
import { askText } from './dialog.js';
import { OverviewWaveform } from './waveform.js';
import { LOOP_SIZES, TEMPO_RANGES } from '../engine/deck.js';
import { FX_TYPES, FX_BEATS } from '../engine/fx.js';

export const fmtTime = (s, showMs = false) => {
  if (!isFinite(s) || s < 0) s = 0;
  const m = Math.floor(s / 60);
  const sec = Math.floor(s % 60);
  const base = `${m}:${String(sec).padStart(2, '0')}`;
  return showMs ? `${base}.${Math.floor((s % 1) * 10)}` : base;
};

const fmtBeats = (b) => {
  if (b >= 1) return String(b);
  return `1/${Math.round(1 / b)}`;
};

const ICON_PLAY = '<svg viewBox="0 0 24 24" width="22" height="22"><path d="M7 4.5v15l12-7.5z" fill="currentColor"/></svg>';
const ICON_PAUSE = '<svg viewBox="0 0 24 24" width="22" height="22"><path d="M6.5 4.5h4v15h-4zM13.5 4.5h4v15h-4z" fill="currentColor"/></svg>';

function deckTemplate(name) {
  return `
  <header class="deck-head">
    <div class="deck-badge">${name}</div>
    <div class="deck-art"></div>
    <div class="deck-titles">
      <div class="deck-title">Kein Track geladen</div>
      <div class="deck-artist">Track aus der Bibliothek hierher ziehen</div>
    </div>
    <div class="deck-key" title="Tonart (Camelot)"><span class="key-camelot">–</span><span class="key-name"></span></div>
    <div class="deck-bpm" title="Doppelklick: BPM manuell setzen"><span class="bpm-value">–</span><span class="bpm-pitch">0.0%</span></div>
  </header>
  <div class="deck-overview">
    <canvas></canvas>
  </div>
  <div class="deck-timebar">
    <span class="t-elapsed">0:00.0</span>
    <div class="phase-meter"><i></i><i></i><i></i><i></i></div>
    <span class="t-remain">-0:00.0</span>
  </div>
  <div class="deck-body">
    <div class="deck-transport">
      <div class="sync-row">
        <button class="btn btn-sync" title="Sync (Tempo + Phase angleichen)">SYNC</button>
        <button class="btn btn-master" title="Diesen Deck als Tempo-Master setzen">MASTER</button>
      </div>
      <button class="btn-round btn-cue" title="Cue">CUE</button>
      <button class="btn-round btn-play" title="Play / Pause">${ICON_PLAY}</button>
    </div>
    <div class="jog" title="Innen: Scratch · Außen: Pitch-Bend · Scrollrad: Feinsuche">
      <canvas></canvas>
      <div class="jog-center"><span class="jog-remain">–</span><span class="jog-label">REMAIN</span></div>
    </div>
    <div class="deck-perf">
      <div class="pad-modes">
        <button class="chip active" data-mode="hot">HOT CUE</button>
        <button class="chip" data-mode="loop">LOOP</button>
        <button class="chip" data-mode="jump">JUMP</button>
      </div>
      <div class="pads"></div>
      <div class="loop-row">
        <button class="btn sm loop-half" title="Loop halbieren">½</button>
        <button class="btn sm loop-size" title="Auto-Loop setzen / verlassen">4</button>
        <button class="btn sm loop-double" title="Loop verdoppeln">2×</button>
        <button class="btn sm loop-in" title="Loop In">IN</button>
        <button class="btn sm loop-out" title="Loop Out">OUT</button>
        <button class="btn sm loop-re" title="Reloop / Exit">RELOOP</button>
      </div>
      <div class="loop-row">
        <button class="btn sm jump-back" title="Beat Jump zurück">◀</button>
        <button class="btn sm jump-size" title="Beat-Jump-Größe ändern">4</button>
        <button class="btn sm jump-fwd" title="Beat Jump vor">▶</button>
        <button class="btn sm btn-quant active" title="Quantize: Cues & Loops rasten auf dem Beat ein">Q</button>
        <button class="btn sm btn-eject" title="Track auswerfen">⏏</button>
      </div>
    </div>
    <div class="tempo">
      <button class="btn xs tempo-range" title="Tempo-Bereich">±10%</button>
      <div class="tempo-fader"></div>
      <div class="bend">
        <button class="btn xs bend-down" title="Pitch Bend −">−</button>
        <button class="btn xs bend-up" title="Pitch Bend +">+</button>
      </div>
      <button class="btn xs btn-keylock active" title="Key Lock / Master Tempo: Tonhöhe bleibt beim Tempowechsel gleich">KEY</button>
      <button class="btn xs tempo-reset" title="Tempo zurücksetzen">0</button>
    </div>
  </div>
  <div class="deck-fx">
    <span class="fx-label">FX</span>
    <select class="fx-type">${FX_TYPES.map((f) => `<option value="${f.id}">${f.name}</option>`).join('')}</select>
    <button class="btn xs fx-beat-down">◀</button>
    <span class="fx-beats">1/2</span>
    <button class="btn xs fx-beat-up">▶</button>
    <div class="fx-amount"></div>
    <button class="btn sm fx-on">ON</button>
  </div>`;
}

export class DeckUI {
  constructor(root, deck, { accent, onLoadRequest, onCuesChanged, onGridEdit, toast }) {
    this.root = root;
    this.deck = deck;
    this.accent = accent;
    this.toast = toast;
    this.onCuesChanged = onCuesChanged;
    this.onGridEdit = onGridEdit;
    this.padMode = 'hot';
    root.innerHTML = deckTemplate(deck.name);
    root.style.setProperty('--deck', accent);
    const $ = (s) => root.querySelector(s);
    this.$ = $;
    this.el = {
      title: $('.deck-title'), artist: $('.deck-artist'), art: $('.deck-art'),
      camelot: $('.key-camelot'), keyName: $('.key-name'),
      bpm: $('.bpm-value'), pitch: $('.bpm-pitch'),
      elapsed: $('.t-elapsed'), remain: $('.t-remain'), jogRemain: $('.jog-remain'),
      phase: [...root.querySelectorAll('.phase-meter i')],
      play: $('.btn-play'), cue: $('.btn-cue'), sync: $('.btn-sync'), master: $('.btn-master'),
      pads: $('.pads'), loopSize: $('.loop-size'), jumpSize: $('.jump-size'),
      loopRe: $('.loop-re'), loopIn: $('.loop-in'), loopOut: $('.loop-out'),
      range: $('.tempo-range'), keylock: $('.btn-keylock'), quant: $('.btn-quant'),
      fxType: $('.fx-type'), fxBeats: $('.fx-beats'), fxOn: $('.fx-on'),
      jog: $('.jog canvas'),
    };
    this.overview = new OverviewWaveform($('.deck-overview canvas'), deck, accent);
    this.jogCtx = this.el.jog.getContext('2d');
    this.buildPads();
    this.bind(onLoadRequest);
    deck.addEventListener('loaded', () => this.onLoaded());
    deck.addEventListener('state', () => this.updateState());
    deck.addEventListener('cues', () => { this.renderPads(); this.onCuesChanged?.(deck); });
    deck.addEventListener('loop', () => this.updateLoop());
    deck.addEventListener('tempo', () => this.updateTempo());
    this.onLoaded();
  }

  id(s) { return `deck${this.deck.name}.${s}`; }

  buildPads() {
    this.padEls = [];
    for (let i = 0; i < 8; i++) {
      const b = document.createElement('button');
      b.className = 'pad';
      b.innerHTML = '<span class="pad-name"></span><span class="pad-sub"></span>';
      this.el.pads.appendChild(b);
      this.padEls.push(b);
      bindButton(b, this.id(`pad${i + 1}`), (e) => this.padPress(i, e), () => this.padRelease(i));
      b.addEventListener('contextmenu', (e) => {
        e.preventDefault();
        if (this.padMode === 'hot') this.deck.deleteHotCue(i);
      });
    }
    this.renderPads();
  }

  padPress(i, e) {
    const d = this.deck;
    if (this.padMode === 'hot') {
      if (e?.shiftKey || e?.altKey) d.deleteHotCue(i);
      else d.hotCue(i);
    } else if (this.padMode === 'loop') {
      const beats = [1 / 4, 1 / 2, 1, 2, 4, 8, 16, 32][i];
      d.loopSizeIndex = LOOP_SIZES.indexOf(beats);
      d.autoLoop(beats);
    } else if (this.padMode === 'jump') {
      const beats = [-1, -4, -8, -16, 1, 4, 8, 16][i];
      d.beatJump(beats);
    }
    this.renderPads();
  }
  padRelease() {}

  setPadMode(mode) {
    this.padMode = mode;
    this.root.querySelectorAll('.pad-modes .chip').forEach((c) => c.classList.toggle('active', c.dataset.mode === mode));
    this.renderPads();
  }

  renderPads() {
    const d = this.deck;
    this.padEls.forEach((b, i) => {
      const name = b.firstElementChild, sub = b.lastElementChild;
      b.style.removeProperty('--pad');
      b.classList.remove('set', 'on');
      if (this.padMode === 'hot') {
        const c = d.hotCues[i];
        name.textContent = 'ABCDEFGH'[i];
        sub.textContent = c ? fmtTime(c.t, true) : '';
        if (c) { b.classList.add('set'); b.style.setProperty('--pad', c.color); }
        b.title = c ? 'Klick: springen · Shift/Rechtsklick: löschen' : 'Klick: Hot Cue setzen';
      } else if (this.padMode === 'loop') {
        const beats = [1 / 4, 1 / 2, 1, 2, 4, 8, 16, 32][i];
        name.textContent = fmtBeats(beats);
        sub.textContent = 'BEAT';
        b.style.setProperty('--pad', '#3ddc84');
        b.classList.add('set');
        if (d.loop.on && Math.abs(d.loop.beats - beats) < 1e-6) b.classList.add('on');
        b.title = `${fmtBeats(beats)}-Beat-Loop`;
      } else {
        const beats = [-1, -4, -8, -16, 1, 4, 8, 16][i];
        name.textContent = (beats < 0 ? '◀ ' : '') + Math.abs(beats) + (beats > 0 ? ' ▶' : '');
        sub.textContent = 'BEAT';
        b.style.setProperty('--pad', '#5b6cff');
        b.classList.add('set');
        b.title = `${beats > 0 ? 'Vor' : 'Zurück'}: ${Math.abs(beats)} Beats`;
      }
    });
  }

  bind(onLoadRequest) {
    const d = this.deck;
    const $ = this.$;
    bindButton(this.el.play, this.id('play'), () => d.togglePlay());
    bindButton(this.el.cue, this.id('cue'), () => d.cueDown(), () => d.cueUp());
    bindButton(this.el.sync, this.id('sync'), () => this.app?.toggleSync(d));
    bindButton(this.el.master, this.id('master'), () => this.app?.setMaster(d));

    this.root.querySelectorAll('.pad-modes .chip').forEach((chip) => {
      chip.addEventListener('click', () => this.setPadMode(chip.dataset.mode));
    });

    bindButton($('.loop-half'), this.id('loopHalf'), () => d.resizeLoop(0.5));
    bindButton($('.loop-double'), this.id('loopDouble'), () => d.resizeLoop(2));
    bindButton(this.el.loopSize, this.id('autoLoop'), () => d.autoLoop());
    bindButton(this.el.loopIn, this.id('loopIn'), () => d.loopIn());
    bindButton(this.el.loopOut, this.id('loopOut'), () => d.loopOut());
    bindButton(this.el.loopRe, this.id('reloop'), () => d.reloop());
    const jumps = [1, 2, 4, 8, 16, 32];
    bindButton($('.jump-back'), this.id('jumpBack'), () => d.beatJump(-d.jumpBeats));
    bindButton($('.jump-fwd'), this.id('jumpFwd'), () => d.beatJump(d.jumpBeats));
    bindButton(this.el.jumpSize, this.id('jumpSize'), () => {
      d.jumpBeats = jumps[(jumps.indexOf(d.jumpBeats) + 1) % jumps.length];
      this.el.jumpSize.textContent = d.jumpBeats;
    });
    bindButton(this.el.quant, this.id('quantize'), () => {
      d.quantize = !d.quantize;
      this.el.quant.classList.toggle('active', d.quantize);
    });
    bindButton($('.btn-eject'), this.id('eject'), () => { if (!d.playing) d.unload(); else this.toast('Deck läuft – erst pausieren'); });

    // tempo
    this.tempoFader = new Fader($('.tempo-fader'), {
      vertical: true, min: -1, max: 1, value: 0, def: 0, invert: true, center: true,
      id: this.id('tempo'),
      onChange: (v) => d.setPitch(v),
    });
    bindButton(this.el.range, this.id('tempoRange'), () => d.cycleRange());
    bindButton(this.el.keylock, this.id('keylock'), () => d.setKeylock(!d.keylock));
    bindButton($('.tempo-reset'), this.id('tempoReset'), () => d.resetTempo());
    bindButton($('.bend-down'), this.id('bendDown'), () => d.setBend(-0.04), () => d.setBend(0));
    bindButton($('.bend-up'), this.id('bendUp'), () => d.setBend(0.04), () => d.setBend(0));

    // BPM manual edit
    this.$('.deck-bpm').addEventListener('dblclick', async () => {
      if (!d.loaded) return;
      const v = await askText(`BPM für „${d.track.title}“`, {
        text: 'Original-Tempo des Tracks (ohne Pitch). Das Beatgrid wird angepasst.',
        value: d.bpm().toFixed(2), okLabel: 'Übernehmen',
        validate: (s) => { const n = parseFloat(s.replace(',', '.')); return n > 40 && n < 300 ? '' : 'Bitte einen Wert zwischen 40 und 300 eingeben.'; },
      });
      if (v) this.onGridEdit?.(d, { bpm: parseFloat(v.replace(',', '.')) });
    });

    // FX
    const fx = d.channel.fx;
    this.el.fxType.addEventListener('change', () => fx.setType(this.el.fxType.value));
    const setBeats = (dir) => {
      const i = Math.max(0, Math.min(FX_BEATS.length - 1, FX_BEATS.indexOf(fx.beats) + dir));
      fx.setBeats(FX_BEATS[i]);
      this.el.fxBeats.textContent = fmtBeats(FX_BEATS[i]);
    };
    bindButton($('.fx-beat-down'), this.id('fxBeatDown'), () => setBeats(-1));
    bindButton($('.fx-beat-up'), this.id('fxBeatUp'), () => setBeats(1));
    this.fxKnob = new Knob($('.fx-amount'), { min: 0, max: 1, value: 0.5, def: 0.5, id: this.id('fxAmount'), onChange: (v) => fx.setAmount(v), format: (v) => `Dry/Wet ${Math.round(v * 100)}%` });
    bindButton(this.el.fxOn, this.id('fxOn'), () => {
      fx.setOn(!fx.on);
      this.el.fxOn.classList.toggle('active', fx.on);
    });
    this.el.fxBeats.textContent = fmtBeats(fx.beats);

    // drag & drop target
    this.root.addEventListener('dragover', (e) => { e.preventDefault(); this.root.classList.add('drop'); });
    this.root.addEventListener('dragleave', (e) => { if (!this.root.contains(e.relatedTarget)) this.root.classList.remove('drop'); });
    this.root.addEventListener('drop', (e) => {
      e.preventDefault();
      this.root.classList.remove('drop');
      onLoadRequest?.(e.dataTransfer);
    });

    this.bindJog();
  }

  bindJog() {
    const d = this.deck;
    const cv = this.el.jog;
    let mode = null, lastA = 0, lastT = 0, idleTimer = null;
    const angle = (e) => {
      const r = cv.getBoundingClientRect();
      return Math.atan2(e.clientY - (r.top + r.height / 2), e.clientX - (r.left + r.width / 2));
    };
    const SEC_PER_REV = 1.8;
    cv.addEventListener('pointerdown', (e) => {
      if (!d.loaded) return;
      const r = cv.getBoundingClientRect();
      const dist = Math.hypot(e.clientX - (r.left + r.width / 2), e.clientY - (r.top + r.height / 2)) / (r.width / 2);
      mode = dist < 0.78 ? 'scratch' : 'bend';
      d.engine.resume();
      lastA = angle(e);
      lastT = performance.now();
      cv.setPointerCapture(e.pointerId);
      cv.classList.add('touch');
      if (mode === 'scratch') d.send({ type: 'scratch', active: true, velocity: 0 });
    });
    cv.addEventListener('pointermove', (e) => {
      if (!mode) return;
      const a = angle(e);
      let da = a - lastA;
      if (da > Math.PI) da -= 2 * Math.PI;
      if (da < -Math.PI) da += 2 * Math.PI;
      const now = performance.now();
      const dt = Math.max(1, now - lastT) / 1000;
      lastA = a; lastT = now;
      if (mode === 'scratch') {
        const vel = (da / (2 * Math.PI)) * SEC_PER_REV / dt;
        d.send({ type: 'scratch', active: true, velocity: Math.max(-8, Math.min(8, vel)) });
        clearTimeout(idleTimer);
        idleTimer = setTimeout(() => mode === 'scratch' && d.send({ type: 'scratch', active: true, velocity: 0 }), 40);
      } else {
        const b = Math.max(-0.35, Math.min(0.35, (da / dt) * 0.04));
        d.setBend(b);
        clearTimeout(idleTimer);
        idleTimer = setTimeout(() => d.setBend(0), 60);
      }
    });
    const end = () => {
      if (!mode) return;
      if (mode === 'scratch') d.send({ type: 'scratch', active: false });
      else d.setBend(0);
      mode = null;
      cv.classList.remove('touch');
      clearTimeout(idleTimer);
    };
    cv.addEventListener('pointerup', end);
    cv.addEventListener('pointercancel', end);
    let wheelTimer = null;
    cv.addEventListener('wheel', (e) => {
      e.preventDefault();
      if (!d.loaded) return;
      if (d.playing) {
        d.setBend(Math.max(-0.2, Math.min(0.2, -e.deltaY * 0.002)));
        clearTimeout(wheelTimer);
        wheelTimer = setTimeout(() => d.setBend(0), 120);
      } else {
        d.seekSeconds(d.position() + e.deltaY * 0.002);
      }
    }, { passive: false });
  }

  onLoaded() {
    const d = this.deck;
    const t = d.track;
    this.root.classList.toggle('empty', !t);
    this.el.title.textContent = t ? t.title : (d.loading ? 'Lade …' : 'Kein Track geladen');
    this.el.artist.textContent = t ? (t.artist || '—') : 'Track aus der Bibliothek hierher ziehen';
    this.el.art.style.backgroundImage = t?.artwork ? `url("${t.artwork}")` : '';
    this.el.art.classList.toggle('has-art', !!t?.artwork);
    this.el.camelot.textContent = d.analysis?.camelot || '–';
    this.el.keyName.textContent = d.analysis?.key || '';
    this.el.camelot.dataset.camelot = d.analysis?.camelot || '';
    this.overview.invalidate();
    this.renderPads();
    this.updateLoop();
    this.updateTempo();
    this.updateState();
  }

  setLoading(on) {
    this.deck.loading = on;
    this.root.classList.toggle('loading', on);
    if (on) this.el.title.textContent = 'Lade & analysiere …';
  }

  updateState() {
    const d = this.deck;
    this.el.play.innerHTML = d.playing && !d.cuePreviewing ? ICON_PAUSE : ICON_PLAY;
    this.el.play.classList.toggle('active', d.playing);
    this.el.sync.classList.toggle('active', d.syncOn);
    this.el.master.classList.toggle('active', d.isMaster);
    this.el.keylock.classList.toggle('active', d.keylock);
    this.el.range.textContent = `±${Math.round(TEMPO_RANGES[d.rangeIndex] * 100)}%`;
  }

  updateTempo() {
    const d = this.deck;
    this.tempoFader.set(d.pitch);
    const pct = (d.tempoRatio() - 1) * 100;
    this.el.pitch.textContent = `${pct >= 0 ? '+' : ''}${pct.toFixed(Math.abs(pct) < 10 ? 2 : 1)}%`;
    this.el.bpm.textContent = d.bpm() ? d.currentBpm().toFixed(1) : '–';
    this.el.range.textContent = `±${Math.round(TEMPO_RANGES[d.rangeIndex] * 100)}%`;
    // key shift when key lock is off
    if (d.analysis) {
      const semis = d.keylock ? 0 : 12 * Math.log2(d.tempoRatio());
      this.el.keyName.textContent = d.analysis.key + (Math.abs(semis) >= 0.5 ? ` ${semis > 0 ? '+' : ''}${Math.round(semis)}` : '');
    }
  }

  updateLoop() {
    const d = this.deck;
    const beats = d.loop.on ? d.loop.beats : LOOP_SIZES[d.loopSizeIndex];
    this.el.loopSize.textContent = beats ? fmtBeats(Math.round(beats * 1000) / 1000) : '–';
    this.el.loopSize.classList.toggle('active', d.loop.on);
    this.el.loopRe.classList.toggle('active', d.loop.on);
    this.el.loopRe.textContent = d.loop.on ? 'EXIT' : 'RELOOP';
    this.el.loopIn.classList.toggle('blink', !!d.loop.pendingIn && !d.loop.on);
    if (this.padMode === 'loop') this.renderPads();
  }

  /** Per-frame updates (called from the app's animation loop). */
  frame() {
    const d = this.deck;
    this.overview.draw();
    const pos = d.position();
    const dur = d.duration;
    const remain = Math.max(0, dur - pos);
    const e = fmtTime(pos, true), r = '-' + fmtTime(remain, true);
    if (this._e !== e) { this.el.elapsed.textContent = e; this._e = e; }
    if (this._r !== r) { this.el.remain.textContent = r; this.el.jogRemain.textContent = d.loaded ? fmtTime(remain) : '–'; this._r = r; }
    this.root.classList.toggle('ending', d.loaded && d.playing && remain < 30);
    // phase meter
    const beat = d.loaded && d.beatPeriod() ? Math.floor(d.beatIndexAt(pos)) : -1;
    const inBar = beat >= 0 ? beat % 4 : -1;
    if (this._beat !== inBar) {
      this.el.phase.forEach((el, i) => el.classList.toggle('on', i === inBar));
      this._beat = inBar;
    }
    // cue button blink when paused away from cue
    this.el.cue.classList.toggle('blink', d.loaded && !d.playing && Math.abs(pos - d.cuePoint) > 0.02);
    this.el.cue.classList.toggle('active', d.loaded && !d.playing && Math.abs(pos - d.cuePoint) <= 0.02);
    this.drawJog(pos);
  }

  drawJog(pos) {
    const cv = this.el.jog;
    const dpr = window.devicePixelRatio || 1;
    const r = cv.getBoundingClientRect();
    const w = Math.round(r.width * dpr), h = Math.round(r.height * dpr);
    if (cv.width !== w || cv.height !== h) { cv.width = w; cv.height = h; }
    const c = this.jogCtx;
    const cx = w / 2, cy = h / 2, R = Math.min(w, h) / 2 - 2 * dpr;
    c.clearRect(0, 0, w, h);
    // platter
    const g = c.createRadialGradient(cx, cy, R * 0.2, cx, cy, R);
    g.addColorStop(0, '#1c2130');
    g.addColorStop(0.75, '#141823');
    g.addColorStop(1, '#0d1018');
    c.fillStyle = g;
    c.beginPath(); c.arc(cx, cy, R, 0, Math.PI * 2); c.fill();
    // grooves
    c.strokeStyle = 'rgba(255,255,255,0.035)';
    c.lineWidth = 1;
    for (let rr = R * 0.35; rr < R * 0.76; rr += 3 * dpr) { c.beginPath(); c.arc(cx, cy, rr, 0, Math.PI * 2); c.stroke(); }
    // progress ring
    const d = this.deck;
    c.lineWidth = 4 * dpr;
    c.strokeStyle = 'rgba(255,255,255,0.08)';
    c.beginPath(); c.arc(cx, cy, R - 4 * dpr, 0, Math.PI * 2); c.stroke();
    if (d.loaded) {
      const frac = pos / d.duration;
      c.strokeStyle = this.root.classList.contains('ending') ? '#ff3b5c' : this.accent;
      c.beginPath(); c.arc(cx, cy, R - 4 * dpr, -Math.PI / 2, -Math.PI / 2 + frac * Math.PI * 2); c.stroke();
      // rotating marker (33 1/3 rpm)
      const a = (pos / 1.8) * Math.PI * 2 - Math.PI / 2;
      c.strokeStyle = '#fff';
      c.lineWidth = 3 * dpr;
      c.lineCap = 'round';
      c.beginPath();
      c.moveTo(cx + Math.cos(a) * R * 0.4, cy + Math.sin(a) * R * 0.4);
      c.lineTo(cx + Math.cos(a) * R * 0.76, cy + Math.sin(a) * R * 0.76);
      c.stroke();
      // hot cue ticks on ring
      d.hotCues.forEach((hc) => {
        if (!hc) return;
        const ang = -Math.PI / 2 + (hc.t / d.duration) * Math.PI * 2;
        c.fillStyle = hc.color;
        c.beginPath(); c.arc(cx + Math.cos(ang) * (R - 4 * dpr), cy + Math.sin(ang) * (R - 4 * dpr), 3 * dpr, 0, Math.PI * 2); c.fill();
      });
    }
  }
}
