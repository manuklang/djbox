import XCTest
@testable import DJBOXCore

/// Synthetic house/DnB style test signal with known tempo, key and grid offset.
func synthTrack(bpm: Double, seconds: Double, offset: Double, chords: [[Int]], bass: [Int], sr: Double = 44100, intro: Int = 8, outro: Int = 8, seed: UInt32 = 1) -> [Float] {
    let n = Int(seconds * sr)
    var out = [Float](repeating: 0, count: n)
    let beat = 60 / bpm
    var rnd = seed
    func rand() -> Float { rnd = rnd &* 1103515245 &+ 12345; return Float(rnd & 0x7fffffff) / Float(0x7fffffff) * 2 - 1 }
    func hz(_ m: Int) -> Double { 440 * pow(2, Double(m - 69) / 12) }
    let totalBars = Int((seconds - offset) / beat / 4)
    for i in 0..<n {
        let t = Double(i) / sr - offset
        if t < 0 { continue }
        let b = t / beat
        let bi = Int(b)
        let bt = (b - Double(bi)) * beat
        let bar = bi / 4
        let main = bar >= intro && bar < totalBars - outro
        var s: Double = 0
        if main {
            let kAmp = bi % 4 == 0 ? 1.0 : 0.8
            s += kAmp * sin(2 * .pi * (50 + 120 * exp(-bt * 30)) * bt) * exp(-bt * 9) * 0.7
        }
        let ht = (b + 0.5).truncatingRemainder(dividingBy: 1) * beat
        s += Double(rand()) * exp(-ht * 60) * 0.18
        if main && bi % 2 == 1 { s += Double(rand()) * exp(-bt * 25) * 0.15 }
        let bn = bass[(bi / 4) % bass.count]
        if main { s += sin(2 * .pi * hz(bn) * t) * 0.18 * (ht < beat * 0.45 ? 1 : 0.2) }
        let ch = chords[(bi / 8) % chords.count]
        var pad = 0.0
        for m in ch { pad += sin(2 * .pi * hz(m) * t) + 0.3 * sin(2 * .pi * hz(m) * 2 * t) }
        s += pad * 0.035
        out[i] = Float(s)
    }
    return out
}

final class AnalysisTests: XCTestCase {
    func gridError(_ a: TrackAnalysis, offset: Double) -> Double {
        let p = 60 / a.bpm
        var e = ((a.firstBeat - offset) / p).truncatingRemainder(dividingBy: 1)
        if e > 0.5 { e -= 1 }
        if e < -0.5 { e += 1 }
        return abs(e * p * 1000)
    }

    func testHouseAminor124() {
        let x = synthTrack(bpm: 124, seconds: 70, offset: 0.35, chords: [[57, 60, 64], [50, 53, 57], [52, 56, 59], [57, 60, 64]], bass: [33, 38, 40, 33], seed: 3)
        let a = Analyzer.analyze(mono: x, sampleRate: 44100)
        XCTAssertEqual(a.bpm, 124, accuracy: 0.05)
        XCTAssertEqual(a.camelot, "8A")
        XCTAssertLessThan(gridError(a, offset: 0.35), 15)
        XCTAssertGreaterThan(a.waveform.count, 8000)
    }

    func testCmajor128() {
        let x = synthTrack(bpm: 128, seconds: 60, offset: 0, chords: [[60, 64, 67], [65, 69, 72], [67, 71, 74], [60, 64, 67]], bass: [36, 41, 43, 36], seed: 7)
        let a = Analyzer.analyze(mono: x, sampleRate: 44100)
        XCTAssertEqual(a.bpm, 128, accuracy: 0.05)
        XCTAssertEqual(a.camelot, "8B")
        XCTAssertLessThan(gridError(a, offset: 0), 15)
    }

