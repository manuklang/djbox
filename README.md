# DJBOX

Eine DJ-Software für den Mac – zwei Decks, Mixer, automatische Beatgrid- und Tonart-Analyse, Sync, Loops, Hot Cues, Effekte, MIDI-Learn und Mix-Aufnahme. Inspiriert vom Funktionsumfang von Rekordbox, Serato und Traktor, mit eigenem, aufgeräumtem Interface.

![DJBOX](docs/playing.png)

## Download

Fertige App (Universal: Apple Silicon + Intel): **[DJBOX für macOS – neuester Build](https://github.com/manuklang/djbox/releases/tag/mac-latest)** → `DJBOX-1.0.0-universal.dmg` laden, öffnen, DJBOX in den Programme-Ordner ziehen und **einmalig** im Terminal ausführen:

```bash
xattr -cr /Applications/DJBOX.app
```

(Die App ist nicht von Apple notarisiert; der Befehl entfernt die Download-Quarantäne.) Jeder Push baut und testet die App automatisch neu.

## Aus dem Quellcode starten

Voraussetzung: [Node.js](https://nodejs.org) 20 oder neuer (z. B. `brew install node`).

```bash
git clone <dieses Repo> djbox && cd djbox
npm install
npm start
```

### Als echte App (`DJBOX.app` / `.dmg`) bauen

```bash
npm run dist          # Universal (Apple Silicon + Intel) → dist/DJBOX-1.0.0-universal.dmg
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
node scripts/e2e.mjs             # startet die echte App und testet Import, Play, Sync, Loops, Aufnahme
```

## Grenzen (aktueller Stand)

- Zwei Decks (keine 4-Deck-Ansicht), keine Stems, kein Streaming-Dienst
- MIDI wird per Learn zugeordnet; fertige Controller-Mappings und Jog-Wheels über MIDI gibt es noch nicht
- Kopfhörer-Cue nutzt ein zweites Ausgabegerät (Multikanal-Interfaces mit Kanal 3/4 werden noch nicht direkt angesprochen)
- Keine Rekordbox-/Serato-/Traktor-Bibliotheksimporte
