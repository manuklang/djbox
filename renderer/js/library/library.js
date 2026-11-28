import { platform } from '../platform.js';
import { decode, analyzePcm, serializeAnalysis, deserializeAnalysis } from '../analysis/analyze.js';
import { analyzeStructure } from '../automix/structure.js';

export class Library extends EventTarget {
  constructor(engine) {
    super();
    this.engine = engine;
    this.tracks = [];
    this.byId = new Map();
    this.playlists = [];
    this.history = [];
    this.settings = {};
    this.queue = [];
    this.analyzing = null;
    this.saveTimer = null;
  }

  emit(type, detail) { this.dispatchEvent(new CustomEvent(type, { detail })); }

  async load() {
    const data = await platform.loadLibrary();
    if (!data) return;
    this.tracks = (data.tracks || []).map((t) => ({ hotCues: [], ...t }));
    this.byId = new Map(this.tracks.map((t) => [t.id, t]));
    this.playlists = data.playlists || [];
    this.settings = data.settings || {};
    // re-queue tracks that were never analysed
    for (const t of this.tracks) if (!t.analyzed || !t.energy) this.enqueue(t);
    this.emit('change');
  }

  save() {
    clearTimeout(this.saveTimer);
    this.saveTimer = setTimeout(() => {
      platform.saveLibrary({ version: 1, tracks: this.tracks, playlists: this.playlists, settings: this.settings });
    }, 400);
  }

  setSetting(k, v) { this.settings[k] = v; this.save(); }

  async addSources(sources, playlistId) {
    const added = [];
    for (const src of sources) {
      let t = this.byId.get(src.id);
      if (!t) {
        const meta = await platform.readMeta(src);
        t = {
          id: src.id,
          path: src.path || null,
          fileName: src.name,
          title: meta.title || src.name,
          artist: meta.artist || '',
          album: meta.album || '',
          genre: meta.genre || '',
          year: meta.year || '',
          duration: meta.duration || 0,
          bpm: 0,
          key: '',
          camelot: '',
          tagBpm: meta.bpm || 0,
          artwork: meta.artwork || null,
          rating: 0,
          plays: 0,
          addedAt: Date.now(),
          analyzed: false,
          hotCues: [],
          cue: null,
        };
        this.tracks.push(t);
        this.byId.set(t.id, t);
        this.enqueue(t);
      }
      added.push(t);
    }
    if (playlistId) this.addToPlaylist(playlistId, added.map((t) => t.id));
    this.save();
    this.emit('change');
    return added;
  }

  removeTracks(ids) {
    const set = new Set(ids);
    this.tracks = this.tracks.filter((t) => !set.has(t.id));
    for (const id of ids) this.byId.delete(id);
    for (const p of this.playlists) p.trackIds = p.trackIds.filter((id) => !set.has(id));
    this.save();
    this.emit('change');
  }

  updateTrack(t) {
    this.save();
    this.emit('track', t);
  }

  // ---------- playlists ----------
  createPlaylist(name) {
    const p = { id: 'pl' + Date.now().toString(36), name, trackIds: [] };
    this.playlists.push(p);
    this.save();
    this.emit('playlists');
    return p;
  }
  renamePlaylist(id, name) {
    const p = this.playlists.find((x) => x.id === id);
    if (p) { p.name = name; this.save(); this.emit('playlists'); }
  }
  deletePlaylist(id) {
    this.playlists = this.playlists.filter((x) => x.id !== id);
    this.save();
    this.emit('playlists');
  }
  addToPlaylist(id, trackIds) {
    const p = this.playlists.find((x) => x.id === id);
    if (!p) return;
    for (const t of trackIds) if (!p.trackIds.includes(t)) p.trackIds.push(t);
    this.save();
    this.emit('playlists');
    this.emit('change');
  }
  removeFromPlaylist(id, trackIds) {
    const p = this.playlists.find((x) => x.id === id);
    if (!p) return;
    const s = new Set(trackIds);
    p.trackIds = p.trackIds.filter((t) => !s.has(t));
    this.save();
    this.emit('change');
  }

  markPlayed(t) {
    t.plays = (t.plays || 0) + 1;
    t.lastPlayed = Date.now();
    this.history = [t.id, ...this.history.filter((x) => x !== t.id)].slice(0, 200);
    this.save();
    this.emit('track', t);
  }

  // ---------- analysis ----------
  async getAnalysis(t) {
    const raw = await platform.loadAnalysis(t.id);
    return deserializeAnalysis(raw);
  }

  /** Loads a track for a deck: returns decoded PCM + analysis (analysing if needed). */
  async prepare(t) {
    const buf = await platform.readAudio(t);
    const pcm = await decode(this.engine.ctx, buf);
    let analysis = await this.getAnalysis(t);
    if (!analysis) {
      analysis = await analyzePcm(pcm);
      await this.storeAnalysis(t, analysis);
    }
    return { pcm, analysis };
  }

  async storeAnalysis(t, a) {
    await platform.saveAnalysis(t.id, serializeAnalysis(a));
    t.bpm = a.bpm;
    t.key = a.key;
    t.camelot = a.camelot;
    t.duration = a.duration;
    try { t.energy = analyzeStructure(a).energy; } catch { /* keep old value */ }
    t.analyzed = true;
    this.queue = this.queue.filter((x) => x !== t);
    this.updateTrack(t);
  }

  /** Overwrite the stored beat grid (manual BPM / grid edits). */
  async updateGrid(t, analysis) {
    await platform.saveAnalysis(t.id, serializeAnalysis(analysis));
    t.bpm = analysis.bpm;
    this.updateTrack(t);
  }

  async enqueueFresh(t) {
    await platform.saveAnalysis(t.id, null);
    t.analyzed = false;
    t.error = undefined;
    this.updateTrack(t);
    this.enqueue(t);
  }

  enqueue(t) {
    if (!this.queue.includes(t)) this.queue.push(t);
    this.pump();
  }

  async pump() {
    if (this.analyzing || !this.queue.length) {
      this.emit('progress', { pending: this.queue.length, current: this.analyzing });
      return;
    }
    const t = this.queue.shift();
    if (!platform.hasFile(t)) { this.pump(); return; }
    this.analyzing = t;
    this.emit('progress', { pending: this.queue.length + 1, current: t });
    try {
      const cached = await this.getAnalysis(t);
      if (cached) {
        await this.storeAnalysis(t, cached);
      } else {
        const buf = await platform.readAudio(t);
        const pcm = await decode(this.engine.ctx, buf);
        const a = await analyzePcm(pcm);
        await this.storeAnalysis(t, a);
      }
    } catch (err) {
      console.warn('Analyse fehlgeschlagen', t.fileName, err);
      t.error = String(err.message || err);
      this.updateTrack(t);
    }
    this.analyzing = null;
    setTimeout(() => this.pump(), 30);
  }
}