    func testDnB174Eminor() {
        let x = synthTrack(bpm: 174, seconds: 50, offset: 0.12, chords: [[52, 55, 59], [57, 60, 64], [59, 63, 66], [52, 55, 59]], bass: [28, 33, 35, 28], seed: 11)
        let a = Analyzer.analyze(mono: x, sampleRate: 44100)
        XCTAssertEqual(a.bpm, 174, accuracy: 0.05)
        XCTAssertEqual(a.camelot, "9A")
    }

    func testCamelotAndHarmony() {
        XCTAssertEqual(Analyzer.camelot(pitchClass: 9, minor: true), "8A")
        XCTAssertEqual(Analyzer.camelot(pitchClass: 0, minor: false), "8B")
        XCTAssertEqual(Analyzer.camelot(pitchClass: 6, minor: true), "11A")
        XCTAssertEqual(Harmony.keyScore("8A", "9A"), 2)
        XCTAssertEqual(Harmony.keyScore("8A", "3B"), -2)
        XCTAssertEqual(Harmony.bpmDistance(87, 174), 0, accuracy: 1e-9)
    }
}

final class LibraryTests: XCTestCase {
    func testHashIdMatchesElectronApp() {
        XCTAssertEqual(Track.hashId("/Users/me/Music/Artist - Tïtle.mp3"), "1tx50ce1mjdgtw")
        XCTAssertEqual(Track.hashId("abc"), "7aigazf39zcd")
    }

    func testFileNameMeta() {
        let m = Track.metaFromFileName("03 - Test Artist - Night Drive.mp3")
        XCTAssertEqual(m.title, "Night Drive")
        let m2 = Track.metaFromFileName("Demo Crew - Sunrise (128 C).wav")
        XCTAssertEqual(m2.artist, "Demo Crew")
        XCTAssertEqual(m2.title, "Sunrise (128 C)")
    }

    func testReadsElectronLibraryFormat() throws {
        let json = """
        {"version":1,"tracks":[{"id":"abc","path":"/x/a.mp3","fileName":"a.mp3","title":"A","artist":"B","bpm":124,"camelot":"8A","analyzed":true,
        "hotCues":[{"t":1.5,"color":"#ff3b5c"},null],"cue":0.35,"artwork":null,"tagBpm":0,"importGrid":{"bpm":124,"firstBeat":0.3}}],
        "playlists":[{"id":"pl1","name":"Gig","trackIds":["abc"]}],"settings":{"zoom":110}}
        """
        let lib = try JSONDecoder().decode(LibraryFile.self, from: Data(json.utf8))
        XCTAssertEqual(lib.tracks.count, 1)
        XCTAssertEqual(lib.tracks[0].hotCues.count, 8)
        XCTAssertEqual(lib.tracks[0].hotCues[0]?.t, 1.5)
        XCTAssertEqual(lib.playlists[0].trackIds, ["abc"])
        let a = """
        {"v":2,"duration":70,"bpm":124,"firstBeat":0.348,"cue":0.348,"key":"Am","camelot":"8A","loudness":0.2,"peak":0.9,
        "waveform":{"rate":120,"low":"AAEC","mid":"AAEC","high":"AAEC"}}
        """
        let an = try JSONDecoder().decode(TrackAnalysis.self, from: Data(a.utf8))
        XCTAssertEqual(an.waveform.low, Data([0, 1, 2]))
    }
}

