#if os(macOS)
import AppKit
#else
import UIKit
#endif
import AVFoundation
import Combine
import DJBOXCore
import UniformTypeIdentifiers

enum LibraryView: Hashable {
    case collection
    case history
    case playlist(String)
}

@MainActor
final class AppModel: ObservableObject {
    let engine: AudioEngine
    var decks: [Deck] { engine.decks }
    let store: LibraryStore

    @Published var tracks: [Track] = []
    @Published var playlists: [Playlist] = []
    @Published var history: [String] = []
    @Published var view: LibraryView = .collection
    @Published var search = ""
    @Published var selection = Set<Track.ID>()
    @Published var sortOrder = [KeyPathComparator(\Track.addedAt, order: .reverse)]
    @Published var analysisStatus = ""
    @Published var toast: String?
    @Published var crossfader: Double = 0 { didSet { applyCrossfader() } }
    @Published var xfCurve = 1 { didSet { applyCrossfader() } }   // 0 dip, 1 smooth, 2 cut
    @Published var masterVolume: Double = 0.8 { didSet { engine.masterVolume = Float(pow(masterVolume, 2) * 1.4) } }
    @Published var autoGain = true
    @Published var recording = false
    @Published var zoom: Double = 110
    @Published var grv6InvertTempo = UserDefaults.standard.bool(forKey: "grv6InvertTempo") {
        didSet { UserDefaults.standard.set(grv6InvertTempo, forKey: "grv6InvertTempo"); midi?.decoder.invertTempo = grv6InvertTempo }
    }
    private(set) var automix: AutoMix!
    private(set) var midi: MIDIController?
    private(set) var link: LinkSync!
    #if os(macOS)
    private(set) var autoTagger: AutoTaggerLink!
    #endif
    /// iPad: shows the Files picker for music.
    @Published var showFileImporter = false
    @Published var importing: String?
    @Published var showMIDILearn = false

    private var queue: [String] = []
    private var analyzing = false
    private var saveWork: DispatchWorkItem?
    private var syncTimer: Timer?
    private var toastWork: DispatchWorkItem?

    init(storeRoot: URL = LibraryStore.defaultRoot) {
        engine = AudioEngine()
        store = LibraryStore(root: storeRoot)
        let lib = store.load()
        tracks = lib.tracks
        playlists = lib.playlists
        engine.masterVolume = Float(pow(masterVolume, 2) * 1.4)
        applyCrossfader()
        for t in tracks where !t.analyzed && t.error == nil { queue.append(t.id) }
        pump()
        automix = AutoMix(app: self)
        midi = MIDIController(app: self)
        link = LinkSync(app: self)
        #if os(macOS)
        autoTagger = AutoTaggerLink(app: self)
        #else
        scanMusicFolder()
        #endif
        syncTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    // MARK: - persistence

    func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            var lib = LibraryFile()
            lib.tracks = self.tracks
            lib.playlists = self.playlists
            self.store.save(lib)
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func showToast(_ s: String) {
        toast = s
        toastWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2, execute: w)
    }

    // MARK: - library

    static let audioExtensions: Set<String> = ["mp3", "wav", "aif", "aiff", "flac", "m4a", "aac", "alac", "caf", "mp4", "ogg", "opus"]

    var currentPlaylistId: String? {
        if case let .playlist(id) = view { return id }
        return nil
    }

    func index(of id: String) -> Int? { tracks.firstIndex { $0.id == id } }
    func track(_ id: String) -> Track? { tracks.first { $0.id == id } }

    var visibleTracks: [Track] {
        var list: [Track]
        switch view {
        case .collection: list = tracks
        case .history: list = history.compactMap { track($0) }
        case let .playlist(id): list = (playlists.first { $0.id == id }?.trackIds ?? []).compactMap { track($0) }
        }
        let terms = search.lowercased().split(separator: " ").map(String.init)
        if !terms.isEmpty {
            list = list.filter { t in
                let hay = "\(t.title) \(t.artist) \(t.album) \(t.genre) \(t.camelot) \(t.key) \(Int(t.bpm.rounded()))".lowercased()
                return terms.allSatisfy { hay.contains($0) }
            }
        }
        if case .history = view { return list }
        return list.sorted(using: sortOrder)
    }

