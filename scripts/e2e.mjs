// End-to-end test: launches the real Electron app (headless via xvfb on Linux CI),
// imports tracks, plays, syncs, loops, records and takes screenshots.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { execSync } from 'node:child_process';

let pw;
try { pw = await import('playwright'); } catch {
  try { pw = await import('playwright-core'); } catch {
    const g = execSync('npm root -g').toString().trim();
    pw = createRequire(path.join(g, 'noop.js'))('playwright');
  }
}
// DJBOX_APP=/path/to/DJBOX.app/Contents/MacOS/DJBOX tests the packaged app instead of the sources
const packaged = process.env.DJBOX_APP;
const electron = pw._electron;

const root = path.resolve('.');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'djbox-e2e-'));
const shots = process.env.SHOTS || path.join(os.tmpdir(), 'djbox-shots');
fs.mkdirSync(shots, { recursive: true });
if (!fs.existsSync('test-audio')) await import('./make-test-audio.mjs');
// mp3 variant (exercises the codec + ID3 tags) when ffmpeg is available
const mp3 = path.join('test-audio', 'sunrise.mp3');
if (!fs.existsSync(mp3)) {
  try {
    execSync(`ffmpeg -loglevel error -y -i "test-audio/Demo Crew - Sunrise (128 C).wav" -metadata title=Sunrise -metadata artist="Demo Crew" -metadata genre=House -b:a 256k "${mp3}"`);
  } catch { console.log('(ffmpeg not found – mp3 test skipped)'); }
}
const hasMp3 = fs.existsSync(mp3);

console.log(packaged ? `Testing packaged app: ${packaged}` : 'Testing sources');
const app = await electron.launch({
  executablePath: packaged || createRequire(import.meta.url)('electron'),
  args: [...(packaged ? [] : [root]), '--no-sandbox', '--autoplay-policy=no-user-gesture-required'],
  env: { ...process.env, DJBOX_USER_DATA: path.join(tmp, 'data'), DJBOX_REC_DIR: path.join(tmp, 'rec') },
});
const page = await app.firstWindow();
const errors = [];
page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
page.on('pageerror', (e) => errors.push(String(e)));
await page.setViewportSize({ width: 1480, height: 900 }).catch(() => {});
await page.waitForSelector('body.ready', { timeout: 20000 });

let fails = 0;
const check = (ok, msg) => { console.log(`${ok ? 'OK  ' : 'FAIL'} ${msg}`); if (!ok) fails++; };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

await page.screenshot({ path: path.join(shots, 'empty.png') });

// import tracks
const files = ['Test Artist - Night Drive (124 Am).wav', 'Liquid Unit - Rain (174 Em).aiff', hasMp3 ? 'sunrise.mp3' : 'Demo Crew - Sunrise (128 C).wav']
  .map((f) => path.join(root, 'test-audio', f));
await page.evaluate(async (paths) => {
  const { hashId } = await import('./js/platform.js');
  const app = window.__djbox;
  await app.importSources(Promise.resolve(paths.map((p) => ({ id: hashId(p), path: p, name: p.split('/').pop() }))));
}, files);
await page.waitForFunction(() => window.__djbox.library.tracks.length >= 3 && window.__djbox.library.tracks.every((t) => t.analyzed || t.error), null, { timeout: 60000 });
const tracks = await page.evaluate(() => window.__djbox.library.tracks.map((t) => ({ title: t.title, artist: t.artist, bpm: t.bpm, key: t.camelot, genre: t.genre, err: t.error })));
console.log(tracks);
check(tracks.every((t) => !t.err), 'all tracks analysed without error');
const sun = tracks.find((t) => t.title.includes('Sunrise'));
check(sun && sun.artist === 'Demo Crew' && sun.bpm === 128 && (!hasMp3 || sun.genre === 'House'), `${hasMp3 ? 'mp3 tags read + ' : ''}128 BPM detected`);
const rain = tracks.find((t) => t.title.includes('Rain'));
check(rain && rain.bpm === 174 && rain.key === '9A', 'AIFF decoded + analysed (174 BPM, 9A)');