final class PlayerTests: XCTestCase {
    func render(_ p: PlayerCore, frames: Int) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in p.render(lp.baseAddress!, rp.baseAddress!, frames: frames) } }
        return l
    }

    func testPlaybackRateAndLoop() {
        let sr = 48000.0
        let p = PlayerCore(sampleRate: sr)
        let ramp = (0..<Int(sr * 10)).map { Float($0) / Float(sr * 10) }
        p.send(.load(left: ramp, right: ramp))
        p.send(.tempo(1.5))
        p.send(.play)
        for _ in 0..<100 { _ = render(p, frames: 480) }   // 1 s of output
        XCTAssertEqual(p.reportedPos / sr, 1.5, accuracy: 0.03)
        // loop 2 s .. 2.5 s
        p.send(.loop(on: true, start: 2 * sr, end: 2.5 * sr, jumpIn: true))
        for _ in 0..<300 { _ = render(p, frames: 480) }
        XCTAssertGreaterThanOrEqual(p.reportedPos, 2 * sr - 1)
        XCTAssertLessThan(p.reportedPos, 2.5 * sr + 1)
        // pause brakes to zero
        p.send(.pause)
        for _ in 0..<20 { _ = render(p, frames: 480) }
        XCTAssertEqual(p.reportedRate, 0)
    }

    func testScratchBackwards() {
        let sr = 48000.0
        let p = PlayerCore(sampleRate: sr)
        let sig = [Float](repeating: 0.5, count: Int(sr * 5))
        p.send(.load(left: sig, right: sig))
        p.send(.seek(2 * sr))
        p.send(.scratch(active: true, velocity: -1))
        for _ in 0..<50 { _ = render(p, frames: 480) }
        XCTAssertLessThan(p.reportedPos, 2 * sr - 0.4 * sr)
        XCTAssertLessThan(p.reportedRate, -0.9)
    }

    func testEndOfTrackStops() {
        let sr = 48000.0
        let p = PlayerCore(sampleRate: sr)
        let sig = [Float](repeating: 0.1, count: 4800)
        p.send(.load(left: sig, right: sig))
        p.send(.play)
        for _ in 0..<30 { _ = render(p, frames: 480) }
        XCTAssertTrue(p.consumeEnded())
        XCTAssertEqual(p.reportedRate, 0)
    }
}

final class AutoMixTests: XCTestCase {
    func testStructureFindsIntroOutro() {
        let x = synthTrack(bpm: 124, seconds: 70, offset: 0.35, chords: [[57, 60, 64]], bass: [33, 38], seed: 3)
        let a = Analyzer.analyze(mono: x, sampleRate: 44100)
        let s = SongStructure(a)
        XCTAssertEqual(s.introEnd, 8)
        XCTAssertGreaterThanOrEqual(s.outroStart, s.nBars - 12)
        XCTAssertLessThanOrEqual(s.outroStart, s.nBars - 4)
        XCTAssert((1...10).contains(s.energy))
    }