    var selectedTrack: Track? {
        let rows = visibleTracks
        return rows.first { selection.contains($0.id) } ?? (selection.isEmpty ? nil : nil)
    }

    /// Browse encoder: move the library selection by n rows.
    func moveSelection(_ n: Int) {
        let rows = visibleTracks
        guard !rows.isEmpty else { return }
        let i = rows.firstIndex { selection.contains($0.id) } ?? (n > 0 ? -1 : rows.count)
        let j = max(0, min(rows.count - 1, i + n))
        selection = [rows[j].id]
    }

    func importFiles() {
        #if os(iOS)
        showFileImporter = true
        #else
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.audio, .folder]
        panel.message = "Musikdateien oder Ordner wählen"
        if panel.runModal() == .OK { addURLs(panel.urls) }
        #endif
    }

    /// The audio file of a track. On the iPad the app's container moves with updates, so a stored path is looked up
    /// again in the music folder by its file name.
    func resolvedPath(_ t: Track) -> String? {
        guard let p = t.path else { return nil }
        #if os(iOS)
        if !FileManager.default.fileExists(atPath: p) {
            let alt = Platform.musicFolder.appendingPathComponent((p as NSString).lastPathComponent).path
            if FileManager.default.fileExists(atPath: alt) { return alt }
        }
        #endif
        return p
    }

    #if os(iOS)
    /// Files picked in the Files app (or dropped): copied into the app's music folder, then added like on the Mac.
    func importPicked(_ urls: [URL]) {
        let fm = FileManager.default
        let dest = Platform.musicFolder
        try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
        var copied: [URL] = []
        for u in urls {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            var isDir: ObjCBool = false
            var files: [URL] = []
            if fm.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
                if let e = fm.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for case let f as URL in e where Self.audioExtensions.contains(f.pathExtension.lowercased()) { files.append(f) }
                }
            } else if Self.audioExtensions.contains(u.pathExtension.lowercased()) {
                files.append(u)
            }
            for f in files {
                if f.deletingLastPathComponent().standardizedFileURL == dest.standardizedFileURL { copied.append(f); continue }
                var target = dest.appendingPathComponent(f.lastPathComponent)
                var n = 2
                while fm.fileExists(atPath: target.path) {
                    // same file imported again: reuse it
                    if let a = try? fm.attributesOfItem(atPath: target.path)[.size] as? Int, let b = try? fm.attributesOfItem(atPath: f.path)[.size] as? Int, a == b { break }
                    target = dest.appendingPathComponent("\(f.deletingPathExtension().lastPathComponent) \(n).\(f.pathExtension)"); n += 1
                }
                if !fm.fileExists(atPath: target.path) {
                    do { try fm.copyItem(at: f, to: target) } catch { showToast("„\(f.lastPathComponent)“ konnte nicht kopiert werden"); continue }
                }
                copied.append(target)
            }
        }
        var pl: String? = nil
        if case let .playlist(id) = view { pl = id }
        addURLs(copied, toPlaylist: pl)
    }

    /// Music put into "DJBOX / Musik" with the Files app or the Finder joins the collection on start.
    func scanMusicFolder() {
        let dest = Platform.musicFolder
        try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let known = Set(tracks.compactMap { $0.path.map { ($0 as NSString).lastPathComponent } })
        let files = ((try? FileManager.default.contentsOfDirectory(at: dest, includingPropertiesForKeys: nil)) ?? [])
            .filter { Self.audioExtensions.contains($0.pathExtension.lowercased()) && !known.contains($0.lastPathComponent) }
        if !files.isEmpty { addURLs(files) }
    }
    #endif

    func addURLs(_ urls: [URL], toPlaylist plId: String? = nil) {
        var files: [URL] = []
        for u in urls {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
                if let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for case let f as URL in e where Self.audioExtensions.contains(f.pathExtension.lowercased()) { files.append(f) }
                }
            } else if Self.audioExtensions.contains(u.pathExtension.lowercased()) {
                files.append(u)
            }
        }
        guard !files.isEmpty else { return }
        Task { @MainActor in
            var added: [String] = []
            for f in files.sorted(by: { $0.path < $1.path }) {
                let id = Track.hashId(f.path)
                if index(of: id) == nil {
                    let meta = await AudioLoader.metadata(url: f)
                    let fallback = Track.metaFromFileName(f.lastPathComponent)
                    var t = Track(path: f.path, title: meta.title ?? fallback.title, artist: meta.artist ?? fallback.artist,
                                  album: meta.album ?? "", genre: meta.genre ?? "", duration: meta.duration)
                    t.id = id
                    tracks.append(t)
                    queue.append(id)
                }
                added.append(id)
            }
            if let plId, let i = playlists.firstIndex(where: { $0.id == plId }) {
                for id in added where !playlists[i].trackIds.contains(id) { playlists[i].trackIds.append(id) }
            }
            scheduleSave()
            showToast("\(added.count) Track\(added.count == 1 ? "" : "s") importiert – Analyse läuft im Hintergrund")
            pump()
        }
    }

    /// Files or fresh tags from Auto-Tagger. Received files are selected; a single one goes into a deck that is empty.
    func receive(_ message: TagMessage) {
        var list = tracks
        let result = TagInbox.apply(message, to: &list)
        if list != tracks { tracks = list; scheduleSave() }
        for d in decks {
            // only the texts: the deck holds the current cues itself
            guard let id = d.track?.id, let t = track(id), result.updated.contains(id) else { continue }
            d.track?.title = t.title; d.track?.artist = t.artist; d.track?.album = t.album; d.track?.genre = t.genre
        }
        queue.append(contentsOf: result.added)
        pump()
        guard message.action == .add, !result.all.isEmpty else {
            if !result.updated.isEmpty {
                showToast(result.updated.count == 1 ? "Tags aus Auto-Tagger übernommen" : "Tags von \(result.updated.count) Tracks aus Auto-Tagger übernommen")
            }
            return
        }
        view = .collection
        search = ""
        selection = Set(result.all)
        showToast(result.all.count == 1 ? "1 Track von Auto-Tagger erhalten" : "\(result.all.count) Tracks von Auto-Tagger erhalten")
        if result.all.count == 1, let t = track(result.all[0]), let free = decks.firstIndex(where: { !$0.loaded && !$0.loading }) {
            loadTrack(t, deck: free)
        }
    }

    #if os(macOS)
    func openInAutoTagger(_ ids: Set<Track.ID>) {
        autoTagger.open(visibleTracks.filter { ids.contains($0.id) })
    }
    #endif

    func removeTracks(_ ids: Set<String>) {
        tracks.removeAll { ids.contains($0.id) }
        for i in playlists.indices { playlists[i].trackIds.removeAll { ids.contains($0) } }
        selection.subtract(ids)
        scheduleSave()
    }

    @discardableResult
    func createPlaylist(_ name: String, trackIds: [String] = []) -> Playlist {
        let p = Playlist(name: name, trackIds: trackIds)
        playlists.append(p)
        view = .playlist(p.id)
        scheduleSave()
        return p
    }

    func addToPlaylist(_ plId: String, _ ids: [String]) {
        guard let i = playlists.firstIndex(where: { $0.id == plId }) else { return }
        for id in ids where !playlists[i].trackIds.contains(id) { playlists[i].trackIds.append(id) }
        scheduleSave()
    }

    func importFromElectronDJBOX() {
        let other = LibraryStore(root: LibraryStore.electronRoot)
        var lib = LibraryFile()
        lib.tracks = tracks
        lib.playlists = playlists
        let r = store.merge(from: other, into: &lib)
        tracks = lib.tracks
        playlists = lib.playlists
        for t in tracks where !t.analyzed && t.error == nil && !queue.contains(t.id) { queue.append(t.id) }
        scheduleSave()
        pump()
        showToast(r.tracks + r.playlists > 0 ? "Aus DJBOX übernommen: \(r.tracks) Tracks, \(r.playlists) Playlists" : "Keine neue DJBOX-Bibliothek gefunden")
    }

    // MARK: - Rekordbox / Traktor / Serato

    enum ImportSource { case rekordbox, traktor, serato }

    #if os(macOS)

    func importLibrary(_ src: ImportSource) {
        switch src {
        case .rekordbox:
            guard let u = pickFile("Rekordbox-XML wählen (Datei › Bibliothek exportieren › XML)", ext: ["xml"]) else { return }
            runImport("Rekordbox") { try LibraryImport.rekordbox(u) }
        case .traktor:
            let found = LibraryImport.findTraktorCollection()
            guard let u = found ?? pickFile("Traktor collection.nml wählen", ext: ["nml"]) else { return }
            runImport("Traktor") { try LibraryImport.traktor(u) }
        case .serato:
            var roots = LibraryImport.findSeratoRoots()
            if roots.isEmpty {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true; panel.canChooseFiles = false
                panel.message = "Den Ordner „_Serato_“ wählen (meist ~/Music/_Serato_)"
                guard panel.runModal() == .OK, let u = panel.url else { return }
                let dir = u.lastPathComponent == "_Serato_" ? u : u.appendingPathComponent("_Serato_")
                let root = dir.path.hasPrefix("/Volumes/") ? "/Volumes/" + dir.path.split(separator: "/")[1] : "/"
                roots = [(dir.path, root)]
            }
            let r = roots
            runImport("Serato") { try LibraryImport.serato(r) }
        }
    }

    private func pickFile(_ message: String, ext: [String]) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.allowedContentTypes = ext.compactMap { UTType(filenameExtension: $0) }
        panel.allowsOtherFileTypes = true
        return panel.runModal() == .OK ? panel.url : nil
    }
    #endif

    private func runImport(_ label: String, _ work: @escaping @Sendable () throws -> LibraryImport.Result) {
        importing = label
        showToast("\(label)-Bibliothek wird gelesen …")
        Task.detached(priority: .userInitiated) {
            let res = Result { try work() }
            await MainActor.run {
                self.importing = nil
                switch res {
                case let .success(r): self.applyImport(r)
                case let .failure(e): self.showToast("\(label)-Import fehlgeschlagen: \(e.localizedDescription)")
                }
            }
        }
    }

    @discardableResult
    func applyImport(_ res: LibraryImport.Result) -> LibraryImport.Stats {
        var lib = LibraryFile()
        lib.tracks = tracks
        lib.playlists = playlists
        let st = LibraryImport.merge(res, into: &lib)
        tracks = lib.tracks
        playlists = lib.playlists
        for id in st.reapply {
            guard let i = index(of: id), let a = store.loadAnalysis(id) else { continue }
            let b = tracks[i].applyingImport(to: a)
            store.saveAnalysis(id, b)
            tracks[i].bpm = b.bpm; tracks[i].key = b.key; tracks[i].camelot = b.camelot
            for d in decks where d.track?.id == id { d.analysis = b }
        }
        for t in tracks where !t.analyzed && t.error == nil && !queue.contains(t.id) { queue.append(t.id) }
        scheduleSave()
        pump()
        showToast(st.summary)
        return st
    }

    // MARK: - analysis queue

    private func pump() {
        guard !analyzing else { return }
        guard let id = queue.first else { analysisStatus = ""; return }
        queue.removeFirst()
        guard let t = track(id), let path = resolvedPath(t) else { pump(); return }
        analyzing = true
        analysisStatus = "Analysiere \(queue.count + 1) Track\(queue.count == 0 ? "" : "s") …"
        let sr = engine.sampleRate
        let store = self.store
        Task.detached(priority: .userInitiated) {   // .utility starves while the UI is busy (seen in the iPad simulator)
            var result: TrackAnalysis? = store.loadAnalysis(id)
            var errorText: String?
            if result == nil {
                do {
                    let pcm = try AudioLoader.decode(url: URL(fileURLWithPath: path), sampleRate: sr)
                    let a = t.applyingImport(to: Analyzer.analyze(mono: AudioLoader.mono(pcm.left, pcm.right), sampleRate: sr))
                    store.saveAnalysis(id, a)
                    result = a
                } catch { errorText = error.localizedDescription }
            }
            let finalResult = result
            let finalError = errorText
            await MainActor.run {
                if let i = self.index(of: id) {
                    if let a = finalResult {
                        self.tracks[i].bpm = a.bpm
                        self.tracks[i].key = a.key
                        self.tracks[i].camelot = a.camelot
                        self.tracks[i].duration = a.duration
                        self.tracks[i].energy = SongStructure(a).energy
                        self.tracks[i].analyzed = true
                    } else {
                        self.tracks[i].error = finalError
                    }
                    self.scheduleSave()
                }
                self.analyzing = false
                self.pump()
            }
        }
    }

    // MARK: - decks

    func loadTrack(_ t: Track, deck deckIndex: Int? = nil, completion: ((Bool) -> Void)? = nil) {
        guard let path = resolvedPath(t) else { completion?(false); return }
        var di = deckIndex
        if di == nil { di = decks.firstIndex { !$0.loaded } ?? decks.firstIndex { !$0.isPlaying } }
        guard let index = di else { showToast("Beide Decks laufen – erst ein Deck pausieren"); completion?(false); return }
        let deck = decks[index]
        if deck.isPlaying { showToast("Deck \(deck.name) läuft – zum Laden erst pausieren"); completion?(false); return }
        deck.loading = true
        let sr = engine.sampleRate
        let store = self.store
        Task.detached(priority: .userInitiated) {
            do {
                let pcm = try AudioLoader.decode(url: URL(fileURLWithPath: path), sampleRate: sr)
                var analysis = store.loadAnalysis(t.id)
                if analysis == nil {
                    let a = t.applyingImport(to: Analyzer.analyze(mono: AudioLoader.mono(pcm.left, pcm.right), sampleRate: sr))
                    store.saveAnalysis(t.id, a)
                    analysis = a
                }
                let final = analysis
                await MainActor.run {
                    var tr = self.track(t.id) ?? t
                    if let a = final, let i = self.index(of: t.id) {
                        self.tracks[i].bpm = a.bpm; self.tracks[i].key = a.key; self.tracks[i].camelot = a.camelot; self.tracks[i].analyzed = true
                        if self.tracks[i].energy == nil { self.tracks[i].energy = SongStructure(a).energy }
                        tr = self.tracks[i]
                    }
                    if deck.isMaster { deck.isMaster = false }
                    deck.load(track: tr, left: pcm.left, right: pcm.right, analysis: final, autoGainOn: self.autoGain)
                    deck.loading = false
                    self.scheduleSave()
                    completion?(true)
                }
            } catch {
                await MainActor.run {
                    deck.loading = false
                    completion?(false)
                    self.showToast("„\(t.title)“ konnte nicht geladen werden: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Persist hot cues / cue point edits of a deck back into the library.
    func persist(_ deck: Deck) {
        guard let t = deck.track, let i = index(of: t.id) else { return }
        tracks[i].hotCues = deck.hotCues
        tracks[i].cue = deck.cuePoint
        scheduleSave()
    }

    func togglePlay(_ deck: Deck) {
        deck.togglePlay()
        if deck.isPlaying { onPlay(deck) }
    }

    func onPlay(_ deck: Deck) {
        if master == nil { setMaster(deck) }
        if deck.syncOn, !deck.isMaster, let m = master, m.isPlaying { deck.alignPhase(to: m) }
        if !deck.counted, let t = deck.track, let i = index(of: t.id) {
            deck.counted = true
            tracks[i].plays += 1
            history.removeAll { $0 == t.id }
            history.insert(t.id, at: 0)
            scheduleSave()
        }
    }

    var master: Deck? { decks.first { $0.isMaster && $0.loaded } }

    func setMaster(_ deck: Deck) {
        guard deck.loaded else { return }
        for d in decks { d.isMaster = d === deck }
    }

    func toggleSync(_ deck: Deck) {
        guard deck.loaded else { return }
        if deck.syncOn { deck.syncOn = false; deck.setBend(0); return }
        var m = master
        if m == nil || m === deck { m = decks.first { $0 !== deck && $0.loaded } }
        guard let master = m, master.bpm() > 0 else { deck.syncOn = true; setMaster(deck); return }
        setMaster(master)
        if deck.sync(to: master) { deck.syncOn = true } else { showToast("Sync nicht möglich – kein Beatgrid") }
    }

    func applyCrossfader() {
        let p = (crossfader + 1) / 2
        var a = 1.0, b = 1.0
        switch xfCurve {
        case 0: a = cos(p * .pi / 2); b = sin(p * .pi / 2)
        case 2: a = p > 0.96 ? max(0, (1 - p) / 0.04) : 1; b = p < 0.04 ? max(0, p / 0.04) : 1
        default: a = p <= 0.5 ? 1 : cos((p - 0.5) * .pi); b = p >= 0.5 ? 1 : cos((0.5 - p) * .pi)
        }
        decks[0].xfadeGain = a
        decks[1].xfadeGain = b
    }

    // MARK: - realtime tick (60 Hz)

    private func tick() {
        link?.tick()
        for d in decks {
            if d.core.consumeEnded() { d.isPlaying = false }
        }
        if let m = master, !m.isPlaying, let other = decks.first(where: { $0 !== m && $0.isPlaying && !$0.syncOn }) { setMaster(other) }
        guard let m = master else { return }
        for d in decks where d.syncOn && !d.isMaster && d.loaded && d.bpm() > 0 {
            var target = m.currentBpm()
            while target / d.bpm() > 1.45 { target /= 2 }
            while target / d.bpm() < 0.69 { target *= 2 }
            let ratio = target / d.bpm()
            if abs(ratio - d.tempoRatio()) > 1e-5 { d.setTempoRatio(ratio) }
            if d.isPlaying && m.isPlaying {
                let err = d.phaseError(to: m)
                let b = abs(err) < 0.004 ? 0 : max(-0.04, min(0.04, err * 0.6))
                if abs(b - d.syncBend) > 1e-4 { d.syncBend = b; d.setBend(b) }
            } else if d.syncBend != 0 { d.syncBend = 0; d.setBend(0) }
        }
    }

    // MARK: - recording

    func toggleRecording() {
        if recording {
            if let url = engine.stopRecording() {
                #if os(macOS)
                showToast("Mix gespeichert: \(url.lastPathComponent)")
                NSWorkspace.shared.activateFileViewerSelecting([url])
                #else
                showToast("Mix gespeichert: Dateien › DJBOX › Aufnahmen › \(url.lastPathComponent)")
                #endif
            }
            recording = false
        } else {
            do { _ = try engine.startRecording(); recording = true; showToast("Aufnahme läuft (WAV, Master)") }
            catch { showToast("Aufnahme fehlgeschlagen: \(error.localizedDescription)") }
        }
    }

    // MARK: - keyboard

    #if os(macOS)
    /// Returns true when the key was handled.
    func handleKey(_ e: NSEvent, down: Bool) -> Bool {
        if e.modifierFlags.contains(.command) { return false }
        let k = e.charactersIgnoringModifiers?.lowercased() ?? ""
        let a = decks[0], b = decks[1]
        if !down {
            switch k {
            case "q": a.cueUp(); return true
            case "u": b.cueUp(); return true
            case "a", "s": a.setBend(0); return true
            case "j", "k": b.setBend(0); return true
            default: return false
            }
        }
        if e.isARepeat { return ["a", "s", "j", "k"].contains(k) }
        let shift = e.modifierFlags.contains(.shift)
        switch k {
        case "q": a.cueDown()
        case "w": togglePlay(a)
        case "e": toggleSync(a)
        case "r": a.autoLoop()
        case "a": a.setBend(-0.04)
        case "s": a.setBend(0.04)
        case "d": a.beatJump(-a.jumpBeats)
        case "f": a.beatJump(a.jumpBeats)
        case "u": b.cueDown()
        case "i": togglePlay(b)
        case "o": toggleSync(b)
        case "p": b.autoLoop()
        case "j": b.setBend(-0.04)
        case "k": b.setBend(0.04)
        case "l": b.beatJump(-b.jumpBeats)
        case "ö", ";": b.beatJump(b.jumpBeats)
        case "g": crossfader = max(-1, crossfader - 0.1)
        case "h": crossfader = min(1, crossfader + 0.1)
        case "1", "2", "3", "4", "!", "\"", "§", "$":
            let i = ["1", "2", "3", "4"].firstIndex(of: k) ?? ["!", "\"", "§", "$"].firstIndex(of: k) ?? 0
            if shift { a.deleteHotCue(i) } else { a.hotCue(i) }
            persist(a)
        case "7", "8", "9", "0", "/", "(", ")", "=":
            let i = ["7", "8", "9", "0"].firstIndex(of: k) ?? ["/", "(", ")", "="].firstIndex(of: k) ?? 0
            if shift { b.deleteHotCue(i) } else { b.hotCue(i) }
            persist(b)
        default:
            if e.keyCode == 49 { // space
                togglePlay(decks.first { $0.isPlaying } ?? a)
                return true
            }
            return false
        }
        return true
    }
    #endif
}