// double-click a library row loads it into the first free deck
await page.dblclick('.row .td.artist >> nth=0');
await page.waitForFunction(() => window.__djbox.decks[0].loaded, null, { timeout: 15000 }).then(() => check(true, 'double-click loads track into deck A'), () => check(false, 'double-click loads track into deck A'));

// ---------- playlists via the UI (in-app dialog; Electron has no window.prompt) ----------
await page.click('.add-pl');
await page.waitForSelector('#dialog:not(.hidden) .dlg-input');
const defName = await page.inputValue('#dialog .dlg-input');
await page.fill('#dialog .dlg-input', 'Warmup Set');
await page.keyboard.press('Enter');
await page.waitForFunction(() => window.__djbox.library.playlists.some((p) => p.name === 'Warmup Set'));
const plState = await page.evaluate(() => { const L = window.__djbox.library; const p = L.playlists.find((x) => x.name === 'Warmup Set'); return { view: window.__djbox.libUI.view === p.id, dialogHidden: document.querySelector('#dialog').classList.contains('hidden'), inSidebar: !!document.querySelector(`.playlists [data-view="${p.id}"]`) }; });
check(defName === 'Neue Playlist' && plState.view && plState.dialogHidden && plState.inSidebar, 'new playlist button: dialog, created, selected in sidebar');
// empty name is rejected, Escape cancels
await page.click('.add-pl');
await page.fill('#dialog .dlg-input', '   ');
await page.keyboard.press('Enter');
const errTxt = await page.textContent('#dialog .dlg-error');
await page.keyboard.press('Escape');
check(errTxt.length > 0 && (await page.evaluate(() => document.querySelector('#dialog').classList.contains('hidden'))) && (await page.evaluate(() => window.__djbox.library.playlists.length)) === 1, 'empty name rejected, Escape cancels');
// new playlist from selection (context menu) + rename (double-click) + drag & drop add
await page.click('.side-item[data-view="collection"]');
await page.click('.row .td.artist >> nth=1', { button: 'right' });
await page.click('.ctx-menu button:has-text("Neue Playlist aus Auswahl")');
await page.fill('#dialog .dlg-input', 'Peak');
await page.keyboard.press('Enter');
await page.waitForFunction(() => window.__djbox.library.playlists.some((p) => p.name === 'Peak' && p.trackIds.length === 1));
await page.dblclick('.playlists .side-item:has-text("Peak")');
await page.fill('#dialog .dlg-input', 'Peak Time');
await page.click('#dialog .dlg-ok');
await page.waitForFunction(() => window.__djbox.library.playlists.some((p) => p.name === 'Peak Time'));
await page.click('.side-item[data-view="collection"]');
await page.dragAndDrop('.row .td.artist >> nth=0', '.playlists .side-item:has-text("Warmup Set")');
const warm = await page.evaluate(() => window.__djbox.library.playlists.find((p) => p.name === 'Warmup Set').trackIds.length);
check(warm === 1, `drag & drop track onto playlist (${warm})`);
await page.click('.playlists .side-item:has-text("Warmup Set")', { button: 'right' });
await page.click('.ctx-menu button:has-text("Playlist löschen")');
await page.click('#dialog .dlg-ok');
await page.waitForFunction(() => !window.__djbox.library.playlists.some((p) => p.name === 'Warmup Set'));
check(true, 'playlist from selection, rename via double-click, delete with confirm dialog');
await page.click('.side-item[data-view="collection"]');

// load decks
await page.evaluate(async () => {
  const app = window.__djbox;
  const byTitle = (s) => app.library.tracks.find((t) => t.title.includes(s));
  await app.loadTrack(byTitle('Night Drive'), 0);
  await app.loadTrack(byTitle('Sunrise'), 1);
});
const st = await page.evaluate(() => window.__djbox.decks.map((d) => ({ loaded: d.loaded, bpm: d.bpm(), cue: d.cuePoint, ctx: d.ctx.state })));
console.log(st);
check(st[0].loaded && st[1].loaded, 'both decks loaded');
check(Math.abs(st[0].cue - 0.348) < 0.02, 'cue auto-placed on first beat');

