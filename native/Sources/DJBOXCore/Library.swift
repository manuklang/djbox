import Foundation

public struct HotCue: Codable, Equatable, Hashable {
    public var t: Double
    public var color: String
    public var name: String?
    public init(t: Double, color: String, name: String? = nil) { self.t = t; self.color = color; self.name = name }
}

public struct ImportGrid: Codable, Equatable, Hashable {
    public var bpm: Double
    public var firstBeat: Double
    public init(bpm: Double, firstBeat: Double) { self.bpm = bpm; self.firstBeat = firstBeat }
}

public struct ImportKey: Codable, Equatable, Hashable {
    public var key: String
    public var camelot: String
    public init(key: String, camelot: String) { self.key = key; self.camelot = camelot }
}

public struct Track: Codable, Identifiable, Equatable, Hashable {
    public var id: String
    public var path: String?
    public var fileName: String
    public var title: String
    public var artist: String
    public var album: String
    public var genre: String
    public var duration: Double
    public var bpm: Double
    public var key: String
    public var camelot: String
    public var energy: Int?
    public var rating: Int
    public var plays: Int
    public var addedAt: Double
    public var analyzed: Bool
    public var hotCues: [HotCue?]
    public var cue: Double?
    public var error: String?
    /// Beat grid / key from Rekordbox, Traktor or Serato (same JSON fields as the Electron app).
    public var importGrid: ImportGrid?
    public var importKey: ImportKey?
    public var importedFrom: String?

    public init(path: String, title: String, artist: String = "", album: String = "", genre: String = "", duration: Double = 0) {
        self.id = Track.hashId(path)
        self.path = path
        self.fileName = (path as NSString).lastPathComponent
        self.title = title; self.artist = artist; self.album = album; self.genre = genre
        self.duration = duration
        self.bpm = 0; self.key = ""; self.camelot = ""; self.energy = nil
        self.rating = 0; self.plays = 0
        self.addedAt = Date().timeIntervalSince1970 * 1000
        self.analyzed = false
        self.hotCues = Array(repeating: nil, count: 8)
        self.cue = nil
        self.error = nil
    }

    enum CodingKeys: String, CodingKey {
        case id, path, fileName, title, artist, album, genre, duration, bpm, key, camelot, energy, rating, plays, addedAt, analyzed, hotCues, cue, error
        case importGrid, importKey, importedFrom
    }

    // tolerant decoding (the Electron library has optional / extra fields)
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        path = try c.decodeIfPresent(String.self, forKey: .path)
        fileName = (try? c.decode(String.self, forKey: .fileName)) ?? ((path ?? "") as NSString).lastPathComponent
        title = (try? c.decode(String.self, forKey: .title)) ?? fileName
        artist = (try? c.decode(String.self, forKey: .artist)) ?? ""
        album = (try? c.decode(String.self, forKey: .album)) ?? ""
        genre = (try? c.decode(String.self, forKey: .genre)) ?? ""
        duration = (try? c.decode(Double.self, forKey: .duration)) ?? 0
        bpm = (try? c.decode(Double.self, forKey: .bpm)) ?? 0
        key = (try? c.decode(String.self, forKey: .key)) ?? ""
        camelot = (try? c.decode(String.self, forKey: .camelot)) ?? ""
        energy = try? c.decode(Int.self, forKey: .energy)
        rating = (try? c.decode(Int.self, forKey: .rating)) ?? 0
        plays = (try? c.decode(Int.self, forKey: .plays)) ?? 0
        addedAt = (try? c.decode(Double.self, forKey: .addedAt)) ?? Date().timeIntervalSince1970 * 1000
        analyzed = (try? c.decode(Bool.self, forKey: .analyzed)) ?? false
        var cues = (try? c.decode([HotCue?].self, forKey: .hotCues)) ?? []
        while cues.count < 8 { cues.append(nil) }
        hotCues = Array(cues.prefix(8))
        cue = try? c.decode(Double.self, forKey: .cue)
        error = try? c.decode(String.self, forKey: .error)
        importGrid = try? c.decode(ImportGrid.self, forKey: .importGrid)
        importKey = try? c.decode(ImportKey.self, forKey: .importKey)
        importedFrom = try? c.decode(String.self, forKey: .importedFrom)
    }

    /// Same hash as the Electron app (`platform.js#hashId`), so both apps share track ids.
    public static func hashId(_ s: String) -> String {
        var h1: UInt32 = 0x811c9dc5, h2: UInt32 = 0x1234567
        for u in s.utf16 {
            let c = UInt32(u)
            h1 = (h1 ^ c) &* 16777619
            h2 = (h2 ^ c) &* 2246822519
        }
        return String(h1, radix: 36) + String(h2, radix: 36)
    }

    /// "Artist - Title.mp3" → (artist, title)
    public static func metaFromFileName(_ name: String) -> (artist: String, title: String) {
        var base = ((name as NSString).deletingPathExtension).replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        // drop a leading track number ("03 - ", "12. ") if an "Artist - Title" part follows
        if let m = base.range(of: #"^\d{1,3}[.\s-]+"#, options: .regularExpression) {
            let rest = String(base[m.upperBound...])
            if rest.contains(" - ") || rest.contains(" – ") { base = rest }
        }
        for sep in [" - ", " – "] {
            if let r = base.range(of: sep) {
                return (String(base[..<r.lowerBound]).trimmingCharacters(in: .whitespaces),
                        String(base[r.upperBound...]).trimmingCharacters(in: .whitespaces))
            }
        }
        return ("", base.trimmingCharacters(in: .whitespaces))
    }
}

