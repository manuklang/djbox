import { AudioEngine } from './engine/audio-engine.js';
import { Deck } from './engine/deck.js';
import { Library } from './library/library.js';
import { DeckUI } from './ui/deck-ui.js';
import { MixerUI } from './ui/mixer-ui.js';
import { LibraryUI } from './ui/library-ui.js';
import { ZoomWaveform } from './ui/waveform.js';
import { registry } from './ui/controls.js';
import { Midi } from './midi.js';
import { AutoMix, STYLE_NAMES } from './automix/automix.js';
import { LinkSync } from './link-sync.js';
import { camelotColor } from './ui/library-ui.js';
import { platform, isElectron, isMac } from './platform.js';

const ACCENTS = ['#2ec5ff', '#ff8a3d'];

const $ = (s) => document.querySelector(s);

function toast(msg, opts = {}) {
  const box = $('#toasts');
  const t = document.createElement('div');
  t.className = 'toast' + (opts.error ? ' error' : '');
  t.textContent = msg;
  if (opts.action) {
    const b = document.createElement('button');
    b.textContent = opts.action.label;
    b.onclick = () => { opts.action.run(); t.remove(); };
    t.appendChild(b);
  }
  box.appendChild(t);
  setTimeout(() => t.classList.add('out'), opts.ms || 3200);
  setTimeout(() => t.remove(), (opts.ms || 3200) + 400);
}

class App {
  async start() {
    document.body.classList.toggle('mac', isMac);
    document.body.classList.toggle('electron', isElectron);
    this.engine = new AudioEngine();
    await this.engine.init();
    this.decks = [new Deck(this.engine, 0), new Deck(this.engine, 1)];
    this.library = new Library(this.engine);

    // UI
    this.deckUIs = this.decks.map((d, i) => {
      const ui = new DeckUI(document.querySelector(`#deck-${'ab'[i]}`), d, {
        accent: ACCENTS[i],
        toast,
        onLoadRequest: (dt) => this.handleDeckDrop(dt, i),
        onCuesChanged: (deck) => deck.track && this.library.updateTrack(deck.track),
        onGridEdit: (deck, edit) => this.editGrid(deck, edit),
      });
      ui.app = this;
      return ui;
    });
    this.mixer = new MixerUI($('#mixer'), this.engine, this.decks, ACCENTS);
    this.zooms = this.decks.map((d, i) => new ZoomWaveform(document.querySelector(`#wave-${'ab'[i]} canvas`), d, ACCENTS[i]));
    this.libUI = new LibraryUI($('#library'), this.library, {
      onLoad: (t, deckIndex) => this.loadTrack(t, deckIndex),
      onImportFiles: (pl) => this.importSources(platform.pickFiles(), pl),
      onImportFolder: (pl) => this.importSources(platform.pickFolder(), pl),
      onDropFiles: (dt, pl) => this.importSources(platform.sourcesFromDrop(dt), pl),
      getDecks: () => this.decks,
      onReveal: isElectron ? (p) => platform.revealFile(p) : null,
      onImportLibrary: (kind) => this.importLibrary(kind),
    });

    for (const d of this.decks) {
      d.addEventListener('play', () => this.onDeckPlay(d));
      d.addEventListener('state', () => this.updateMaster());
      d.addEventListener('loaded', () => { this.libUI.renderRows(true); this.updateMaster(); });
    }

    this.toast = toast;
    this.automix = new AutoMix(this);
    this.link = new LinkSync(this, window.djbox || null);
    this.link.addEventListener('change', () => this.updateLinkButton());
    $('#btn-link').onclick = async () => {
      try {
        await this.link.setEnabled(!this.link.enabled);
        toast(this.link.enabled ? 'Ableton Link aktiv – Tempo & Takt werden im Netzwerk geteilt' : 'Ableton Link aus');
        this.library.setSetting('link', this.link.enabled);
      } catch (e) { toast(e.message, { error: true }); }
    };
    this.buildAutomixBar();

    this.bindWaveStrip();
    this.bindTopbar();
    this.bindKeyboard();
    this.bindGlobalDrop();
    this.initMidi();

    await this.library.load();
    this.applySettings();

    // The AudioContext may start suspended until the first user gesture.
    const resume = () => this.engine.resume();
    window.addEventListener('pointerdown', resume, { capture: true });
    window.addEventListener('keydown', resume, { capture: true });

    window.addEventListener('beforeunload', () => {
      clearTimeout(this.library.saveTimer);
      platform.saveLibrary({ version: 1, tracks: this.library.tracks, playlists: this.library.playlists, settings: this.library.settings });
    });

    this.loop = this.loop.bind(this);
    requestAnimationFrame(this.loop);
    document.body.classList.add('ready');
    window.__djbox = this; // for debugging / tests
  }