    func testPlanAndAutomation() {
        let x = synthTrack(bpm: 124, seconds: 70, offset: 0.35, chords: [[57, 60, 64]], bass: [33, 38], seed: 3)
        let y = synthTrack(bpm: 128, seconds: 60, offset: 0, chords: [[60, 64, 67]], bass: [36, 41], seed: 7)
        let so = SongStructure(Analyzer.analyze(mono: x, sampleRate: 44100))
        let si = SongStructure(Analyzer.analyze(mono: y, sampleRate: 44100))
        let p = MixPlan.make(out: so, in: si, outBpm: 124, inBpm: 128, outKey: "8A", inKey: "8B")
        XCTAssertEqual(p.style, .blend)
        XCTAssertTrue(p.sync)
        XCTAssertEqual(p.outBar % 4, 0)
        // bass swap: before the swap A has the bass, B none; afterwards the other way round
        let before = p.automation(max(0, p.swap - 0.05)), after = p.automation(min(1, p.swap + 0.1))
        XCTAssertEqual(before.in.low ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(after.out.low ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(after.in.low ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(p.automation(1).out.fader ?? -1, 0, accuracy: 1e-9)
        // tempo gap -> echo out, key clash -> filter blend
        XCTAssertEqual(MixPlan.make(out: so, in: si, outBpm: 124, inBpm: 174, outKey: "8A", inKey: "9A").style, .echo)
        XCTAssertEqual(MixPlan.make(out: so, in: si, outBpm: 124, inBpm: 126, outKey: "8A", inKey: "3B").style, .filter)
    }

    func testPicker() {
        let c = [TrackPicker.Candidate(id: "clash", bpm: 124, camelot: "3B", energy: 5),
                 TrackPicker.Candidate(id: "dnb", bpm: 174, camelot: "8A", energy: 5),
                 TrackPicker.Candidate(id: "match", bpm: 126, camelot: "9A", energy: 6)]
        XCTAssertEqual(TrackPicker.pick(c, refBpm: 124, refKey: "8A", refEnergy: 5, setPos: 1, jitter: false)?.id, "match")
    }
}

final class GRV6Tests: XCTestCase {
    func testDecoder() {
        let d = GRV6.Decoder()
        XCTAssertEqual(d.decode(0x90, 0x0B, 0x7F), .play(0))
        XCTAssertEqual(d.decode(0x93, 0x0B, 0x7F), .play(1))           // deck 4 -> B
        XCTAssertEqual(d.decode(0x80, 0x0C, 0x00), .cueUp(0))
        XCTAssertEqual(d.decode(0x99, 0x02, 0x7F), .hotCue(1, 2))
        XCTAssertEqual(d.decode(0x98, 0x02, 0x7F), .deleteHotCue(0, 2))
        XCTAssertEqual(d.decode(0x97, 0x64, 0x7F), .padLoop(0, 4))
        XCTAssertEqual(d.decode(0x97, 0x23, 0x7F), .padJump(0, 2))
        XCTAssertEqual(d.decode(0xB1, 0x07, 0x7F), .mixer(1, .high, 1))
        XCTAssertEqual(d.decode(0xB0, 0x2F, 0x00), GRV6.Action.none)       // LSB without MSB: ignored
        _ = d.decode(0xB0, 0x0F, 0x00)
        guard case let .mixer(0, .low, v)? = d.decode(0xB0, 0x2F, 0x00) else { return XCTFail("14-bit LOW") }
        XCTAssertEqual(v, 0, accuracy: 1e-9)
        _ = d.decode(0xB6, 0x1F, 0x40)
        guard case let .crossfader(x)? = d.decode(0xB6, 0x3F, 0x00) else { return XCTFail() }
        XCTAssertEqual(x, 0.5, accuracy: 0.001)
        XCTAssertEqual(d.decode(0xB0, 0x00, 0x40), GRV6.Action.none)     // tempo MSB waits for LSB
        guard case let .tempo(0, p, 0)? = d.decode(0xB0, 0x20, 0x00) else { return XCTFail() }
        XCTAssertEqual(p, 0, accuracy: 0.001)
        XCTAssertEqual(d.decode(0xB0, 0x22, 0x41), .jog(0, 1, .scratch))
        XCTAssertEqual(d.decode(0xB6, 0x40, 0x7F), .browse(-1))
        XCTAssertEqual(d.decode(0x96, 0x47, 0x7F), .load(1))
        XCTAssertNil(d.decode(0x90, 0x7E, 0x7F))
        XCTAssertEqual(GRV6.vuValue(peak: 1), 0x77)
        XCTAssertEqual(GRV6.vuValue(peak: 0.001), 0)
    }

    func testSoftTakeover() {
        let s = SoftTakeover()
        XCTAssertFalse(s.accept("x", hw: 0.9, current: 0.5))   // far away: ignored
        XCTAssertFalse(s.accept("x", hw: 0.7, current: 0.5))
        XCTAssertTrue(s.accept("x", hw: 0.45, current: 0.5))   // crossed the software value
        XCTAssertTrue(s.accept("x", hw: 0.2, current: 0.45))   // follows from now on
    }
}

final class ImporterTests: XCTestCase {
    func testKeys() {
        XCTAssertEqual(LibraryImport.parseKey("Am")?.camelot, "8A")
        XCTAssertEqual(LibraryImport.parseKey("F#m")?.camelot, "11A")
        XCTAssertEqual(LibraryImport.parseKey("Db")?.camelot, "3B")
        XCTAssertEqual(LibraryImport.parseKey("08B")?.key, "C")
        XCTAssertEqual(LibraryImport.parseKey("1m")?.camelot, "8A")
        XCTAssertEqual(LibraryImport.traktorKey("21")?.key, "Am")
        XCTAssertNil(LibraryImport.parseKey("xyz"))
    }

    static func u16(_ s: String) -> [UInt8] { s.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] } }
    static func tlv(_ tag: String, _ p: [UInt8]) -> [UInt8] { Array(tag.utf8) + LinkPeer.be32(UInt32(p.count)) + p }

    func testSeratoDatabaseAndMarkers() {
        let db = Self.tlv("vrsn", Self.u16("2.0/Serato")) + Self.tlv("otrk", Self.tlv("pfil", Self.u16("Music/a.mp3")) + Self.tlv("tsng", Self.u16("Song"))
            + Self.tlv("tbpm", Self.u16("124.00")) + Self.tlv("tkey", Self.u16("Am")) + Self.tlv("tlen", Self.u16("01:30.00")))
        let t = LibraryImport.parseSeratoDatabase(Data(db), root: "/")
        XCTAssertEqual(t.count, 1)
        XCTAssertEqual(t.first?.path, "/Music/a.mp3")
        XCTAssertEqual(t.first?.camelot, "8A")
        XCTAssertEqual(t.first?.bpm, 124)
        XCTAssertEqual(t.first?.duration, 90)

        // Serato Markers2: base64 of [01 01] "CUE\0" len body … 00
        var raw: [UInt8] = [1, 1]
        let body: [UInt8] = [0, 4] + LinkPeer.be32(30000) + [0, 0x00, 0x88, 0xcc, 0, 0] + Array("Drop".utf8) + [0]
        raw += Array("CUE".utf8) + [0] + LinkPeer.be32(UInt32(body.count)) + body + [0]
        let b64 = Data(raw).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let cues = LibraryImport.decodeSeratoMarkers2(Data([1, 1] + Array(b64.utf8)))
        XCTAssertEqual(cues, [LibraryImport.Cue(num: 4, t: 30, name: "Drop", color: "#0088cc")])
    }

    func testMergeAndApply() {
        var lib = LibraryFile()
        var item = LibraryImport.Item()
        item.path = "/tmp/x.wav"; item.exists = true; item.title = "X"; item.bpm = 124
        item.grid = ImportGrid(bpm: 124, firstBeat: 2.283)
        item.cues = [LibraryImport.Cue(num: 0, t: 15, name: "Drop", color: "#28e214"), LibraryImport.Cue(num: -1, t: 0.348, name: "")]
        let st = LibraryImport.merge(LibraryImport.Result(source: "rekordbox", tracks: [item], playlists: [LibraryImport.PlaylistItem(path: ["Gigs", "Fri"], trackPaths: ["/tmp/x.wav"])]), into: &lib)
        XCTAssertEqual(st.added, 1)
        XCTAssertEqual(lib.tracks[0].hotCues[0]?.name, "Drop")
        XCTAssertEqual(lib.tracks[0].cue, 0.348)
        XCTAssertEqual(lib.playlists.first?.name, "Rekordbox: Gigs / Fri")
        let a = TrackAnalysis(v: 2, duration: 60, bpm: 123.9, firstBeat: 0.35, cue: 0.35, key: "C", camelot: "8B", loudness: 0.1, peak: 1,
                              waveform: Waveform(rate: 120, low: Data(), mid: Data(), high: Data()))
        let b = lib.tracks[0].applyingImport(to: a)
        XCTAssertEqual(b.bpm, 124)
        XCTAssertEqual(b.firstBeat, 2.283 - 4 * 60 / 124, accuracy: 1e-9)
        // Electron JSON fields survive a round trip
        let data = try! JSONEncoder().encode(lib.tracks[0])
        let back = try! JSONDecoder().decode(Track.self, from: data)
        XCTAssertEqual(back.importGrid, ImportGrid(bpm: 124, firstBeat: 2.283))
        XCTAssertEqual(back.importedFrom, "Rekordbox")
    }
}

final class LinkTests: XCTestCase {
    func wait(_ s: Double, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if cond() { return true }; Thread.sleep(forTimeInterval: 0.02) }
        return cond()
    }
    func phase(_ a: Double, _ b: Double) -> Double { var d = (a - b).truncatingRemainder(dividingBy: 4); if d > 2 { d -= 4 }; if d < -2 { d += 4 }; return d }

