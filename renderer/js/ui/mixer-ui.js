import { Knob, Fader, bindButton } from './controls.js';
import { eqKnobToDb } from '../engine/mixer.js';

const dbFmt = (db) => (db <= -59 ? 'KILL' : `${db >= 0 ? '+' : ''}${db.toFixed(1)} dB`);

function stripTemplate(name) {
  return `
  <div class="strip" data-ch="${name}">
    <div class="strip-name">${name}</div>
    <div class="k k-trim"></div>
    <div class="k k-high"></div>
    <div class="k k-mid"></div>
    <div class="k k-low"></div>
    <div class="k k-filter"></div>
    <button class="btn sm btn-pfl" title="Vorhören auf Kopfhörer (Cue)">
      <svg viewBox="0 0 24 24" width="14" height="14"><path d="M12 3a8 8 0 0 0-8 8v6a3 3 0 0 0 3 3h1v-7H6v-2a6 6 0 0 1 12 0v2h-2v7h1a3 3 0 0 0 3-3v-6a8 8 0 0 0-8-8z" fill="currentColor"/></svg>
    </button>
    <div class="strip-fader">
      <div class="meter"><canvas></canvas></div>
      <div class="ch-fader"></div>
    </div>
  </div>`;
}

export class MixerUI {
  constructor(root, engine, decks, accents) {
    this.root = root;
    this.engine = engine;
    this.decks = decks;
    root.innerHTML = `
      <div class="mixer-top">
        <div class="mt-group">
          <div class="k k-master"></div>
        </div>
        <div class="master-meter"><canvas></canvas><span>MASTER</span></div>
        <div class="mt-group">
          <div class="k k-cuemix"></div>
          <div class="k k-phones"></div>
        </div>
      </div>
      <div class="strips">${stripTemplate('A')}${stripTemplate('B')}</div>
      <div class="xfader-wrap">
        <span class="xf-label">A</span>
        <div class="xfader"></div>
        <span class="xf-label">B</span>
      </div>
      <div class="xf-curves">
        <button class="chip" data-curve="dip">DIP</button>
        <button class="chip active" data-curve="smooth">SMOOTH</button>
        <button class="chip" data-curve="cut">CUT</button>
      </div>`;
    const q = (s) => root.querySelector(s);

    new Knob(q('.k-master'), { min: 0, max: 1, value: engine.masterVolValue, def: 0.8, label: 'MASTER', id: 'master.volume', onChange: (v) => engine.setMasterVolume(v), format: (v) => `Master ${Math.round(v * 100)}%`, color: '#e6e9f0' });
    new Knob(q('.k-cuemix'), { min: 0, max: 1, value: engine.cueMixValue, def: 0.5, label: 'CUE/MST', id: 'phones.mix', onChange: (v) => engine.setCueMix(v), format: (v) => `Cue ↔ Master ${Math.round(v * 100)}%`, color: '#9aa4b8' });
    new Knob(q('.k-phones'), { min: 0, max: 1, value: engine.headVolValue, def: 0.8, label: 'PHONES', id: 'phones.volume', onChange: (v) => engine.setHeadVolume(v), format: (v) => `Kopfhörer ${Math.round(v * 100)}%`, color: '#9aa4b8' });

    this.meters = [];
    this.strips = decks.map((deck, i) => {
      const el = root.querySelectorAll('.strip')[i];
      el.style.setProperty('--deck', accents[i]);
      const ch = deck.channel;
      const n = deck.name;
      const s = el.querySelector.bind(el);
      const knobs = {
        trim: new Knob(s('.k-trim'), { min: 0, max: 1, value: 0.5, def: 0.5, bipolar: true, label: 'TRIM', id: `mixer${n}.trim`, onChange: (v) => ch.set('trim', v), format: (v) => `Trim ${((v - 0.5) * 24).toFixed(1)} dB`, color: '#9aa4b8' }),
        high: new Knob(s('.k-high'), { min: 0, max: 1, value: 0.5, def: 0.5, bipolar: true, label: 'HI', id: `mixer${n}.high`, onChange: (v) => ch.set('high', v), format: (v) => `High ${dbFmt(eqKnobToDb(v))}` }),
        mid: new Knob(s('.k-mid'), { min: 0, max: 1, value: 0.5, def: 0.5, bipolar: true, label: 'MID', id: `mixer${n}.mid`, onChange: (v) => ch.set('mid', v), format: (v) => `Mid ${dbFmt(eqKnobToDb(v))}` }),
        low: new Knob(s('.k-low'), { min: 0, max: 1, value: 0.5, def: 0.5, bipolar: true, label: 'LOW', id: `mixer${n}.low`, onChange: (v) => ch.set('low', v), format: (v) => `Low ${dbFmt(eqKnobToDb(v))}` }),
        filter: new Knob(s('.k-filter'), { min: -1, max: 1, value: 0, def: 0, bipolar: true, label: 'FILTER', id: `mixer${n}.filter`, onChange: (v) => ch.set('filter', v), format: (v) => (Math.abs(v) < 0.03 ? 'Filter aus' : v < 0 ? `Low-Pass ${Math.round(-v * 100)}%` : `High-Pass ${Math.round(v * 100)}%`), color: '#c45bff' }),
      };
      const pfl = s('.btn-pfl');
      bindButton(pfl, `mixer${n}.cue`, () => {
        ch.set('cue', !ch.state.cue);
        pfl.classList.toggle('active', ch.state.cue);
      });
      const fader = new Fader(s('.ch-fader'), { vertical: true, min: 0, max: 1, value: 1, def: 1, id: `mixer${n}.fader`, onChange: (v) => ch.set('fader', v) });
      this.meters.push({ canvas: s('.meter canvas'), get: () => ch.peak(), hold: [0, 0], holdT: [0, 0] });
      return { knobs, fader, pfl };
    });
    this.masterMeter = { canvas: q('.master-meter canvas'), get: () => engine.masterPeak(), hold: [0, 0], holdT: [0, 0] };

    this.xfader = new Fader(q('.xfader'), { vertical: false, min: -1, max: 1, value: 0, def: 0, center: true, id: 'mixer.crossfader', onChange: (v) => engine.setCrossfader(v) });
    root.querySelectorAll('.xf-curves .chip').forEach((c) => c.addEventListener('click', () => {
      engine.setCrossfaderCurve(c.dataset.curve);
      root.querySelectorAll('.xf-curves .chip').forEach((x) => x.classList.toggle('active', x === c));
    }));
  }