  applySettings() {
    const s = this.library.settings;
    if (s.zoom) this.zooms.forEach((z) => z.setZoom(s.zoom));
    this.engine.autoGain = s.autoGain !== false;
    this.decks.forEach((d) => d.setKeylock(s.keylockDefault !== false));
    if (s.link && this.link.available) this.link.setEnabled(true).catch(() => {});
    if (s.masterDevice) this.engine.setMasterDevice(s.masterDevice).catch(() => {});
    if (s.headDevice) this.engine.setHeadphoneDevice(s.headDevice).catch(() => {});
  }

  // ---------- loading ----------
  async importSources(promise, playlistId) {
    let sources;
    try { sources = await promise; } catch (e) { toast('Import fehlgeschlagen: ' + e.message, { error: true }); return []; }
    if (!sources?.length) return [];
    const added = await this.library.addSources(sources, playlistId);
    toast(`${added.length} Track${added.length === 1 ? '' : 's'} importiert – Analyse läuft im Hintergrund`);
    return added;
  }

  async handleDeckDrop(dt, deckIndex) {
    const ids = dt.getData('application/x-djbox-tracks');
    if (ids) {
      const t = this.library.byId.get(JSON.parse(ids)[0]);
      if (t) this.loadTrack(t, deckIndex);
      return;
    }
    if (dt.files?.length) {
      const added = await this.importSources(platform.sourcesFromDrop(dt));
      if (added[0]) this.loadTrack(added[0], deckIndex);
    }
  }

  bindGlobalDrop() {
    window.addEventListener('dragover', (e) => e.preventDefault());
    window.addEventListener('drop', (e) => e.preventDefault());
  }

  async loadTrack(track, deckIndex) {
    if (!track) return;
    if (deckIndex == null) {
      deckIndex = this.decks.findIndex((d) => !d.loaded);
      if (deckIndex < 0) deckIndex = this.decks.findIndex((d) => !d.playing);
      if (deckIndex < 0) { toast('Beide Decks laufen – erst ein Deck pausieren'); return; }
    }
    const deck = this.decks[deckIndex];
    if (deck.playing) { toast(`Deck ${deck.name} läuft gerade – zum Laden erst pausieren`); return; }
    const ui = this.deckUIs[deckIndex];
    const token = (deck._loadToken = Symbol('load'));
    ui.setLoading(true);
    try {
      this.engine.resume();
      const { pcm, analysis } = await this.library.prepare(track);
      if (deck._loadToken !== token) return;
      if (deck.playing) { toast(`Deck ${deck.name} läuft – Laden abgebrochen`); return; }
      if (deck.isMaster) deck.isMaster = false;
      deck.syncOn = false;
      await deck.load(track, pcm, analysis);
      deck._counted = false;
    } catch (e) {
      console.error(e);
      toast(`„${track.title}“ konnte nicht geladen werden: ${e.message}`, { error: true, ms: 6000 });
    } finally {
      if (deck._loadToken === token) ui.setLoading(false);
      ui.onLoaded();
    }
  }

