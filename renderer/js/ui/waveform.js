/* Waveform renderers: scrolling zoomed view + full-track overview. */

export const WF_COLORS = {
  low: '#3d63ff',
  mid: '#ffb02e',
  high: '#eaf6ff',
};

function setupCanvas(canvas) {
  const dpr = window.devicePixelRatio || 1;
  const r = canvas.getBoundingClientRect();
  const w = Math.max(1, Math.round(r.width * dpr));
  const h = Math.max(1, Math.round(r.height * dpr));
  if (canvas.width !== w || canvas.height !== h) {
    canvas.width = w;
    canvas.height = h;
    return true;
  }
  return false;
}

function bandAt(wf, b0, b1) {
  let l = 0, m = 0, h = 0;
  const n = wf.low.length;
  b0 = Math.max(0, b0); b1 = Math.min(n, b1);
  for (let b = b0; b < b1; b++) {
    if (wf.low[b] > l) l = wf.low[b];
    if (wf.mid[b] > m) m = wf.mid[b];
    if (wf.high[b] > h) h = wf.high[b];
  }
  return [l, m, h];
}

export class ZoomWaveform {
  constructor(canvas, deck, accent) {
    this.canvas = canvas;
    this.ctx = canvas.getContext('2d');
    this.deck = deck;
    this.accent = accent;
    this.pxPerSec = 110; // CSS px per second of track time
    this.onSeek = null;
    this.bind();
  }

  setZoom(px) { this.pxPerSec = Math.max(25, Math.min(600, px)); }

  bind() {
    // drag the waveform to scrub (when paused) or nudge (when playing)
    let lastX = 0, dragging = false, wasPlaying = false;
    this.canvas.addEventListener('pointerdown', (e) => {
      if (!this.deck.loaded) return;
      dragging = true;
      lastX = e.clientX;
      wasPlaying = this.deck.playing;
      this.canvas.setPointerCapture(e.pointerId);
      if (wasPlaying) this.deck.pause();
    });
    this.canvas.addEventListener('pointermove', (e) => {
      if (!dragging) return;
      const dx = e.clientX - lastX;
      lastX = e.clientX;
      this.deck.seekSeconds(this.deck.position() - dx / this.pxPerSec);
    });
    const end = () => {
      if (!dragging) return;
      dragging = false;
      if (wasPlaying) this.deck.play();
    };
    this.canvas.addEventListener('pointerup', end);
    this.canvas.addEventListener('pointercancel', end);
    this.canvas.addEventListener('wheel', (e) => {
      e.preventDefault();
      if (e.ctrlKey || e.metaKey) {
        this.setZoom(this.pxPerSec * (e.deltaY > 0 ? 0.9 : 1.1));
      } else if (this.deck.loaded && !this.deck.playing) {
        this.deck.seekSeconds(this.deck.position() + (e.deltaY + e.deltaX) / this.pxPerSec * 0.5);
      }
    }, { passive: false });
  }