// play A
await page.click('#deck-a .btn-play');
await sleep(1500);
const p1 = await page.evaluate(() => ({ pos: window.__djbox.decks[0].position(), state: window.__djbox.engine.ctx.state, peak: window.__djbox.decks[0].channel.peak() }));
console.log('A after 1.5s', p1);
check(p1.state === 'running', 'AudioContext running');
check(p1.pos > 1.4 && p1.pos < 2.2, 'deck A advances in real time');
check(p1.peak[0] > 0.05, 'audio signal on channel A');

// sync B to A and play
await page.click('#deck-b .btn-sync');
await page.click('#deck-b .btn-play');
await sleep(2500);
const s1 = await page.evaluate(() => {
  const [a, b] = window.__djbox.decks;
  return { aBpm: a.currentBpm(), bBpm: b.currentBpm(), phase: b.phaseError(a), master: a.isMaster, sync: b.syncOn };
});
console.log('sync', s1);
check(Math.abs(s1.bBpm - 124) < 0.01, 'B tempo matched to 124 BPM');
check(Math.abs(s1.phase) < 0.03, 'B phase aligned with A');
check(s1.master && s1.sync, 'A is master, B synced');

// change master tempo -> slave follows
await page.evaluate(() => window.__djbox.decks[0].setPitch(0.3));
await sleep(600);
const s2 = await page.evaluate(() => { const [a, b] = window.__djbox.decks; return { a: a.currentBpm(), b: b.currentBpm(), phase: b.phaseError(a) }; });
console.log('follow', s2);
check(Math.abs(s2.a - s2.b) < 0.01, 'slave follows master tempo change (key lock on)');

// hot cue + loop
await page.evaluate(() => window.__djbox.decks[0].setPitch(0));
await page.click('#deck-a .pad >> nth=0');
await page.click('#deck-a .loop-size');
await sleep(400);
const loop = await page.evaluate(() => { const d = window.__djbox.decks[0]; return { on: d.loop.on, start: d.loop.start / d.sr, end: d.loop.end / d.sr, cue: d.hotCues[0] }; });
await sleep(4500);
const posInLoop = await page.evaluate(() => window.__djbox.decks[0].position());
console.log('loop', loop, posInLoop);
check(loop.on && Math.abs(loop.end - loop.start - 4 * 60 / 124) < 0.01, '4-beat loop set');
check(posInLoop >= loop.start - 0.01 && posInLoop <= loop.end + 0.01, 'playhead stays inside loop');
check(!!loop.cue, 'hot cue A set');

// EQ / filter / FX
await page.evaluate(() => {
  const ch = window.__djbox.decks[0].channel;
  ch.set('low', 0); ch.set('filter', -0.5);
  ch.fx.setType('echo'); ch.fx.setOn(true);
});
await page.click('#deck-a .pad-modes .chip[data-mode="loop"]');
await page.mouse.move(700, 300);
await sleep(500);
await page.screenshot({ path: path.join(shots, 'playing.png') });

// recording
await page.click('#btn-rec');
await sleep(2000);
await page.click('#btn-rec');
await sleep(800);
const recFiles = fs.existsSync(path.join(tmp, 'rec')) ? fs.readdirSync(path.join(tmp, 'rec')) : [];
const recSize = recFiles[0] ? fs.statSync(path.join(tmp, 'rec', recFiles[0])).size : 0;
console.log('recording', recFiles, recSize);
check(recSize > 44 + 1.5 * 44100 * 4 * 0.8, 'WAV recording written');

// library persisted
await sleep(800);
const lib = JSON.parse(fs.readFileSync(path.join(tmp, 'data', 'library.json'), 'utf8'));
check(lib.tracks.length === 3 && lib.tracks.some((t) => t.hotCues?.[0]), 'library + hot cues persisted');