  // ---------- beat grid editing ----------
  async editGrid(deck, edit) {
    if (!deck.analysis) return;
    const a = deck.analysis;
    const pos = deck.position();
    if (edit.bpm) a.bpm = edit.bpm;
    if (edit.half) a.bpm /= 2;
    if (edit.double) a.bpm *= 2;
    if (edit.shift) a.firstBeat += edit.shift;
    if (edit.downbeatHere) a.firstBeat = pos;
    const p = 60 / a.bpm;
    while (a.firstBeat - 4 * p >= 0) a.firstBeat -= 4 * p;
    while (a.firstBeat < 0) a.firstBeat += 4 * p;
    await this.library.updateGrid(deck.track, a);
    deck.send({ type: 'tempo', value: deck.tempoRatio() });
    deck.emit('tempo');
    this.deckUIs[deck.index].updateTempo();
    toast(`Beatgrid Deck ${deck.name}: ${a.bpm.toFixed(2)} BPM`, { ms: 1500 });
  }

  bindWaveStrip() {
    document.querySelectorAll('.wave-lane').forEach((lane, i) => {
      const deck = this.decks[i];
      lane.style.setProperty('--deck', ACCENTS[i]);
      lane.querySelectorAll('[data-grid]').forEach((b) => b.addEventListener('click', () => {
        const g = b.dataset.grid;
        if (!deck.loaded) return;
        if (g === 'half') this.editGrid(deck, { half: true });
        if (g === 'double') this.editGrid(deck, { double: true });
        if (g === 'left') this.editGrid(deck, { shift: -0.01 });
        if (g === 'right') this.editGrid(deck, { shift: 0.01 });
        if (g === 'here') this.editGrid(deck, { downbeatHere: true });
      }));
    });
    $('#zoom-in').onclick = () => this.setZoom(this.zooms[0].pxPerSec * 1.25);
    $('#zoom-out').onclick = () => this.setZoom(this.zooms[0].pxPerSec / 1.25);
  }

  setZoom(px) {
    this.zooms.forEach((z) => z.setZoom(px));
    this.library.setSetting('zoom', this.zooms[0].pxPerSec);
  }

  // ---------- sync / master ----------
  getMaster() { return this.decks.find((d) => d.isMaster && d.loaded) || null; }

  setMaster(deck) {
    if (!deck.loaded) return;
    this.decks.forEach((d) => { d.isMaster = d === deck; if (d === deck) d.syncOn = d.syncOn; });
    this.decks.forEach((d) => d.emit('state'));
  }

  toggleSync(deck) {
    if (!deck.loaded) return;
    if (deck.syncOn) { deck.syncOn = false; deck.setBend(0); deck.emit('state'); return; }
    let master = this.getMaster();
    if (!master || master === deck) master = this.decks.find((d) => d !== deck && d.loaded);
    if (!master || !master.bpm()) {
      deck.syncOn = true;
      this.setMaster(deck);
      return;
    }
    this.setMaster(master);
    if (deck.syncTo(master)) deck.syncOn = true;
    else toast('Sync nicht möglich – kein Beatgrid');
    deck.emit('state');
  }

  onDeckPlay(deck) {
    if (!this.getMaster()) this.setMaster(deck);
    if (deck.syncOn && !deck.isMaster) {
      const m = this.getMaster();
      if (m && m.playing) deck.alignPhase(m);
    }
    if (!deck._counted && deck.track) {
      deck._counted = true;
      this.library.markPlayed(deck.track);
    }
  }

  updateMaster() {
    // hand master over when the master deck stops while another plays
    const m = this.getMaster();
    if (m && !m.playing) {
      const other = this.decks.find((d) => d !== m && d.playing && d.loaded);
      if (other && !other.syncOn) this.setMaster(other);
    }
  }

