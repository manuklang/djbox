// Builds realistic Rekordbox / Traktor / Serato library fixtures pointing at test-audio/.
import fs from 'node:fs';
import path from 'node:path';
import { execSync } from 'node:child_process';

const esc = (s) => s.replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;');
const enc = (p) => 'file://localhost' + p.split('/').map(encodeURIComponent).join('/');

function u16be(str) { const b = Buffer.from(str, 'utf16le'); b.swap16(); return b; }
function tlv(tag, payload) { const h = Buffer.alloc(8); h.write(tag, 0, 'latin1'); h.writeUInt32BE(payload.length, 4); return Buffer.concat([h, payload]); }

export function seratoMarkers2(cues) {
  const parts = [Buffer.from([1, 1])];
  for (const c of cues) {
    const name = Buffer.from(c.name + '\0', 'utf8');
    const d = Buffer.alloc(12);
    d[0] = 0; d[1] = c.index; d.writeUInt32BE(Math.round(c.ms), 2); d[6] = 0;
    d[7] = c.rgb[0]; d[8] = c.rgb[1]; d[9] = c.rgb[2];
    const body = Buffer.concat([d, name]);
    const head = Buffer.alloc(5); head.write('CUE\0', 0, 'latin1'); head.writeUInt32BE(body.length, 1);
    // write "CUE" + 0x00 + len
    parts.push(Buffer.from('CUE\0', 'latin1'));
    const len = Buffer.alloc(4); len.writeUInt32BE(body.length);
    parts.push(len, body);
  }
  parts.push(Buffer.from([0]));
  const b64 = Buffer.concat(parts).toString('base64').replace(/=+$/, '').replace(/(.{72})/g, '$1\n');
  return Buffer.concat([Buffer.from([1, 1]), Buffer.from(b64, 'latin1')]);
}

function id3WithGeob(description, data) {
  const content = Buffer.concat([Buffer.from([0]), Buffer.from('application/octet-stream\0\0' + description + '\0', 'latin1'), data]);
  const fh = Buffer.alloc(10); fh.write('GEOB', 0, 'latin1'); fh.writeUInt32BE(content.length, 4);
  const frames = Buffer.concat([fh, content]);
  const size = frames.length;
  const h = Buffer.from([0x49, 0x44, 0x33, 3, 0, 0, (size >> 21) & 0x7f, (size >> 14) & 0x7f, (size >> 7) & 0x7f, size & 0x7f]);
  return Buffer.concat([h, frames]);
}

