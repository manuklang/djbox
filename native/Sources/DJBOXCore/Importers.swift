import Foundation

/// Library imports from Rekordbox (XML export), Traktor (collection.nml) and Serato
/// (database V2 + crates + "Serato Markers2" cue points). Port of `main/importers.mjs`.
public enum LibraryImport {
    public struct Cue: Equatable {
        public var num: Int          // -1 = memory cue / loop
        public var t: Double
        public var name: String
        public var color: String?
        public var loopEnd: Double?
        public init(num: Int, t: Double, name: String, color: String? = nil, loopEnd: Double? = nil) {
            self.num = num; self.t = t; self.name = name; self.color = color; self.loopEnd = loopEnd
        }
    }

    public struct Item {
        public var path = ""
        public var exists = false
        public var title = "", artist = "", album = "", genre = ""
        public var bpm = 0.0
        public var key = "", camelot = ""
        public var duration = 0.0
        public var rating = 0, plays = 0
        public var addedAt = 0.0          // ms since 1970
        public var grid: ImportGrid?
        public var cues: [Cue] = []
        public init() {}
    }

    public struct PlaylistItem { public var path: [String]; public var trackPaths: [String] }

    public struct Result {
        public var source: String
        public var tracks: [Item]
        public var playlists: [PlaylistItem]
        public var label: String { ["rekordbox": "Rekordbox", "traktor": "Traktor", "serato": "Serato"][source] ?? source }
    }

    public enum ImportError: LocalizedError {
        case wrongFormat(String)
        public var errorDescription: String? { if case let .wrongFormat(s) = self { return s }; return nil }
    }

    static let names = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    static let pcs: [String: Int] = ["C": 0, "C#": 1, "DB": 1, "D": 2, "D#": 3, "EB": 3, "E": 4, "F": 5, "F#": 6, "GB": 6,
                                     "G": 7, "G#": 8, "AB": 8, "A": 9, "A#": 10, "BB": 10, "B": 11]

    static func fromCamelot(_ num: Int, _ minor: Bool) -> (key: String, camelot: String)? {
        let cam = "\(num)\(minor ? "A" : "B")"
        for pc in 0..<12 where Analyzer.camelot(pitchClass: pc, minor: minor) == cam { return (names[pc] + (minor ? "m" : ""), cam) }
        return nil
    }