  maintainSync() {
    const master = this.getMaster();
    for (const d of this.decks) {
      if (!d.syncOn || d.isMaster || !master || !d.loaded || !d.bpm()) continue;
      // tempo follow
      let target = master.currentBpm();
      while (target / d.bpm() > 1.45) target /= 2;
      while (target / d.bpm() < 0.69) target *= 2;
      const ratio = target / d.bpm();
      if (Math.abs(ratio - d.tempoRatio()) > 1e-5) {
        d.setTempoRatio(ratio);
      }
      // phase follow (gentle bend)
      if (d.playing && master.playing) {
        const err = d.phaseError(master);
        const b = Math.abs(err) < 0.004 ? 0 : Math.max(-0.04, Math.min(0.04, err * 0.6));
        if (Math.abs(b - (d._syncBend || 0)) > 1e-4) { d._syncBend = b; d.setBend(b); }
      } else if (d._syncBend) { d._syncBend = 0; d.setBend(0); }
    }
  }

  // ---------- frame loop ----------
  loop() {
    this.maintainSync();
    this.midi?.controller?.updateLeds();
    this.link.tick();
    this.updateLinkButton();
    if (!this._amT || performance.now() - this._amT > 150) { this._amT = performance.now(); this.updateAutomixBar(); }
    for (const z of this.zooms) z.draw();
    for (const u of this.deckUIs) u.frame();
    this.mixer.frame();
    const m = this.getMaster();
    const bpmTxt = m ? m.currentBpm().toFixed(1) : (this.link.enabled && this.link.bpm ? this.link.bpm.toFixed(1) : '–');
    if (this._mbpm !== bpmTxt) { $('#master-bpm').textContent = bpmTxt; this._mbpm = bpmTxt; }
    if (this.recStart) {
      const s = Math.floor((performance.now() - this.recStart) / 1000);
      const txt = `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
      if (this._rt !== txt) { $('#rec-time').textContent = txt; this._rt = txt; }
    }
    // offsets between the two decks' beat phases (helps manual beatmatching)
    const [a, b] = this.decks;
    const ind = $('#phase-offset');
    if (a.loaded && b.loaded && a.bpm() && b.bpm() && a.playing && b.playing) {
      const err = b.phaseError(a);
      ind.style.setProperty('--off', String(Math.max(-0.5, Math.min(0.5, err))));
      ind.classList.toggle('locked', Math.abs(err) < 0.02);
      ind.classList.remove('idle');
    } else ind.classList.add('idle');
    requestAnimationFrame(this.loop);
  }

  // ---------- top bar ----------
  bindTopbar() {
    $('#btn-rec').onclick = () => this.toggleRecording();
    $('#btn-settings').onclick = () => this.openSettings();
    $('#btn-help').onclick = () => $('#help').classList.toggle('hidden');
    $('#help .close').onclick = () => $('#help').classList.add('hidden');
    $('#settings .close').onclick = () => $('#settings').classList.add('hidden');
    $('#import-result .close').onclick = () => $('#import-result').classList.add('hidden');
    $('#import-result .ok').onclick = () => $('#import-result').classList.add('hidden');
    $('#btn-midi').onclick = () => this.midi?.setLearning(!this.midi.learning);
    document.querySelectorAll('.modal').forEach((m) => m.addEventListener('pointerdown', (e) => { if (e.target === m) m.classList.add('hidden'); }));
  }

  async toggleRecording() {
    const btn = $('#btn-rec');
    if (!this.recording) {
      try {
        await this.engine.resume();
        await platform.recStart(this.engine.ctx.sampleRate);
      } catch (e) {
        toast('Aufnahme konnte nicht starten: ' + e.message, { error: true });
        return;
      }
      this.recording = true;
      this.recStart = performance.now();
      const port = this.engine.recorder.port;
      port.onmessage = (e) => {
        if (e.data.type === 'chunk') {
          const f = e.data.data;
          const i16 = new Int16Array(f.length);
          for (let i = 0; i < f.length; i++) { const s = Math.max(-1, Math.min(1, f[i])); i16[i] = s < 0 ? s * 0x8000 : s * 0x7fff; }
          platform.recChunk(i16);
        } else if (e.data.type === 'stopped') {
          this.finishRecording();
        }
      };
      port.postMessage({ type: 'start' });
      btn.classList.add('active');
      toast('Aufnahme läuft (WAV, Master-Ausgang)');
    } else {
      this.engine.recorder.port.postMessage({ type: 'stop' });
    }
  }

  async finishRecording() {
    this.recording = false;
    this.recStart = null;
    $('#btn-rec').classList.remove('active');
    $('#rec-time').textContent = '';
    this._rt = '';
    const path = await platform.recStop();
    if (isElectron && path) toast('Mix gespeichert: ' + path.split('/').pop(), { ms: 8000, action: { label: 'Im Finder zeigen', run: () => platform.revealFile(path) } });
    else if (path) toast('Mix heruntergeladen: ' + path);
  }

  async openSettings() {
    const box = $('#settings');
    box.classList.remove('hidden');
    const outs = await this.engine.listOutputs();
    const opt = (d, i) => `<option value="${d.deviceId}">${d.label || (d.deviceId === 'default' ? 'Systemstandard' : `Ausgabegerät ${i + 1}`)}</option>`;
    const s = this.library.settings;
    const mSel = $('#set-master'), hSel = $('#set-head');
    mSel.innerHTML = `<option value="">Systemstandard</option>` + outs.filter((d) => d.deviceId !== 'default').map(opt).join('');
    hSel.innerHTML = `<option value="">Aus (Cue über Master-Ausgang deaktiviert)</option>` + outs.filter((d) => d.deviceId !== 'default').map(opt).join('');
    mSel.value = s.masterDevice || '';
    hSel.value = s.headDevice || '';
    mSel.onchange = async () => {
      try { await this.engine.setMasterDevice(mSel.value); this.library.setSetting('masterDevice', mSel.value); }
      catch (e) { toast(e.message, { error: true }); }
    };
    hSel.onchange = async () => {
      try { await this.engine.setHeadphoneDevice(hSel.value); this.library.setSetting('headDevice', hSel.value); }
      catch (e) { toast(e.message, { error: true }); }
    };
    const ag = $('#set-autogain');
    ag.checked = s.autoGain !== false;
    ag.onchange = () => { this.library.setSetting('autoGain', ag.checked); this.engine.autoGain = ag.checked; };
    const kl = $('#set-keylock');
    kl.checked = s.keylockDefault !== false;
    kl.onchange = () => { this.library.setSetting('keylockDefault', kl.checked); this.decks.forEach((d) => d.setKeylock(kl.checked)); };
    $('#set-latency').textContent = `${Math.round((this.engine.ctx.baseLatency + (this.engine.ctx.outputLatency || 0)) * 1000)} ms · ${this.engine.ctx.sampleRate} Hz`;
    const midiInfo = $('#set-midi');
    if (!this.midi?.access) midiInfo.textContent = 'Web MIDI nicht verfügbar.';
    else {
      const names = this.midi.inputs.map((i) => i.name).join(', ') || 'Kein Controller verbunden';
      midiInfo.textContent = `${names} · ${Object.keys(this.midi.map).length} Zuordnungen`;
    }
    $('#set-midi-clear').onclick = () => { this.midi?.clear(); toast('MIDI-Zuordnungen gelöscht'); this.openSettings(); };
    const inv = $('#set-grv6-invert');
    inv.checked = !!s.grv6InvertTempo;
    inv.onchange = () => { this.library.setSetting('grv6InvertTempo', inv.checked); if (this.midi?.controller) this.midi.controller.invertTempo = inv.checked; };
    $('#set-controller').textContent = this.midi?.controller ? `${this.midi.controller.name} verbunden${this.midi.controller.out ? ' · LED-Rückmeldung aktiv' : ''}` : 'Kein unterstützter Controller verbunden (DDJ-GRV6 wird automatisch erkannt)';
    clearInterval(this._monTimer);
    const mon = $('#set-monitor');
    const hex = (b) => b.toString(16).toUpperCase().padStart(2, '0');
    this._monTimer = setInterval(() => {
      if ($('#settings').classList.contains('hidden')) { clearInterval(this._monTimer); return; }
      const log = this.midi?.log || [];
      mon.textContent = log.length ? log.slice(-8).reverse().map((m) => `${m.bytes.map(hex).join(' ')}   ${m.dev}`).join('\n') : 'Noch keine MIDI-Nachrichten empfangen.';
    }, 200);
  }

  async initMidi() {
    this.midi = new Midi({
      get: () => this.library.settings.midi,
      set: (m) => this.library.setSetting('midi', m),
    });
    this.midi.app = this;
    this.midi.addEventListener('controller', (e) => {
      const c = e.detail;
      $('#btn-midi').classList.toggle('connected', !!c);
      $('#btn-midi').textContent = c ? 'GRV6' : 'MIDI';
      toast(c ? `${c.name} erkannt – Mapping aktiv${c.out ? ' (inkl. LEDs)' : ''}` : 'Controller getrennt', { ms: 3500 });
    });
    const ok = await this.midi.init();
    // settings may only be loaded after init: refresh mapping
    setTimeout(() => { this.midi.map = this.library.settings.midi || this.midi.map; }, 500);
    const btn = $('#btn-midi');
    if (!ok) btn.title = 'MIDI nicht verfügbar';
    this.midi.addEventListener('learn', () => {
      btn.classList.toggle('active', this.midi.learning);
      if (this.midi.learning) toast('MIDI-Learn: Element anklicken, dann Regler/Taste am Controller bewegen. Erneut „MIDI“ zum Beenden.', { ms: 6000 });
    });
    this.midi.addEventListener('learned', (e) => toast(`Zugeordnet: ${e.detail.control}`, { ms: 1400 }));
    document.addEventListener('pointerdown', (e) => {
      if (!this.midi.learning) return;
      const el = e.target.closest('[data-control]');
      if (el) { e.stopPropagation(); e.preventDefault(); this.midi.pick(el); }
    }, { capture: true });
  }

  updateLinkButton() {
    const L = this.link;
    const btn = $('#btn-link');
    btn.classList.toggle('active', L.enabled);
    btn.classList.toggle('peers', L.enabled && L.peers > 0);
    const txt = L.enabled ? (L.peers ? String(L.peers) : '0') : '';
    if (this._lp !== txt) { $('#link-peers').textContent = txt; this._lp = txt; btn.title = L.enabled ? `Ableton Link: ${L.peers} verbundene App${L.peers === 1 ? '' : 's'} · ${L.bpm.toFixed(2)} BPM` : 'Ableton Link: Tempo & Takt mit anderen Apps im Netzwerk teilen'; }
    const beat = L.enabled ? Math.floor(((L.beatNow() % 4) + 4) % 4) : -1;
    if (this._lb !== beat) {
      btn.querySelectorAll('.link-dots i').forEach((d, i) => d.classList.toggle('on', i === beat));
      this._lb = beat;
    }
  }

  // ---------- import from other DJ apps ----------
  async importLibrary(kind, opts = {}) {
    const label = { rekordbox: 'Rekordbox', serato: 'Serato', traktor: 'Traktor' }[kind];
    let res;
    try {
      if (kind !== 'rekordbox' || opts.path) toast(`Lese ${label}-Bibliothek …`, { ms: 2000 });
      res = await platform.importLibrary(kind, opts);
    } catch (e) {
      toast(`${label}-Import fehlgeschlagen: ${e.message}`, { error: true, ms: 7000 });
      return null;
    }
    if (!res) return null;
    const stats = await this.library.importExternal(res);
    this.showImportResult(stats, res.file);
    return stats;
  }

  showImportResult(st, file) {
    const box = $('#import-result');
    box.querySelector('h2').textContent = `${st.source}-Import abgeschlossen`;
    box.querySelector('.ir-file').textContent = file || '';
    box.querySelector('.ir-stats').innerHTML = [
      ['Tracks gefunden', st.tracks], ['neu', st.added], ['aktualisiert', st.updated],
      ['Playlists / Crates', st.playlists], ['Cue-Punkte', st.cues], ['Beatgrids', st.grids],
    ].map(([k, v]) => `<div><b>${v}</b><span>${k}</span></div>`).join('');
    const miss = box.querySelector('.ir-missing');
    miss.classList.toggle('hidden', !st.missing);
    miss.querySelector('summary').textContent = `${st.missing} Datei${st.missing === 1 ? '' : 'en'} nicht gefunden (verschoben oder externes Laufwerk nicht angeschlossen)`;
    miss.querySelector('pre').textContent = st.missingFiles.join('\n') + (st.missing > st.missingFiles.length ? `\n… und ${st.missing - st.missingFiles.length} weitere` : '');
    box.classList.remove('hidden');
  }

  // ---------- auto-mix ----------
  toggleAutomix() {
    if (this.automix.enabled) { this.automix.stop(); toast('Auto-Mix aus'); }
    else this.automix.start().then(() => this.automix.enabled && toast('Auto-Mix läuft – Tracks aus der aktuellen Liste'));
  }

  buildAutomixBar() {
    const bar = document.createElement('div');
    bar.id = 'automix-bar';
    bar.className = 'hidden';
    bar.innerHTML = `
      <span class="am-badge"><i></i>AUTO MIX</span>
      <span class="am-status"></span>
      <span class="am-style"></span>
      <span class="am-next"></span>
      <div class="am-progress"><i></i></div>
      <select class="am-mode" title="Track-Auswahl"><option value="smart">Smart (Tonart · Tempo · Energie)</option><option value="list">Listen-Reihenfolge</option></select>
      <button class="btn sm am-skip" title="Anderen nächsten Track wählen">↻ Anderer</button>
      <button class="btn sm am-now" title="Übergang jetzt starten (N)">⏩ Jetzt mixen</button>
      <button class="btn sm am-stop" title="Auto-Mix beenden (M)">Stop</button>`;
    $('#library .lib-main').prepend(bar);
    bar.querySelector('.am-mode').onchange = (e) => { this.automix.mode = e.target.value; };
    bar.querySelector('.am-skip').onclick = () => this.automix.skipNext();
    bar.querySelector('.am-now').onclick = () => this.automix.mixNow();
    bar.querySelector('.am-stop').onclick = () => this.toggleAutomix();
    $('#btn-automix').onclick = () => this.toggleAutomix();
    this.automix.addEventListener('change', () => this.updateAutomixBar());
    this.amBar = bar;
  }

  updateAutomixBar() {
    const am = this.automix, bar = this.amBar;
    bar.classList.toggle('hidden', !am.enabled);
    $('#btn-automix').classList.toggle('active', am.enabled);
    if (!am.enabled) return;
    const st = am.status();
    bar.classList.toggle('mixing', am.state === 'transition');
    bar.querySelector('.am-status').textContent = st.text;
    bar.querySelector('.am-style').textContent = st.info || '';
    bar.querySelector('.am-style').classList.toggle('hidden', !st.info);
    const nx = bar.querySelector('.am-next');
    if (st.next) {
      const key = `${st.next.id}|${st.next.camelot}`;
      if (nx.dataset.key !== key) {
        nx.dataset.key = key;
        nx.innerHTML = 'Als Nächstes: <b></b> <span class="dim"></span> ' + (st.next.camelot ? `<span class="cam" style="--cam:${camelotColor(st.next.camelot)}">${st.next.camelot}</span>` : '') + ` <span class="mono">${st.next.bpm ? st.next.bpm.toFixed(1) : ''}</span>`;
        nx.querySelector('b').textContent = st.next.title;
        nx.querySelector('.dim').textContent = st.next.artist ? '– ' + st.next.artist : '';
      }
    } else { nx.textContent = ''; nx.dataset.key = ''; }
    bar.querySelector('.am-progress i').style.width = `${Math.round((st.progress || 0) * 100)}%`;
    void STYLE_NAMES;
  }

  // ---------- keyboard ----------
  bindKeyboard() {
    const deckKeys = [
      { cue: 'KeyQ', play: 'KeyW', sync: 'KeyE', loop: 'KeyR', bendDown: 'KeyA', bendUp: 'KeyS', jumpBack: 'KeyD', jumpFwd: 'KeyF', cues: ['Digit1', 'Digit2', 'Digit3', 'Digit4'] },
      { cue: 'KeyU', play: 'KeyI', sync: 'KeyO', loop: 'KeyP', bendDown: 'KeyJ', bendUp: 'KeyK', jumpBack: 'KeyL', jumpFwd: 'Semicolon', cues: ['Digit7', 'Digit8', 'Digit9', 'Digit0'] },
    ];
    const held = new Set();
    const ctl = (id) => registry.get(id);
    const inField = (e) => e.target.closest('input, select, textarea');

    window.addEventListener('keydown', (e) => {
      if (inField(e)) return;
      if (!document.querySelector('#dialog')?.classList.contains('hidden') && document.querySelector('#dialog')) return;
      if ((e.metaKey || e.ctrlKey) && e.code === 'KeyF') { e.preventDefault(); this.libUI.focusSearch(); return; }
      if (e.metaKey || e.ctrlKey || e.repeat) {
        if (e.repeat && (e.code === 'ArrowUp' || e.code === 'ArrowDown')) { /* allow repeat */ } else return;
      }
      if (e.code === 'Slash' && e.shiftKey) { $('#help').classList.toggle('hidden'); return; }
      if (e.code === 'Escape') { document.querySelectorAll('.modal').forEach((m) => m.classList.add('hidden')); this.midi?.learning && this.midi.setLearning(false); return; }
      if (e.code === 'ArrowUp') { e.preventDefault(); this.libUI.moveSelection(-1); return; }
      if (e.code === 'ArrowDown') { e.preventDefault(); this.libUI.moveSelection(1); return; }
      if (e.code === 'ArrowLeft' && e.shiftKey) { this.loadTrack(this.libUI.selectedTrack(), 0); return; }
      if (e.code === 'ArrowRight' && e.shiftKey) { this.loadTrack(this.libUI.selectedTrack(), 1); return; }
      if (e.code === 'KeyM') { this.toggleAutomix(); return; }
      if (e.code === 'KeyN') { this.automix.mixNow(); return; }
      if (e.code === 'KeyG') { this.mixer.xfader.set(this.engine.xfader - 0.1, true); return; }
      if (e.code === 'KeyH') { this.mixer.xfader.set(this.engine.xfader + 0.1, true); return; }
      if (e.code === 'Space') { e.preventDefault(); const d = this.decks.find((x) => x.playing) || this.decks[0]; d.togglePlay(); return; }

      deckKeys.forEach((k, i) => {
        const n = this.decks[i].name;
        const map = { [k.cue]: 'cue', [k.play]: 'play', [k.sync]: 'sync', [k.loop]: 'autoLoop', [k.bendDown]: 'bendDown', [k.bendUp]: 'bendUp', [k.jumpBack]: 'jumpBack', [k.jumpFwd]: 'jumpFwd' };
        if (map[e.code]) {
          e.preventDefault();
          held.add(e.code);
          ctl(`deck${n}.${map[e.code]}`)?.press();
          return;
        }
        const ci = k.cues.indexOf(e.code);
        if (ci >= 0) {
          e.preventDefault();
          if (e.shiftKey) this.decks[i].deleteHotCue(ci);
          else this.decks[i].hotCue(ci);
        }
      });
    });
    window.addEventListener('keyup', (e) => {
      if (!held.has(e.code)) return;
      held.delete(e.code);
      deckKeys.forEach((k, i) => {
        const n = this.decks[i].name;
        if (e.code === k.cue) ctl(`deck${n}.cue`)?.release();
        if (e.code === k.bendDown) ctl(`deck${n}.bendDown`)?.release();
        if (e.code === k.bendUp) ctl(`deck${n}.bendUp`)?.release();
      });
    });
  }
}

const app = new App();
app.start().catch((e) => {
  console.error(e);
  document.body.innerHTML = `<div class="fatal"><h2>DJBOX konnte nicht starten</h2><pre></pre></div>`;
  document.querySelector('.fatal pre').textContent = String(e.stack || e);
});
