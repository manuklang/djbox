/*
 * Ableton Link integration on the renderer side.
 * - The master deck follows the Link session tempo and its bar phase (quantum 4).
 * - Tempo changes made by the DJ (pitch fader of the master deck) are sent to the session.
 * - When DJBOX is alone in the session, the playing master deck defines tempo and phase,
 *   so apps joining later lock to the music.
 */
const QUANTUM = 4;
const epochNow = () => performance.timeOrigin + performance.now();
const wrap = (d, q = QUANTUM) => ((((d % q) + q * 1.5) % q) - q / 2); // [-q/2, q/2)

export class LinkSync extends EventTarget {
  constructor(app, api) {
    super();
    this.app = app;
    this.api = api;           // window.djbox (preload) or null in browser mode
    this.enabled = false;
    this.state = null;
    this.lastPushAt = 0;
    this.lastForceAt = 0;
    this.seenTouch = new Map();
    if (api?.onLinkState) api.onLinkState((s) => { this.state = s; });
  }

  get available() { return !!this.api?.linkEnable; }
  get peers() { return this.state?.peers || 0; }
  get bpm() { return this.state?.bpm || 0; }

  /** Session beat at the current renderer time (or at epochMs). */
  beatNow(epochMs = epochNow()) {
    const s = this.state;
    if (!s) return 0;
    return s.beat + ((epochMs - s.epochMs) / 1000) * (s.bpm / 60);
  }

  async setEnabled(on) {
    if (!this.available) throw new Error('Ableton Link ist nur in der Mac-App verfügbar');
    const m = this.app.getMaster();
    const bpm = m?.loaded && m.bpm() ? m.currentBpm() : (this.state?.bpm || 120);
    this.state = await this.api.linkEnable(on, bpm);
    this.enabled = on && !!this.state?.enabled;
    this.enabledAt = performance.now();
    if (!this.enabled) this.state = null;
    this.dispatchEvent(new Event('change'));
  }

  /** Called every animation frame. */
  tick() {
    if (!this.enabled || !this.state) return;
    const app = this.app;
    const m = app.getMaster();
    if (!m || !m.loaded || !m.playing || !m.bpm()) return;
    const now = performance.now();
    if (this.peers !== this.lastPeers) { this.lastPeers = this.peers; this.peersChangedAt = now; }
    const sBpm = this.state.bpm;
    // fold the session tempo into the deck's range (half / double time)
    let target = sBpm;
    while (target / m.currentBpm() > 1.45) target /= 2;
    while (target / m.currentBpm() < 0.69) target *= 2;
    const fold = target / sBpm;

    // 1) tempo: DJ moved the master pitch -> push; otherwise follow the session
    const touched = m.pitchTouchedAt || 0;
    if (touched > (this.seenTouch.get(m) || 0)) {
      this.seenTouch.set(m, touched);
      this.api.linkTempo(m.currentBpm() / fold);
      this.lastPushAt = now;
    } else if (this.peers === 0) {
      // alone: the deck leads
      if (Math.abs(m.currentBpm() / fold - sBpm) > 0.005 && now - this.lastPushAt > 100) {
        this.api.linkTempo(m.currentBpm() / fold);
        this.lastPushAt = now;
      }
    } else if (now - this.lastPushAt > 400) {
      const ratio = target / m.bpm();
      if (Math.abs(ratio - m.tempoRatio()) > 1e-5) m.setTempoRatio(ratio);
    }

    // 2) phase: audible beat of the deck vs. session beat (bar = 4 beats)
    const ctx = app.engine.ctx;
    const latency = (ctx.baseLatency || 0) + (ctx.outputLatency || 0);
    const deckBeat = m.beatIndexAt(m.position() - latency * m.tempoRatio());
    const linkBeat = this.beatNow() * fold;
    const err = wrap(linkBeat - deckBeat);
    if (this.peers === 0) {
      // define the session phase from our deck (rarely, only when drifting)
      if (Math.abs(err) > 0.02 && now - this.lastForceAt > 500) {
        this.api.linkForceBeat(deckBeat / fold, epochNow());
        this.lastForceAt = now;
      }
      if (m._linkBend) { m._linkBend = 0; m.setBend(0); }
      return;
    }
    const justStarted = now - (m.playStartedAt || 0) < 1500 || now - (this.peersChangedAt || 0) < 1500 || now - (this.enabledAt || 0) < 1500;
    if (justStarted && Math.abs(err) > 0.1) {
      // snap onto the session grid right after pressing play
      m.seekSeconds(m.position() + err * m.beatPeriod());
      return;
    }
    const bend = Math.abs(err) < 0.004 ? 0 : Math.max(-0.04, Math.min(0.04, err * 0.5));
    if (Math.abs(bend - (m._linkBend || 0)) > 1e-4) { m._linkBend = bend; m.setBend(bend); }
  }
}
