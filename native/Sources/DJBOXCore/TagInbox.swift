import Foundation

/// A message from Auto-Tagger: files to take into the collection, or files whose tags it has just written.
/// Auto-Tagger puts each message as one JSON file into `<library folder>/inbox`; they wait there until DJBOX runs.
public struct TagMessage: Codable, Equatable {
    public enum Action: String, Codable { case add, update }

    public struct Item: Codable, Equatable {
        public var path: String
        public var title: String?
        public var artist: String?
        public var album: String?
        public var genre: String?
        public init(path: String, title: String? = nil, artist: String? = nil, album: String? = nil, genre: String? = nil) {
            self.path = path; self.title = title; self.artist = artist; self.album = album; self.genre = genre
        }
    }

    public var version = 1
    public var action: Action
    public var tracks: [Item]
    public init(action: Action, tracks: [Item]) { self.action = action; self.tracks = tracks }
}

public extension Track {
    /// Takes over title, artist, album and genre; empty tags leave the old value. Cues, beat grid, analysis,
    /// rating and play count stay as they are. Returns whether anything changed.
    @discardableResult
    mutating func applyTags(_ item: TagMessage.Item) -> Bool {
        let old = self
        func value(_ new: String?, _ current: String) -> String {
            let trimmed = (new ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? current : trimmed
        }
        title = value(item.title, title)
        artist = value(item.artist, artist)
        album = value(item.album, album)
        genre = value(item.genre, genre)
        return self != old
    }
}

public enum TagInbox {
    /// Posted by Auto-Tagger after it has written a message, so that a running DJBOX reads it at once.
    public static let notification = Notification.Name("app.djbox.native.inbox")

    public static func folder(in root: URL) -> URL { root.appendingPathComponent("inbox", isDirectory: true) }

    /// Reads and removes the waiting messages, oldest first. Files that are no valid message are removed too.
    public static func take(from root: URL) -> [TagMessage] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: folder(in: root), includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles]) else { return [] }
        return files.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { file in
                guard let data = try? Data(contentsOf: file) else { return nil }
                try? fm.removeItem(at: file)
                return try? JSONDecoder().decode(TagMessage.self, from: data)
            }
    }

    public struct Outcome: Equatable {
        /// Tracks that are new in the collection and still need an analysis.
        public var added: [String] = []
        /// Known tracks whose title, artist, album or genre changed.
        public var updated: [String] = []
        /// Every track the message is about, in its order.
        public var all: [String] = []
        public init() {}
    }

    /// `add` puts unknown files into the collection; both actions refresh the tags of known ones.
    public static func apply(_ message: TagMessage, to tracks: inout [Track]) -> Outcome {
        var out = Outcome()
        // The same file can be spelled with composed or decomposed umlauts (Rekordbox import, Finder).
        var known: [String: [Int]] = [:]
        for (i, t) in tracks.enumerated() { if let p = t.path { known[key(p), default: []].append(i) } }
        for item in message.tracks {
            if let indices = known[key(item.path)] {
                for i in indices where tracks[i].applyTags(item) { out.updated.append(tracks[i].id) }
                out.all.append(tracks[indices[0]].id)
            } else if message.action == .add {
                let name = Track.metaFromFileName((item.path as NSString).lastPathComponent)
                var t = Track(path: item.path, title: name.title, artist: name.artist)
                t.applyTags(item)
                known[key(item.path)] = [tracks.count]
                tracks.append(t)
                out.added.append(t.id)
                out.all.append(t.id)
            }
        }
        return out
    }

    private static func key(_ path: String) -> String { path.precomposedStringWithCanonicalMapping }
}