    /// Parses "Am", "F#m", "Dbmaj", "8A", "08B" and Open Key "1m"/"6d".
    public static func parseKey(_ s: String?) -> (key: String, camelot: String)? {
        guard var t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        t = t.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
        func match(_ p: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: p, options: .caseInsensitive),
                  let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
            return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: t).map { String(t[$0]) } ?? "" }
        }
        if let m = match(#"^0?(\d{1,2})\s*([AB])$"#), let n = Int(m[1]), (1...12).contains(n) { return fromCamelot(n, m[2].uppercased() == "A") }
        if let m = match(#"^(\d{1,2})\s*([dm])$"#), let n = Int(m[1]), (1...12).contains(n) { return fromCamelot((n + 6) % 12 + 1, m[2].lowercased() == "m") }
        if let m = match(#"^([A-G])([#b]?)\s*(m|min|minor|maj|major)?$"#) {
            let acc = m[2] == "#" ? "#" : (m[2].isEmpty ? "" : "B")
            guard let pc = pcs[m[1].uppercased() + acc] else { return nil }
            let q = m[3].lowercased()
            let minor = q == "m" || q == "min" || q == "minor"
            return (names[pc] + (minor ? "m" : ""), Analyzer.camelot(pitchClass: pc, minor: minor))
        }
        return nil
    }

    /// Traktor MUSICAL_KEY VALUE 0…23.
    public static func traktorKey(_ v: String?) -> (key: String, camelot: String)? {
        guard let n = Int(v ?? ""), (0..<24).contains(n) else { return nil }
        let pc = n % 12, minor = n >= 12
        return (names[pc] + (minor ? "m" : ""), Analyzer.camelot(pitchClass: pc, minor: minor))
    }

    static func hex(_ r: Int, _ g: Int, _ b: Int) -> String {
        String(format: "#%02x%02x%02x", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    }
    static func stars(_ v: String?) -> Int { Int(((Double(v ?? "") ?? 0) / 51).rounded()) }
    static func fileExists(_ p: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: p, isDirectory: &dir) && !dir.boolValue
    }
    static func date(_ s: String?) -> Double {
        guard let s, !s.isEmpty else { return 0 }
        let parts = s.replacingOccurrences(of: "/", with: "-").split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return 0 }
        var c = DateComponents(); c.year = parts[0]; c.month = parts[1]; c.day = parts[2]; c.timeZone = TimeZone(identifier: "UTC")
        return (Calendar(identifier: .gregorian).date(from: c)?.timeIntervalSince1970 ?? 0) * 1000
    }

    // MARK: - XML walking (Foundation XMLParser, element events only)

    final class Walker: NSObject, XMLParserDelegate {
        let onOpen: (String, [String: String]) -> Void
        let onClose: (String) -> Void
        init(open: @escaping (String, [String: String]) -> Void, close: @escaping (String) -> Void) { onOpen = open; onClose = close }
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) { onOpen(name, attributes) }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { onClose(name) }
    }

    static func walk(_ data: Data, open: @escaping (String, [String: String]) -> Void, close: @escaping (String) -> Void) throws {
        let p = XMLParser(data: data)
        let w = Walker(open: open, close: close)
        p.delegate = w
        if !p.parse(), let e = p.parserError { throw e }
    }

    // MARK: - Rekordbox XML

    static func rekordboxPath(_ location: String) -> String? {
        guard location.lowercased().hasPrefix("file:") else { return nil }
        var p = location
        for pre in ["file://localhost", "file://"] where p.lowercased().hasPrefix(pre) { p = String(p.dropFirst(pre.count)); break }
        p = p.removingPercentEncoding ?? p
        if p.range(of: #"^/[A-Za-z]:/"#, options: .regularExpression) != nil { p.removeFirst() }
        return p
    }

    public static func rekordbox(_ url: URL) throws -> Result {
        let data = try Data(contentsOf: url)
        guard String(decoding: data.prefix(4096), as: UTF8.self).contains("DJ_PLAYLISTS") else {
            throw ImportError.wrongFormat("Keine Rekordbox-XML-Datei (DJ_PLAYLISTS fehlt)")
        }
        var tracks: [Item] = []
        var byId: [String: Int] = [:]
        var playlists: [(path: [String], keys: [String], keyType: String)] = []
        var cur: Int?
        var inCollection = false, inPlaylists = false
        var folders: [String?] = []
        var pl: Int?
        try walk(data, open: { name, a in
            if name == "COLLECTION" { inCollection = true }
            else if name == "PLAYLISTS" { inPlaylists = true }
            else if inCollection && name == "TRACK" {
                guard let p = rekordboxPath(a["Location"] ?? "") else { cur = nil; return }
                var t = Item()
                t.path = p
                t.title = a["Name"] ?? ""; t.artist = a["Artist"] ?? ""; t.album = a["Album"] ?? ""; t.genre = a["Genre"] ?? ""
                t.bpm = Double(a["AverageBpm"] ?? "") ?? 0
                if let k = parseKey(a["Tonality"]) { t.key = k.key; t.camelot = k.camelot }
                t.duration = Double(a["TotalTime"] ?? "") ?? 0
                t.rating = stars(a["Rating"]); t.plays = Int(a["PlayCount"] ?? "") ?? 0
                t.addedAt = date(a["DateAdded"])
                tracks.append(t)
                cur = tracks.count - 1
                if let id = a["TrackID"] { byId[id] = cur }
            } else if inCollection, let c = cur, name == "TEMPO", tracks[c].grid == nil {
                if let bpm = Double(a["Bpm"] ?? ""), bpm > 0, let start = Double(a["Inizio"] ?? "") {
                    let beat = max(1, Int(a["Battito"] ?? "") ?? 1)
                    tracks[c].grid = ImportGrid(bpm: bpm, firstBeat: start - Double(beat - 1) * 60 / bpm)
                }
            } else if inCollection, let c = cur, name == "POSITION_MARK" {
                var cue = Cue(num: Int(a["Num"] ?? "") ?? -1, t: Double(a["Start"] ?? "") ?? 0, name: a["Name"] ?? "")
                if let r = a["Red"] { cue.color = hex(Int(r) ?? 0, Int(a["Green"] ?? "") ?? 0, Int(a["Blue"] ?? "") ?? 0) }
                if a["Type"] == "4", let e = Double(a["End"] ?? "") { cue.loopEnd = e }
                tracks[c].cues.append(cue)
            } else if inPlaylists && name == "NODE" {
                if a["Type"] == "0" { folders.append(a["Name"] == "ROOT" ? nil : a["Name"]) }
                else if a["Type"] == "1" {
                    playlists.append((folders.compactMap { $0 } + [a["Name"] ?? ""], [], a["KeyType"] ?? "0"))
                    pl = playlists.count - 1
                }
            } else if inPlaylists, let i = pl, name == "TRACK", let k = a["Key"] {
                playlists[i].keys.append(k)
            }
        }, close: { name in
            if name == "COLLECTION" { inCollection = false }
            else if name == "PLAYLISTS" { inPlaylists = false }
            else if name == "TRACK" && inCollection { cur = nil }
            else if name == "NODE" && inPlaylists { if pl != nil { pl = nil } else if !folders.isEmpty { folders.removeLast() } }
        })
        for i in tracks.indices { tracks[i].exists = fileExists(tracks[i].path) }
        let byPath = Set(tracks.map(\.path))
        let pls = playlists.map { p in
            PlaylistItem(path: p.path, trackPaths: p.keys.compactMap { k in
                if p.keyType == "1" { let path = rekordboxPath(k) ?? k; return byPath.contains(path) ? path : nil }
                return byId[k].map { tracks[$0].path }
            })
        }
        return Result(source: "rekordbox", tracks: tracks, playlists: pls)
    }

    // MARK: - Traktor NML

    static func traktorPath(_ volume: String?, _ dir: String?, _ file: String?) -> String {
        let p = (dir ?? "").replacingOccurrences(of: "/:", with: "/") + (file ?? "")
        if let v = volume, v.range(of: #"^[A-Za-z]:$"#, options: .regularExpression) != nil { return v + p }
        if fileExists(p) { return p }
        let alt = "/Volumes/\(volume ?? "")" + p
        return fileExists(alt) ? alt : p
    }

    public static func findTraktorCollection() -> URL? {
        #if os(macOS)
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Native Instruments")
        guard let dirs = try? FileManager.default.contentsOfDirectory(atPath: base.path) else { return nil }
        var best: (URL, Date)?
        for d in dirs where d.lowercased().hasPrefix("traktor") {
            let f = base.appendingPathComponent(d).appendingPathComponent("collection.nml")
            if let m = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date, best == nil || m > best!.1 { best = (f, m) }
        }
        return best?.0
        #else
        return nil
        #endif
    }

    public static func traktor(_ url: URL) throws -> Result {
        let data = try Data(contentsOf: url)
        guard String(decoding: data.prefix(4096), as: UTF8.self).contains("<NML") else {
            throw ImportError.wrongFormat("Keine Traktor-Collection (NML) erkannt")
        }
        var tracks: [Item] = []
        var byKey: [String: Int] = [:]
        var playlists: [PlaylistItem] = []
        var cur: Int?
        var inCollection = false, inPlaylists = false
        var folders: [String?] = []
        var pl: Int?
        try walk(data, open: { name, a in
            if name == "COLLECTION" { inCollection = true }
            else if name == "PLAYLISTS" { inPlaylists = true }
            else if inCollection && name == "ENTRY" {
                var t = Item(); t.title = a["TITLE"] ?? ""; t.artist = a["ARTIST"] ?? ""
                tracks.append(t); cur = tracks.count - 1
            } else if let c = cur, name == "LOCATION" {
                tracks[c].path = traktorPath(a["VOLUME"], a["DIR"], a["FILE"])
                byKey["\(a["VOLUME"] ?? "")\(a["DIR"] ?? "")\(a["FILE"] ?? "")"] = c
            } else if let c = cur, name == "ALBUM" { tracks[c].album = a["TITLE"] ?? "" }
            else if let c = cur, name == "INFO" {
                tracks[c].genre = a["GENRE"] ?? ""
                tracks[c].plays = Int(a["PLAYCOUNT"] ?? "") ?? 0
                tracks[c].rating = stars(a["RANKING"])
                tracks[c].duration = Double(a["PLAYTIME_FLOAT"] ?? a["PLAYTIME"] ?? "") ?? 0
                tracks[c].addedAt = date(a["IMPORT_DATE"])
                if tracks[c].camelot.isEmpty, let k = parseKey(a["KEY"]) { tracks[c].key = k.key; tracks[c].camelot = k.camelot }
            } else if let c = cur, name == "TEMPO" { tracks[c].bpm = Double(a["BPM"] ?? "") ?? 0 }
            else if let c = cur, name == "MUSICAL_KEY", let k = traktorKey(a["VALUE"]) { tracks[c].key = k.key; tracks[c].camelot = k.camelot }
            else if let c = cur, name == "CUE_V2" {
                let t = (Double(a["START"] ?? "") ?? 0) / 1000
                if a["TYPE"] == "4" { if tracks[c].grid == nil { tracks[c].grid = ImportGrid(bpm: 0, firstBeat: t) }; return }
                let num = Int(a["HOTCUE"] ?? "") ?? -1
                let nm = a["NAME"] ?? ""
                var cue = Cue(num: (0..<8).contains(num) ? num : -1, t: t, name: nm == "n.n." ? "" : nm)
                if a["TYPE"] == "5", let len = Double(a["LEN"] ?? ""), len > 0 { cue.loopEnd = t + len / 1000 }
                tracks[c].cues.append(cue)
            } else if inPlaylists && name == "NODE" {
                if a["TYPE"] == "FOLDER" { folders.append(a["NAME"] == "$ROOT" ? nil : a["NAME"]) }
                else if a["TYPE"] == "PLAYLIST" { playlists.append(PlaylistItem(path: folders.compactMap { $0 } + [a["NAME"] ?? ""], trackPaths: [])); pl = playlists.count - 1 }
            } else if inPlaylists, let i = pl, name == "PRIMARYKEY", a["TYPE"] == "TRACK", let k = a["KEY"] {
                if let t = byKey[k] { playlists[i].trackPaths.append(tracks[t].path) }
                else if let r = k.range(of: "/:") {
                    let vol = String(k[..<r.lowerBound]), rest = String(k[r.lowerBound...])
                    var parts = rest.components(separatedBy: "/:")
                    let file = parts.removeLast()
                    playlists[i].trackPaths.append(traktorPath(vol, parts.joined(separator: "/:") + "/:", file))
                }
            }
        }, close: { name in
            if name == "COLLECTION" { inCollection = false }
            else if name == "PLAYLISTS" { inPlaylists = false }
            else if name == "ENTRY" && inCollection { cur = nil }
            else if name == "NODE" && inPlaylists { if pl != nil { pl = nil } else if !folders.isEmpty { folders.removeLast() } }
        })
        for i in tracks.indices {
            if var g = tracks[i].grid { g.bpm = tracks[i].bpm; tracks[i].grid = g.bpm > 0 ? g : nil }
            tracks[i].exists = fileExists(tracks[i].path)
        }
        return Result(source: "traktor", tracks: tracks.filter { !$0.path.isEmpty },
                      playlists: playlists.filter { !($0.path.last ?? "").hasPrefix("_") })
    }

    // MARK: - Serato

    static func utf16be(_ b: [UInt8], _ s: Int, _ e: Int) -> String {
        var units: [UInt16] = []
        var i = s
        while i + 1 < e { units.append(UInt16(b[i]) << 8 | UInt16(b[i + 1])); i += 2 }
        while units.last == 0 { units.removeLast() }
        return String(decoding: units, as: UTF16.self)
    }
    static func u32(_ b: [UInt8], _ o: Int) -> Int { Int(b[o]) << 24 | Int(b[o + 1]) << 16 | Int(b[o + 2]) << 8 | Int(b[o + 3]) }

    static func tlv(_ b: [UInt8], _ s: Int, _ e: Int, _ cb: (String, Int, Int) -> Void) {
        var o = s
        while o + 8 <= e {
            let tag = String(decoding: b[o..<o + 4], as: UTF8.self)
            let len = u32(b, o + 4)
            let end = min(e, o + 8 + len)
            cb(tag, o + 8, end)
            o = o + 8 + len
        }
    }

    static func join(_ root: String, _ rel: String) -> String { (root as NSString).appendingPathComponent(rel) }

    public static func parseSeratoDatabase(_ data: Data, root: String) -> [Item] {
        let b = [UInt8](data)
        var out: [Item] = []
        tlv(b, 0, b.count) { tag, s, e in
            guard tag == "otrk" else { return }
            var t = Item()
            tlv(b, s, e) { f, fs, fe in
                switch f {
                case "pfil": t.path = join(root, utf16be(b, fs, fe))
                case "tsng": t.title = utf16be(b, fs, fe)
                case "tart": t.artist = utf16be(b, fs, fe)
                case "talb": t.album = utf16be(b, fs, fe)
                case "tgen": t.genre = utf16be(b, fs, fe)
                case "tbpm": t.bpm = Double(utf16be(b, fs, fe)) ?? 0
                case "tkey": if let k = parseKey(utf16be(b, fs, fe)) { t.key = k.key; t.camelot = k.camelot }
                case "tlen":
                    let s = utf16be(b, fs, fe).split(separator: ":")
                    if s.count == 2, let m = Double(s[0]), let sec = Double(s[1]) { t.duration = m * 60 + sec }
                case "uadd": if fe - fs >= 4 { t.addedAt = Double(u32(b, fs)) * 1000 }
                default: break
                }
            }
            if !t.path.isEmpty { out.append(t) }
        }
        return out
    }

    public static func parseSeratoCrate(_ data: Data, root: String) -> [String] {
        let b = [UInt8](data)
        var out: [String] = []
        tlv(b, 0, b.count) { tag, s, e in
            guard tag == "otrk" else { return }
            tlv(b, s, e) { f, fs, fe in if f == "ptrk" { out.append(join(root, utf16be(b, fs, fe))) } }
        }
        return out
    }

    /// Decodes the "Serato Markers2" payload (cue points with colour and name, loops).
    public static func decodeSeratoMarkers2(_ data: Data) -> [Cue] {
        var bytes = [UInt8](data)
        if bytes.count >= 2 && bytes[0] == 1 && bytes[1] == 1 { bytes.removeFirst(2) }
        var b64 = String(bytes.compactMap { c -> Character? in
            let ch = Character(UnicodeScalar(c))
            return ch.isLetter && ch.isASCII || ch.isNumber && ch.isASCII || ch == "+" || ch == "/" ? ch : nil
        })
        while b64.count % 4 != 0 { b64 += b64.count % 4 == 1 ? "A" : "=" }
        guard let rawData = Data(base64Encoded: b64) else { return [] }
        let raw = [UInt8](rawData)
        var cues: [Cue] = []
        var o = raw.count >= 2 && raw[0] == 1 && raw[1] == 1 ? 2 : 0
        while o < raw.count {
            guard let z = raw[o...].firstIndex(of: 0), z != o, z + 5 <= raw.count else { break }
            let type = String(decoding: raw[o..<z], as: UTF8.self)
            let len = u32(raw, z + 1)
            let d = z + 5
            guard d + len <= raw.count else { break }
            if type == "CUE" && len >= 13 {
                let idx = Int(raw[d + 1])
                let t = Double(u32(raw, d + 2)) / 1000
                let color = hex(Int(raw[d + 7]), Int(raw[d + 8]), Int(raw[d + 9]))
                let end = raw[(d + 12)..<(d + len)].firstIndex(of: 0) ?? (d + len)
                let name = String(decoding: raw[(d + 12)..<end], as: UTF8.self)
                cues.append(Cue(num: idx < 8 ? idx : -1, t: t, name: name, color: color))
            } else if type == "LOOP" && len >= 20 {
                let idx = Int(raw[d + 1])
                cues.append(Cue(num: -1, t: Double(u32(raw, d + 2)) / 1000, name: "Loop \(idx + 1)", loopEnd: Double(u32(raw, d + 6)) / 1000))
            }
            o = d + len
        }
        return cues
    }

    /// Reads "Serato Markers2" from an ID3v2 GEOB frame (MP3, or the ID3 chunk of AIFF/WAV).
    public static func seratoCues(file: String) -> [Cue] {
        guard let fh = FileHandle(forReadingAtPath: file) else { return [] }
        defer { try? fh.close() }
        guard let head = try? fh.read(upToCount: 1 << 20) else { return [] }
        let b = [UInt8](head)
        // locate an ID3 tag: at the start (MP3) or inside an "ID3 " chunk (AIFF/WAV)
        var start = -1
        if b.count > 10 && b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33 { start = 0 }
        else if let r = head.range(of: Data("ID3".utf8)), r.lowerBound + 10 < b.count, b[r.lowerBound + 3] >= 2, b[r.lowerBound + 3] <= 4 { start = r.lowerBound }
        guard start >= 0 else { return [] }
        let ver = b[start + 3]
        func syncsafe(_ o: Int) -> Int { Int(b[o]) << 21 | Int(b[o + 1]) << 14 | Int(b[o + 2]) << 7 | Int(b[o + 3]) }
        let size = syncsafe(start + 6)
        var o = start + 10
        let end = min(b.count, start + 10 + size)
        while o + 10 <= end {
            let id = String(decoding: b[o..<o + 4], as: UTF8.self)
            if b[o] == 0 { break }
            let fsize = ver >= 4 ? syncsafe(o + 4) : u32(b, o + 4)
            let d = o + 10
            guard fsize > 0, d + fsize <= b.count else { break }
            if id == "GEOB" {
                let f = Array(b[d..<d + fsize])
                let enc = f.first ?? 0
                var p = 1
                func skipString(_ wide: Bool) -> String {
                    let s = p
                    if wide {
                        while p + 1 < f.count && !(f[p] == 0 && f[p + 1] == 0) { p += 2 }
                        let str = String(decoding: f[s..<min(p, f.count)], as: UTF8.self)
                        p += 2; return str
                    }
                    while p < f.count && f[p] != 0 { p += 1 }
                    let str = String(decoding: f[s..<p], as: UTF8.self)
                    p += 1; return str
                }
                _ = skipString(false)                     // MIME type (always latin1)
                let wide = enc == 1 || enc == 2
                _ = skipString(wide)                      // file name
                var desc = skipString(wide)
                desc = desc.replacingOccurrences(of: "\0", with: "")
                if desc.contains("Serato Markers2") || desc.contains("SeratoMarkers2"), p <= f.count {
                    return decodeSeratoMarkers2(Data(f[p...]))
                }
            }
            o = d + fsize
        }
        return []
    }

    public static func findSeratoRoots() -> [(dir: String, root: String)] {
        #if os(macOS)
        var roots: [(String, String)] = []
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/_Serato_").path
        if fileExists(home + "/database V2") { roots.append((home, "/")) }
        for v in (try? FileManager.default.contentsOfDirectory(atPath: "/Volumes")) ?? [] {
            let d = "/Volumes/\(v)/_Serato_"
            if fileExists(d + "/database V2") { roots.append((d, "/Volumes/\(v)")) }
        }
        return roots
        #else
        return []
        #endif
    }

    public static func serato(_ roots: [(dir: String, root: String)], readCues: Bool = true) throws -> Result {
        var tracks: [Item] = []
        var playlists: [PlaylistItem] = []
        var seen = Set<String>()
        for (dir, root) in roots {
            let db = try Data(contentsOf: URL(fileURLWithPath: dir + "/database V2"))
            for t in parseSeratoDatabase(db, root: root) where !seen.contains(t.path) { seen.insert(t.path); tracks.append(t) }
            let crates = dir + "/Subcrates"
            for f in ((try? FileManager.default.contentsOfDirectory(atPath: crates)) ?? []).sorted() where f.hasSuffix(".crate") {
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: crates + "/" + f)) else { continue }
                playlists.append(PlaylistItem(path: String(f.dropLast(6)).components(separatedBy: "%%"), trackPaths: parseSeratoCrate(data, root: root)))
            }
        }
        for i in tracks.indices {
            tracks[i].exists = fileExists(tracks[i].path)
            if readCues && tracks[i].exists { tracks[i].cues = seratoCues(file: tracks[i].path) }
        }
        return Result(source: "serato", tracks: tracks, playlists: playlists)
    }

    // MARK: - merge into the DJBOX library

    public struct Stats {
        public var source = "", tracks = 0, added = 0, updated = 0, missing = 0, cues = 0, grids = 0, playlists = 0
        public var missingFiles: [String] = []
        /// Analysed tracks whose imported grid/key changed: their stored analysis must be updated.
        public var reapply: [String] = []
        public var summary: String {
            var s = "\(source): \(added) neu, \(updated) aktualisiert, \(cues) Cues, \(grids) Beatgrids, \(playlists) Playlists"
            if missing > 0 { s += " · \(missing) Dateien nicht gefunden" }
            return s
        }
    }

    public static func merge(_ res: Result, into lib: inout LibraryFile) -> Stats {
        var st = Stats(source: res.label)
        var index: [String: Int] = [:]
        for (i, t) in lib.tracks.enumerated() { index[t.id] = i }
        var idByPath: [String: String] = [:]
        for it in res.tracks {
            st.tracks += 1
            guard it.exists else { st.missing += 1; if st.missingFiles.count < 50 { st.missingFiles.append(it.path) }; continue }
            let id = Track.hashId(it.path)
            idByPath[it.path] = id
            var i: Int
            if let k = index[id] {
                i = k
                st.updated += 1
                if lib.tracks[i].title.isEmpty || lib.tracks[i].title == lib.tracks[i].fileName { if !it.title.isEmpty { lib.tracks[i].title = it.title } }
                if lib.tracks[i].artist.isEmpty { lib.tracks[i].artist = it.artist }
                if lib.tracks[i].album.isEmpty { lib.tracks[i].album = it.album }
                if lib.tracks[i].genre.isEmpty { lib.tracks[i].genre = it.genre }
                lib.tracks[i].rating = max(lib.tracks[i].rating, it.rating)
                lib.tracks[i].plays = max(lib.tracks[i].plays, it.plays)
            } else {
                let fname = (it.path as NSString).lastPathComponent
                var t = Track(path: it.path, title: it.title.isEmpty ? (fname as NSString).deletingPathExtension : it.title,
                              artist: it.artist, album: it.album, genre: it.genre, duration: it.duration)
                t.bpm = it.bpm; t.key = it.key; t.camelot = it.camelot
                t.rating = it.rating; t.plays = it.plays
                if it.addedAt > 0 { t.addedAt = it.addedAt }
                lib.tracks.append(t)
                i = lib.tracks.count - 1
                index[id] = i
                st.added += 1
            }
            lib.tracks[i].importedFrom = st.source
            // hot cues into free slots; first memory cue becomes the main cue; other memory cues / loops fill remaining slots
            var hot = Array(lib.tracks[i].hotCues.prefix(8))
            while hot.count < 8 { hot.append(nil) }
            let sorted = it.cues.sorted { $0.t < $1.t }
            for c in sorted where (0..<8).contains(c.num) && hot[c.num] == nil {
                hot[c.num] = HotCue(t: c.t, color: c.color ?? hotCuePalette[c.num], name: c.name)
                st.cues += 1
            }
            for c in sorted where c.num < 0 {
                if lib.tracks[i].cue == nil && c.loopEnd == nil { lib.tracks[i].cue = c.t; st.cues += 1; continue }
                if let free = hot.firstIndex(where: { $0 == nil }), !hot.contains(where: { $0.map { abs($0.t - c.t) < 0.01 } ?? false }) {
                    hot[free] = HotCue(t: c.t, color: hotCuePalette[free], name: c.name.isEmpty ? (c.loopEnd != nil ? "Loop" : "Memory") : c.name)
                    st.cues += 1
                }
            }
            lib.tracks[i].hotCues = hot
            var changed = false
            if let g = it.grid, g.bpm > 0 {
                let old = lib.tracks[i].importGrid
                changed = old == nil || abs(old!.bpm - g.bpm) > 1e-6 || abs(old!.firstBeat - g.firstBeat) > 1e-4
                lib.tracks[i].importGrid = g
                lib.tracks[i].bpm = g.bpm
                st.grids += 1
            }
            if !it.camelot.isEmpty {
                if lib.tracks[i].importKey?.camelot != it.camelot { changed = true }
                lib.tracks[i].importKey = ImportKey(key: it.key, camelot: it.camelot)
                lib.tracks[i].key = it.key; lib.tracks[i].camelot = it.camelot
            }
            if changed && lib.tracks[i].analyzed { st.reapply.append(id) }
        }
        for p in res.playlists {
            var seen = Set<String>()
            let ids = p.trackPaths.map { idByPath[$0] ?? Track.hashId($0) }.filter { index[$0] != nil && seen.insert($0).inserted }
            guard !ids.isEmpty else { continue }
            let name = "\(st.source): " + p.path.joined(separator: " / ")
            if let k = lib.playlists.firstIndex(where: { $0.name == name }) {
                for id in ids where !lib.playlists[k].trackIds.contains(id) { lib.playlists[k].trackIds.append(id) }
            } else {
                lib.playlists.append(Playlist(name: name, trackIds: ids))
            }
            st.playlists += 1
        }
        return st
    }

    public static let hotCuePalette = ["#ff3b5c", "#ff9f1a", "#ffd60a", "#3ddc84", "#2ec5ff", "#5b6cff", "#c45bff", "#ff5bd1"]
}

public extension Track {
    /// Imported beat grid / key override the own analysis (like the Electron app).
    func applyingImport(to a: TrackAnalysis) -> TrackAnalysis {
        var a = a
        if let g = importGrid, g.bpm > 0 {
            let p = 60 / g.bpm
            var fb = g.firstBeat
            while fb - 4 * p >= 0 { fb -= 4 * p }
            while fb < 0 { fb += 4 * p }
            a.bpm = g.bpm
            a.firstBeat = fb
            var cue = fb
            while cue + p * 0.5 < a.cue { cue += p }
            a.cue = cue
        }
        if let k = importKey, !k.camelot.isEmpty { a.key = k.key; a.camelot = k.camelot }
        return a
    }
}
