// Tests the Rekordbox / Traktor / Serato importers against realistic fixtures.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { importRekordbox, importTraktor, importSerato, parseKey, traktorKey } from '../main/importers.mjs';
import { makeFixtures } from './make-import-fixtures.mjs';

if (!fs.existsSync('test-audio')) await import('./make-test-audio.mjs');
const fx = makeFixtures(fs.mkdtempSync(path.join(os.tmpdir(), 'djbox-imp-')));
let fail = 0;
const check = (ok, msg) => { console.log(`${ok ? 'OK  ' : 'FAIL'} ${msg}`); if (!ok) fail++; };

check(parseKey('Am').camelot === '8A' && parseKey('F#m').camelot === '11A' && parseKey('Db').camelot === '3B' && parseKey('08B').key === 'C' && parseKey('1m').camelot === '8A' && traktorKey(21).key === 'Am', 'key parsing (musical, Camelot, Open Key, Traktor index)');

const rb = await importRekordbox(fx.rekordbox);
const n = rb.tracks.find((t) => t.title === 'Night Drive');
console.log('  rekordbox', { tracks: rb.tracks.length, playlists: rb.playlists.map((p) => p.path.join('/') + ':' + p.trackPaths.length), grid: n.grid, cues: n.cues.length });
check(rb.tracks.length === 3 && rb.tracks.filter((t) => t.exists).length === 2, 'Rekordbox: 3 tracks, missing file detected');
check(n.path === fx.night && n.album === 'Night & Day' && n.camelot === '8A' && n.rating === 4 && n.plays === 7, 'Rekordbox: path (URL-decoded), tags, key, rating, play count');
check(n.grid && Math.abs(n.grid.bpm - 124) < 1e-9 && Math.abs((n.grid.firstBeat - 0.348) / (60 / 124) - 4) < 0.01, 'Rekordbox: beat grid with bar position (Battito)');
check(n.cues.some((c) => c.num === 0 && c.color === '#28e214' && c.name === 'Drop') && n.cues.some((c) => c.num === -1 && c.t === 0.348) && n.cues.some((c) => c.loopEnd), 'Rekordbox: hot cues with colour, memory cue, loop');
check(rb.playlists.some((p) => p.path.join('/') === 'Gigs/Friday Warmup' && p.trackPaths.length === 2), 'Rekordbox: playlists inside folders');

const tr = await importTraktor(fx.traktor);
const s = tr.tracks.find((t) => t.title === 'Sunrise');
console.log('  traktor', { tracks: tr.tracks.length, playlists: tr.playlists.map((p) => p.path.join('/')), grid: s.grid, cues: s.cues });
check(tr.tracks.length === 2 && tr.tracks.every((t) => t.exists), 'Traktor: tracks + paths from VOLUME/DIR/FILE');
check(s.camelot === '8B' && tr.tracks.find((t) => t.title === 'Night Drive').camelot === '8A' && s.rating === 3 && s.plays === 3 && s.genre === 'Techno', 'Traktor: MUSICAL_KEY, ranking, play count, genre');
check(s.grid && s.grid.bpm === 128 && s.grid.firstBeat === 0, 'Traktor: AutoGrid marker');
check(s.cues.some((c) => c.num === 1 && c.t === 15 && c.name === 'Break') && s.cues.some((c) => c.num === 2 && Math.abs(c.loopEnd - 31.875) < 1e-6), 'Traktor: hot cue + loop (CUE_V2)');
check(tr.playlists.length === 1 && tr.playlists[0].trackPaths.length === 2, 'Traktor: playlists (system playlists like _RECORDINGS skipped)');

const se = await importSerato([{ dir: fx.serato, root: '/' }]);
console.log('  serato', { tracks: se.tracks.map((t) => [t.title, t.bpm, t.camelot, t.cues.length]), playlists: se.playlists.map((p) => p.path.join('/') + ':' + p.trackPaths.length) });
check(se.tracks.length >= 1 && se.tracks[0].path === fx.night && se.tracks[0].exists && se.tracks[0].camelot === '8A' && se.tracks[0].bpm === 124, 'Serato: database V2 (UTF-16 tags, path, BPM, key)');
check(se.playlists.length === 1 && se.playlists[0].path.join('/') === 'House/Deep', 'Serato: subcrates with %% nesting');
if (fx.seratoMp3) {
  const t = se.tracks.find((x) => x.path === fx.seratoMp3);
  check(t && t.cues.length === 2 && t.cues[0].num === 0 && t.cues[0].t === 1.875 && t.cues[0].color === '#cc0000' && t.cues[1].name === 'Drop' && t.cues[1].num === 4, 'Serato: cue points from the "Serato Markers2" ID3 tag');
} else console.log('  (no ffmpeg – Serato Markers2 test skipped)');
process.exit(fail ? 1 : 0);
