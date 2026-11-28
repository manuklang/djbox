/*
 * Library importers: Rekordbox (XML export), Traktor (collection.nml), Serato
 * (database V2 + crates + cue points stored in the files).
 * All importers return the same normalised structure:
 *   { source, tracks: [{ path, exists, title, artist, album, genre, bpm, key, camelot,
 *                        duration, rating (0-5), plays, addedAt, grid:{bpm, firstBeat}|null,
 *                        cues: [{ num (-1 = memory), t, name, color, loopEnd? }] }],
 *     playlists: [{ path: [folder…, name], trackPaths: [] }] }
 */
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';

// ---------- small, fast XML tokenizer (enough for DJ library exports) ----------
const ENT = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'" };
export function unescapeXml(s) {
  if (s.indexOf('&') < 0) return s;
  return s.replace(/&(#x[0-9a-f]+|#\d+|\w+);/gi, (m, e) => {
    if (e[0] === '#') return String.fromCodePoint(e[1] === 'x' || e[1] === 'X' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10));
    return ENT[e] ?? m;
  });
}
function attrs(src) {
  const o = {};
  const re = /([\w:.-]+)\s*=\s*"([^"]*)"|([\w:.-]+)\s*=\s*'([^']*)'/g;
  let m;
  while ((m = re.exec(src))) o[m[1] || m[3]] = unescapeXml(m[2] ?? m[4]);
  return o;
}
/** Calls onOpen(name, attrs, selfClosing) / onClose(name) for every element. */
export function walkXml(xml, onOpen, onClose) {
  const re = /<(\/?)([A-Za-z_][\w:.-]*)((?:[^>"']|"[^"]*"|'[^']*')*?)(\/?)>/g;
  let m;
  while ((m = re.exec(xml))) {
    if (m[1]) onClose(m[2]);
    else {
      onOpen(m[2], attrs(m[3]), !!m[4]);
      if (m[4]) onClose(m[2]);
    }
  }
}

// ---------- keys ----------
const NAMES = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];
const PC = { C: 0, 'C#': 1, DB: 1, D: 2, 'D#': 3, EB: 3, E: 4, F: 5, 'F#': 6, GB: 6, G: 7, 'G#': 8, AB: 8, A: 9, 'A#': 10, BB: 10, B: 11 };
const camelotFor = (pc, minor) => `${(((((minor ? (pc + 3) % 12 : pc) * 7) % 12) + 7) % 12) + 1}${minor ? 'A' : 'B'}`;
function fromCamelot(num, minor) {
  for (let pc = 0; pc < 12; pc++) if (camelotFor(pc, minor) === `${num}${minor ? 'A' : 'B'}`) return { key: NAMES[pc] + (minor ? 'm' : ''), camelot: `${num}${minor ? 'A' : 'B'}` };
  return null;
}
/** Parses "Am", "F#m", "Dbmaj", "8A", "08B", Open Key "1m"/"6d". */
export function parseKey(s) {
  if (!s) return null;
  const t = String(s).trim().replace('♯', '#').replace('♭', 'b');
  let m = t.match(/^0?(\d{1,2})\s*([AB])$/i);
  if (m && +m[1] >= 1 && +m[1] <= 12) return fromCamelot(+m[1], m[2].toUpperCase() === 'A');
  m = t.match(/^(\d{1,2})\s*([dm])$/i);
  if (m && +m[1] >= 1 && +m[1] <= 12) return fromCamelot(((+m[1] + 6) % 12) + 1, m[2].toLowerCase() === 'm');
  m = t.match(/^([A-G])([#b]?)\s*(m|min|minor|maj|major)?$/i);
  if (m) {
    const pc = PC[(m[1].toUpperCase() + (m[2] === '#' ? '#' : m[2] ? 'B' : ''))];
    if (pc === undefined) return null;
    const minor = !!m[3] && /^m(in|inor)?$/i.test(m[3]);
    return { key: NAMES[pc] + (minor ? 'm' : ''), camelot: camelotFor(pc, minor) };
  }
  return null;
}
// Traktor MUSICAL_KEY VALUE 0..23
export function traktorKey(v) {
  const n = +v;
  if (!(n >= 0 && n < 24)) return null;
  const pc = n % 12, minor = n >= 12;
  return { key: NAMES[pc] + (minor ? 'm' : ''), camelot: camelotFor(pc, minor) };
}

const HOT_COLORS = ['#ff3b5c', '#ff9f1a', '#ffd60a', '#3ddc84', '#2ec5ff', '#5b6cff', '#c45bff', '#ff5bd1'];
const hex2 = (n) => Math.max(0, Math.min(255, n | 0)).toString(16).padStart(2, '0');
const rgb = (r, g, b) => `#${hex2(r)}${hex2(g)}${hex2(b)}`;
const stars = (v) => Math.round((+v || 0) / 51);
const exists = (p) => { try { return fs.statSync(p).isFile(); } catch { return false; } };

// ---------- Rekordbox XML ----------
export async function importRekordbox(file) {
  const xml = await fsp.readFile(file, 'utf8');
  if (!/<DJ_PLAYLISTS/i.test(xml)) throw new Error('Keine Rekordbox-XML-Datei (DJ_PLAYLISTS fehlt)');
  const tracks = [];
  const byId = new Map();
  const playlists = [];
  let cur = null, inCollection = false, inPlaylists = false;
  const folders = [];
  let pl = null;
  walkXml(xml, (name, a) => {
    if (name === 'COLLECTION') inCollection = true;
    else if (name === 'PLAYLISTS') inPlaylists = true;
    else if (inCollection && name === 'TRACK') {
      let p = a.Location || '';
      if (!/^file:/i.test(p)) { cur = null; return; }
      p = decodeURIComponent(p.replace(/^file:\/\/localhost/i, '').replace(/^file:\/\//i, ''));
      if (/^\/[A-Za-z]:\//.test(p)) p = p.slice(1); // Windows path
      const k = parseKey(a.Tonality);
      cur = {
        path: p, title: a.Name || '', artist: a.Artist || '', album: a.Album || '', genre: a.Genre || '',
        bpm: parseFloat(a.AverageBpm) || 0, key: k?.key || '', camelot: k?.camelot || '',
        duration: parseFloat(a.TotalTime) || 0, rating: stars(a.Rating), plays: parseInt(a.PlayCount, 10) || 0,
        addedAt: a.DateAdded ? Date.parse(a.DateAdded) || 0 : 0, grid: null, cues: [],
      };
      tracks.push(cur);
      if (a.TrackID) byId.set(a.TrackID, cur);
    } else if (inCollection && cur && name === 'TEMPO' && !cur.grid) {
      const bpm = parseFloat(a.Bpm), start = parseFloat(a.Inizio);
      if (bpm > 0 && isFinite(start)) {
        const beat = Math.max(1, parseInt(a.Battito, 10) || 1);
        cur.grid = { bpm, firstBeat: start - (beat - 1) * (60 / bpm) };
      }
    } else if (inCollection && cur && name === 'POSITION_MARK') {
      const num = parseInt(a.Num, 10);
      const c = { num: isFinite(num) ? num : -1, t: parseFloat(a.Start) || 0, name: a.Name || '' };
      if (a.Red !== undefined) c.color = rgb(+a.Red, +a.Green, +a.Blue);
      if (a.Type === '4' && a.End) c.loopEnd = parseFloat(a.End);
      cur.cues.push(c);
    } else if (inPlaylists && name === 'NODE') {
      if (a.Type === '0') { if (a.Name !== 'ROOT') folders.push(a.Name); else folders.push(null); }
      else if (a.Type === '1') { pl = { path: [...folders.filter(Boolean), a.Name], trackPaths: [], keyType: a.KeyType }; playlists.push(pl); }
    } else if (inPlaylists && pl && name === 'TRACK') {
      const t = pl.keyType === '1' ? tracks.find((x) => x.path === decodeURIComponent(String(a.Key).replace(/^file:\/\/localhost/i, ''))) : byId.get(a.Key);
      if (t) pl.trackPaths.push(t.path);
    }
  }, (name) => {
    if (name === 'COLLECTION') inCollection = false;
    else if (name === 'PLAYLISTS') inPlaylists = false;
    else if (name === 'TRACK' && inCollection) cur = null;
    else if (name === 'NODE' && inPlaylists) { if (pl) pl = null; else folders.pop(); }
  });
  for (const t of tracks) t.exists = exists(t.path);
  return { source: 'rekordbox', tracks, playlists: playlists.map(({ keyType, ...p }) => p) };
}

// ---------- Traktor NML ----------
function traktorPath(volume, dir, file) {
  const p = (dir || '').replace(/\/:/g, '/') + (file || '');
  if (/^[A-Za-z]:$/.test(volume || '')) return `${volume}${p}`; // Windows drive
  if (exists(p)) return p;
  const alt = path.join('/Volumes', volume || '', p);
  return exists(alt) ? alt : p;
}
function traktorKeyPath(key) {
  const i = key.indexOf('/:');
  if (i < 0) return key;
  const vol = key.slice(0, i), rest = key.slice(i);
  const parts = rest.split('/:');
  const file = parts.pop();
  return traktorPath(vol, parts.join('/:') + '/:', file);
}
export async function findTraktorCollection() {
  const base = path.join(os.homedir(), 'Documents', 'Native Instruments');
  let best = null;
  try {
    for (const d of await fsp.readdir(base)) {
      if (!/^Traktor/i.test(d)) continue;
      const f = path.join(base, d, 'collection.nml');
      try { const st = await fsp.stat(f); if (!best || st.mtimeMs > best.m) best = { f, m: st.mtimeMs }; } catch { /* none */ }
    }
  } catch { /* no NI folder */ }
  return best?.f || null;
}
export async function importTraktor(file) {
  const xml = await fsp.readFile(file, 'utf8');
  if (!/<NML/i.test(xml)) throw new Error('Keine Traktor-Collection (NML) erkannt');
  const tracks = [];
  const byKey = new Map();
  const playlists = [];
  let cur = null, inCollection = false, inPlaylists = false;
  const folders = [];
  let pl = null;
  walkXml(xml, (name, a) => {
    if (name === 'COLLECTION') inCollection = true;
    else if (name === 'PLAYLISTS') inPlaylists = true;
    else if (inCollection && name === 'ENTRY') {
      cur = { path: '', title: a.TITLE || '', artist: a.ARTIST || '', album: '', genre: '', bpm: 0, key: '', camelot: '', duration: 0, rating: 0, plays: 0, addedAt: 0, grid: null, cues: [] };
      tracks.push(cur);
    } else if (cur && name === 'LOCATION') {
      cur.path = traktorPath(a.VOLUME, a.DIR, a.FILE);
      byKey.set(`${a.VOLUME}${a.DIR}${a.FILE}`, cur);
    } else if (cur && name === 'ALBUM') cur.album = a.TITLE || '';
    else if (cur && name === 'INFO') {
      cur.genre = a.GENRE || '';
      cur.plays = parseInt(a.PLAYCOUNT, 10) || 0;
      cur.rating = stars(a.RANKING);
      cur.duration = parseFloat(a.PLAYTIME_FLOAT || a.PLAYTIME) || 0;
      if (a.IMPORT_DATE) cur.addedAt = Date.parse(a.IMPORT_DATE.replace(/\//g, '-')) || 0;
      if (!cur.camelot && a.KEY) { const k = parseKey(a.KEY); if (k) Object.assign(cur, k); }
    } else if (cur && name === 'TEMPO') cur.bpm = parseFloat(a.BPM) || 0;
    else if (cur && name === 'MUSICAL_KEY') { const k = traktorKey(a.VALUE); if (k) Object.assign(cur, k); }
    else if (cur && name === 'CUE_V2') {
      const t = (parseFloat(a.START) || 0) / 1000;
      const type = a.TYPE;
      if (type === '4') { if (!cur.grid) cur.grid = { bpm: 0, firstBeat: t }; return; }
      const num = parseInt(a.HOTCUE, 10);
      const c = { num: num >= 0 && num < 8 ? num : -1, t, name: a.NAME && a.NAME !== 'n.n.' ? a.NAME : '' };
      if (type === '5' && parseFloat(a.LEN) > 0) c.loopEnd = t + parseFloat(a.LEN) / 1000;
      cur.cues.push(c);
    } else if (inPlaylists && name === 'NODE') {
      if (a.TYPE === 'FOLDER') folders.push(a.NAME === '$ROOT' ? null : a.NAME);
      else if (a.TYPE === 'PLAYLIST') { pl = { path: [...folders.filter(Boolean), a.NAME], trackPaths: [] }; playlists.push(pl); }
    } else if (inPlaylists && pl && name === 'PRIMARYKEY' && a.TYPE === 'TRACK') {
      const t = byKey.get(a.KEY);
      pl.trackPaths.push(t ? t.path : traktorKeyPath(a.KEY));
    }
  }, (name) => {
    if (name === 'COLLECTION') inCollection = false;
    else if (name === 'PLAYLISTS') inPlaylists = false;
    else if (name === 'ENTRY' && inCollection) cur = null;
    else if (name === 'NODE' && inPlaylists) { if (pl) pl = null; else folders.pop(); }
  });
  for (const t of tracks) {
    if (t.grid) t.grid.bpm = t.bpm;
    if (t.grid && !(t.grid.bpm > 0)) t.grid = null;
    t.exists = exists(t.path);
  }
  return { source: 'traktor', tracks: tracks.filter((t) => t.path), playlists: playlists.filter((p) => !p.path[p.path.length - 1]?.startsWith('_')) };
}

// ---------- Serato ----------
function utf16be(buf, s, e) {
  const b = Buffer.from(buf.subarray(s, e));
  b.swap16();
  return b.toString('utf16le').replace(/\0+$/, '');
}
function tlv(buf, s, e, cb) {
  let o = s;
  while (o + 8 <= e) {
    const tag = buf.toString('latin1', o, o + 4);
    const len = buf.readUInt32BE(o + 4);
    const end = Math.min(e, o + 8 + len);
    cb(tag, o + 8, end);
    o = o + 8 + len;
  }
}
export function parseSeratoDatabase(buf, root) {
  const tracks = [];
  tlv(buf, 0, buf.length, (tag, s, e) => {
    if (tag !== 'otrk') return;
    const t = { path: '', title: '', artist: '', album: '', genre: '', bpm: 0, key: '', camelot: '', duration: 0, rating: 0, plays: 0, addedAt: 0, grid: null, cues: [] };
    tlv(buf, s, e, (f, fs2, fe) => {
      if (f === 'pfil') t.path = path.join(root, utf16be(buf, fs2, fe));
      else if (f === 'tsng') t.title = utf16be(buf, fs2, fe);
      else if (f === 'tart') t.artist = utf16be(buf, fs2, fe);
      else if (f === 'talb') t.album = utf16be(buf, fs2, fe);
      else if (f === 'tgen') t.genre = utf16be(buf, fs2, fe);
      else if (f === 'tbpm') t.bpm = parseFloat(utf16be(buf, fs2, fe)) || 0;
      else if (f === 'tkey') { const k = parseKey(utf16be(buf, fs2, fe)); if (k) Object.assign(t, k); }
      else if (f === 'tlen') {
        const m = utf16be(buf, fs2, fe).match(/(\d+):(\d+(?:\.\d+)?)/);
        if (m) t.duration = +m[1] * 60 + +m[2];
      } else if (f === 'uadd' && fe - fs2 >= 4) t.addedAt = buf.readUInt32BE(fs2) * 1000;
    });
    if (t.path) tracks.push(t);
  });
  return tracks;
}
export function parseSeratoCrate(buf, root) {
  const out = [];
  tlv(buf, 0, buf.length, (tag, s, e) => {
    if (tag !== 'otrk') return;
    tlv(buf, s, e, (f, fs2, fe) => { if (f === 'ptrk') out.push(path.join(root, utf16be(buf, fs2, fe))); });
  });
  return out;
}

/** Decodes the "Serato Markers2" payload (cue points with colours and names). */
export function decodeSeratoMarkers2(data) {
  let bytes = Buffer.from(data);
  if (bytes[0] === 0x01 && bytes[1] === 0x01) bytes = bytes.subarray(2);
  let b64 = bytes.toString('latin1').replace(/[^A-Za-z0-9+/]/g, '');
  while (b64.length % 4) b64 += b64.length % 4 === 1 ? 'A' : '=';
  const raw = Buffer.from(b64, 'base64');
  const cues = [];
  let o = raw[0] === 0x01 && raw[1] === 0x01 ? 2 : 0;
  while (o < raw.length) {
    const z = raw.indexOf(0, o);
    if (z < 0 || z === o) break;
    const type = raw.toString('latin1', o, z);
    if (z + 5 > raw.length) break;
    const len = raw.readUInt32BE(z + 1);
    const d = z + 5;
    if (type === 'CUE' && len >= 13) {
      const idx = raw[d + 1];
      const t = raw.readUInt32BE(d + 2) / 1000;
      const color = rgb(raw[d + 7], raw[d + 8], raw[d + 9]);
      const nz = raw.indexOf(0, d + 12);
      const name = raw.toString('utf8', d + 12, nz > 0 && nz < d + len ? nz : d + len);
      cues.push({ num: idx < 8 ? idx : -1, t, name, color });
    } else if (type === 'LOOP' && len >= 20) {
      const idx = raw[d + 1];
      const t = raw.readUInt32BE(d + 2) / 1000;
      const end = raw.readUInt32BE(d + 6) / 1000;
      cues.push({ num: -1, t, loopEnd: end, name: `Loop ${idx + 1}` });
    }
    o = d + len;
  }
  return cues;
}

async function seratoCues(file) {
  try {
    const mm = await import('music-metadata');
    const meta = await mm.parseFile(file, { skipCovers: true, duration: false });
    for (const [, tags] of Object.entries(meta.native || {})) {
      for (const tag of tags) {
        const id = String(tag.id);
        const v = tag.value;
        if (id === 'GEOB' && v && /Serato Markers2/i.test(v.description || '')) return decodeSeratoMarkers2(v.data);
        if (/SERATO_MARKERS_V2|markersv2/i.test(id)) return decodeSeratoMarkers2(typeof v === 'string' ? Buffer.from(v, 'latin1') : Buffer.from(v?.data || v || []));
      }
    }
  } catch { /* unreadable tags */ }
  return [];
}

export async function findSeratoRoots() {
  const roots = [];
  const home = path.join(os.homedir(), 'Music', '_Serato_');
  if (exists(path.join(home, 'database V2'))) roots.push({ dir: home, root: '/' });
  try {
    for (const v of await fsp.readdir('/Volumes')) {
      const d = path.join('/Volumes', v, '_Serato_');
      if (exists(path.join(d, 'database V2'))) roots.push({ dir: d, root: path.join('/Volumes', v) });
    }
  } catch { /* no /Volumes */ }
  return roots;
}

/** @param roots [{dir: "…/_Serato_", root: "/" | "/Volumes/X"}] */
export async function importSerato(roots, { readCues = true, onProgress } = {}) {
  const tracks = [];
  const playlists = [];
  const seen = new Set();
  for (const { dir, root } of roots) {
    const db = await fsp.readFile(path.join(dir, 'database V2'));
    for (const t of parseSeratoDatabase(db, root)) if (!seen.has(t.path)) { seen.add(t.path); tracks.push(t); }
    const crates = path.join(dir, 'Subcrates');
    let files = [];
    try { files = (await fsp.readdir(crates)).filter((f) => f.endsWith('.crate')); } catch { /* none */ }
    for (const f of files) {
      const parts = f.replace(/\.crate$/, '').split('%%');
      playlists.push({ path: parts, trackPaths: parseSeratoCrate(await fsp.readFile(path.join(crates, f)), root) });
    }
  }
  let i = 0;
  for (const t of tracks) {
    t.exists = exists(t.path);
    if (readCues && t.exists) t.cues = await seratoCues(t.path);
    if (onProgress && ++i % 50 === 0) onProgress(i, tracks.length);
  }
  return { source: 'serato', tracks, playlists };
}

export { HOT_COLORS };
