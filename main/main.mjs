import { app, BrowserWindow, ipcMain, dialog, protocol, net, shell, Menu, nativeImage, session } from 'electron';
import path from 'node:path';
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { LinkPeer, nowMicros } from './link.mjs';
import { performance } from 'node:perf_hooks';
import { importRekordbox, importTraktor, importSerato, findTraktorCollection, findSeratoRoots } from './importers.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const RENDERER = path.join(__dirname, '..', 'renderer');
const AUDIO_EXT = new Set(['.mp3', '.wav', '.aif', '.aiff', '.flac', '.m4a', '.aac', '.ogg', '.oga', '.opus', '.mp4', '.webm']);

protocol.registerSchemesAsPrivileged([
  { scheme: 'app', privileges: { standard: true, secure: true, supportFetchAPI: true, stream: true } },
]);

app.commandLine.appendSwitch('disable-renderer-backgrounding');
app.setName('DJBOX');
if (process.env.DJBOX_USER_DATA) app.setPath('userData', process.env.DJBOX_USER_DATA);

const dataDir = () => app.getPath('userData');
const libFile = () => path.join(dataDir(), 'library.json');
const analysisDir = () => path.join(dataDir(), 'analysis');
const recDir = () => process.env.DJBOX_REC_DIR || path.join(app.getPath('music'), 'DJBOX Recordings');

let win = null;
let link = null;
let linkTimer = null;

function createWindow() {
  win = new BrowserWindow({
    width: 1480,
    height: 920,
    minWidth: 1120,
    minHeight: 700,
    backgroundColor: '#0a0c11',
    title: 'DJBOX',
    titleBarStyle: process.platform === 'darwin' ? 'hiddenInset' : 'default',
    trafficLightPosition: { x: 14, y: 13 },
    show: false,
    webPreferences: {
      preload: path.join(__dirname, 'preload.cjs'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      backgroundThrottling: false,
      autoplayPolicy: 'no-user-gesture-required',
    },
  });
  win.once('ready-to-show', () => win.show());
  win.loadURL('app://djbox/index.html');
  win.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https?:/.test(url)) shell.openExternal(url);
    return { action: 'deny' };
  });
  win.webContents.on('will-navigate', (e, url) => { if (!url.startsWith('app://')) e.preventDefault(); });
}

function buildMenu() {
  const isMac = process.platform === 'darwin';
  const template = [
    ...(isMac ? [{ role: 'appMenu' }] : []),
    {
      label: 'Ablage',
      submenu: [
        { label: 'Dateien importieren …', accelerator: 'CmdOrCtrl+O', click: () => win?.webContents.executeJavaScript("document.querySelector('.imp-files').click()") },
        { label: 'Ordner importieren …', accelerator: 'CmdOrCtrl+Shift+O', click: () => win?.webContents.executeJavaScript("document.querySelector('.imp-folder').click()") },
        { type: 'separator' },
        { label: 'Aus Rekordbox übernehmen (XML) …', click: () => win?.webContents.executeJavaScript("window.__djbox.importLibrary('rekordbox')") },
        { label: 'Aus Serato übernehmen', click: () => win?.webContents.executeJavaScript("window.__djbox.importLibrary('serato')") },
        { label: 'Aus Traktor übernehmen', click: () => win?.webContents.executeJavaScript("window.__djbox.importLibrary('traktor')") },
        { type: 'separator' },
        { label: 'Aufnahmen-Ordner öffnen', click: async () => { await fsp.mkdir(recDir(), { recursive: true }); shell.openPath(recDir()); } },
        { type: 'separator' },
        isMac ? { role: 'close' } : { role: 'quit' },
      ],
    },
    { role: 'editMenu' },
    {
      label: 'Darstellung',
      submenu: [
        { role: 'togglefullscreen' },
        { role: 'resetZoom' },
        { role: 'zoomIn' },
        { role: 'zoomOut' },
        { type: 'separator' },
        { role: 'reload' },
        { role: 'toggleDevTools' },
      ],
    },
    { role: 'windowMenu' },
  ];
  Menu.setApplicationMenu(Menu.buildFromTemplate(template));
}

async function walk(p, out, depth = 0) {
  let st;
  try { st = await fsp.stat(p); } catch { return; }
  if (st.isDirectory()) {
    if (depth > 12) return;
    let entries = [];
    try { entries = await fsp.readdir(p); } catch { return; }
    entries.sort((a, b) => a.localeCompare(b));
    for (const e of entries) {
      if (e.startsWith('.')) continue;
      await walk(path.join(p, e), out, depth + 1);
    }
  } else if (AUDIO_EXT.has(path.extname(p).toLowerCase())) {
    out.push(p);
  }
}

function isAudioPath(p) {
  return typeof p === 'string' && path.isAbsolute(p) && AUDIO_EXT.has(path.extname(p).toLowerCase());
}