export function makeFixtures(dir) {
  fs.mkdirSync(dir, { recursive: true });
  const audio = path.resolve('test-audio');
  const night = path.join(audio, 'Test Artist - Night Drive (124 Am).wav');
  const sunWav = path.join(audio, 'Demo Crew - Sunrise (128 C).wav');
  const rain = path.join(audio, 'Liquid Unit - Rain (174 Em).aiff');
  const missing = path.join(audio, 'Gone Missing.mp3');
  const period = 60 / 124;

  // Rekordbox XML: grid starts on beat 3 of a bar one bar after the downbeat (tests normalisation)
  const rb = `<?xml version="1.0" encoding="UTF-8"?>
<DJ_PLAYLISTS Version="1.0.0">
  <PRODUCT Name="rekordbox" Version="7.0.0" Company="AlphaTheta"/>
  <COLLECTION Entries="3">
    <TRACK TrackID="11" Name="Night Drive" Artist="Test Artist" Album="Night &amp; Day" Genre="Deep House" Kind="WAV File" TotalTime="70" AverageBpm="124.00" DateAdded="2024-03-01" PlayCount="7" Rating="204" Location="${enc(night)}" Tonality="Am">
      <TEMPO Inizio="${(0.348 + 4 * period + 2 * period).toFixed(3)}" Bpm="124.00" Metro="4/4" Battito="3"/>
      <POSITION_MARK Name="Drop" Type="0" Start="15.832" Num="0" Red="40" Green="226" Blue="20"/>
      <POSITION_MARK Name="" Type="0" Start="0.348" Num="-1"/>
      <POSITION_MARK Name="Outro" Type="0" Start="52.600" Num="3" Red="230" Green="40" Blue="40"/>
      <POSITION_MARK Name="Loop" Type="4" Start="31.000" End="34.871" Num="-1"/>
    </TRACK>
    <TRACK TrackID="12" Name="Rain" Artist="Liquid Unit" Genre="DnB" TotalTime="50" AverageBpm="174.00" Rating="255" Location="${enc(rain)}" Tonality="9A"/>
    <TRACK TrackID="13" Name="Gone" Artist="Nobody" Location="${enc(missing)}" AverageBpm="120"/>
  </COLLECTION>
  <PLAYLISTS>
    <NODE Type="0" Name="ROOT" Count="2">
      <NODE Type="0" Name="Gigs" Count="1">
        <NODE Name="Friday Warmup" Type="1" KeyType="0" Entries="2">
          <TRACK Key="11"/>
          <TRACK Key="12"/>
        </NODE>
      </NODE>
      <NODE Name="Empty" Type="1" KeyType="0" Entries="0"/>
    </NODE>
  </PLAYLISTS>
</DJ_PLAYLISTS>`;
  fs.writeFileSync(path.join(dir, 'rekordbox.xml'), rb);

  // Traktor NML
  const tdir = (p) => path.dirname(p).split('/').map((x) => x).join('/:') + '/:';
  const entry = (p, title, artist, bpm, keyVal, cues) => `    <ENTRY MODIFIED_DATE="2024/3/1" TITLE="${esc(title)}" ARTIST="${esc(artist)}">
      <LOCATION DIR="${esc(tdir(p))}" FILE="${esc(path.basename(p))}" VOLUME="Macintosh HD" VOLUMEID="abc"></LOCATION>
      <ALBUM TITLE="Traktor Album"></ALBUM>
      <INFO BITRATE="1411000" GENRE="Techno" KEY="1m" PLAYCOUNT="3" PLAYTIME="60" RANKING="153" IMPORT_DATE="2024/2/10"></INFO>
      <TEMPO BPM="${bpm}" BPM_QUALITY="100.000000"></TEMPO>
      <MUSICAL_KEY VALUE="${keyVal}"></MUSICAL_KEY>
${cues}
    </ENTRY>`;
  const nml = `<?xml version="1.0" encoding="UTF-8" standalone="no" ?>
<NML VERSION="20"><HEAD COMPANY="www.native-instruments.com" PROGRAM="Traktor Pro 4"></HEAD>
  <COLLECTION ENTRIES="2">
${entry(sunWav, 'Sunrise', 'Demo Crew', '128.000000', 0, `      <CUE_V2 NAME="AutoGrid" DISPL_ORDER="0" TYPE="4" START="0.000" LEN="0.000000" REPEATS="-1" HOTCUE="0"></CUE_V2>
      <CUE_V2 NAME="Break" DISPL_ORDER="0" TYPE="0" START="15000.000" LEN="0.000000" REPEATS="-1" HOTCUE="1"></CUE_V2>
      <CUE_V2 NAME="Roll" DISPL_ORDER="0" TYPE="5" START="30000.000" LEN="1875.000000" REPEATS="-1" HOTCUE="2"></CUE_V2>`)}
${entry(night, 'Night Drive', 'Test Artist', '124.000000', 21, '')}
  </COLLECTION>
  <PLAYLISTS><NODE TYPE="FOLDER" NAME="$ROOT"><SUBNODES COUNT="2">
    <NODE TYPE="PLAYLIST" NAME="Peak Time"><PLAYLIST ENTRIES="2" TYPE="LIST" UUID="x">
      <ENTRY><PRIMARYKEY TYPE="TRACK" KEY="Macintosh HD${esc(tdir(sunWav))}${esc(path.basename(sunWav))}"></PRIMARYKEY></ENTRY>
      <ENTRY><PRIMARYKEY TYPE="TRACK" KEY="Macintosh HD${esc(tdir(night))}${esc(path.basename(night))}"></PRIMARYKEY></ENTRY>
    </PLAYLIST></NODE>
    <NODE TYPE="PLAYLIST" NAME="_RECORDINGS"><PLAYLIST ENTRIES="0" TYPE="LIST" UUID="y"></PLAYLIST></NODE>
  </SUBNODES></NODE></PLAYLISTS>
</NML>`;
  fs.writeFileSync(path.join(dir, 'collection.nml'), nml);

  // Serato: database V2 + crate; an MP3 with "Serato Markers2" cue points if ffmpeg is available
  let seratoMp3 = null;
  const mp3src = path.join(audio, 'sunrise.mp3');
  try {
    if (!fs.existsSync(mp3src)) execSync(`ffmpeg -loglevel error -y -i "${sunWav}" -b:a 192k "${mp3src}"`);
    const raw = fs.readFileSync(mp3src);
    // strip an existing ID3v2 tag, then prepend ours
    let start = 0;
    if (raw.toString('latin1', 0, 3) === 'ID3') start = 10 + ((raw[6] << 21) | (raw[7] << 14) | (raw[8] << 7) | raw[9]);
    seratoMp3 = path.join(dir, 'Serato Tagged - Sunrise.mp3');
    fs.writeFileSync(seratoMp3, Buffer.concat([id3WithGeob('Serato Markers2', seratoMarkers2([
      { index: 0, ms: 1875, rgb: [0xcc, 0x00, 0x00], name: 'Intro' },
      { index: 4, ms: 30000, rgb: [0x00, 0x88, 0xcc], name: 'Drop' },
    ])), raw.subarray(start)]));
  } catch { seratoMp3 = null; }
  const sdir = path.join(dir, '_Serato_');
  fs.mkdirSync(path.join(sdir, 'Subcrates'), { recursive: true });
  const strack = (p, title, artist, bpm, key) => tlv('otrk', Buffer.concat([
    tlv('ttyp', u16be(path.extname(p).slice(1))), tlv('pfil', u16be(p.replace(/^\//, ''))),
    tlv('tsng', u16be(title)), tlv('tart', u16be(artist)), tlv('tgen', u16be('House')),
    tlv('tbpm', u16be(bpm)), tlv('tkey', u16be(key)), tlv('tlen', u16be('01:00.00')),
    tlv('uadd', Buffer.from([0x65, 0x00, 0x00, 0x00])),
  ]));
  const files = [[night, 'Night Drive', 'Test Artist', '124.00', 'Am']];
  if (seratoMp3) files.push([seratoMp3, 'Sunrise (Serato)', 'Demo Crew', '128.00', 'C']);
  fs.writeFileSync(path.join(sdir, 'database V2'), Buffer.concat([tlv('vrsn', u16be('2.0/Serato Scratch LIVE Database')), ...files.map((f) => strack(...f))]));
  fs.writeFileSync(path.join(sdir, 'Subcrates', 'House%%Deep.crate'), Buffer.concat([
    tlv('vrsn', u16be('1.0/Serato ScratchLive Crate')),
    ...files.map((f) => tlv('otrk', tlv('ptrk', u16be(f[0].replace(/^\//, ''))))),
  ]));
  return { rekordbox: path.join(dir, 'rekordbox.xml'), traktor: path.join(dir, 'collection.nml'), serato: sdir, seratoMp3, night, rain, sunWav };
}