  draw() {
    setupCanvas(this.canvas);
    const c = this.ctx;
    const W = this.canvas.width, H = this.canvas.height;
    const dpr = window.devicePixelRatio || 1;
    c.clearRect(0, 0, W, H);
    const deck = this.deck;
    const mid = H / 2;
    c.fillStyle = 'rgba(255,255,255,0.05)';
    c.fillRect(0, mid, W, 1);
    if (!deck.loaded || !deck.analysis) {
      c.fillStyle = 'rgba(255,255,255,0.25)';
      c.font = `${12 * dpr}px -apple-system, system-ui, sans-serif`;
      c.textAlign = 'center';
      c.fillText(deck.loading ? 'Lade & analysiere …' : `Deck ${deck.name} – Track hierher ziehen`, W / 2, mid + 4 * dpr);
      return;
    }
    const wf = deck.analysis.waveform;
    const pos = deck.position();
    const pps = this.pxPerSec * dpr; // device px per second
    const t0 = pos - W / 2 / pps;
    const binsPerPx = wf.rate / pps;
    const center = Math.round(W / 2);

    // loop region
    if (deck.loop.end > deck.loop.start) {
      const ls = deck.loop.start / deck.sr, le = deck.loop.end / deck.sr;
      const x0 = (ls - t0) * pps, x1 = (le - t0) * pps;
      c.fillStyle = deck.loop.on ? 'rgba(61, 220, 132, 0.16)' : 'rgba(255,255,255,0.05)';
      c.fillRect(x0, 0, x1 - x0, H);
    }

    // auto-mix transition region
    if (deck.autoMark) {
      const m = deck.autoMark;
      const x0 = (m.from - t0) * pps, x1 = (m.to - t0) * pps;
      const g = c.createLinearGradient(x0, 0, x1, 0);
      g.addColorStop(0, 'rgba(196, 91, 255, 0.05)');
      g.addColorStop(1, 'rgba(196, 91, 255, 0.28)');
      c.fillStyle = g;
      c.fillRect(x0, 0, x1 - x0, H);
      c.fillStyle = '#c45bff';
      c.fillRect(x0, 0, Math.max(1, dpr) * 2, H);
      if (m.swap) {
        const xs = (m.swap - t0) * pps;
        for (let y = 0; y < H; y += 6 * dpr) c.fillRect(xs, y, Math.max(1, dpr), 3 * dpr);
      }
      c.font = `bold ${9 * dpr}px -apple-system, system-ui, sans-serif`;
      c.fillText('AUTO MIX', x0 + 5 * dpr, 11 * dpr);
    }

    // waveform bars, batched per band
    const amp = (mid - 2 * dpr) / 255;
    const bands = [['low', WF_COLORS.low, 1], ['mid', WF_COLORS.mid, 0.82], ['high', WF_COLORS.high, 0.6]];
    const step = Math.max(1, Math.round(dpr));
    const cols = [];
    for (let x = 0; x < W; x += step) {
      const t = t0 + x / pps;
      if (t < 0 || t > deck.duration) { cols.push(null); continue; }
      const b0 = Math.floor(t * wf.rate);
      const b1 = Math.max(b0 + 1, Math.floor((t + step / pps) * wf.rate));
      cols.push(bandAt(wf, b0, binsPerPx < 1 ? b0 + 1 : b1));
    }
    bands.forEach(([, color, scale], bi) => {
      c.beginPath();
      for (let i = 0, x = 0; i < cols.length; i++, x += step) {
        const v = cols[i];
        if (!v) continue;
        const h = v[bi] * amp * scale;
        if (h < 0.5) continue;
        c.rect(x, mid - h, step, h * 2);
      }
      c.fillStyle = color;
      c.globalAlpha = bi === 0 ? 0.95 : bi === 1 ? 0.85 : 0.8;
      c.fill();
    });
    c.globalAlpha = 1;

    // dim played part
    c.fillStyle = 'rgba(8,10,14,0.38)';
    c.fillRect(0, 0, center, H);

    // beat grid
    const period = deck.beatPeriod();
    if (period > 0) {
      const fb = deck.firstBeat();
      let k = Math.ceil((Math.max(t0, 0) - fb) / period);
      const tEnd = Math.min(t0 + W / pps, deck.duration);
      for (; fb + k * period < tEnd; k++) {
        const x = Math.round((fb + k * period - t0) * pps);
        const bar = ((k % 4) + 4) % 4 === 0;
        c.fillStyle = bar ? 'rgba(255,255,255,0.55)' : 'rgba(255,255,255,0.16)';
        c.fillRect(x, 0, bar ? Math.max(1, dpr) : 1, H);
        if (bar && ((k % 16) + 16) % 16 === 0) {
          c.fillStyle = 'rgba(255,255,255,0.85)';
          c.fillRect(x - 3 * dpr, 0, 7 * dpr, 2 * dpr);
        }
      }
    }

    // cue point
    const cx = (deck.cuePoint - t0) * pps;
    c.fillStyle = '#ff9f1a';
    c.beginPath();
    c.moveTo(cx - 5 * dpr, 0); c.lineTo(cx + 5 * dpr, 0); c.lineTo(cx, 7 * dpr); c.fill();
    // hot cues
    c.font = `bold ${9 * dpr}px -apple-system, system-ui, sans-serif`;
    c.textAlign = 'left';
    deck.hotCues.forEach((hc, i) => {
      if (!hc) return;
      const x = (hc.t - t0) * pps;
      if (x < -20 || x > W + 20) return;
      c.fillStyle = hc.color;
      c.fillRect(x, 0, Math.max(1, dpr), H);
      c.fillRect(x, H - 13 * dpr, 13 * dpr, 13 * dpr);
      c.fillStyle = '#0b0d12';
      c.fillText('ABCDEFGH'[i], x + 3 * dpr, H - 3 * dpr);
    });

    // playhead
    c.fillStyle = this.accent;
    c.fillRect(center - dpr, 0, 2 * dpr, H);
  }
}

