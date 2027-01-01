#if os(iOS)
import SwiftUI
import UIKit
import DJBOXCore

/// DJBOX on the iPhone: the same engine, decks and Auto-Mix as on the iPad, laid out for a landscape phone screen
/// (about 850 × 390 points). The library opens as a full-screen sheet.
struct CompactContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var showLibrary = false

    var body: some View {
        VStack(spacing: 5) {
            CompactTopBar(showLibrary: $showLibrary)
            VStack(spacing: 2) {
                ForEach(model.decks) { d in
                    ZoomWaveform(deck: d, zoom: model.zoom, accent: Theme.deckColors[d.index])
                        .frame(height: 38)
                        .overlay(alignment: .topLeading) {
                            Text(d.name).font(.rubik(9, .semibold)).foregroundStyle(Theme.night)
                                .frame(width: 15, height: 15).background(Theme.deckColors[d.index], in: .circle).padding(4)
                        }
                }
            }
            .padding(.vertical, 2)
            .background(Theme.well)
            .clipShape(.rect(cornerRadius: 12))
            HStack(spacing: 6) {
                CompactDeckView(deck: model.decks[0], showLibrary: $showLibrary)
                CompactMixerView().frame(width: 168)
                CompactDeckView(deck: model.decks[1], showLibrary: $showLibrary)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 6)
        .padding(.top, 6).padding(.bottom, 8)
        .font(.rubik(12))
        .foregroundStyle(Theme.text)
        .background { ShellBackground().ignoresSafeArea() }
        .ignoresSafeArea(.container, edges: .vertical)
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) {
            if let t = model.toast {
                Text(t).font(.rubik(12, .medium)).padding(.horizontal, 16).frame(height: 32)
                    .background(Theme.accent, in: .capsule)
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 3)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.toast)
        .sheet(isPresented: $showLibrary) { CompactLibrary().environmentObject(model) }
        .sheet(isPresented: $model.showMIDILearn) { if let midi = model.midi { MIDILearnView(midi: midi) } }
    }
}

// MARK: - top bar

struct CompactTopBar: View {
    @EnvironmentObject var model: AppModel
    @Binding var showLibrary: Bool

    var body: some View {
        HStack(spacing: 6) {
            LogoMark().frame(width: 22, height: 22).shadow(color: Theme.magenta.opacity(0.8), radius: 6)
            CompactAutoMix(automix: model.automix)
            Spacer(minLength: 4)
            TimelineView(.animation(minimumInterval: 0.2)) { _ in
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(model.master.map { String(format: "%.1f", $0.currentBpm()) } ?? "–").font(.rubik(14, .medium))
                    Text("BPM").font(.rubik(8, .semibold)).foregroundStyle(Theme.text3)
                }
                .padding(.horizontal, 10).frame(height: 26)
                .background(Theme.well, in: .capsule)
            }
            Spacer(minLength: 4)
            Button { showLibrary = true } label: {
                HStack(spacing: 4) { Image(systemName: "music.note.list"); Text("Bibliothek") }
            }
            .buttonStyle(DJButtonStyle(fill: false)).fixedSize()
            if let midi = model.midi {
                Button { model.showMIDILearn = true } label: {
                    HStack(spacing: 4) {
                        Circle().fill(midi.deviceName != nil ? Theme.green : Theme.text3.opacity(0.5)).frame(width: 6, height: 6)
                        Text("MIDI")
                    }
                }
                .buttonStyle(DJButtonStyle(fill: false)).fixedSize()
            }
            Button { model.toggleRecording() } label: {
                HStack(spacing: 4) {
                    Circle().fill(model.recording ? Theme.red : Theme.red.opacity(0.55)).frame(width: 7, height: 7)
                    Text("REC")
                }
            }
            .buttonStyle(DJButtonStyle(active: model.recording, color: Theme.red, fill: false)).fixedSize()
        }
        .frame(height: 28)
    }
}