// ---------- DDJ-GRV6 mapping (simulated MIDI) ----------
await page.evaluate(() => { const [a, b] = window.__djbox.decks; a.pause(); b.pause(); a.loop.on && a.exitLoop(); a.channel.fx.setOn(false); });
const grv = await page.evaluate(async () => {
  const { DDJGRV6 } = await import('./js/controllers/ddj-grv6.js');
  const app = window.__djbox;
  const sent = [];
  const c = new DDJGRV6(app, { send: (m) => sent.push(m) });
  c.inputId = 'fake';
  app.midi.controller = c;
  const msg = (a, b, v) => app.midi.onMessage([a, b, v], { id: 'fake', name: 'DDJ-GRV6 MIDI' });
  const knob = (id) => window.__djbox && document.querySelector(`[data-control="${id}"]`) && (await_get(id));
  function await_get(id) { return null; }
  const { registry } = await import('./js/ui/controls.js');
  const get = (id) => registry.get(id).get();
  const r = {};
  // soft takeover: a jump far away is ignored, approaching then moving is applied
  msg(0xb0, 0x0f, 0); msg(0xb0, 0x2f, 0);
  r.lowJumpIgnored = get('mixerA.low');
  msg(0xb0, 0x0f, 60); msg(0xb0, 0x2f, 0); msg(0xb0, 0x0f, 10); msg(0xb0, 0x2f, 0);
  r.lowAfterPickup = get('mixerA.low');
  msg(0xb6, 0x1f, 64); msg(0xb6, 0x3f, 0); r.xfader = get('mixer.crossfader');
  msg(0xb6, 0x17, 64); msg(0xb6, 0x37, 0); msg(0xb6, 0x17, 90); msg(0xb6, 0x37, 0); r.filter = get('mixerA.filter');
  msg(0x97, 0x02, 0x7f); r.hotcue = !!app.decks[0].hotCues[2];
  msg(0x98, 0x02, 0x7f); r.hotcueDeleted = !app.decks[0].hotCues[2];
  msg(0xb0, 0x00, 0x40); msg(0xb0, 0x20, 0); msg(0xb0, 0x00, 0x30); msg(0xb0, 0x20, 0); r.pitch = app.decks[0].pitch;
  msg(0xb0, 0x00, 0x40); msg(0xb0, 0x20, 0);
  msg(0x90, 0x0b, 0x7f); msg(0x90, 0x0b, 0);
  await new Promise((res) => setTimeout(res, 300));
  r.playing = app.decks[0].playing;
  // neutral mixer so the VU meter sees the full signal, then sample a few frames
  for (const k of ['low', 'mid', 'high']) app.decks[0].channel.set(k, 0.5);
  app.decks[0].channel.set('filter', 0);
  for (let i = 0; i < 12 && !sent.some((m) => m[0] === 0xb0 && m[1] === 0x02 && m[2] > 0); i++) {
    await new Promise((res) => setTimeout(res, 100));
    c.lastLed = 0; c.updateLeds();
  }
  r.playLed = sent.some((m) => m[0] === 0x90 && m[1] === 0x0b && m[2] === 0x7f);
  r.vuLed = sent.some((m) => m[0] === 0xb0 && m[1] === 0x02 && m[2] > 0);
  msg(0x91, 0x0b, 0x7f); // deck 2 play toggles deck B
  await new Promise((res) => setTimeout(res, 100));
  r.deckBPlaying = app.decks[1].playing;
  msg(0x90, 0x0b, 0x7f); msg(0x91, 0x0b, 0x7f);
  app.midi.controller = null;
  return r;
});
console.log('grv6', grv);
check(Math.abs(grv.lowJumpIgnored - 0.5) < 0.01 && grv.lowAfterPickup < 0.1, 'GRV6: EQ via 14-bit CC with soft takeover');
check(Math.abs(grv.xfader - 0.5) < 0.01 && grv.filter > 0.65, 'GRV6: crossfader + CFX filter');
check(grv.hotcue && grv.hotcueDeleted, 'GRV6: hot cue pad set / SHIFT+pad delete');
check(grv.pitch < -0.2, 'GRV6: tempo slider (top = slower)');
check(grv.playing && grv.deckBPlaying, 'GRV6: PLAY on deck 1 and deck 2');
check(grv.playLed && grv.vuLed, 'GRV6: LED feedback (play + VU meter)');

