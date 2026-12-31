# DJBOX

Eine DJ-Software für den Mac – zwei Decks, Mixer, automatische Beatgrid- und Tonart-Analyse, Sync, Loops, Hot Cues, Effekte, MIDI-Learn und Mix-Aufnahme. Inspiriert vom Funktionsumfang von Rekordbox, Serato und Traktor, mit eigenem, aufgeräumtem Interface.

![DJBOX](docs/playing.png)

## Download

Fertige App, DJBOX (Electron) (Universal: Apple Silicon + Intel): **[DJBOX für macOS – neuester Build](https://github.com/manuklang/djbox/releases/tag/mac-latest)** → `DJBOX-1.1.0-universal.dmg` laden, öffnen, DJBOX in den Programme-Ordner ziehen und **einmalig** im Terminal ausführen:

```bash
xattr -cr /Applications/DJBOX.app
```

(Die App ist nicht von Apple notarisiert; der Befehl entfernt die Download-Quarantäne.) Jeder Push baut und testet die App automatisch neu.

## DJBOX (Swift-Version)

Zusätzlich gibt es eine **native macOS-App in Swift** (SwiftUI + AVAudioEngine) im Ordner [`native/`](native). Sie heißt seit 1.3.0 ebenfalls einfach DJBOX (vorher „DJBOX Native“); die ältere Version oben ist „DJBOX (Electron)“. Beide Apps heißen im Programme-Ordner `DJBOX.app`: Wer beide nutzt, benennt die Electron-App vorher um.
**[Download: DJBOX (Swift) – neuester Build](https://github.com/manuklang/djbox/releases/tag/native-latest)** (Universal, macOS 14+).

- Eigene Audio-Engine auf `AVAudioEngine`: Echtzeit-Player mit Loops und Scratch, Key Lock über Apples Time-Pitch, 3-Band-EQ mit Kill, Filter, Echo/Reverb, Peak-Limiter, WAV-Aufnahme
- Gleiche Analyse (BPM, Beatgrid, Tonart, Wellenform) und **gleiches Bibliotheksformat** wie die Electron-App – „Bibliothek aus DJBOX (Electron) übernehmen“ holt Tracks, Analysen, Hot Cues und Playlists
- Zwei Decks mit Wellenformen, Jog-Wheels, Hot Cues, Loops, Beat Jump, Sync, Tastaturkürzeln; Bibliothek mit Suche, Sortierung und Playlists
- Liest alle Formate von macOS direkt (inkl. AIFF und ALAC)
- **Auto-Mix** wie in der Electron-App: wählt den nächsten Track nach Tonart, Tempo und Energie (oder in Listen-Reihenfolge), plant den Übergang aus Intro/Outro beider Tracks und fährt EQ (Bass-Swap auf der Phrase), Mitten/Höhen, Filter, Fader bzw. Echo-Out live – die Regler bewegen sich sichtbar. Oben in der Leiste: AUTO-MIX, MIX JETZT, nächsten Track tauschen (⌘⇧A / ⌘⇧M)
- **AlphaTheta DDJ-GRV6** über CoreMIDI: wird automatisch erkannt (auch beim Einstecken), gleiches Mapping wie die Electron-Version inkl. 14-Bit-Mixer, Soft Takeover, Jog-Scratch/Bend, Pads (Hot Cue, Beat Jump, Beat Loop), Beat FX und LED-Rückmeldung (Play/Cue/Sync/Loop/Pads/VU). Menü *Controller*: Tempo-Fader umkehren
- **Ableton Link** (eigene Swift-Implementierung des Link-Protokolls auf BSD-Sockets, kompatibel mit Live, Traktor, Rekordbox, iOS-Apps und der Electron-Version): Master-Deck folgt Tempo und Takt der Session, Pitch-Änderungen gehen ins Netz; Taste **LINK** oben (⌘⇧L)
- **Bibliothek importieren** aus Rekordbox (XML), Traktor (collection.nml, wird automatisch gefunden) und Serato (database V2, Crates, Cue-Punkte aus „Serato Markers2“): Beatgrids, Tonarten, Hot Cues mit Farben, Memory-Cues, Loops, Bewertungen und Playlists
- **MIDI-Learn für jeden Controller**: alle angeschlossenen MIDI-Geräte werden erkannt; im Fenster *MIDI-Learn* (Klick auf die MIDI-Anzeige oben oder ⌘⇧K) Funktion wählen, „Lernen“, Regler bewegen – fertig. Über 70 Funktionen (Transport, Hot Cues, Loops, Beat Jump, Pitch, Jog, EQ/Filter/Fader, Crossfader, FX, Browse/Load, Auto-Mix, Link, Aufnahme), Fader per CC oder 14-Bit-Pitch-Bend, Encoder (Zweierkomplement oder um 64 zentriert) werden automatisch erkannt, Soft Takeover, MIDI-Monitor; die Zuweisungen werden gespeichert

Bauen: `cd native && swift test && bash build-app.sh` (Xcode 16+). Der Workflow „Build native Swift app“ testet jede Änderung inklusive Selbsttest der fertigen App auf einem Mac.

## Aus dem Quellcode starten

Voraussetzung: [Node.js](https://nodejs.org) 20 oder neuer (z. B. `brew install node`).

```bash
git clone <dieses Repo> djbox && cd djbox
npm install
npm start
```

### Als echte App (`DJBOX.app` / `.dmg`) bauen

```bash
npm run dist          # Universal (Apple Silicon + Intel) → dist/DJBOX-1.1.0-universal.dmg
npm run dist:arm64    # nur Apple Silicon (schneller)
```

Alternativ baut der GitHub-Workflow **„Build macOS app“** (Actions → *Run workflow*) die DMG automatisch auf einem macOS-Runner und stellt sie als Download-Artefakt bereit.

> Die App ist nicht von Apple notarisiert. Beim ersten Öffnen: Rechtsklick auf DJBOX → **Öffnen**, oder unter *Systemeinstellungen → Datenschutz & Sicherheit* auf **Trotzdem öffnen** klicken. Falls macOS meldet, die App sei „beschädigt“: `xattr -cr /Applications/DJBOX.app`.

### Browser-Modus (ohne Installation)

`npm run web` und dann `http://localhost:5173` in Chrome öffnen. Die Bibliothek wird dort nur für die Sitzung gehalten; für die tägliche Arbeit ist die App gedacht.

## Bedienung in 30 Sekunden

1. **Musik importieren**: Dateien oder Ordner aus dem Finder in die Bibliothek ziehen (oder *Dateien/Ordner importieren*, ⌘O). BPM, Beatgrid, Tonart und Wellenform werden im Hintergrund analysiert und gespeichert.
2. **Laden**: Doppelklick auf einen Track (nächstes freies Deck), die Hover-Tasten **A**/**B**, Drag & Drop auf ein Deck oder ⇧← / ⇧→.
3. **Mixen**: Play auf Deck A, auf Deck B **SYNC** drücken – Tempo und Phase rasten ein. Mit EQ, Filter und Crossfader überblenden.
4. **Passend mixen**: Der Schalter **♪ Passend** sortiert Tracks nach, die harmonisch (Camelot) und vom Tempo zum Master-Deck passen.

Eine Übersicht aller Tastaturkürzel gibt es mit **?** oder dem ⌨-Symbol.

## Ableton Link

**LINK** oben rechts verbindet DJBOX mit allen Link-fähigen Apps im selben Netzwerk (Ableton Live, Traktor, Rekordbox, Serato, Bitwig, Reason, iOS-Apps …):

- Das **Master-Deck folgt Tempo und Takt** der Session (Quantum 4 – die Eins liegt auf der Eins), Synced-Decks folgen dem Master.
- **Pitch-Änderungen am Master-Deck** gehen an alle anderen Apps.
- Ist DJBOX allein in der Session, gibt das laufende Master-Deck Tempo und Takt vor – später dazukommende Apps rasten darauf ein.
- Beim Einstieg in eine laufende Session springt das Deck einmal auf den Takt, danach wird per sanftem Pitch-Bend nachgeregelt.
- Die Zahl im Button zeigt die verbundenen Apps, die vier Segmente den Link-Takt.

DJBOX implementiert das Link-Netzwerkprotokoll direkt (UDP-Multicast-Discovery, Uhrabgleich per Ping/Pong, Session- und Timeline-Logik nach der offiziellen Referenz-Implementierung) – ohne native Zusatzbibliothek. Beim ersten Einschalten fragt macOS ggf., ob DJBOX Geräte im lokalen Netzwerk finden darf: bitte erlauben.

## Bibliothek aus Rekordbox, Serato oder Traktor übernehmen

In der Seitenleiste unter **Import aus** (oder Menü *Ablage*):

| Quelle | Was du tun musst | Übernommen wird |
|---|---|---|
| **Rekordbox** | In Rekordbox *Datei › Bibliothek exportieren › Sammlung im xml-Format exportieren*, dann die XML wählen | Tracks, Playlists inkl. Ordner, Hot Cues mit Farben und Namen, Memory Cues, Loops, Beatgrid, Tonart, Bewertung, Play Count |
| **Serato** | nichts – `~/Musik/_Serato_` und `_Serato_`-Ordner auf externen Laufwerken werden automatisch gelesen | Tracks, Crates inkl. Unter-Crates, Hot Cues mit Farben und Namen (aus den Datei-Tags), BPM, Tonart |
| **Traktor** | nichts – die neueste `collection.nml` wird automatisch gefunden | Tracks, Playlists inkl. Ordner, Hot Cues, Loops, Beatgrid, Tonart, Bewertung, Play Count |

- Bereits vorhandene Tracks werden zusammengeführt (Cues landen in freien Slots, nichts wird überschrieben).
- Importierte Beatgrids und Tonarten haben Vorrang vor der eigenen Analyse – deine gepflegten Grids bleiben erhalten.
- Playlists erscheinen mit Präfix (z. B. „Rekordbox: Gigs / Freitag“); ein erneuter Import aktualisiert sie.
- Nicht gefundene Dateien (verschoben, Laufwerk nicht angeschlossen) werden im Ergebnis-Dialog aufgelistet.
- Rekordbox 6/7 speichert seine Datenbank verschlüsselt; deshalb der Weg über den XML-Export.

## Auto-Mix

**AUTO MIX** (oben rechts oder Taste **M**) mixt selbstständig aus der aktuell angezeigten Liste (Sammlung, Playlist oder Suchergebnis):

- **Trackauswahl** nach Tonart (Camelot), Tempo inkl. Half/Double-Time und Energieverlauf (sanfter Aufbau mit kurzen Verschnaufpausen) – oder streng in Listen-Reihenfolge.
- **Strukturanalyse** jedes Tracks: Takte, Intro (wo Kick/Bass einsetzen), Outro, Breakdowns, Energie 1–10 (auch als Spalte in der Bibliothek).
- **Phrasengenauer Übergang**: Mix-Out am Outro-Beginn des laufenden Tracks, Mix-In so gewählt, dass der Bass des neuen Tracks genau auf dem Bass-Swap einsetzt; 8, 16 oder 32 Takte.
- **Drei Übergangsarten**
  - *Bass-Swap-Blend*: Höhen und Mitten des neuen Tracks blenden ein, auf einer Phrasengrenze tauschen die Bässe innerhalb eines Beats, der alte Track verliert Mitten/Höhen, bekommt einen Hochpass und blendet aus.
  - *Filter-Blend* (bei Tonart-Konflikt): neuer Track öffnet aus dem Tiefpass, alter verschwindet im Hochpass.
  - *Echo-Out* (bei großem Tempo-Sprung): taktsynchrones Echo, trockenes Signal wird abgeschnitten, der neue Track startet auf der Eins in seinem eigenen Tempo.
- Tempo und Phase werden synchronisiert und nach dem Übergang sanft zum Originaltempo zurückgeführt.
- Alle Bewegungen sind live an den Reglern sichtbar; Übergänge erscheinen lila in den Wellenformen. **Jetzt mixen** (N) startet sofort auf der nächsten 4-Takt-Grenze, **Anderer** wählt einen anderen Folgetrack.

## Controller: AlphaTheta DDJ-GRV6

Wird automatisch erkannt (Button oben zeigt **GRV6**), inklusive LED-Rückmeldung:

| Bereich | Belegung |
|---|---|
| Decks 1/3 → A, 2/4 → B | PLAY, CUE (SHIFT: an den Anfang), SYNC (SHIFT: Master), MASTER TEMPO = Key Lock (SHIFT: Tempo-Bereich), Tempo-Fader 14 Bit |
| Jog-Wheels | oben berühren = Scratch, Ring = Pitch Bend, SHIFT + Jog = schnelles Suchen |
| Loops | LOOP IN / OUT, RELOOP/EXIT, SHIFT+LOOP IN = 4-Beat-Loop, CUE/LOOP CALL ◀▶ = Loop halbieren/verdoppeln bzw. zum vorigen/nächsten Cue |
| Pads | Hot Cue (SHIFT löscht), Beat Jump, Beat Loop; Sampler-Modus = Hot Cues |
| Mixer | Trim, EQ Hi/Mid/Low, Kanalfader, CFX-Knopf = Filter, Kopfhörer-CUE, Crossfader, Master, Kopfhörer Mix/Level – alle mit Soft-Takeover |
| Beat FX | Effektwahl, Beat ◀▶, Level/Depth, ON, Kanalwahl (CH1, CH2, Master = beide) |
| Browse | Drehen = Track wählen, Drücken/LOAD = laden |

Die Belegung folgt der öffentlichen MIDI-Message-List (E1) des Geräts. Sollte ein Element anders reagieren, lässt es sich per **MIDI-Learn** überschreiben; der **MIDI-Monitor** in den Einstellungen zeigt eingehende Nachrichten. Falls der Tempo-Fader verkehrt herum arbeitet: Einstellungen → „Tempo-Fader-Richtung umkehren“.

## Funktionen

**Decks**
- Scrollende 3-Band-Wellenform (Bass/Mitten/Höhen) mit Beatgrid, Taktmarken, Cues und Loop-Bereich; Übersichtswellenform zum Springen
- CDJ-artiges CUE-Verhalten (setzen, zurückspringen, gedrückt halten zum Vorhören)
- 8 Hot Cues pro Track (werden gespeichert), Pad-Modi **Hot Cue / Loop / Jump**
- Auto-Loop (1/32 bis 64 Beats), Loop In/Out, Halbieren/Verdoppeln, Reloop; sample-genaue Loops
- Beat Jump, Quantize, Jog-Wheel (innen Scratch, außen Pitch-Bend), Pitch-Bend-Tasten
- Tempo-Fader mit ±6/10/16/50 %, **Key Lock** (Master Tempo, Tonhöhe bleibt beim Tempowechsel gleich)
- **Sync** mit Tempo- und Phasenangleichung, Master-Deck-Logik, Half/Double-Time-Erkennung
- Phasenanzeige pro Deck und Phasenversatz-Anzeige zwischen den Decks
- Beatgrid-Korrektur: BPM halbieren/verdoppeln, Grid verschieben, „Beat 1 hier“, BPM per Doppelklick setzen

**Mixer**
- Trim, 3-Band-EQ mit Kill, bipolarer Filter (Low-/High-Pass), Kanalfader, Pegelanzeigen
- Crossfader mit drei Kurven (Dip / Smooth / Cut), Master mit Limiter
- Vorhören (Cue) auf einem zweiten Audiogerät, Cue/Master-Mix, Kopfhörerlautstärke
- Auto-Gain: gleicht die Lautstärke der Tracks beim Laden an

**Effekte** pro Deck, taktsynchron: Echo, Reverb, Flanger, LFO-Filter (Echo/Reverb klingen beim Ausschalten natürlich aus)

**Bibliothek**: Suche über alle Felder, Sortierung, Playlists (Drag & Drop), Verlauf, Wiedergabezähler, Cover und Tags (ID3, MP4, FLAC, AIFF …), Camelot-Farbcodes

**Weiteres**: Aufnahme des Masters als WAV (landet in `~/Musik/DJBOX Recordings`), **MIDI-Learn** für beliebige Controller (Knöpfe, Fader, Tasten), Auswahl des Ausgabegeräts

Unterstützte Formate: MP3, WAV, AIFF, FLAC, AAC/M4A, OGG/Opus.

## Technik

- Electron (Chromium) + Web Audio API, kein Framework, kein Build-Schritt
- Eigener **AudioWorklet-Player** pro Deck: Hermite-Interpolation, sample-genaue Loops, entklicktes Springen, Scratching und WSOLA-Time-Stretching für Key Lock
- Analyse in einem Web Worker: Onset-Erkennung + Autokorrelation + Kammfilter-Feinabgleich für BPM/Beatgrid, Chromagramm mit Tonart-Profilen für die Tonart, Auto-Gain aus dem RMS-Pegel
- Bibliothek und Analysen liegen in `~/Library/Application Support/DJBOX/`

```
main/        Electron-Hauptprozess (Fenster, Dateizugriff, Tags, Aufnahme)
renderer/    Oberfläche und Audio-Engine
  js/engine/   Deck-Player (AudioWorklet), Mixer, FX
  js/analysis/ BPM/Key/Wellenform-Analyse, AIFF-Decoder
  js/ui/       Decks, Mixer, Bibliothek, Wellenformen, Regler
scripts/     Tests, Testsignale, Icon, Browser-Server
```

## Tests

```bash
node scripts/test-analysis.mjs   # BPM-, Beatgrid- und Tonart-Erkennung an Testsignalen
node scripts/test-automix.mjs    # Strukturerkennung + Auto-Mix-Planung
node scripts/test-importers.mjs  # Rekordbox-/Traktor-/Serato-Importer
node scripts/test-link.mjs       # Ableton-Link-Protokoll (optional: LINKHUT=… gegen Abletons Referenz-Peer)
node scripts/e2e.mjs             # startet die echte App und testet Import, Play, Sync, Loops, Aufnahme
```

## Grenzen (aktueller Stand)

- Zwei Decks (keine 4-Deck-Ansicht), keine Stems, kein Streaming-Dienst
- Fertiges Controller-Mapping bisher nur für den DDJ-GRV6; andere Controller per MIDI-Learn
- Kopfhörer-Cue nutzt ein zweites Ausgabegerät (Multikanal-Interfaces mit Kanal 3/4 werden noch nicht direkt angesprochen)

## Lizenz

MIT – siehe [LICENSE](LICENSE). © 2026 Manuel Michel