    func testTimelineEncoding() {
        let t = LinkPeer.Timeline(bpm: 124, beatOrigin: 3.5, timeOrigin: 123_456_789)
        let d = LinkPeer.decTimeline(LinkPeer.encTimeline(t))!
        XCTAssertEqual(d.bpm, 60e6 / (60e6 / 124).rounded(), accuracy: 1e-9)
        XCTAssertEqual(d.beatOrigin, 3.5)
        XCTAssertEqual(d.timeOrigin, 123_456_789)
    }

    func testTwoPeers() {
        let a = LinkPeer(bpm: 124)
        XCTAssertTrue(a.start())
        a.forceBeat(1.25)
        Thread.sleep(forTimeInterval: 1.2)
        let b = LinkPeer(bpm: 140)
        b.start()
        defer { a.stop(); b.stop() }
        XCTAssertTrue(wait(6) { a.numPeers == 1 && b.numPeers == 1 }, "discovery \(a.numPeers)/\(b.numPeers)")
        XCTAssertTrue(wait(4) { b.sessionId == a.sessionId && abs(b.bpm - 124) < 1e-3 }, "join older session, bpm \(b.bpm)")
        Thread.sleep(forTimeInterval: 0.2)
        var t = LinkPeer.nowMicros()
        XCTAssertLessThan(abs(phase(b.beatAt(host: t), a.beatAt(host: t))), 0.01)
        b.setTempo(128.5)
        XCTAssertTrue(wait(2) { abs(a.bpm - 128.5) < 1e-3 }, "tempo \(a.bpm)")
        Thread.sleep(forTimeInterval: 0.1)
        t = LinkPeer.nowMicros()
        XCTAssertLessThan(abs(phase(b.beatAt(host: t), a.beatAt(host: t))), 0.01)
        b.stop()
        XCTAssertTrue(wait(3) { a.numPeers == 0 }, "bye-bye")
    }

