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
