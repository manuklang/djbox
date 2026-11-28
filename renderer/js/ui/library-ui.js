import { fmtTime } from './deck-ui.js';
import { askText, askConfirm } from './dialog.js';

const ROW_H = 28;

export const CAMELOT_COLORS = {
  1: '#3ee8c4', 2: '#5bf08a', 3: '#a6f04b', 4: '#e4e443', 5: '#ffc54a', 6: '#ff9a5a',
  7: '#ff7a8a', 8: '#ff6fbf', 9: '#d483ff', 10: '#a493ff', 11: '#7aa6ff', 12: '#4ccff0',
};

export function camelotColor(c) {
  const n = parseInt(c, 10);
  return CAMELOT_COLORS[n] || '#7b8599';
}

/** Harmonic compatibility: same, ±1 on the wheel, or relative major/minor. */
export function keysCompatible(a, b) {
  if (!a || !b) return false;
  const na = parseInt(a, 10), nb = parseInt(b, 10);
  const la = a.slice(-1), lb = b.slice(-1);
  if (na === nb) return true;
  if (la !== lb) return false;
  const d = Math.abs(na - nb);
  return d === 1 || d === 11;
}

const COLUMNS = [
  { key: 'art', label: '', w: 34, sort: false },
  { key: 'title', label: 'Titel', w: '2.2fr' },
  { key: 'artist', label: 'Künstler', w: '1.5fr' },
  { key: 'bpm', label: 'BPM', w: 64, num: true },
  { key: 'camelot', label: 'Key', w: 58 },
  { key: 'energy', label: 'Energie', w: 64, num: true },
  { key: 'duration', label: 'Zeit', w: 58, num: true },
  { key: 'genre', label: 'Genre', w: '1fr' },
  { key: 'plays', label: '▶', w: 40, num: true },
  { key: 'addedAt', label: 'Hinzugefügt', w: 98, num: true },
];

