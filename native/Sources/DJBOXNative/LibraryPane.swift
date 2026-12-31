import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DJBOXCore

struct LibraryPane: View {
    @EnvironmentObject var model: AppModel
    @State private var newPlaylistName = ""
    @State private var askingName = false
    @State private var pendingTrackIds: [String] = []
    @State private var renaming: Playlist?

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 190)
            Divider().overlay(Theme.line)
            VStack(spacing: 0) {
                toolbar
                table
            }
        }
        .background(Theme.panel)
        .sheet(isPresented: $askingName) { nameSheet }
        .dropDestination(for: URL.self) { urls, _ in
            var pl: String? = nil
            if case let .playlist(id) = model.view { pl = id }
            model.addURLs(urls, toPlaylist: pl)
            return true
        }
    }

    // MARK: sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            sideItem("Sammlung", icon: "music.note.list", view: .collection, count: model.tracks.count)
            sideItem("Verlauf", icon: "clock.arrow.circlepath", view: .history, count: nil)
            HStack {
                Text("PLAYLISTS").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.text3)
                Spacer()
                Button { pendingTrackIds = []; newPlaylistName = uniqueName(); askingName = true } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless).help("Neue Playlist")
            }
            .padding(.horizontal, 8).padding(.top, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(model.playlists) { p in
                        sideItem(p.name, icon: "list.bullet", view: .playlist(p.id), count: p.trackIds.count)
                            .dropDestination(for: String.self) { ids, _ in model.addToPlaylist(p.id, ids); return true }
                            .contextMenu {
                                Button("Umbenennen …") { renaming = p; newPlaylistName = p.name; askingName = true }
                                Button("Playlist löschen", role: .destructive) {
                                    model.playlists.removeAll { $0.id == p.id }
                                    if model.view == .playlist(p.id) { model.view = .collection }
                                    model.scheduleSave()
                                }
                            }
                    }
                }
            }
            Spacer(minLength: 4)
            Divider().overlay(Theme.line)
            Button("Dateien / Ordner importieren …") { model.importFiles() }.buttonStyle(DJButtonStyle()).frame(maxWidth: .infinity)
            Menu {
                Button("Rekordbox (XML-Export) …") { model.importLibrary(.rekordbox) }
                Button("Traktor (collection.nml)") { model.importLibrary(.traktor) }
                Button("Serato (Datenbank + Crates)") { model.importLibrary(.serato) }
                Divider()
                Button("DJBOX (Electron-Version)") { model.importFromElectronDJBOX() }
            } label: {
                Text(model.importing.map { "\($0) wird importiert …" } ?? "Bibliothek importieren ▾")
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.text2)
                    .frame(maxWidth: .infinity, minHeight: 22)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Theme.panel2))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.line2))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .help("Tracks, Beatgrids, Hot Cues, Tonarten und Playlists aus Rekordbox, Traktor, Serato oder DJBOX übernehmen")
        }
        .padding(8)
        .background(Color(hex: "10131a"))
    }

    private func sideItem(_ name: String, icon: String, view: LibraryView, count: Int?) -> some View {
        Button { model.view = view } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 14).foregroundStyle(Theme.text3)
                Text(name).lineLimit(1)
                Spacer()
                if let count { Text("\(count)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.text3) }
            }
            .padding(.horizontal, 8).frame(height: 26)
            .foregroundStyle(model.view == view ? Theme.text : Theme.text2)
            .background(RoundedRectangle(cornerRadius: 5).fill(model.view == view ? Theme.panel3 : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func uniqueName(_ base: String = "Neue Playlist") -> String {
        let names = Set(model.playlists.map { $0.name.lowercased() })
        if !names.contains(base.lowercased()) { return base }
        var i = 2
        while names.contains("\(base) \(i)".lowercased()) { i += 1 }
        return "\(base) \(i)"
    }

    private var nameSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(renaming == nil ? "Neue Playlist" : "Playlist umbenennen").font(.headline)
            TextField("Name", text: $newPlaylistName).textFieldStyle(.roundedBorder).frame(width: 300)
                .onSubmit(commitName)
            HStack {
                Spacer()
                Button("Abbrechen") { askingName = false; renaming = nil }.keyboardShortcut(.cancelAction)
                Button(renaming == nil ? "Erstellen" : "Umbenennen", action: commitName)
                    .keyboardShortcut(.defaultAction)
                    .disabled(newPlaylistName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
    }

    private func commitName() {
        let name = newPlaylistName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if let r = renaming, let i = model.playlists.firstIndex(where: { $0.id == r.id }) {
            model.playlists[i].name = name
            model.scheduleSave()
        } else {
            model.createPlaylist(name, trackIds: pendingTrackIds)
        }
        renaming = nil
        askingName = false
    }

    // MARK: toolbar + table

    private var toolbar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.text3)
            TextField("Suchen: Titel, Künstler, Genre, BPM, Key …", text: $model.search)
                .textFieldStyle(.plain).frame(maxWidth: 340)
            if !model.analysisStatus.isEmpty {
                ProgressView().controlSize(.mini)
                Text(model.analysisStatus).font(.system(size: 11)).foregroundStyle(Theme.text3)
            }
            Spacer()
            Text("\(model.visibleTracks.count) Tracks").font(.system(size: 11)).foregroundStyle(Theme.text3)
        }
        .padding(.horizontal, 10).frame(height: 34)
        .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)
    }

    private var table: some View {
        Table(model.visibleTracks, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Titel", value: \.title) { t in
                Text(t.title).fontWeight(.medium)
                    .foregroundStyle(model.decks.contains { $0.track?.id == t.id } ? Theme.deckColors[0] : Theme.text)
                    .draggable(t.id)
            }
            .width(min: 140, ideal: 260)
            TableColumn("Künstler", value: \.artist) { t in Text(t.artist).foregroundStyle(Theme.text2) }
                .width(min: 100, ideal: 180)
            TableColumn("BPM", value: \.bpm) { t in
                Text(t.bpm > 0 ? String(format: "%.1f", t.bpm) : (t.error != nil ? "!" : "…"))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(t.error != nil ? Theme.red : Theme.text2)
            }
            .width(60)
            TableColumn("Key", value: \.camelot) { t in
                if !t.camelot.isEmpty {
                    Text(t.camelot).font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.black)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Theme.camelotColor(t.camelot)))
                }
            }
            .width(54)
            TableColumn("Zeit", value: \.duration) { t in
                Text(t.duration > 0 ? timeString(t.duration) : "").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text2)
            }
            .width(54)
            TableColumn("Genre", value: \.genre) { t in Text(t.genre).foregroundStyle(Theme.text2) }
                .width(min: 60, ideal: 110)
            TableColumn("▶", value: \.plays) { t in Text(t.plays > 0 ? "\(t.plays)" : "").foregroundStyle(Theme.text3) }
                .width(34)
        }
        .contextMenu(forSelectionType: Track.ID.self) { ids in
            if let id = ids.first, let t = model.track(id) {
                Button("In Deck A laden") { model.loadTrack(t, deck: 0) }
                Button("In Deck B laden") { model.loadTrack(t, deck: 1) }
                Divider()
                ForEach(model.playlists) { p in
                    Button("Zu „\(p.name)“ hinzufügen") { model.addToPlaylist(p.id, Array(ids)) }
                }
                Button(ids.count == 1 ? "Im Auto-Tagger bearbeiten" : "\(ids.count) Tracks im Auto-Tagger bearbeiten") { model.openInAutoTagger(ids) }
                Button("Neue Playlist aus Auswahl …") { pendingTrackIds = Array(ids); renaming = nil; newPlaylistName = uniqueName(); askingName = true }
                if let path = t.path {
                    Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                }
                Divider()
                if let plId = model.currentPlaylistId {
                    Button("Aus Playlist entfernen") {
                        if let i = model.playlists.firstIndex(where: { $0.id == plId }) {
                            model.playlists[i].trackIds.removeAll { ids.contains($0) }
                            model.scheduleSave()
                        }
                    }
                }
                Button("Aus Sammlung entfernen (\(ids.count))", role: .destructive) { model.removeTracks(ids) }
            }
        } primaryAction: { ids in
            if let id = ids.first, let t = model.track(id) { model.loadTrack(t) }
        }
        .overlay {
            if model.tracks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "music.note").font(.system(size: 28)).foregroundStyle(Theme.text3)
                    Text("Deine Bibliothek ist leer").font(.headline)
                    Text("Ziehe Musikdateien oder Ordner hierher – oder importiere sie.").foregroundStyle(Theme.text2)
                    HStack {
                        Button("Dateien / Ordner wählen") { model.importFiles() }
                        Menu("Bibliothek importieren") {
                            Button("Rekordbox (XML-Export) …") { model.importLibrary(.rekordbox) }
                            Button("Traktor") { model.importLibrary(.traktor) }
                            Button("Serato") { model.importLibrary(.serato) }
                            Button("DJBOX (Electron)") { model.importFromElectronDJBOX() }
                        }.fixedSize()
                    }
                    Text("MP3 · WAV · AIFF · FLAC · ALAC · M4A/AAC").font(.system(size: 10)).foregroundStyle(Theme.text3)
                }
            }
        }
    }
}