// ---------- Auto-Mix: full transition ----------
await page.evaluate(() => {
  const app = window.__djbox;
  app.decks.forEach((d) => d.pause());
  app.decks[1].unload();
  app.automix.maxBars = 4;
  app.automix.mode = 'smart';
});
await page.evaluate(() => window.__djbox.toggleAutomix());
await page.waitForFunction(() => window.__djbox.automix.plan && window.__djbox.automix.next, null, { timeout: 20000 });
const plan = await page.evaluate(() => {
  const am = window.__djbox.automix;
  const p = am.plan;
  // jump close to the planned mix-out point to keep the test short
  am.cur.seekSeconds(p.t0 - 1.5);
  return { style: p.style, bars: p.bars, next: am.next.track.title, cur: am.cur.track.title, inLow: am.next.channel.state.low, inFader: am.next.channel.state.fader };
});
console.log('automix plan', plan);
check(plan.style === 'blend' && plan.next.includes('Sunrise'), 'Auto-Mix picks the harmonic/tempo match and plans a bass-swap blend');
check(plan.inLow === 0 && plan.inFader === 0, 'incoming deck prepared: bass killed, fader down');
await page.waitForFunction(() => window.__djbox.automix.state === 'transition', null, { timeout: 15000 });
await sleep(1500);
const mid = await page.evaluate(() => { const am = window.__djbox.automix; return { prog: am.plan?.progress, inPlaying: am.next?.playing, inFader: am.next?.channel.state.fader, phase: am.next?.phaseError(am.cur), knobLow: document.querySelector('[data-control="mixerB.low"] .knob-cap').style.transform }; });
console.log('automix mid', mid);
check(mid.inPlaying && mid.inFader > 0.5 && Math.abs(mid.phase) < 0.03, 'transition: incoming playing in phase, fader up');
await page.screenshot({ path: path.join(shots, 'automix.png') });
await page.waitForFunction(() => window.__djbox.automix.state === 'waiting' && window.__djbox.automix.cur?.track?.title.includes('Sunrise'), null, { timeout: 30000 });
const after = await page.evaluate(() => { const app = window.__djbox; const [a, b] = app.decks; return { aPlaying: a.playing, bPlaying: b.playing, bMaster: b.isMaster, aLow: a.channel.state.low, bLow: b.channel.state.low, aFader: a.channel.state.fader }; });
console.log('automix after', after);
check(!after.aPlaying && after.bPlaying && after.bMaster, 'after transition: outgoing stopped, incoming is master');
check(after.aLow === 0.5 && after.bLow === 0.5 && after.aFader === 1, 'mixer reset to neutral');
await page.waitForFunction(() => window.__djbox.automix.plan && window.__djbox.automix.next, null, { timeout: 20000 });
const next2 = await page.evaluate(() => ({ style: window.__djbox.automix.plan.style, next: window.__djbox.automix.next.track.title }));
console.log('automix next', next2);
check(next2.next.includes('Rain') && next2.style === 'echo', 'next track queued automatically (174 BPM → echo-out)');
await page.evaluate(() => { const am = window.__djbox.automix; am.cur.seekSeconds(am.plan.t0 - 1); });
await page.waitForFunction(() => window.__djbox.automix.state === 'transition', null, { timeout: 15000 });
await sleep(2600);
const echoMid = await page.evaluate(() => { const am = window.__djbox.automix; const fx = am.cur.channel.fx; return { fxOn: fx.on, type: fx.type, dry: fx.dry.gain.value, inPlaying: am.next?.playing }; });
console.log('echo mid', echoMid);
check(echoMid.fxOn && echoMid.type === 'echo' && echoMid.dry < 0.1 && echoMid.inPlaying, 'echo-out: echo on, dry cut, incoming started on the bar');
await page.waitForFunction(() => window.__djbox.automix.cur?.track?.title.includes('Rain') && window.__djbox.automix.state !== 'transition', null, { timeout: 20000 });
const echoAfter = await page.evaluate(() => { const [a, b] = window.__djbox.decks; const r = b.track?.title.includes('Rain') ? b : a; const o = r === a ? b : a; return { bpm: r.currentBpm(), playing: r.playing, outFx: o.channel.fx.on }; });
console.log('echo after', echoAfter);
check(echoAfter.playing && Math.abs(echoAfter.bpm - 174) < 0.5 && !echoAfter.outFx, 'after echo-out: 174 BPM track plays at native tempo, FX reset');
await page.evaluate(() => window.__djbox.toggleAutomix());

