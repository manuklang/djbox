import { platform, hashId } from '../platform.js';
import { HOTCUE_COLORS } from '../engine/deck.js';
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

  /** Imported beat grids / keys (Rekordbox, Traktor, Serato) win over our own detection. */
  applyImported(t, a) {
    if (t.importGrid && t.importGrid.bpm > 0) {
      const p = 60 / t.importGrid.bpm;
      let fb = t.importGrid.firstBeat || 0;
      while (fb - 4 * p >= 0) fb -= 4 * p;
      while (fb < 0) fb += 4 * p;
      a.bpm = t.importGrid.bpm;
      a.firstBeat = fb;
      let cue = fb;
      while (a.cue !== undefined && cue + p * 0.5 < (a.cue || 0)) cue += p;
      a.cue = cue;
    }
    if (t.importKey?.camelot) { a.key = t.importKey.key; a.camelot = t.importKey.camelot; }
    return a;
  }

  async storeAnalysis(t, a) {
    this.applyImported(t, a);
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

  /**
   * Merge a library exported by another DJ app.
   * @param res result of platform.importLibrary()
   */
  async importExternal(res) {
    const label = { rekordbox: 'Rekordbox', traktor: 'Traktor', serato: 'Serato' }[res.source] || res.source;
    const stats = { source: label, tracks: 0, added: 0, updated: 0, missing: 0, cues: 0, grids: 0, playlists: 0, missingFiles: [] };
    const idByPath = new Map();
    const reanalyze = [];
    for (const it of res.tracks) {
      stats.tracks++;
      if (!it.exists) { stats.missing++; if (stats.missingFiles.length < 50) stats.missingFiles.push(it.path); continue; }
      const id = hashId(it.path);
      idByPath.set(it.path, id);
      let t = this.byId.get(id);
      if (!t) {
        t = {
          id, path: it.path, fileName: it.path.split(/[\\/]/).pop(),
          title: it.title || it.path.split(/[\\/]/).pop().replace(/\.[^.]+$/, ''), artist: it.artist || '', album: it.album || '', genre: it.genre || '',
          year: '', duration: it.duration || 0, bpm: it.bpm || 0, key: it.key || '', camelot: it.camelot || '',
          tagBpm: it.bpm || 0, artwork: null, rating: it.rating || 0, plays: it.plays || 0,
          addedAt: it.addedAt || Date.now(), analyzed: false, hotCues: [], cue: null,
        };
        this.tracks.push(t);
        this.byId.set(id, t);
        stats.added++;
      } else {
        stats.updated++;
        for (const k of ['title', 'artist', 'album', 'genre']) if (!t[k] && it[k]) t[k] = it[k];
        t.rating = Math.max(t.rating || 0, it.rating || 0);
        t.plays = Math.max(t.plays || 0, it.plays || 0);
      }
      t.importedFrom = label;
      // cues: hot cues into free slots, first memory cue as main cue
      const hot = t.hotCues ? t.hotCues.slice(0, 8) : [];
      while (hot.length < 8) hot.push(null);
      const sorted = [...(it.cues || [])].sort((a, b) => a.t - b.t);
      for (const c of sorted) {
        if (c.num >= 0 && c.num < 8 && !hot[c.num]) {
          hot[c.num] = { t: c.t, color: c.color || HOTCUE_COLORS[c.num], name: c.name || '' };
          stats.cues++;
        }
      }
      // memory cues / loops fill remaining slots
      for (const c of sorted) {
        if (c.num >= 0) continue;
        if (t.cue == null && !c.loopEnd) { t.cue = c.t; stats.cues++; continue; }
        const free = hot.indexOf(null);
        if (free >= 0 && !hot.some((h) => h && Math.abs(h.t - c.t) < 0.01)) { hot[free] = { t: c.t, color: HOTCUE_COLORS[free], name: c.name || (c.loopEnd ? 'Loop' : 'Memory') }; stats.cues++; }
      }
      t.hotCues = hot;
      if (it.grid && it.grid.bpm > 0) {
        const changed = !t.importGrid || Math.abs(t.importGrid.bpm - it.grid.bpm) > 1e-6 || Math.abs(t.importGrid.firstBeat - it.grid.firstBeat) > 1e-4;
        t.importGrid = { bpm: it.grid.bpm, firstBeat: it.grid.firstBeat };
        t.bpm = it.grid.bpm;
        stats.grids++;
        if (changed && t.analyzed) reanalyze.push(t);
      }
      if (it.camelot) { t.importKey = { key: it.key, camelot: it.camelot }; t.key = it.key; t.camelot = it.camelot; }
      if (!t.analyzed) this.enqueue(t);
    }
    // playlists / crates
    for (const pl of res.playlists || []) {
      const ids = [...new Set(pl.trackPaths.map((p) => idByPath.get(p) || hashId(p)).filter((id) => this.byId.has(id)))];
      if (!ids.length) continue;
      const name = `${label}: ${pl.path.join(' / ')}`;
      let p = this.playlists.find((x) => x.name === name);
      if (!p) { p = { id: 'pl' + Date.now().toString(36) + Math.random().toString(36).slice(2, 6), name, trackIds: [] }; this.playlists.push(p); }
      p.trackIds = ids;
      stats.playlists++;
    }
    // apply imported grids/keys to already analysed tracks
    for (const t of reanalyze) {
      const a = await this.getAnalysis(t);
      if (a) { this.applyImported(t, a); await platform.saveAnalysis(t.id, serializeAnalysis(a)); }
    }
    this.save();
    this.emit('change');
    this.emit('playlists');
    return stats;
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