export class LibraryUI {
  constructor(root, library, { onLoad, onImportFiles, onImportFolder, getDecks, onDropFiles, onReveal, onImportLibrary }) {
    this.root = root;
    this.lib = library;
    this.onLoad = onLoad;
    this.getDecks = getDecks;
    this.onReveal = onReveal;
    this.view = 'collection';
    this.search = '';
    this.sortKey = 'addedAt';
    this.sortDir = -1;
    this.selected = new Set();
    this.lastClicked = null;
    this.matchMode = false;
    this.rows = [];

    root.innerHTML = `
      <aside class="lib-side">
        <div class="side-section">
          <button class="side-item active" data-view="collection"><span class="ico">♫</span>Sammlung <span class="count c-all"></span></button>
          <button class="side-item" data-view="history"><span class="ico">⟲</span>Verlauf</button>
        </div>
        <div class="side-head">Playlists <button class="icon-btn add-pl" title="Neue Playlist">＋</button></div>
        <div class="side-section playlists"></div>
        <div class="side-head">Import aus</div>
        <div class="side-section imports">
          <button class="side-item" data-import="rekordbox" title="Rekordbox: Datei › Bibliothek exportieren › Sammlung im xml-Format"><span class="ico src rb">R</span>Rekordbox</button>
          <button class="side-item" data-import="serato" title="Liest ~/Music/_Serato_ und externe Laufwerke automatisch"><span class="ico src se">S</span>Serato</button>
          <button class="side-item" data-import="traktor" title="Findet die neueste collection.nml automatisch"><span class="ico src tr">T</span>Traktor</button>
        </div>
        <div class="side-foot">
          <button class="btn sm imp-files">Dateien importieren</button>
          <button class="btn sm imp-folder">Ordner importieren</button>
        </div>
      </aside>
      <section class="lib-main">
        <div class="lib-toolbar">
          <div class="search"><svg viewBox="0 0 24 24" width="14" height="14"><path d="M10 3a7 7 0 1 0 4.2 12.6l5 5 1.4-1.4-5-5A7 7 0 0 0 10 3zm0 2a5 5 0 1 1 0 10 5 5 0 0 1 0-10z" fill="currentColor"/></svg><input type="search" placeholder="Suchen: Titel, Künstler, Genre, BPM, Key …" spellcheck="false"></div>
          <button class="chip match" title="Hebt Tracks hervor, die harmonisch & vom Tempo zum laufenden Master-Deck passen">♪ Passend</button>
          <span class="lib-status"></span>
          <span class="lib-count"></span>
        </div>
        <div class="lib-table">
          <div class="lib-header"></div>
          <div class="lib-scroll"><div class="lib-spacer"></div><div class="lib-rows"></div></div>
          <div class="lib-empty hidden">
            <div class="empty-icon">♫</div>
            <h3>Deine Bibliothek ist leer</h3>
            <p>Ziehe Musikdateien oder Ordner hierher – oder importiere sie.</p>
            <div><button class="btn imp-files2">Dateien wählen</button> <button class="btn imp-folder2">Ordner wählen</button></div>
            <p class="hint">MP3 · WAV · AIFF · FLAC · M4A/AAC · OGG</p>
            <p>…oder deine bestehende Bibliothek übernehmen: <button class="linkish" data-import="rekordbox">Rekordbox</button> · <button class="linkish" data-import="serato">Serato</button> · <button class="linkish" data-import="traktor">Traktor</button></p>
          </div>
        </div>
      </section>
      <div class="ctx-menu hidden"></div>`;

    const q = (s) => root.querySelector(s);
    this.el = {
      header: q('.lib-header'), scroll: q('.lib-scroll'), spacer: q('.lib-spacer'), rows: q('.lib-rows'),
      search: q('.search input'), count: q('.lib-count'), status: q('.lib-status'), playlists: q('.playlists'),
      empty: q('.lib-empty'), ctx: q('.ctx-menu'), countAll: q('.c-all'), match: q('.match'),
    };
    const grid = COLUMNS.map((c) => (typeof c.w === 'number' ? c.w + 'px' : `minmax(60px, ${c.w})`)).join(' ');
    root.style.setProperty('--lib-grid', grid);
    this.el.header.innerHTML = COLUMNS.map((c) => `<div class="th ${c.num ? 'num' : ''}" data-key="${c.key}">${c.label}<i></i></div>`).join('');
    this.el.header.querySelectorAll('.th').forEach((th) => {
      const col = COLUMNS.find((c) => c.key === th.dataset.key);
      if (col.sort === false) return;
      th.addEventListener('click', () => {
        if (this.sortKey === col.key) this.sortDir *= -1;
        else { this.sortKey = col.key; this.sortDir = col.num ? -1 : 1; }
        this.refresh();
      });
    });

    root.querySelectorAll('[data-import]').forEach((b) => b.addEventListener('click', () => onImportLibrary?.(b.dataset.import)));
    q('.imp-files').onclick = q('.imp-files2').onclick = () => onImportFiles(this.currentPlaylistId());
    q('.imp-folder').onclick = q('.imp-folder2').onclick = () => onImportFolder(this.currentPlaylistId());
    q('.add-pl').onclick = () => this.newPlaylist();
    root.querySelectorAll('.side-item[data-view]').forEach((b) => b.addEventListener('click', () => this.setView(b.dataset.view)));
    this.el.search.addEventListener('input', () => { this.search = this.el.search.value; this.refresh(); });
    this.el.search.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') { this.el.search.value = ''; this.search = ''; this.refresh(); this.el.search.blur(); }
      if (e.key === 'Enter' && this.rows[0]) { this.onLoad(this.rows[0], null); this.el.search.blur(); }
    });
    this.el.match.addEventListener('click', () => { this.matchMode = !this.matchMode; this.el.match.classList.toggle('active', this.matchMode); this.refresh(); });
    this.el.scroll.addEventListener('scroll', () => this.renderRows());
    new ResizeObserver(() => this.renderRows()).observe(this.el.scroll);

    // drop files from Finder anywhere in the library
    const main = q('.lib-main');
    main.addEventListener('dragover', (e) => {
      if ([...e.dataTransfer.types].includes('Files')) { e.preventDefault(); main.classList.add('drop'); }
    });
    main.addEventListener('dragleave', (e) => { if (!main.contains(e.relatedTarget)) main.classList.remove('drop'); });
    main.addEventListener('drop', (e) => {
      main.classList.remove('drop');
      if ([...e.dataTransfer.types].includes('Files')) { e.preventDefault(); onDropFiles(e.dataTransfer, this.currentPlaylistId()); }
    });

    document.addEventListener('pointerdown', (e) => { if (!this.el.ctx.contains(e.target)) this.hideMenu(); });
    window.addEventListener('blur', () => this.hideMenu());

    library.addEventListener('change', () => this.refresh());
    library.addEventListener('playlists', () => this.renderPlaylists());
    library.addEventListener('track', () => this.renderRows(true));
    library.addEventListener('progress', (e) => {
      const { pending, current } = e.detail;
      this.el.status.textContent = pending ? `Analysiere ${pending} Track${pending > 1 ? 's' : ''} …` : '';
      this.el.status.title = current ? current.title : '';
      this.el.status.classList.toggle('busy', !!pending);
    });
    this.renderPlaylists();
    this.refresh();
  }

  uniqueName(base) {
    const names = new Set(this.lib.playlists.map((p) => p.name.toLowerCase()));
    if (!names.has(base.toLowerCase())) return base;
    for (let i = 2; ; i++) if (!names.has(`${base} ${i}`.toLowerCase())) return `${base} ${i}`;
  }

  async newPlaylist(trackIds = []) {
    const name = await askText(trackIds.length ? `Neue Playlist mit ${trackIds.length} Track${trackIds.length === 1 ? '' : 's'}` : 'Neue Playlist', {
      value: this.uniqueName('Neue Playlist'), okLabel: 'Erstellen', placeholder: 'Name der Playlist',
    });
    if (!name) return null;
    const p = this.lib.createPlaylist(name);
    if (trackIds.length) this.lib.addToPlaylist(p.id, trackIds);
    this.setView(p.id);
    this.el.playlists.querySelector(`[data-view="${p.id}"]`)?.scrollIntoView({ block: 'nearest' });
    return p;
  }

  async renamePlaylist(p) {
    const name = await askText('Playlist umbenennen', { value: p.name, okLabel: 'Umbenennen' });
    if (name && name !== p.name) this.lib.renamePlaylist(p.id, name);
  }

  async deletePlaylist(p) {
    const ok = await askConfirm('Playlist löschen?', `„${p.name}“ wird gelöscht. Die Tracks bleiben in der Sammlung.`, { okLabel: 'Löschen', danger: true });
    if (!ok) return;
    this.lib.deletePlaylist(p.id);
    if (this.view === p.id) this.setView('collection');
  }

  currentPlaylistId() { return this.view.startsWith('pl') ? this.view : null; }

  setView(v) {
    this.view = v;
    this.selected.clear();
    this.root.querySelectorAll('.side-item').forEach((b) => b.classList.toggle('active', b.dataset.view === v));
    this.el.scroll.scrollTop = 0;
    this.refresh();
  }

  renderPlaylists() {
    const box = this.el.playlists;
    box.innerHTML = '';
    for (const p of this.lib.playlists) {
      const b = document.createElement('button');
      b.className = 'side-item' + (this.view === p.id ? ' active' : '');
      b.dataset.view = p.id;
      b.innerHTML = `<span class="ico">≡</span><span class="pl-name"></span><span class="count">${p.trackIds.length}</span>`;
      b.querySelector('.pl-name').textContent = p.name;
      b.addEventListener('click', () => this.setView(p.id));
      b.addEventListener('dblclick', () => this.renamePlaylist(p));
      b.addEventListener('dragover', (e) => { if ([...e.dataTransfer.types].includes('application/x-djbox-tracks')) { e.preventDefault(); b.classList.add('drop'); } });
      b.addEventListener('dragleave', () => b.classList.remove('drop'));
      b.addEventListener('drop', (e) => {
        b.classList.remove('drop');
        const ids = JSON.parse(e.dataTransfer.getData('application/x-djbox-tracks') || '[]');
        if (ids.length) { e.preventDefault(); this.lib.addToPlaylist(p.id, ids); }
      });
      b.addEventListener('contextmenu', (e) => {
        e.preventDefault();
        this.showMenu(e, [
          { label: 'Umbenennen …', run: () => this.renamePlaylist(p) },
          { label: 'Playlist löschen', danger: true, run: () => this.deletePlaylist(p) },
        ]);
      });
      box.appendChild(b);
    }
    this.el.countAll.textContent = this.lib.tracks.length || '';
  }

  masterReference() {
    const decks = this.getDecks();
    return decks.find((d) => d.isMaster && d.loaded) || decks.find((d) => d.playing && d.loaded) || decks.find((d) => d.loaded);
  }

  refresh() {
    let list;
    if (this.view === 'collection') list = this.lib.tracks.slice();
    else if (this.view === 'history') list = this.lib.history.map((id) => this.lib.byId.get(id)).filter(Boolean);
    else {
      const p = this.lib.playlists.find((x) => x.id === this.view);
      list = p ? p.trackIds.map((id) => this.lib.byId.get(id)).filter(Boolean) : [];
    }
    const terms = this.search.toLowerCase().split(/\s+/).filter(Boolean);
    if (terms.length) {
      list = list.filter((t) => {
        const hay = `${t.title} ${t.artist} ${t.album} ${t.genre} ${t.camelot} ${t.key} ${t.bpm ? Math.round(t.bpm) : ''} ${t.fileName}`.toLowerCase();
        return terms.every((w) => hay.includes(w));
      });
    }
    this.ref = this.matchMode ? this.masterReference() : null;
    if (this.view !== 'history' || this.sortKey !== 'addedAt') {
      const k = this.sortKey, dir = this.sortDir;
      list.sort((a, b) => {
        let va = a[k], vb = b[k];
        if (k === 'camelot') { va = (parseInt(va, 10) || 99) * 2 + (String(va).endsWith('B') ? 1 : 0); vb = (parseInt(vb, 10) || 99) * 2 + (String(vb).endsWith('B') ? 1 : 0); }
        if (typeof va === 'string' || typeof vb === 'string') return String(va || '').localeCompare(String(vb || ''), 'de', { sensitivity: 'base' }) * dir;
        return ((va || 0) - (vb || 0)) * dir;
      });
    }
    if (this.ref) {
      const refKey = this.ref.analysis?.camelot, refBpm = this.ref.currentBpm();
      const score = (t) => (keysCompatible(refKey, t.camelot) ? 2 : 0) + (t.bpm && Math.abs(bpmDistance(t.bpm, refBpm)) < 0.06 ? 1 : 0);
      list.sort((a, b) => score(b) - score(a));
      this._score = score;
    } else this._score = null;
    this.rows = list;
    this.el.header.querySelectorAll('.th').forEach((th) => {
      th.classList.toggle('sorted', th.dataset.key === this.sortKey);
      th.querySelector('i').textContent = th.dataset.key === this.sortKey ? (this.sortDir > 0 ? '▲' : '▼') : '';
    });
    this.el.count.textContent = `${list.length} Track${list.length === 1 ? '' : 's'}`;
    this.el.empty.classList.toggle('hidden', this.lib.tracks.length > 0);
    this.el.empty.querySelector('h3').textContent = 'Deine Bibliothek ist leer';
    this.el.countAll.textContent = this.lib.tracks.length || '';
    this.el.spacer.style.height = `${list.length * ROW_H}px`;
    this.renderRows(true);
  }

  renderRows(force = false) {
    const sc = this.el.scroll;
    const first = Math.max(0, Math.floor(sc.scrollTop / ROW_H) - 4);
    const count = Math.ceil(sc.clientHeight / ROW_H) + 8;
    const key = `${first}|${count}|${this.rows.length}`;
    if (!force && key === this._rk) return;
    this._rk = key;
    const box = this.el.rows;
    box.style.transform = `translateY(${first * ROW_H}px)`;
    const frag = document.createDocumentFragment();
    const loadedIds = new Set(this.getDecks().filter((d) => d.track).map((d) => d.track.id));
    for (let i = first; i < Math.min(this.rows.length, first + count); i++) {
      const t = this.rows[i];
      const r = document.createElement('div');
      r.className = 'row' + (this.selected.has(t.id) ? ' sel' : '') + (i % 2 ? ' odd' : '') + (loadedIds.has(t.id) ? ' loaded' : '') + (t.plays ? ' played' : '');
      if (this._score) { const s = this._score(t); if (s >= 2) r.classList.add(s === 3 ? 'match-best' : 'match'); }
      r.draggable = true;
      r.dataset.id = t.id;
      const art = t.artwork ? `<div class="art" style="background-image:url('${t.artwork}')"></div>` : '<div class="art none">♪</div>';
      const cam = t.camelot ? `<span class="cam" style="--cam:${camelotColor(t.camelot)}">${t.camelot}</span>` : (t.analyzed ? '' : '<span class="pending">…</span>');
      r.innerHTML = `
        <div class="td">${art}</div>
        <div class="td title"><span class="t"></span><span class="load-btns"><button data-deck="0">A</button><button data-deck="1">B</button></span></div>
        <div class="td artist"></div>
        <div class="td num">${t.bpm ? t.bpm.toFixed(1) : (t.error ? '<span class="err" title="' + escapeAttr(t.error) + '">!</span>' : '<span class="pending">…</span>')}</div>
        <div class="td">${cam}</div>
        <div class="td">${t.energy ? `<span class="nrg" title="Energie ${t.energy}/10"><i style="width:${t.energy * 10}%"></i></span>` : ''}</div>
        <div class="td num">${t.duration ? fmtTime(t.duration) : ''}</div>
        <div class="td genre"></div>
        <div class="td num dim">${t.plays || ''}</div>
        <div class="td num dim">${new Date(t.addedAt).toLocaleDateString('de-DE', { day: '2-digit', month: '2-digit', year: '2-digit' })}</div>`;
      r.querySelector('.title .t').textContent = t.title;
      r.querySelector('.artist').textContent = t.artist;
      r.querySelector('.genre').textContent = t.genre;
      r.title = t.path || t.fileName;
      frag.appendChild(r);
    }
    box.replaceChildren(frag);
    if (!this._rowsBound) this.bindRows();
  }

  bindRows() {
    this._rowsBound = true;
    const box = this.el.rows;
    const rowOf = (e) => e.target.closest('.row');
    box.addEventListener('click', (e) => {
      const r = rowOf(e);
      if (!r) return;
      const btn = e.target.closest('.load-btns button');
      const t = this.lib.byId.get(r.dataset.id);
      if (btn) { this.onLoad(t, +btn.dataset.deck); return; }
      this.select(r.dataset.id, e);
    });
    box.addEventListener('dblclick', (e) => {
      const r = rowOf(e);
      if (r && !e.target.closest('.load-btns')) this.onLoad(this.lib.byId.get(r.dataset.id), null);
    });
    box.addEventListener('dragstart', (e) => {
      const r = rowOf(e);
      if (!r) return;
      if (!this.selected.has(r.dataset.id)) { this.selected = new Set([r.dataset.id]); this.paintSelection(); }
      e.dataTransfer.setData('application/x-djbox-tracks', JSON.stringify([...this.selected]));
      e.dataTransfer.effectAllowed = 'copy';
    });
    box.addEventListener('contextmenu', (e) => {
      const r = rowOf(e);
      if (!r) return;
      e.preventDefault();
      if (!this.selected.has(r.dataset.id)) { this.selected = new Set([r.dataset.id]); this.lastClicked = r.dataset.id; this.paintSelection(); }
      const ids = [...this.selected];
      const t = this.lib.byId.get(r.dataset.id);
      const items = [
        { label: 'In Deck A laden', run: () => this.onLoad(t, 0) },
        { label: 'In Deck B laden', run: () => this.onLoad(t, 1) },
        { sep: true },
        ...this.lib.playlists.filter((p) => p.id !== this.view).map((p) => ({ label: `Zu „${p.name}“ hinzufügen`, run: () => this.lib.addToPlaylist(p.id, ids) })),
        { label: 'Neue Playlist aus Auswahl …', run: () => this.newPlaylist(ids) },
        { label: 'Erneut analysieren', run: () => ids.forEach((id) => { const tr = this.lib.byId.get(id); this.lib.enqueueFresh(tr); }) },
      ];
      if (t.path && this.onReveal) items.push({ label: 'Im Finder zeigen', run: () => this.onReveal(t.path) });
      items.push({ sep: true });
      if (this.currentPlaylistId()) items.push({ label: 'Aus Playlist entfernen', run: () => this.lib.removeFromPlaylist(this.view, ids) });
      items.push({ label: `Aus Sammlung entfernen (${ids.length})`, danger: true, run: async () => {
        if (await askConfirm('Aus Sammlung entfernen?', `${ids.length} Track${ids.length === 1 ? '' : 's'} werden aus DJBOX entfernt. Die Dateien auf der Festplatte bleiben erhalten.`, { okLabel: 'Entfernen', danger: true })) {
          this.lib.removeTracks(ids); this.selected.clear();
        }
      } });
      this.showMenu(e, items);
    });
  }

  select(id, e) {
    if (e.metaKey || e.ctrlKey) {
      this.selected.has(id) ? this.selected.delete(id) : this.selected.add(id);
    } else if (e.shiftKey && this.lastClicked) {
      const a = this.rows.findIndex((t) => t.id === this.lastClicked);
      const b = this.rows.findIndex((t) => t.id === id);
      const [s, t] = a < b ? [a, b] : [b, a];
      for (let i = s; i <= t; i++) this.selected.add(this.rows[i].id);
    } else {
      this.selected = new Set([id]);
    }
    this.lastClicked = id;
    this.paintSelection();
  }

  /** Updates selection highlight without rebuilding rows (keeps double-click working). */
  paintSelection() {
    this.el.rows.querySelectorAll('.row').forEach((r) => r.classList.toggle('sel', this.selected.has(r.dataset.id)));
  }

  moveSelection(dir) {
    if (!this.rows.length) return;
    let i = this.rows.findIndex((t) => t.id === this.lastClicked);
    i = Math.max(0, Math.min(this.rows.length - 1, i + dir));
    const t = this.rows[i];
    this.selected = new Set([t.id]);
    this.lastClicked = t.id;
    const sc = this.el.scroll;
    if (i * ROW_H < sc.scrollTop) sc.scrollTop = i * ROW_H;
    if ((i + 1) * ROW_H > sc.scrollTop + sc.clientHeight) sc.scrollTop = (i + 1) * ROW_H - sc.clientHeight;
    this.renderRows();
    this.paintSelection();
  }

  selectedTrack() {
    return this.lastClicked && this.selected.has(this.lastClicked) ? this.lib.byId.get(this.lastClicked) : null;
  }

  focusSearch() { this.el.search.focus(); this.el.search.select(); }

  showMenu(e, items) {
    const m = this.el.ctx;
    m.innerHTML = '';
    for (const it of items) {
      if (it.sep) { const s = document.createElement('div'); s.className = 'sep'; m.appendChild(s); continue; }
      const b = document.createElement('button');
      b.textContent = it.label;
      if (it.danger) b.className = 'danger';
      b.onclick = () => { this.hideMenu(); it.run(); };
      m.appendChild(b);
    }
    m.classList.remove('hidden');
    const r = m.getBoundingClientRect();
    m.style.left = Math.min(e.clientX, window.innerWidth - r.width - 8) + 'px';
    m.style.top = Math.min(e.clientY, window.innerHeight - r.height - 8) + 'px';
  }
  hideMenu() { this.el.ctx.classList.add('hidden'); }
}

function bpmDistance(a, b) {
  let r = a / b;
  while (r > 1.45) r /= 2;
  while (r < 0.69) r *= 2;
  return r - 1;
}

function escapeAttr(s) { return String(s).replace(/[&"<>]/g, (c) => ({ '&': '&amp;', '"': '&quot;', '<': '&lt;', '>': '&gt;' }[c])); }