// ---------- Ableton Link: an external peer (like Ableton Live) in another process ----------
const { LinkPeer } = await import('../main/link.mjs');
const ext = new LinkPeer({ bpm: 126 });
await ext.start();
ext.forceBeatAt(0);
await sleep(1500); // the external session is older -> DJBOX joins it
await page.evaluate(async () => {
  const app = window.__djbox;
  if (app.automix.enabled) app.automix.stop();
  app.decks.forEach((d) => { d.pause(); d.syncOn = false; d.setBend(0); });
  const t = app.library.tracks.find((x) => x.title.includes('Night Drive'));
  await app.loadTrack(t, 0);
  const d = app.decks[0];
  d.setPitch(0, true);
  app.setMaster(d);
  d.seekSeconds(d.analysis.firstBeat + 0.37);
  d.play();
});
await page.click('#btn-link');
await page.waitForFunction(() => window.__djbox.link.enabled && window.__djbox.link.peers >= 1, null, { timeout: 8000 });
await sleep(2500);
const lk = await page.evaluate(() => {
  const app = window.__djbox, d = app.decks[0], L = app.link;
  const ctx = app.engine.ctx;
  const lat = (ctx.baseLatency || 0) + (ctx.outputLatency || 0);
  const deckBeat = d.beatIndexAt(d.position() - lat * d.tempoRatio());
  const err = ((((L.beatNow() - deckBeat) % 4) + 6) % 4) - 2;
  return { bpm: d.currentBpm(), linkBpm: L.bpm, peers: L.peers, err, ui: document.querySelector('#link-peers').textContent };
});
console.log('link', lk, 'ext peers', ext.numPeers());
check(lk.peers === 1 && ext.numPeers() === 1 && lk.ui === '1', 'Link: DJBOX and external peer connected (UI shows 1)');
check(Math.abs(lk.bpm - 126) < 0.01, `Link: master deck follows session tempo (${lk.bpm.toFixed(2)} BPM)`);
check(Math.abs(lk.err) < 0.05, `Link: master deck locked to the session bar phase (${(lk.err * 60000 / 126).toFixed(1)} ms)`);
ext.setTempo(125);
await page.waitForFunction(() => Math.abs(window.__djbox.decks[0].currentBpm() - 125) < 0.01, null, { timeout: 4000 }).then(() => check(true, 'Link: tempo change of the external app followed'), () => check(false, 'Link: tempo change of the external app followed'));
await page.evaluate(() => { const d = window.__djbox.decks[0]; d.setPitch(d.pitch + 0.2); });
const pushed = await page.evaluate(() => window.__djbox.decks[0].currentBpm());
let extOk = false;
for (let i = 0; i < 100 && !extOk; i++) { await sleep(30); extOk = Math.abs(ext.bpm - pushed) < 0.01; }
check(extOk, `Link: DJ pitch change sent to the session (${ext.bpm.toFixed(2)} vs ${pushed.toFixed(2)})`);
await page.click('#btn-link');
await sleep(600);
check(ext.numPeers() === 0, 'Link: disabling leaves the session');
ext.stop();