export class OverviewWaveform {
  constructor(canvas, deck, accent) {
    this.canvas = canvas;
    this.ctx = canvas.getContext('2d');
    this.deck = deck;
    this.accent = accent;
    this.cache = null;
    this.cacheKey = '';
    canvas.addEventListener('pointerdown', (e) => {
      if (!deck.loaded) return;
      const seek = (ev) => {
        const r = canvas.getBoundingClientRect();
        const n = Math.max(0, Math.min(1, (ev.clientX - r.left) / r.width));
        deck.seekSeconds(n * deck.duration);
      };
      seek(e);
      canvas.setPointerCapture(e.pointerId);
      const mv = (ev) => seek(ev);
      const up = () => { canvas.removeEventListener('pointermove', mv); canvas.removeEventListener('pointerup', up); };
      canvas.addEventListener('pointermove', mv);
      canvas.addEventListener('pointerup', up);
    });
  }

  invalidate() { this.cacheKey = ''; }

  buildCache() {
    const W = this.canvas.width, H = this.canvas.height;
    const off = document.createElement('canvas');
    off.width = W; off.height = H;
    const c = off.getContext('2d');
    const wf = this.deck.analysis.waveform;
    const n = wf.low.length;
    const mid = H / 2;
    const amp = (mid - 1) / 255;
    const bands = [[WF_COLORS.low, 1], [WF_COLORS.mid, 0.8], [WF_COLORS.high, 0.55]];
    const cols = [];
    for (let x = 0; x < W; x++) {
      cols.push(bandAt(wf, Math.floor((x / W) * n), Math.floor(((x + 1) / W) * n) + 1));
    }
    bands.forEach(([color, scale], bi) => {
      c.beginPath();
      cols.forEach((v, x) => {
        const h = v[bi] * amp * scale;
        c.rect(x, mid - h, 1, h * 2);
      });
      c.fillStyle = color;
      c.fill();
    });
    this.cache = off;
  }

  draw() {
    const resized = setupCanvas(this.canvas);
    const c = this.ctx;
    const W = this.canvas.width, H = this.canvas.height;
    const dpr = window.devicePixelRatio || 1;
    const deck = this.deck;
    c.clearRect(0, 0, W, H);
    if (!deck.loaded || !deck.analysis) {
      c.fillStyle = 'rgba(255,255,255,0.06)';
      c.fillRect(0, H / 2, W, 1);
      return;
    }
    const key = `${deck.track.id}|${W}|${H}`;
    if (resized || key !== this.cacheKey) { this.buildCache(); this.cacheKey = key; }
    c.drawImage(this.cache, 0, 0);
    const dur = deck.duration;
    const px = (t) => (t / dur) * W;
    const ph = px(deck.position());
    c.fillStyle = 'rgba(8,10,14,0.55)';
    c.fillRect(0, 0, ph, H);
    // remaining-time warning (last 30 s)
    if (dur - deck.position() < 30 && deck.playing) {
      c.fillStyle = 'rgba(255,59,92,' + (0.15 + 0.15 * Math.sin(performance.now() / 120)) + ')';
      c.fillRect(px(dur - 30), 0, W - px(dur - 30), H);
    }
    if (deck.loop.end > deck.loop.start) {
      c.fillStyle = deck.loop.on ? 'rgba(61,220,132,0.4)' : 'rgba(255,255,255,0.15)';
      const x0 = px(deck.loop.start / deck.sr);
      c.fillRect(x0, 0, Math.max(2, px(deck.loop.end / deck.sr) - x0), H);
    }
    if (deck.autoMark) {
      c.fillStyle = 'rgba(196, 91, 255, 0.45)';
      const x0 = px(deck.autoMark.from);
      c.fillRect(x0, 0, Math.max(2, px(deck.autoMark.to) - x0), H);
    }
    c.fillStyle = '#ff9f1a';
    c.fillRect(px(deck.cuePoint), 0, Math.max(1, dpr), H);
    deck.hotCues.forEach((hc) => {
      if (!hc) return;
      c.fillStyle = hc.color;
      const x = px(hc.t);
      c.fillRect(x, 0, Math.max(1, dpr), H);
      c.fillRect(x - 2 * dpr, 0, 5 * dpr, 4 * dpr);
    });
    c.fillStyle = '#fff';
    c.fillRect(ph - dpr, 0, 2 * dpr, H);
  }
}