let mm = null;
async function readMeta(p) {
  if (!mm) mm = await import('music-metadata');
  const meta = await mm.parseFile(p, { duration: true, skipCovers: false });
  const c = meta.common;
  let artwork = null;
  const pic = c.picture?.[0];
  if (pic?.data) {
    try {
      const img = nativeImage.createFromBuffer(Buffer.from(pic.data));
      if (!img.isEmpty()) artwork = 'data:image/jpeg;base64,' + img.resize({ width: 96, height: 96, quality: 'good' }).toJPEG(80).toString('base64');
    } catch { /* ignore broken artwork */ }
  }
  return {
    title: c.title,
    artist: c.artist || c.albumartist,
    album: c.album,
    genre: c.genre?.[0],
    year: c.year,
    bpm: c.bpm,
    duration: meta.format.duration,
    artwork,
  };
}

// ---------- recording ----------
let rec = null;
function wavHeader(dataBytes, sampleRate, channels = 2, bits = 16) {
  const b = Buffer.alloc(44);
  b.write('RIFF', 0); b.writeUInt32LE(36 + dataBytes, 4); b.write('WAVE', 8);
  b.write('fmt ', 12); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(channels, 22);
  b.writeUInt32LE(sampleRate, 24); b.writeUInt32LE(sampleRate * channels * bits / 8, 28);
  b.writeUInt16LE(channels * bits / 8, 32); b.writeUInt16LE(bits, 34);
  b.write('data', 36); b.writeUInt32LE(dataBytes, 40);
  return b;
}

