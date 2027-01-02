# Changelog

## Unveröffentlicht

### Neues Logo und App-Icon
- „DJ“ über einem Crossfader, dessen Regler von Deck A (Blau) zu Deck B (Pink) verläuft – auf Mac, iPad, iPhone und der Webseite
- Vorlage `native/Resources/Icon/AppIcon.svg`; `node scripts/make-djbox-icons.mjs` erzeugt daraus alle Icons

### DJBOX für iPad und iPhone (neu)
- **iPhone:** eine App für beide Geräte; auf dem iPhone ein kompaktes Querformat-Layout mit zwei Decks, Jog-Wheels, vier Hot Cues, Loops, schmalem Mixer und der Bibliothek als eigenem Fenster
- Dieselbe App auf dem iPad (iPadOS 17+, Querformat, Vollbild): zwei Decks, Mixer, Sync, Auto-Mix, Hot Cues, Loops, Effekte, Aufnahme, DDJ-GRV6 und MIDI-Learn
- Musik über die Dateien-App importieren oder in den Ordner *DJBOX › Musik* legen; Aufnahmen in *DJBOX › Aufnahmen*
- Spielt im Hintergrund weiter und hält den Bildschirm während eines Sets an
- Mac, iPad und iPhone teilen sich den Swift-Code; jede Änderung wird in den Simulatoren für iPad und iPhone mit demselben Selbsttest geprüft

## 1.3.0

### DJBOX (Swift)
- **Neuer Name:** Die native Version heißt jetzt einfach DJBOX. Bibliothek, Einstellungen und die Verbindung mit Auto-Tagger bleiben erhalten
- **Neues Design** wie im Auto-Tagger: dunkles Indigo mit Magenta, Schrift Rubik, runde Karten und Knöpfe, Bibliothek auf einer hellen Karte
- Neues App-Icon mit dem Kokolores-Vogel
- *Darstellung → Dunkle Bibliothek* schaltet die Bibliothek dunkel, zum Beispiel für den Club
- Fix: In der kleinsten Fenstergröße waren Bedienelemente am Deckrand abgeschnitten
- Fix: Die Restzeit im Jog-Wheel lief beim Abspielen nicht mit
- Standardmenüs auf Deutsch

## 1.2.0

### DJBOX Native (Swift)
- **Verbindung mit Auto-Tagger** (ab 1.3): Tracks per Rechtsklick oder ⇧⌘T im Auto-Tagger bearbeiten; dort gespeicherte Titel, Künstler, Alben und Genres erscheinen automatisch in der Bibliothek, auch wenn DJBOX beim Speichern nicht lief
- Tracks aus dem Auto-Tagger übernehmen: Sie werden ausgewählt, ein einzelner Track landet in einem leeren Deck

## 1.1.0

### DJBOX (Electron)
- MIDI-Mapping für den AlphaTheta **DDJ-GRV6** (14-Bit-Mixer, Soft Takeover, Jog, Pads, Beat FX, LEDs)
- **Auto-Mix** mit Struktur-Analyse (Intro/Outro, Energie), Track-Auswahl nach Tonart/Tempo/Energie und drei Übergängen: Bass-Swap-Blend, Filter-Blend, Echo-Out
- **Bibliotheks-Import** aus Rekordbox (XML), Traktor (collection.nml) und Serato (database V2, Crates, Cue-Punkte)
- **Ableton Link** (eigene Implementierung des Link-Protokolls)
- Fix: „Neue Playlist“ funktioniert in der App (eigener Dialog statt `prompt()`)
- Fix: Absturz beim Start auf macOS (dyld „different Team IDs“) durch vollständige Ad-hoc-Signierung

### DJBOX Native (Swift) – neu
- Native macOS-App mit SwiftUI und AVAudioEngine (Universal, macOS 14+), gleiches Bibliotheksformat wie die Electron-Version
- Zwei Decks mit Key Lock, EQ/Filter/FX, Hot Cues, Loops, Beat Jump, Sync, Aufnahme
- Auto-Mix, DDJ-GRV6-Mapping über CoreMIDI, Ableton Link, Rekordbox/Traktor/Serato-Import
- **MIDI-Learn** für jeden Controller (79 Funktionen, Encoder- und Pitch-Bend-Erkennung, MIDI-Monitor)

## 1.0.0
- Erste Version: zwei Decks, Mixer, Bibliothek mit Analyse (BPM, Beatgrid, Tonart, Wellenform), Playlists, Sync, Effekte, Aufnahme
