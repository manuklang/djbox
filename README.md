<p align="center"><img src="native/Resources/AppIcon-1024.png" width="128" alt="Icon von DJBOX: weißer Origami-Vogel auf einer Schallplatte"></p>

# DJBOX

DJBOX ist eine DJ-Software für den Mac mit zwei Decks, Mixer, Sync, Hot Cues, Loops, Effekten und einem Auto-Mix, der
Übergänge selbst fährt. Die App ist nativ in Swift geschrieben und arbeitet mit
[Auto-Tagger](https://github.com/manuklang/auto-tagger-) zusammen, der deine Tracks taggt.

[Webseite](https://manuklang.github.io/djbox/) | [Download](https://github.com/manuklang/djbox/releases/tag/native-latest) | [Änderungen](CHANGELOG.md)

![DJBOX mit zwei Decks, Mixer und Bibliothek](site/assets/screens/djbox-decks.webp)

## Installieren

1. DMG vom [neuesten Build](https://github.com/manuklang/djbox/releases/tag/native-latest) laden und DJBOX in den
   Programme-Ordner ziehen. Du brauchst macOS 14 oder neuer; Apple-Chips und Intel werden unterstützt.
2. Die App ist nicht von Apple notarisiert. Einmal im Terminal freigeben:

   ```bash
   xattr -cr /Applications/DJBOX.app
   ```

Hast du „DJBOX Native“ benutzt? Das ist dieselbe App unter neuem Namen; Bibliothek und Einstellungen bleiben erhalten.
Die ältere [DJBOX (Electron)](docs/ELECTRON.md) heißt im Programme-Ordner ebenfalls `DJBOX.app`. Benenne sie vorher um,
wenn du beide behalten willst.

## DJBOX auf iPad und iPhone

Dieselbe App läuft auch auf iPad und iPhone (iOS/iPadOS 17 oder neuer, Querformat): Decks, Mixer, Sync, Auto-Mix,
Hot Cues, Loops, Effekte, Aufnahme, DDJ-GRV6 und MIDI-Learn per USB-Controller. Es ist derselbe Swift-Code wie auf dem
Mac. Auf dem iPhone gibt es ein kompaktes Layout: zwei Decks mit Jog-Wheel, vier Hot Cues und Loops, ein schmaler Mixer,
die Bibliothek öffnet sich über *Bibliothek* als eigenes Fenster.

**Installieren:** Apple lässt Apps außerhalb des App Stores nur mit einer Signatur aufs Gerät. Es gibt zwei Wege:

- **Ohne Programmierkenntnisse:** `DJBOX-iOS-…-unsigned.ipa` vom
  [neuesten iOS-Build](https://github.com/manuklang/djbox/releases/tag/ios-latest) laden und mit
  [Sideloadly](https://sideloadly.io) oder [AltStore](https://altstore.io) und deiner Apple-ID auf iPad oder iPhone
  bringen. Mit einer kostenlosen Apple-ID muss die App alle 7 Tage neu signiert werden.
- **Mit Xcode:** `brew install xcodegen`, dann `cd native/iOS && xcodegen && open DJBOX-iOS.xcodeproj`. In Xcode unter
  *Signing & Capabilities* dein Team wählen, Gerät anschließen und auf Run klicken.

**Musik aufs Gerät:** In DJBOX *Dateien importieren* (iPhone: *Bibliothek › +*) tippen und Songs oder Ordner aus der
Dateien-App wählen. Oder die Musik in der Dateien-App (oder im Finder bei angeschlossenem Gerät) in den Ordner
*DJBOX › Musik* legen; DJBOX nimmt sie beim nächsten Öffnen auf. Aufnahmen landen in *DJBOX › Aufnahmen*.

**Nur auf dem Mac:** Ableton Link (braucht auf iPad und iPhone eine Sondergenehmigung von Apple), der Import aus
Rekordbox, Traktor und Serato, die Verbindung mit Auto-Tagger und die Tastaturkürzel.

## Loslegen

1. Dateien oder Ordner in die Bibliothek ziehen. BPM, Beatgrid, Tonart und Wellenform werden im Hintergrund analysiert.
2. Einen Track doppelt anklicken oder auf ein Deck ziehen.
3. Play auf Deck A, **SYNC** auf Deck B, dann mit EQ, Filter und Crossfader überblenden. Oder **AUTO-MIX** einschalten.

| Auto-Mix | MIDI-Learn |
|---|---|
| ![Auto-Mix während eines Übergangs](site/assets/screens/djbox-automix.webp) | ![Fenster MIDI-Learn mit Zuweisungen](site/assets/screens/djbox-midi.webp) |

## Verbindung mit Auto-Tagger

Sind DJBOX ab 1.2 und [Auto-Tagger](https://github.com/manuklang/auto-tagger-) ab 1.3 installiert, finden sie sich von
selbst. Alles bleibt auf deinem Mac.

| Richtung | Was passiert |
|---|---|
| DJBOX zu Auto-Tagger | `⇧⌘T` oder Rechtsklick öffnet die ausgewählten Tracks im Auto-Tagger. |
| Auto-Tagger zu DJBOX | Gespeicherte Titel, Künstler, Alben und Genres erscheinen in der Bibliothek, auch wenn DJBOX beim Speichern geschlossen war. |
| Auto-Tagger zu DJBOX | `⇧⌘D` im Auto-Tagger schickt Tracks in die Sammlung. Ein einzelner Track lädt in ein leeres Deck, ein geladenes Deck wird nie ersetzt. |
| DJBOX zu Auto-Tagger | Deine Hot Cues erscheinen dort auf der Wellenform, wenn weder die Datei noch ein rekordbox-Export Cues enthält. |

Leerst du ein Feld im Auto-Tagger, behält DJBOX den alten Wert.

## Funktionen

- Eigene Audio-Engine auf `AVAudioEngine`: Echtzeit-Player mit Loops und Scratch, Key Lock über Apples Time-Pitch, 3-Band-EQ mit Kill, Filter, Echo/Reverb, Peak-Limiter, WAV-Aufnahme
- Gleiche Analyse (BPM, Beatgrid, Tonart, Wellenform) und **gleiches Bibliotheksformat** wie die Electron-App – „Bibliothek aus DJBOX (Electron) übernehmen“ holt Tracks, Analysen, Hot Cues und Playlists
- Zwei Decks mit Wellenformen, Jog-Wheels, Hot Cues, Loops, Beat Jump, Sync, Tastaturkürzeln; Bibliothek mit Suche, Sortierung und Playlists
- Liest alle Formate von macOS direkt (inkl. AIFF und ALAC)
- **Auto-Mix** wie in der Electron-App: wählt den nächsten Track nach Tonart, Tempo und Energie (oder in Listen-Reihenfolge), plant den Übergang aus Intro/Outro beider Tracks und fährt EQ (Bass-Swap auf der Phrase), Mitten/Höhen, Filter, Fader bzw. Echo-Out live – die Regler bewegen sich sichtbar. Oben in der Leiste: AUTO-MIX, MIX JETZT, nächsten Track tauschen (⌘⇧A / ⌘⇧M)
- **AlphaTheta DDJ-GRV6** über CoreMIDI: wird automatisch erkannt (auch beim Einstecken), gleiches Mapping wie die Electron-Version inkl. 14-Bit-Mixer, Soft Takeover, Jog-Scratch/Bend, Pads (Hot Cue, Beat Jump, Beat Loop), Beat FX und LED-Rückmeldung (Play/Cue/Sync/Loop/Pads/VU). Menü *Controller*: Tempo-Fader umkehren
- **Ableton Link** (eigene Swift-Implementierung des Link-Protokolls auf BSD-Sockets, kompatibel mit Live, Traktor, Rekordbox, iOS-Apps und der Electron-Version): Master-Deck folgt Tempo und Takt der Session, Pitch-Änderungen gehen ins Netz; Taste **LINK** oben (⌘⇧L)
- **Bibliothek importieren** aus Rekordbox (XML), Traktor (collection.nml, wird automatisch gefunden) und Serato (database V2, Crates, Cue-Punkte aus „Serato Markers2“): Beatgrids, Tonarten, Hot Cues mit Farben, Memory-Cues, Loops, Bewertungen und Playlists
- **MIDI-Learn für jeden Controller**: alle angeschlossenen MIDI-Geräte werden erkannt; im Fenster *MIDI-Learn* (Klick auf die MIDI-Anzeige oben oder ⌘⇧K) Funktion wählen, „Lernen“, Regler bewegen – fertig. Über 70 Funktionen (Transport, Hot Cues, Loops, Beat Jump, Pitch, Jog, EQ/Filter/Fader, Crossfader, FX, Browse/Load, Auto-Mix, Link, Aufnahme), Fader per CC oder 14-Bit-Pitch-Bend, Encoder (Zweierkomplement oder um 64 zentriert) werden automatisch erkannt, Soft Takeover, MIDI-Monitor; die Zuweisungen werden gespeichert
- **Helle oder dunkle Bibliothek**, umschaltbar im Menü *Darstellung*

## Stand der Tests

- Die Controller-Belegung ist mit simulierten MIDI-Signalen geprüft, nicht mit echten Geräten.
- Ableton Link ist zwischen DJBOX-Instanzen geprüft, noch nicht mit Ableton Live.
- Zwei Decks, keine Stems und keine Streaming-Dienste.

## Selbst bauen

```bash
cd native && swift test && bash build-app.sh
```

Du brauchst Xcode 16 oder neuer. GitHub Actions testet jede Änderung samt Selbsttest der fertigen App auf einem Mac
und in den Simulatoren für iPad und iPhone.

| Ordner | Inhalt |
|---|---|
| `native/` | DJBOX in Swift (Mac, iPad und iPhone) |
| `native/iOS/` | iPad- und iPhone-Projekt (XcodeGen), teilt den Code mit dem Mac |
| `main/`, `renderer/`, `scripts/` | [DJBOX (Electron)](docs/ELECTRON.md) |
| `site/` | Webseiten für DJBOX und Auto-Tagger |

## Lizenz

MIT, siehe [LICENSE](LICENSE). © 2026 Manuel Michel. Die Schrift Rubik steht unter der SIL Open Font License.