function registerIpc() {
  ipcMain.handle('open-files', async () => {
    const r = await dialog.showOpenDialog(win, {
      title: 'Musikdateien importieren',
      properties: ['openFile', 'multiSelections'],
      filters: [{ name: 'Audio', extensions: [...AUDIO_EXT].map((e) => e.slice(1)) }],
    });
    return r.canceled ? [] : r.filePaths;
  });
  ipcMain.handle('open-folder', async () => {
    const r = await dialog.showOpenDialog(win, { title: 'Musikordner importieren', properties: ['openDirectory', 'multiSelections'] });
    if (r.canceled) return [];
    const out = [];
    for (const p of r.filePaths) await walk(p, out);
    return out;
  });
  ipcMain.handle('expand-paths', async (_e, paths) => {
    const out = [];
    for (const p of paths || []) if (typeof p === 'string' && path.isAbsolute(p)) await walk(p, out);
    return out;
  });
  ipcMain.handle('read-audio', async (_e, p) => {
    if (!isAudioPath(p)) throw new Error('Kein Audioformat');
    return fsp.readFile(p);
  });
  ipcMain.handle('read-meta', async (_e, p) => {
    if (!isAudioPath(p)) return {};
    try { return await readMeta(p); } catch { return {}; }
  });
  ipcMain.handle('load-library', async () => {
    try { return JSON.parse(await fsp.readFile(libFile(), 'utf8')); } catch { return null; }
  });
  ipcMain.handle('save-library', async (_e, data) => {
    await fsp.mkdir(dataDir(), { recursive: true });
    const tmp = libFile() + '.tmp';
    await fsp.writeFile(tmp, JSON.stringify(data));
    await fsp.rename(tmp, libFile());
    return true;
  });
  const analysisPath = (id) => {
    if (!/^[a-z0-9]+$/i.test(id)) throw new Error('bad id');
    return path.join(analysisDir(), id + '.json');
  };
  ipcMain.handle('load-analysis', async (_e, id) => {
    try { return JSON.parse(await fsp.readFile(analysisPath(id), 'utf8')); } catch { return null; }
  });
  ipcMain.handle('save-analysis', async (_e, id, obj) => {
    const p = analysisPath(id);
    if (obj == null) { await fsp.rm(p, { force: true }); return true; }
    await fsp.mkdir(analysisDir(), { recursive: true });
    await fsp.writeFile(p, JSON.stringify(obj));
    return true;
  });
  ipcMain.handle('rec-start', async (_e, sampleRate) => {
    await fsp.mkdir(recDir(), { recursive: true });
    const stamp = new Date().toISOString().slice(0, 19).replace(/[:T]/g, '-');
    const file = path.join(recDir(), `DJBOX-Mix-${stamp}.wav`);
    const fd = fs.openSync(file, 'w');
    fs.writeSync(fd, wavHeader(0, sampleRate));
    rec = { file, fd, bytes: 0, sampleRate };
    return file;
  });
  ipcMain.on('rec-chunk', (_e, u8) => {
    if (!rec) return;
    const b = Buffer.from(u8.buffer, u8.byteOffset, u8.byteLength);
    fs.writeSync(rec.fd, b);
    rec.bytes += b.length;
  });
  ipcMain.handle('rec-stop', async () => {
    if (!rec) return null;
    const { fd, file, bytes, sampleRate } = rec;
    rec = null;
    fs.writeSync(fd, wavHeader(bytes, sampleRate), 0, 44, 0);
    fs.closeSync(fd);
    return file;
  });
  ipcMain.handle('import-library', async (_e, kind, opts = {}) => {
    let file = opts.path || null;
    if (kind === 'rekordbox') {
      if (!file) {
        const r = await dialog.showOpenDialog(win, {
          title: 'Rekordbox-Bibliothek (XML) wählen',
          message: 'In Rekordbox: Datei › Bibliothek exportieren › „Sammlung im xml-Format exportieren“',
          properties: ['openFile'], filters: [{ name: 'Rekordbox XML', extensions: ['xml'] }],
        });
        if (r.canceled) return null;
        file = r.filePaths[0];
      }
      return { ...(await importRekordbox(file)), file };
    }
    if (kind === 'traktor') {
      file = file || (await findTraktorCollection());
      if (!file) {
        const r = await dialog.showOpenDialog(win, { title: 'Traktor collection.nml wählen', properties: ['openFile'], filters: [{ name: 'Traktor Collection', extensions: ['nml'] }] });
        if (r.canceled) return null;
        file = r.filePaths[0];
      }
      return { ...(await importTraktor(file)), file };
    }
    if (kind === 'serato') {
      let roots;
      if (file) roots = [{ dir: file, root: opts.root || (file.match(/^(\/Volumes\/[^/]+)\/_Serato_/) || [null, '/'])[1] }];
      else roots = await findSeratoRoots();
      if (!roots.length) {
        const r = await dialog.showOpenDialog(win, { title: 'Serato-Ordner (_Serato_) wählen', properties: ['openDirectory'] });
        if (r.canceled) return null;
        const d = r.filePaths[0];
        roots = [{ dir: d, root: (d.match(/^(\/Volumes\/[^/]+)\/_Serato_/) || [null, '/'])[1] }];
      }
      return { ...(await importSerato(roots, { readCues: opts.readCues !== false })), file: roots.map((r) => r.dir).join(', ') };
    }
    throw new Error('Unbekannte Quelle');
  });
  // ---------- Ableton Link ----------
  ipcMain.handle('link-enable', async (_e, on, bpm) => {
    if (on && !link) {
      link = new LinkPeer({ bpm: bpm || 120 });
      await link.start();
      linkTimer = setInterval(() => { if (link && win && !win.isDestroyed()) win.webContents.send('link-state', link.state()); }, 33);
    } else if (!on && link) {
      clearInterval(linkTimer);
      link.stop();
      link = null;
    }
    return link ? link.state() : { enabled: false };
  });
  ipcMain.on('link-tempo', (_e, bpm) => { if (link && bpm > 0) link.setTempo(bpm); });
  ipcMain.on('link-force-beat', (_e, beat, epochMs) => {
    if (!link) return;
    const host = nowMicros() + (epochMs - (performance.timeOrigin + performance.now())) * 1000;
    link.forceBeatAt(beat, host);
  });
  ipcMain.on('reveal', (_e, p) => { if (typeof p === 'string' && path.isAbsolute(p)) shell.showItemInFolder(p); });
}

app.whenReady().then(() => {
  protocol.handle('app', (req) => {
    const url = new URL(req.url);
    const rel = decodeURIComponent(url.pathname).replace(/^\/+/, '');
    const full = path.normalize(path.join(RENDERER, rel));
    if (!full.startsWith(RENDERER)) return new Response('forbidden', { status: 403 });
    return net.fetch(pathToFileURL(full).toString());
  });

  // allow MIDI + audio-output device enumeration with labels
  session.defaultSession.setPermissionCheckHandler((_wc, permission) => ['midi', 'media', 'speaker-selection', 'audioCapture'].includes(permission));
  session.defaultSession.setPermissionRequestHandler((_wc, permission, cb) => cb(['midi', 'speaker-selection'].includes(permission)));

  if (process.platform === 'darwin' && !app.isPackaged) {
    try { app.dock.setIcon(path.join(__dirname, '..', 'build', 'icon.png')); } catch { /* ignore */ }
  }
  registerIpc();
  buildMenu();
  createWindow();
  app.on('activate', () => { if (BrowserWindow.getAllWindows().length === 0) createWindow(); });
});

app.on('window-all-closed', () => {
  if (link) { clearInterval(linkTimer); link.stop(); link = null; }
  if (rec) {
    try { fs.writeSync(rec.fd, wavHeader(rec.bytes, rec.sampleRate), 0, 44, 0); fs.closeSync(rec.fd); } catch { /* ignore */ }
    rec = null;
  }
  app.quit();
});