  frame() {
    for (const m of this.meters) this.drawMeter(m);
    this.drawMeter(this.masterMeter, true);
  }

  drawMeter(m, wide = false) {
    const cv = m.canvas;
    const dpr = window.devicePixelRatio || 1;
    const r = cv.getBoundingClientRect();
    const w = Math.round(r.width * dpr), h = Math.round(r.height * dpr);
    if (!w || !h) return;
    if (cv.width !== w || cv.height !== h) { cv.width = w; cv.height = h; }
    const c = cv.getContext('2d');
    c.clearRect(0, 0, w, h);
    const peaks = m.get();
    const segs = wide ? 24 : 20;
    const gap = Math.max(1, dpr);
    const segH = (h - gap * (segs - 1)) / segs;
    const colW = (w - gap) / 2;
    const now = performance.now();
    peaks.forEach((p, ch) => {
      const db = 20 * Math.log10(p + 1e-9);
      const lvl = Math.max(0, Math.min(1, (db + 48) / 51)); // -48..+3 dBFS
      if (lvl >= m.hold[ch] || now - m.holdT[ch] > 900) { m.hold[ch] = lvl; m.holdT[ch] = now; }
      const lit = Math.round(lvl * segs);
      const hold = Math.round(m.hold[ch] * segs);
      for (let i = 0; i < segs; i++) {
        const y = h - (i + 1) * segH - i * gap;
        const frac = i / segs;
        const col = frac > 0.92 ? '#ff3b5c' : frac > 0.78 ? '#ffb02e' : '#3ddc84';
        c.fillStyle = i < lit || i === hold - 1 ? col : 'rgba(255,255,255,0.06)';
        c.fillRect(ch * (colW + gap), y, colW, segH);
      }
    });
  }
}
