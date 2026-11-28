const { contextBridge, ipcRenderer, webUtils } = require('electron');

contextBridge.exposeInMainWorld('djbox', {
  platform: process.platform,
  openFiles: () => ipcRenderer.invoke('open-files'),
  openFolder: () => ipcRenderer.invoke('open-folder'),
  expandPaths: (paths) => ipcRenderer.invoke('expand-paths', paths),
  pathForFile: (file) => {
    try { return webUtils.getPathForFile(file); } catch { return null; }
  },
  readAudio: (p) => ipcRenderer.invoke('read-audio', p),
  readMeta: (p) => ipcRenderer.invoke('read-meta', p),
  loadLibrary: () => ipcRenderer.invoke('load-library'),
  saveLibrary: (data) => ipcRenderer.invoke('save-library', data),
  loadAnalysis: (id) => ipcRenderer.invoke('load-analysis', id),
  saveAnalysis: (id, obj) => ipcRenderer.invoke('save-analysis', id, obj),
  recStart: (sampleRate) => ipcRenderer.invoke('rec-start', sampleRate),
  recChunk: (u8) => ipcRenderer.send('rec-chunk', u8),
  recStop: () => ipcRenderer.invoke('rec-stop'),
  reveal: (p) => ipcRenderer.send('reveal', p),
  importLibrary: (kind, opts) => ipcRenderer.invoke('import-library', kind, opts),
});