// ---------- library import: Rekordbox / Traktor / Serato ----------
const { makeFixtures } = await import('./make-import-fixtures.mjs');
const fxp = makeFixtures(path.join(tmp, 'fixtures'));
const imp = {};
for (const [kind, p] of [['rekordbox', fxp.rekordbox], ['traktor', fxp.traktor], ['serato', fxp.serato]]) {
  imp[kind] = await page.evaluate(({ kind, p }) => window.__djbox.importLibrary(kind, { path: p }), { kind, p });
  await page.evaluate(() => document.querySelector('#import-result').classList.add('hidden'));
}
console.log('import stats', Object.fromEntries(Object.entries(imp).map(([k, v]) => [k, v && { added: v.added, updated: v.updated, missing: v.missing, cues: v.cues, grids: v.grids, playlists: v.playlists }])));
await page.waitForFunction(() => window.__djbox.library.tracks.every((t) => t.analyzed || t.error), null, { timeout: 60000 });
const lib2 = await page.evaluate(async () => {
  const L = window.__djbox.library;
  const find = (f) => L.tracks.find(f);
  const night = find((t) => t.path?.endsWith('Night Drive (124 Am).wav'));
  const sunWav = find((t) => t.path?.endsWith('Sunrise (128 C).wav'));
  const tagged = find((t) => t.path?.endsWith('Serato Tagged - Sunrise.mp3'));
  const an = await L.getAnalysis(night);
  const as = sunWav && await L.getAnalysis(sunWav);
  return {
    nightOutro: night.hotCues[3]?.name, nightRating: night.rating, nightFirstBeat: an.firstBeat, nightBpm: an.bpm,
    sunWav: !!sunWav, sunCue1: sunWav?.hotCues[1]?.name, sunGrid: as && [as.bpm, as.firstBeat],
    tagged: tagged && [tagged.hotCues[0]?.name, tagged.hotCues[0]?.color, tagged.hotCues[4]?.name],
    playlists: L.playlists.map((p) => `${p.name}:${p.trackIds.length}`),
  };
});
console.log('import library', lib2);
check(imp.rekordbox?.missing === 1 && imp.rekordbox?.updated === 2, 'Rekordbox import: existing tracks merged, missing file reported');
check(lib2.nightOutro === 'Outro' && lib2.nightRating === 4, 'Rekordbox hot cue + rating applied');
check(Math.abs(lib2.nightBpm - 124) < 1e-6 && Math.abs(lib2.nightFirstBeat - 0.348) < 0.01, 'imported Rekordbox beat grid replaces the stored grid (normalised to bar 1)');
check(lib2.sunWav && lib2.sunCue1 === 'Break' && lib2.sunGrid && lib2.sunGrid[0] === 128 && Math.abs(lib2.sunGrid[1]) < 1e-6, 'Traktor import: new track with hot cues; grid kept after analysis');
if (fxp.seratoMp3) check(lib2.tagged && lib2.tagged[0] === 'Intro' && lib2.tagged[1] === '#cc0000' && lib2.tagged[2] === 'Drop', 'Serato import: cue points from file tags');
check(['Rekordbox: Gigs / Friday Warmup:2', 'Traktor: Peak Time:2', 'Serato: House / Deep:'].every((n) => lib2.playlists.some((p) => p.startsWith(n))), 'playlists / crates created with source prefix');
await page.evaluate((p) => window.__djbox.importLibrary('rekordbox', { path: p }), fxp.rekordbox);
await sleep(300);
await page.screenshot({ path: path.join(shots, 'import.png') });
await page.evaluate(() => document.querySelector('#import-result').classList.add('hidden'));

// help overlay screenshot
await page.keyboard.press('Shift+Slash');
await sleep(200);
await page.screenshot({ path: path.join(shots, 'shortcuts.png') });
await page.keyboard.press('Escape');

check(errors.length === 0, `no console errors ${errors.length ? JSON.stringify(errors) : ''}`);
await app.close();
fs.rmSync(tmp, { recursive: true, force: true });
console.log(fails ? `\n${fails} check(s) failed` : '\nall checks passed');
process.exit(fails ? 1 : 0);
