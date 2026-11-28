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