    /// Interop with the JavaScript implementation of the Electron app (main/link.mjs), if node is installed.
    func testInteropWithElectronLink() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let mod = repo.appendingPathComponent("main/link.mjs")
        let node = ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let node, FileManager.default.fileExists(atPath: mod.path) else { throw XCTSkip("node or main/link.mjs not available") }
        let script = """
        import { LinkPeer, nowMicros } from '\(mod.path)';
        const p = new LinkPeer({ bpm: 124 }); await p.start(); p.forceBeatAt(2.5);
        const iv = setInterval(() => { const t = nowMicros(); console.log(JSON.stringify({ t, beat: p.beatAt(t), bpm: p.bpm, peers: p.numPeers() })); }, 50);
        setTimeout(() => { clearInterval(iv); p.stop(); setTimeout(() => process.exit(0), 200); }, 14000);
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: node)
        proc.arguments = ["--input-type=module", "-e", script]
        let pipe = Pipe()
        proc.standardOutput = pipe
        let lock = NSLock()
        var last: (t: Int64, beat: Double, bpm: Double, peers: Int)?
        var buf = ""
        pipe.fileHandleForReading.readabilityHandler = { h in
            let s = String(decoding: h.availableData, as: UTF8.self)
            lock.lock(); defer { lock.unlock() }
            buf += s
            while let r = buf.range(of: "\n") {
                let line = String(buf[..<r.lowerBound]); buf = String(buf[r.upperBound...])
                if let d = line.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let t = o["t"] as? NSNumber, let beat = o["beat"] as? Double, let bpm = o["bpm"] as? Double, let peers = o["peers"] as? Int {
                    last = (t.int64Value, beat, bpm, peers)
                }
            }
        }
        try proc.run()
        defer { proc.terminate(); pipe.fileHandleForReading.readabilityHandler = nil }
        func js() -> (t: Int64, beat: Double, bpm: Double, peers: Int)? { lock.lock(); defer { lock.unlock() }; return last }
        XCTAssertTrue(wait(5) { js() != nil }, "node peer running")
        Thread.sleep(forTimeInterval: 1.2)
        let sw = LinkPeer(bpm: 133)
        sw.start()
        defer { sw.stop() }
        XCTAssertTrue(wait(6) { (js()?.peers ?? 0) >= 1 && sw.numPeers >= 1 }, "Swift and JS peers see each other")
        XCTAssertTrue(wait(4) { abs(sw.bpm - 124) < 0.01 }, "Swift adopts the JS session tempo (\(sw.bpm))")
        Thread.sleep(forTimeInterval: 0.5)
        if let j = js() { XCTAssertLessThan(abs(phase(sw.beatAt(host: j.t), j.beat)), 0.01, "same beat phase as the JS peer") }
        sw.setTempo(126.5)
        XCTAssertTrue(wait(3) { abs((js()?.bpm ?? 0) - 126.5) < 0.01 }, "JS peer follows the Swift tempo change")
        sw.stop()
        XCTAssertTrue(wait(3) { js()?.peers == 0 }, "JS peer drops the Swift peer after bye-bye")
    }
}

final class MIDILearnTests: XCTestCase {
    func testParseLearnAndEvents() {
        let cc = MIDILearn.parse(0xB2, 7, 100)!
        XCTAssertEqual(cc.key, "cc:2:7")
        XCTAssertEqual(MIDILearn.describe(cc.key), "CC 7 · Kanal 3")
        let fader = MIDILearn.targetById["mixerA.fader"]!
        let b = MIDILearn.learn(cc, for: fader)!
        XCTAssertEqual(MIDILearn.event(cc, b, kind: .range), .value(100.0 / 127))
        XCTAssertNil(MIDILearn.learn(MIDILearn.parse(0x90, 36, 127)!, for: fader))           // note can't drive a fader
        XCTAssertNil(MIDILearn.learn(MIDILearn.parse(0x90, 36, 0)!, for: MIDILearn.targetById["deckA.play"]!)) // note-off ignored
        let pb = MIDILearn.parse(0xE0, 0x7F, 0x7F)!
        XCTAssertEqual(pb.key, "pb:0")
        XCTAssertEqual(MIDILearn.event(pb, MIDILearn.Binding(target: "mixer.crossfader"), kind: .range), .value(1))
        let cue = MIDILearn.Binding(target: "deckA.cue")
        XCTAssertEqual(MIDILearn.event(MIDILearn.parse(0x90, 1, 127)!, cue, kind: .hold), .press)
        XCTAssertEqual(MIDILearn.event(MIDILearn.parse(0x80, 1, 0)!, cue, kind: .hold), .release)
        XCTAssertNil(MIDILearn.event(MIDILearn.parse(0x80, 1, 0)!, cue, kind: .button))
        // relative encoders: two's complement vs. centred on 64
        let browse = MIDILearn.targetById["library.browse"]!
        let twos = MIDILearn.learn(MIDILearn.parse(0xB0, 20, 1)!, for: browse)!
        XCTAssertEqual(twos.mode, .twos)
        XCTAssertEqual(MIDILearn.event(MIDILearn.parse(0xB0, 20, 127)!, twos, kind: .relative), .delta(-1))
        let c64 = MIDILearn.learn(MIDILearn.parse(0xB0, 21, 65)!, for: browse)!
        XCTAssertEqual(c64.mode, .center64)
        XCTAssertEqual(MIDILearn.event(MIDILearn.parse(0xB0, 21, 63)!, c64, kind: .relative), .delta(-1))
    }

    func testMapAssignAndPersist() throws {
        var m = MIDILearn.Map()
        m.assign("cc:0:7", MIDILearn.Binding(target: "mixerA.fader"))
        m.assign("cc:0:8", MIDILearn.Binding(target: "mixerA.fader"))      // re-learn moves the control
        m.assign("cc:0:8", MIDILearn.Binding(target: "mixerB.fader"))      // a key drives one control
        XCTAssertEqual(m.bindings.count, 1)
        XCTAssertEqual(m.key(for: "mixerB.fader"), "cc:0:8")
        XCTAssertNil(m.key(for: "mixerA.fader"))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("midi-\(UUID().uuidString).json")
        m.save(url)
        XCTAssertEqual(MIDILearn.Map.load(url), m)
        XCTAssertEqual(Set(MIDILearn.targets.map(\.id)).count, MIDILearn.targets.count)   // unique ids
    }
}

final class TagInboxTests: XCTestCase {
    private func known() -> Track {
        var t = Track(path: "/Musik/K\u{F6}ln.mp3", title: "Alt", artist: "Wer", album: "Album", genre: "House")
        t.bpm = 124; t.rating = 4; t.plays = 7; t.analyzed = true; t.cue = 0.3
        t.hotCues[0] = HotCue(t: 1.5, color: "#ff3b5c")
        return t
    }

    func testUpdateChangesOnlyTexts() {
        var tracks = [known()]
        // same file, umlaut spelled in two characters; empty tags keep the old value
        let item = TagMessage.Item(path: "/Musik/Ko\u{308}ln.mp3", title: "Neu", artist: " ", genre: "Techno")
        let other = TagMessage.Item(path: "/Musik/unbekannt.mp3", title: "X")
        let out = TagInbox.apply(TagMessage(action: .update, tracks: [item, other]), to: &tracks)
        var expected = known()
        expected.addedAt = tracks[0].addedAt
        expected.title = "Neu"; expected.genre = "Techno"
        XCTAssertEqual(tracks, [expected])
        XCTAssertEqual(out.updated, [expected.id])
        XCTAssertEqual(out.added, [])
    }

    func testAddPutsNewFilesIntoCollectionOnce() {
        var tracks = [known()]
        let new = TagMessage.Item(path: "/Musik/Demo Crew - Sunrise.wav", genre: "Trance")
        let old = TagMessage.Item(path: tracks[0].path!, title: "Alt")
        let out = TagInbox.apply(TagMessage(action: .add, tracks: [new, old, new]), to: &tracks)
        XCTAssertEqual(tracks.count, 2)
        XCTAssertEqual(tracks[1].artist, "Demo Crew")
        XCTAssertEqual(tracks[1].title, "Sunrise")
        XCTAssertEqual(tracks[1].genre, "Trance")
        XCTAssertEqual(tracks[1].id, Track.hashId(new.path))
        XCTAssertFalse(tracks[1].analyzed)
        XCTAssertEqual(out.added, [tracks[1].id])
        XCTAssertEqual(out.updated, [])
        XCTAssertEqual(out.all.first, tracks[1].id)
    }

    func testTakeReadsInOrderAndEmptiesInbox() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertEqual(TagInbox.take(from: root), [])
        let folder = TagInbox.folder(in: root)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // literal text: this is the format Auto-Tagger writes
        let first = #"{"action":"add","tracks":[{"artist":"B","path":"/x/a.mp3","title":"A"}],"version":1}"#
        try Data(first.utf8).write(to: folder.appendingPathComponent("0001-a.json"))
        try Data(#"{"action":"update","tracks":[],"version":1}"#.utf8).write(to: folder.appendingPathComponent("0002-b.json"))
        try Data("kaputt".utf8).write(to: folder.appendingPathComponent("0000-c.json"))
        XCTAssertEqual(TagInbox.take(from: root), [
            TagMessage(action: .add, tracks: [.init(path: "/x/a.mp3", title: "A", artist: "B")]),
            TagMessage(action: .update, tracks: []),
        ])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }
}
