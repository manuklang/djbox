import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import UniformTypeIdentifiers
import DJBOXCore

struct LibraryPane: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("darkLibrary") private var darkLibrary = false
    @State private var newPlaylistName = ""
    @State private var askingName = false
    @State private var pendingTrackIds: [String] = []
    @State private var renaming: Playlist?

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 200)
            VStack(spacing: 0) {
                toolbar
                table
            }
            .background(darkLibrary ? Theme.darkCard : Theme.card)
            .clipShape(.rect(cornerRadius: 22))
            .foregroundStyle(darkLibrary ? Theme.text : Theme.ink)
            .environment(\.colorScheme, darkLibrary ? .dark : .light)
            .padding(.trailing, 8).padding(.bottom, 8)
        }
        .sheet(isPresented: $askingName) { nameSheet }
        .dropDestination(for: URL.self) { urls, _ in
            var pl: String? = nil
            if case let .playlist(id) = model.view { pl = id }
            #if os(iOS)
            model.importPicked(urls)
            #else
            model.addURLs(urls, toPlaylist: pl)
            #endif
            return true
        }
    }

    // MARK: sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            sideItem("Sammlung", icon: "music.note.list", view: .collection, count: model.tracks.count)
            sideItem("Verlauf", icon: "clock.arrow.circlepath", view: .history, count: nil)
            HStack {
                Text("Playlists").font(.rubik(12, .medium)).foregroundStyle(Theme.text3)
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
            Button { model.importFiles() } label: { Text("Dateien importieren …").frame(maxWidth: .infinity) }
                .buttonStyle(PillButtonStyle(prominent: true, height: 28)).help("Musikdateien oder Ordner importieren").padding(.bottom, 4)
            #if os(macOS)
            Menu {
                Button("Rekordbox (XML-Export) …") { model.importLibrary(.rekordbox) }
                Button("Traktor (collection.nml)") { model.importLibrary(.traktor) }
                Button("Serato (Datenbank + Crates)") { model.importLibrary(.serato) }
                Divider()
                Button("DJBOX (Electron)") { model.importFromElectronDJBOX() }
            } label: {
                Text(model.importing.map { "\($0) wird importiert …" } ?? "Bibliothek importieren ▾")
                    .font(.rubik(12, .medium)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .background(.white.opacity(0.16), in: .capsule)
                    .contentShape(.capsule)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .help("Tracks, Beatgrids, Hot Cues, Tonarten und Playlists aus Rekordbox, Traktor, Serato oder DJBOX übernehmen")
            #endif
        }
        .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 12)
    }

    private func sideItem(_ name: String, icon: String, view: LibraryView, count: Int?) -> some View {
        Button { model.view = view } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 14).foregroundStyle(Theme.text3)
                Text(name).lineLimit(1)
                Spacer()
                if let count { Text("\(count)").font(.rubik(10)).foregroundStyle(Theme.text3) }
            }
            .padding(.horizontal, 10).frame(height: 30)
            .foregroundStyle(model.view == view ? Theme.text : Theme.text2)
            .background(model.view == view ? Color.white.opacity(0.14) : .clear, in: .rect(cornerRadius: 10))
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
            Text(renaming == nil ? "Neue Playlist" : "Playlist umbenennen").font(.rubik(18, .medium))
            TextField("Name", text: $newPlaylistName).textFieldStyle(.roundedBorder).frame(width: 300)
                .onSubmit(commitName)
            HStack {
                Spacer()
                Button("Abbrechen") { askingName = false; renaming = nil }.keyboardShortcut(.cancelAction).buttonStyle(PillButtonStyle())
                Button(renaming == nil ? "Erstellen" : "Umbenennen", action: commitName)
                    .keyboardShortcut(.defaultAction).buttonStyle(PillButtonStyle(prominent: true))
                    .disabled(newPlaylistName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .background(Theme.shell)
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
        HStack(spacing: 12) {
            Text(title).font(.rubik(20, .medium)).lineLimit(1).accessibilityAddTraits(.isHeader)
            Text("\(model.visibleTracks.count) Tracks").font(.rubik(12)).libraryText(secondary: true).fixedSize()
            if !model.analysisStatus.isEmpty {
                ProgressView().controlSize(.mini)
                Text(model.analysisStatus).font(.rubik(11)).libraryText(secondary: true)
            }
            Spacer()
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").libraryText(secondary: true)
                TextField("Titel, Künstler, Genre, BPM, Key", text: $model.search).textFieldStyle(.plain)
            }
            .padding(.horizontal, 12).frame(height: 30).frame(maxWidth: 300)
            .background((darkLibrary ? Color.white : Theme.accent).opacity(0.08), in: .capsule)
        }
        .padding(.horizontal, 18).frame(height: 46)
    }

    private var title: String {
        switch model.view {
        case .collection: "Sammlung"
        case .history: "Verlauf"
        case let .playlist(id): model.playlists.first { $0.id == id }?.name ?? "Playlist"
        }
    }

    private var table: some View {
        Table(model.visibleTracks, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Titel", value: \.title) { t in
                TitleCell(title: t.title, deck: model.decks.first { $0.track?.id == t.id })
                    .draggable(t.id)
            }
            .width(min: 140, ideal: 260)
            TableColumn("Künstler", value: \.artist) { t in Text(t.artist).libraryText(secondary: true) }
                .width(min: 100, ideal: 180)
            TableColumn("BPM", value: \.bpm) { t in
                Text(t.bpm > 0 ? String(format: "%.1f", t.bpm) : (t.error != nil ? "!" : "…"))
                    .font(.rubik(11)).libraryText(secondary: true, warning: t.error != nil)
            }
            .width(60)
            TableColumn("Key", value: \.camelot) { t in
                if !t.camelot.isEmpty {
                    Text(t.camelot).font(.rubik(10, .semibold)).foregroundStyle(Theme.night)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Theme.camelotColor(t.camelot), in: .capsule)
                }
            }
            .width(54)
            TableColumn("Zeit", value: \.duration) { t in
                Text(t.duration > 0 ? timeString(t.duration) : "").font(.rubik(11)).libraryText(secondary: true)
            }
            .width(54)
            TableColumn("Genre", value: \.genre) { t in Text(t.genre).libraryText(secondary: true) }
                .width(min: 60, ideal: 110)
            TableColumn("▶", value: \.plays) { t in Text(t.plays > 0 ? "\(t.plays)" : "").libraryText(secondary: true) }
                .width(34)
        }
        .font(.rubik(13))
        .scrollContentBackground(.hidden)
        #if os(macOS)
        .alternatingRowBackgrounds(.disabled)
        #endif
        .tint(Theme.accent)
        .contextMenu(forSelectionType: Track.ID.self) { ids in
            if let id = ids.first, let t = model.track(id) {
                Button("In Deck A laden") { model.loadTrack(t, deck: 0) }
                Button("In Deck B laden") { model.loadTrack(t, deck: 1) }
                Divider()
                ForEach(model.playlists) { p in
                    Button("Zu „\(p.name)“ hinzufügen") { model.addToPlaylist(p.id, Array(ids)) }
                }
                #if os(macOS)
                Button(ids.count == 1 ? "Im Auto-Tagger bearbeiten" : "\(ids.count) Tracks im Auto-Tagger bearbeiten") { model.openInAutoTagger(ids) }
                #endif
                Button("Neue Playlist aus Auswahl …") { pendingTrackIds = Array(ids); renaming = nil; newPlaylistName = uniqueName(); askingName = true }
                #if os(macOS)
                if let path = t.path {
                    Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                }
                #endif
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
                    LogoMark(color: Theme.accent).frame(width: 44, height: 44)
                    Text("Deine Bibliothek ist leer").font(.rubik(18, .medium))
                    Text(Platform.isPad ? "Importiere Musik aus der Dateien-App – oder lege sie dort in „DJBOX › Musik“." : "Ziehe Musikdateien oder Ordner hierher – oder importiere sie.").libraryText(secondary: true)
                    HStack {
                        Button("Dateien oder Ordner wählen") { model.importFiles() }.buttonStyle(PillButtonStyle(prominent: true))
                        #if os(macOS)
                        Menu("Bibliothek importieren") {
                            Button("Rekordbox (XML-Export) …") { model.importLibrary(.rekordbox) }
                            Button("Traktor") { model.importLibrary(.traktor) }
                            Button("Serato") { model.importLibrary(.serato) }
                            Button("DJBOX (Electron)") { model.importFromElectronDJBOX() }
                        }.menuStyle(.button).buttonStyle(PillButtonStyle()).fixedSize()
                        #endif
                    }
                    Text("MP3 · WAV · AIFF · FLAC · ALAC · M4A/AAC").font(.rubik(10)).libraryText(secondary: true)
                }
            }
        }
    }
}

/// Track title with a mark for the deck it is loaded in.
private struct TitleCell: View {
    let title: String
    let deck: Deck?

    var body: some View {
        HStack(spacing: 6) {
            if let deck {
                Text(deck.name).font(.rubik(10, .semibold)).foregroundStyle(Theme.night)
                    .frame(width: 17, height: 17).background(Theme.deckColors[deck.index], in: .circle)
            }
            Text(title).font(.rubik(13, .medium)).libraryText().lineLimit(1)
        }
    }
}

private extension View {
    func libraryText(secondary: Bool = false, warning: Bool = false) -> some View {
        modifier(LibraryText(secondary: secondary, warning: warning))
    }
}

/// Text on the library card; white in a selected row.
private struct LibraryText: ViewModifier {
    let secondary: Bool
    let warning: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.backgroundProminence) private var prominence

    func body(content: Content) -> some View { content.foregroundStyle(color) }

    private var color: Color {
        if prominence == .increased { return .white }
        if warning { return scheme == .dark ? Theme.red : Theme.cardRed }
        if scheme == .dark { return secondary ? Theme.text2 : Theme.text }
        return secondary ? Theme.inkSecondary : Theme.ink
    }
}