struct CompactAutoMix: View {
    @ObservedObject var automix: AutoMix

    var body: some View {
        HStack(spacing: 5) {
            Button { automix.toggle() } label: {
                HStack(spacing: 3) { Image(systemName: "wand.and.stars"); Text("AUTO-MIX") }
            }
            .buttonStyle(DJButtonStyle(active: automix.enabled, color: Theme.purple, fill: false)).fixedSize()
            if automix.enabled {
                TimelineView(.animation(minimumInterval: 0.25)) { _ in
                    Text(automix.statusText).font(.rubik(10, .semibold)).lineLimit(1).frame(width: 96, alignment: .leading)
                }
                Button("MIX") { automix.mixNow() }.buttonStyle(DJButtonStyle(fill: false)).fixedSize()
                    .disabled(automix.state != .waiting)
            }
        }
    }
}

// MARK: - deck

struct CompactDeckView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var deck: Deck
    @Binding var showLibrary: Bool

    var accent: Color { Theme.deckColors[deck.index] }

    var body: some View {
        VStack(spacing: 4) {
            header
            OverviewWaveform(deck: deck, accent: accent)
                .frame(height: 20)
                .background(Theme.well)
                .clipShape(.rect(cornerRadius: 6))
            HStack(spacing: 6) {
                transport.frame(width: 48)
                JogWheel(deck: deck, accent: accent).frame(maxWidth: 150, maxHeight: 150)
                pitch.frame(width: 26)
            }
            .frame(maxHeight: .infinity)
            pads
        }
        .padding(7)
        .background(Theme.panel, in: .rect(cornerRadius: 14))
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(deck.name).font(.rubik(11, .semibold)).foregroundStyle(Theme.night)
                .frame(width: 20, height: 20).background(accent, in: .circle)
            Button { showLibrary = true } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(deck.loading ? "Lade …" : (deck.track?.title ?? "Track laden"))
                        .font(.rubik(11, .medium)).lineLimit(1)
                        .foregroundStyle(deck.track == nil ? Theme.text3 : Theme.text)
                    Text(deck.track.map { $0.artist.isEmpty ? "—" : $0.artist } ?? "Bibliothek öffnen")
                        .font(.rubik(9)).foregroundStyle(Theme.text3).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Text(deck.analysis?.camelot ?? "").font(.rubik(11, .semibold))
                .foregroundStyle(Theme.camelotColor(deck.analysis?.camelot ?? ""))
            VStack(alignment: .trailing, spacing: -1) {
                Text(deck.bpm() > 0 ? String(format: "%.1f", deck.currentBpm()) : "–").font(.rubik(13, .semibold))
                let pct = (deck.tempoRatio() - 1) * 100
                Text(String(format: "%@%.1f%%", pct >= 0 ? "+" : "", pct)).font(.rubik(8)).foregroundStyle(Theme.text2)
            }
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Theme.well, in: .rect(cornerRadius: 7))
        }
    }

    private var atCue: Bool { deck.loaded && !deck.isPlaying && abs(deck.position() - deck.cuePoint) < 0.03 }

    private var transport: some View {
        VStack(spacing: 6) {
            Button("SYNC") { model.toggleSync(deck) }.buttonStyle(DJButtonStyle(active: deck.syncOn, color: accent))
            Spacer(minLength: 0)
            PressButton(onPress: { deck.cueDown() }, onRelease: { deck.cueUp(); model.persist(deck) }) {
                Text("CUE").font(.rubik(11, .semibold))
                    .foregroundStyle(atCue ? Theme.orange : Theme.text2)
                    .frame(width: 44, height: 44)
                    .background(Theme.panel2, in: .circle)
                    .overlay(Circle().strokeBorder(atCue ? Theme.orange : .clear, lineWidth: 2))
                    .contentShape(.circle)
            }
            Button { model.togglePlay(deck) } label: {
                Image(systemName: deck.isPlaying && !deck.cuePreviewing ? "pause.fill" : "play.fill")
                    .font(.rubik(16))
                    .foregroundStyle(deck.isPlaying ? Theme.night : Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(deck.isPlaying ? Theme.green : .white, in: .circle)
                    .contentShape(.circle)
            }.buttonStyle(.plain)
        }
    }

    private var pitch: some View {
        VStack(spacing: 4) {
            Fader(value: Binding(get: { deck.pitch }, set: { deck.setPitch($0) }), range: -1...1, defaultValue: 0,
                  vertical: true, inverted: true, centerMark: true, color: accent)
            Button("KEY") { deck.keylock.toggle() }
                .buttonStyle(DJButtonStyle(active: deck.keylock, color: Theme.purple))
                .font(.rubik(8, .semibold))
        }
    }

    private var loopLabel: String {
        let b = deck.loop.on ? deck.loop.beats : loopSizes[deck.loopSizeIndex]
        return b >= 1 ? String(Int(b.rounded())) : "1/\(Int((1 / b).rounded()))"
    }

    private var pads: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(0..<4) { i in hotCue(i) }
            }
            HStack(spacing: 4) {
                Button { deck.resizeLoop(0.5) } label: { Text("½").fixedSize() }
                Button { deck.autoLoop() } label: {
                    HStack(spacing: 2) { Image(systemName: "repeat").font(.rubik(8)); Text(loopLabel).fixedSize() }
                }
                .buttonStyle(DJButtonStyle(active: deck.loop.on, color: Theme.green))
                Button { deck.resizeLoop(2) } label: { Text("2×").fixedSize() }
                Button { deck.beatJump(-deck.jumpBeats) } label: { Image(systemName: "backward.end.fill").font(.rubik(8)) }
                Button { deck.beatJump(deck.jumpBeats) } label: { Image(systemName: "forward.end.fill").font(.rubik(8)) }
                Button("FX") { deck.fxOn.toggle() }.buttonStyle(DJButtonStyle(active: deck.fxOn, color: Theme.purple))
            }
            .buttonStyle(DJButtonStyle())
        }
    }

    private func hotCue(_ i: Int) -> some View {
        let c = deck.hotCues[i]
        let color = c.map { Color(hex: $0.color) }
        return Button {
            deck.hotCue(i)
            model.persist(deck)
        } label: {
            Text(String(Array("ABCDEFGH")[i])).font(.rubik(11, .semibold))
                .foregroundStyle(color == nil ? Theme.text3 : .white)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(color?.opacity(0.35) ?? Theme.panel2, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(color ?? .clear))
                .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .contextMenu { if c != nil { Button("Hot Cue löschen", role: .destructive) { deck.deleteHotCue(i); model.persist(deck) } } }
    }
}