public struct Playlist: Codable, Identifiable, Equatable, Hashable {
    public var id: String
    public var name: String
    public var trackIds: [String]
    public init(name: String, trackIds: [String] = []) {
        self.id = "pl" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36) + String(Int.random(in: 0..<1296), radix: 36)
        self.name = name
        self.trackIds = trackIds
    }
}

public struct LibraryFile: Codable {
    public var version: Int = 1
    public var tracks: [Track] = []
    public var playlists: [Playlist] = []
    public init() {}
    enum CodingKeys: String, CodingKey { case version, tracks, playlists }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
        tracks = (try? c.decode([Track].self, forKey: .tracks)) ?? []
        playlists = (try? c.decode([Playlist].self, forKey: .playlists)) ?? []
    }
}

/// JSON storage: `<root>/library.json` and `<root>/analysis/<id>.json` (same layout as DJBOX Electron).
public final class LibraryStore {
    public let root: URL
    public init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("analysis"), withIntermediateDirectories: true)
    }

    public static var defaultRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("DJBOX Native", isDirectory: true)
    }
    /// Library folder of the Electron version.
    public static var electronRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DJBOX", isDirectory: true)
    }

    public func load() -> LibraryFile {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("library.json")),
              let lib = try? JSONDecoder().decode(LibraryFile.self, from: data) else { return LibraryFile() }
        return lib
    }

    public func save(_ lib: LibraryFile) {
        guard let data = try? JSONEncoder().encode(lib) else { return }
        let url = root.appendingPathComponent("library.json")
        try? data.write(to: url, options: .atomic)
    }

    public func analysisURL(_ id: String) -> URL { root.appendingPathComponent("analysis/\(id).json") }

    public func loadAnalysis(_ id: String) -> TrackAnalysis? {
        guard let data = try? Data(contentsOf: analysisURL(id)),
              let a = try? JSONDecoder().decode(TrackAnalysis.self, from: data), a.bpm > 0 else { return nil }
        return a
    }

    public func saveAnalysis(_ id: String, _ a: TrackAnalysis) {
        guard let data = try? JSONEncoder().encode(a) else { return }
        try? data.write(to: analysisURL(id), options: .atomic)
    }

    /// Copies tracks, playlists and analyses of another store (e.g. the Electron app) into this one.
    @discardableResult
    public func merge(from other: LibraryStore, into lib: inout LibraryFile) -> (tracks: Int, playlists: Int) {
        let src = other.load()
        var known = Set(lib.tracks.map(\.id))
        var added = 0
        for t in src.tracks where !known.contains(t.id) {
            lib.tracks.append(t)
            known.insert(t.id)
            added += 1
            if let a = other.loadAnalysis(t.id) { saveAnalysis(t.id, a) }
        }
        var pls = 0
        for p in src.playlists where !lib.playlists.contains(where: { $0.name == p.name }) {
            lib.playlists.append(p); pls += 1
        }
        return (added, pls)
    }
}

public enum Harmony {
    /// Camelot relation score: 3 same, 2 adjacent/relative, 1 energy boost, -2 clash.
    public static func keyScore(_ a: String, _ b: String) -> Double {
        guard let na = Int(a.dropLast()), let nb = Int(b.dropLast()), let la = a.last, let lb = b.last else { return 0 }
        let d = min((na - nb + 12) % 12, (nb - na + 12) % 12)
        if d == 0 { return la == lb ? 3 : 2 }
        if la == lb && d == 1 { return 2 }
        if la == lb && d == 2 { return 1 }
        if la != lb && d == 1 { return 0.5 }
        return -2
    }

    public static func compatible(_ a: String, _ b: String) -> Bool { keyScore(a, b) >= 2 }

    /// Tempo distance folded into half/double time (0.03 = 3 %).
    public static func bpmDistance(_ from: Double, _ to: Double) -> Double {
        guard from > 0, to > 0 else { return 1 }
        var r = from / to
        while r > 1.45 { r /= 2 }
        while r < 0.69 { r *= 2 }
        return abs(r - 1)
    }
}
