/*
 * Platform layer: Electron (via preload bridge `window.djbox`) or plain browser fallback.
 */

const api = window.djbox || null;
export const isElectron = !!api;
export const isMac = /Mac/.test(navigator.platform) || api?.platform === 'darwin';

export const AUDIO_EXT = ['mp3', 'wav', 'aif', 'aiff', 'flac', 'm4a', 'aac', 'ogg', 'oga', 'opus', 'mp4', 'webm'];
const isAudioName = (n) => AUDIO_EXT.includes(n.split('.').pop().toLowerCase());

export function hashId(str) {
  let h1 = 0x811c9dc5, h2 = 0x1234567;
  for (let i = 0; i < str.length; i++) {
    const c = str.charCodeAt(i);
    h1 = Math.imul(h1 ^ c, 16777619);
    h2 = Math.imul(h2 ^ c, 2246822519);
  }
  return (h1 >>> 0).toString(36) + (h2 >>> 0).toString(36);
}

/** Guess artist/title from a file name like "Artist - Title (Mix).mp3". */
export function metaFromName(name) {
  const base = name.replace(/\.[^.]+$/, '').replace(/_/g, ' ');
  const m = base.match(/^\s*(?:\d{1,3}[.\s-]+)?(.+?)\s+[-–]\s+(.+)$/);
  if (m) return { artist: m[1].trim(), title: m[2].trim() };
  return { artist: '', title: base.trim() };
}

// in-memory store of File objects for the browser fallback
const webFiles = new Map();
const webAnalysis = new Map();

function pickWebFiles({ directory = false } = {}) {
  return new Promise((resolve) => {
    const input = document.createElement('input');
    input.type = 'file';
    input.multiple = true;
    if (directory) input.webkitdirectory = true;
    else input.accept = AUDIO_EXT.map((e) => '.' + e).join(',') + ',audio/*';
    input.onchange = () => resolve([...input.files].filter((f) => isAudioName(f.name)));
    input.click();
  });
}

function webSource(file) {
  const id = hashId(`${file.name}|${file.size}|${file.lastModified}`);
  webFiles.set(id, file);
  return { id, name: file.name, size: file.size };
}

export const platform = {
  isElectron,

  /** Returns sources: { id, path?, name } */
  async pickFiles() {
    if (api) return (await api.openFiles()).map((p) => ({ id: hashId(p), path: p, name: p.split(/[\\/]/).pop() }));
    return (await pickWebFiles()).map(webSource);
  },

  async pickFolder() {
    if (api) return (await api.openFolder()).map((p) => ({ id: hashId(p), path: p, name: p.split(/[\\/]/).pop() }));
    return (await pickWebFiles({ directory: true })).map(webSource);
  },

  async sourcesFromDrop(dt) {
    const files = [...(dt.files || [])];
    if (api) {
      const paths = files.map((f) => api.pathForFile(f)).filter(Boolean);
      const expanded = await api.expandPaths(paths);
      return expanded.map((p) => ({ id: hashId(p), path: p, name: p.split(/[\\/]/).pop() }));
    }
    return files.filter((f) => isAudioName(f.name)).map(webSource);
  },

  async readMeta(src) {
    const fallback = metaFromName(src.name);
    if (api && src.path) {
      try {
        const m = await api.readMeta(src.path);
        return { ...fallback, ...Object.fromEntries(Object.entries(m).filter(([, v]) => v !== undefined && v !== null && v !== '')) };
      } catch {
        return fallback;
      }
    }
    return fallback;
  },

  async readAudio(track) {
    if (api && track.path) {
      const u8 = await api.readAudio(track.path);
      return u8.buffer.slice(u8.byteOffset, u8.byteOffset + u8.byteLength);
    }
    const f = webFiles.get(track.id);
    if (!f) throw new Error('Datei nicht mehr verfügbar – bitte erneut importieren.');
    return f.arrayBuffer();
  },

  hasFile(track) {
    return api ? !!track.path : webFiles.has(track.id);
  },

  async loadLibrary() {
    if (api) return api.loadLibrary();
    try {
      const raw = localStorage.getItem('djbox.settings');
      return { tracks: [], playlists: [], settings: raw ? JSON.parse(raw) : {} };
    } catch {
      return null;
    }
  },

  async saveLibrary(data) {
    if (api) return api.saveLibrary(data);
    try { localStorage.setItem('djbox.settings', JSON.stringify(data.settings || {})); } catch { /* ignore */ }
  },

  async loadAnalysis(id) {
    if (api) return api.loadAnalysis(id);
    return webAnalysis.get(id) || null;
  },

  async saveAnalysis(id, obj) {
    if (api) return api.saveAnalysis(id, obj);
    webAnalysis.set(id, obj);
  },

  // ---------- recording ----------
  async recStart(sampleRate) {
    if (api) return api.recStart(sampleRate);
    this._rec = { sampleRate, chunks: [] };
    return 'browser';
  },
  recChunk(int16) {
    if (api) return api.recChunk(new Uint8Array(int16.buffer));
    this._rec?.chunks.push(int16);
  },
  async recStop() {
    if (api) return api.recStop();
    const { sampleRate, chunks } = this._rec;
    this._rec = null;
    const blob = new Blob([wavHeader(chunks.reduce((a, c) => a + c.byteLength, 0), sampleRate), ...chunks], { type: 'audio/wav' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = `DJBOX-Mix-${new Date().toISOString().slice(0, 16).replace(/[:T]/g, '-')}.wav`;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 10000);
    return a.download;
  },
  revealFile(p) { api?.reveal(p); },
  async importLibrary(kind, opts) {
    if (!api) throw new Error('Bibliotheks-Import ist nur in der Mac-App verfügbar');
    return api.importLibrary(kind, opts);
  },
};

export function wavHeader(dataBytes, sampleRate, channels = 2, bits = 16) {
  const b = new ArrayBuffer(44);
  const v = new DataView(b);
  const w = (o, s) => { for (let i = 0; i < s.length; i++) v.setUint8(o + i, s.charCodeAt(i)); };
  w(0, 'RIFF'); v.setUint32(4, 36 + dataBytes, true); w(8, 'WAVE');
  w(12, 'fmt '); v.setUint32(16, 16, true); v.setUint16(20, 1, true); v.setUint16(22, channels, true);
  v.setUint32(24, sampleRate, true); v.setUint32(28, sampleRate * channels * bits / 8, true);
  v.setUint16(32, channels * bits / 8, true); v.setUint16(34, bits, true);
  w(36, 'data'); v.setUint32(40, dataBytes, true);
  return b;
}