// MARK: - mixer

struct CompactMixerView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                CompactChannel(deck: model.decks[0])
                CompactChannel(deck: model.decks[1])
            }
            HStack(spacing: 4) {
                Text("A").font(.rubik(9, .semibold)).foregroundStyle(Theme.deckColors[0])
                Fader(value: $model.crossfader, range: -1...1, defaultValue: 0, vertical: false, centerMark: true, color: Theme.text2)
                    .frame(height: 24)
                Text("B").font(.rubik(9, .semibold)).foregroundStyle(Theme.deckColors[1])
            }
        }
        .padding(7)
        .frame(maxHeight: .infinity)
        .background(Theme.panel, in: .rect(cornerRadius: 14))
    }
}

struct CompactChannel: View {
    @ObservedObject var deck: Deck
    var accent: Color { Theme.deckColors[deck.index] }

    var body: some View {
        VStack(spacing: 4) {
            Grid(horizontalSpacing: 4, verticalSpacing: 2) {
                GridRow {
                    Knob(value: $deck.high, bipolar: true, color: accent, label: "HI", size: 24)
                    Knob(value: $deck.mid, bipolar: true, color: accent, label: "MID", size: 24)
                }
                GridRow {
                    Knob(value: $deck.low, bipolar: true, color: accent, label: "LOW", size: 24)
                    Knob(value: $deck.filter, range: -1...1, defaultValue: 0, bipolar: true, color: Theme.purple, label: "FILT", size: 24)
                }
            }
            HStack(spacing: 4) {
                Meter(peak: { (deck.peakL, deck.peakR) }).frame(width: 7)
                Fader(value: $deck.fader, defaultValue: 1, color: accent).frame(width: 24)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity)
        .padding(4)
        .background(Theme.panel, in: .rect(cornerRadius: 10))
    }
}

// MARK: - library

struct CompactLibrary: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private var title: String {
        switch model.view {
        case .collection: "Sammlung"
        case .history: "Verlauf"
        case let .playlist(id): model.playlists.first { $0.id == id }?.name ?? "Playlist"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if model.tracks.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Deine Bibliothek ist leer").font(.rubik(16, .medium))
                        Text("Importiere Musik aus der Dateien-App – oder lege sie dort in „DJBOX › Musik“.")
                            .font(.rubik(13)).foregroundStyle(.secondary)
                        Button("Dateien wählen") { model.importFiles() }.buttonStyle(PillButtonStyle(prominent: true))
                    }
                    .padding(.vertical, 8)
                }
                ForEach(model.visibleTracks) { t in row(t) }
            }
            .listStyle(.plain)
            .searchable(text: $model.search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Titel, Künstler, BPM, Key")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Ansicht", selection: $model.view) {
                            Text("Sammlung").tag(LibraryView.collection)
                            Text("Verlauf").tag(LibraryView.history)
                            ForEach(model.playlists) { p in Text(p.name).tag(LibraryView.playlist(p.id)) }
                        }
                    } label: { Label("Ansicht", systemImage: "line.3.horizontal.decrease.circle") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.importFiles() } label: { Label("Importieren", systemImage: "plus") }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .fileImporter(isPresented: $model.showFileImporter, allowedContentTypes: [.audio, .folder], allowsMultipleSelection: true) { result in
                if case let .success(urls) = result { model.importPicked(urls) }
            }
        }
        .tint(Theme.accent)
        .font(.rubik(14))
    }

    private func row(_ t: Track) -> some View {
        let onDeck = model.decks.first { $0.track?.id == t.id }
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if let d = onDeck {
                        Text(d.name).font(.rubik(9, .semibold)).foregroundStyle(Theme.night)
                            .frame(width: 15, height: 15).background(Theme.deckColors[d.index], in: .circle)
                    }
                    Text(t.title).font(.rubik(14, .medium)).lineLimit(1)
                }
                Text(t.artist.isEmpty ? "—" : t.artist).font(.rubik(12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(t.bpm > 0 ? String(format: "%.1f", t.bpm) : (t.error != nil ? "!" : "…"))
                .font(.rubik(12)).foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
            Text(t.camelot).font(.rubik(10, .semibold)).foregroundStyle(Theme.night)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(t.camelot.isEmpty ? Color.clear : Theme.camelotColor(t.camelot), in: .capsule)
                .frame(width: 40)
            ForEach(model.decks) { d in
                Button {
                    model.loadTrack(t, deck: d.index)
                    dismiss()
                } label: {
                    Text(d.name).font(.rubik(12, .semibold)).foregroundStyle(Theme.night)
                        .frame(width: 36, height: 30).background(Theme.deckColors[d.index], in: .capsule)
                }
                .buttonStyle(.plain)
                .disabled(d.isPlaying)
                .opacity(d.isPlaying ? 0.35 : 1)
            }
        }
        .swipeActions {
            Button("Entfernen", role: .destructive) { model.removeTracks([t.id]) }
        }
    }
}
#endif
