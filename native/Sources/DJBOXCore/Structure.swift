import Foundation

/// Song structure on top of a stored analysis (3-band waveform + beat grid):
/// per-bar energy, intro end, outro start, breakdowns and an energy rating 1…10.
/// Same algorithm as the Electron app (`automix/structure.js`).
public struct SongStructure {
    public var barLen: Double
    public var firstBeat: Double
    public var nBars: Int
    public var low: [Double], mid: [Double], high: [Double], energyPerBar: [Double]
    public var bass: [Bool]
    public var introEnd: Int
    public var outroStart: Int
    public var breakdowns: [(start: Int, end: Int)]
    public var energy: Int

    public func barTime(_ b: Double) -> Double { firstBeat + b * barLen }
    public func barAt(_ t: Double) -> Double { (t - firstBeat) / barLen }

    public init(_ a: TrackAnalysis) {
        let bpm = a.bpm > 0 ? a.bpm : 120
        barLen = 60 / bpm * 4
        firstBeat = a.firstBeat
        let wf = a.waveform
        let wl = [UInt8](wf.low), wm = [UInt8](wf.mid), wh = [UInt8](wf.high)
        let duration = a.duration > 0 ? a.duration : Double(wl.count) / wf.rate
        nBars = max(1, Int(((duration - firstBeat) / barLen).rounded(.down)))

        var low = [Double](), mid = [Double](), high = [Double]()
        for k in 0..<nBars {
            let b0 = max(0, Int(((firstBeat + Double(k) * barLen) * wf.rate).rounded(.down)))
            let b1 = min(wl.count, Int(((firstBeat + Double(k + 1) * barLen) * wf.rate).rounded(.down)))
            var l = 0.0, m = 0.0, h = 0.0
            let n = Double(max(1, b1 - b0))
            if b1 > b0 { for i in b0..<b1 { l += Double(wl[i]); m += Double(wm[min(i, wm.count - 1)]); h += Double(wh[min(i, wh.count - 1)]) } }
            low.append(l / n / 255); mid.append(m / n / 255); high.append(h / n / 255)
        }
        func pct(_ arr: [Double], _ p: Double) -> Double {
            guard !arr.isEmpty else { return 0 }
            let s = arr.sorted()
            return s[min(s.count - 1, Int(p * Double(s.count)))]
        }
        let pl = max(1e-3, pct(low, 0.85)), pm = max(1e-3, pct(mid, 0.85)), ph = max(1e-3, pct(high, 0.85))
        let nl = low.map { $0 / pl }, nm = mid.map { $0 / pm }, nh = high.map { $0 / ph }
        self.low = nl; self.mid = nm; self.high = nh
        energyPerBar = nl.indices.map { 0.5 * nl[$0] + 0.3 * nm[$0] + 0.2 * nh[$0] }
        let bass = nl.map { $0 > 0.55 }
        self.bass = bass
        let nb = nBars
        func bassCount(_ a: Int, _ b: Int) -> Int {
            var c = 0
            var i = max(0, a)
            while i < min(nb, b) { if bass[i] { c += 1 }; i += 1 }
            return c
        }

        // intro: first 4-bar boundary from which the bass runs for most of 8 bars
        var intro = 0
        var k = 0
        while k < nb {
            let win = min(8, nb - k)
            if win > 0 && bassCount(k, k + win) >= Int(ceil(Double(win) * 0.75)) { intro = k; break }
            intro = k + 4
            k += 4
        }
        intro = min(intro, max(0, nb - 4))
        introEnd = intro

        // outro: last 4-bar boundary after which the bass mostly disappears
        var outro = nb
        k = (nb / 4) * 4
        while k >= max(intro + 8, 4) {
            let after = nb - k
            if after > 0 && Double(bassCount(k, nb)) <= Double(after) * 0.34 && bassCount(k - 8, k) >= 6 { outro = k; break }
            k -= 4
        }
        outroStart = outro

        var bd: [(Int, Int)] = []
        var run = -1
        if intro <= min(outro, nb) {
            for k in intro...min(outro, nb) {
                let off = k < outro && k < nb && !bass[k]
                if off && run < 0 { run = k }
                if !off && run >= 0 { if k - run >= 4 { bd.append((run, k)) }; run = -1 }
            }
        }
        breakdowns = bd.map { (start: $0.0, end: $0.1) }
        energy = SongStructure.energyRating(loudness: a.loudness, bass: bass, high: nh)
    }

    public static func energyRating(loudness: Double, bass: [Bool], high: [Double]) -> Int {
        let db = 20 * log10(max(1e-4, loudness > 0 ? loudness : 0.1))
        var e = 1 + 9 * min(1, max(0, (db + 26) / 16))
        if !bass.isEmpty {
            let share = Double(bass.filter { $0 }.count) / Double(max(1, bass.count))
            let highs = high.reduce(0, +) / Double(max(1, high.count))
            e = e * 0.7 + (share * 6 + highs * 4) * 0.3 + 1
        }
        return Int(min(10, max(1, e)).rounded())
    }
}

/// Auto-Mix transition plan (pure data; executed by the app beat-locked to the outgoing deck).
public enum MixStyle: String { case blend, filter, echo
    public var title: String { ["blend": "Bass-Swap-Blend", "filter": "Filter-Blend", "echo": "Echo-Out"][rawValue]! }
}

public struct MixPlan {
    public var style: MixStyle
    public var bars: Int
    public var swap: Double         // 0…1 position of the bass swap inside the transition
    public var inBar: Int           // start bar of the incoming track
    public var outBar: Int = 0      // start bar of the transition in the outgoing track
    public var startOffsetBars: Int
    public var sync: Bool
    public var bpmDist: Double
    public var keyScore: Double

    /// Plans style, length and in/out points from both structures.
    public static func make(out sOut: SongStructure, in sIn: SongStructure, outBpm: Double, inBpm: Double,
                            outKey: String, inKey: String, maxBars: Int = 32) -> MixPlan {
        let d = Harmony.bpmDistance(outBpm, inBpm)
        let ks = Harmony.keyScore(outKey, inKey)
        var style = MixStyle.blend
        if d > 0.08 { style = .echo } else if ks < 0 { style = .filter }
        let outroLen = sOut.nBars - sOut.outroStart
        var bars: Int
        switch style {
        case .echo: bars = 3
        case .filter: bars = 8
        case .blend:
            let room = max(sIn.introEnd, outroLen, 8)
            bars = room >= 32 && abs(sIn.energy - sOut.energy) <= 2 ? 32 : room >= 16 ? 16 : 8
        }
        bars = min(bars, maxBars)
        var swap = 0.0
        var inBar = 0
        if style != .echo {
            inBar = max(0, Int(((Double(sIn.introEnd) - Double(bars) * 0.75) / 4).rounded()) * 4)
            swap = sIn.introEnd > inBar ? Double(sIn.introEnd - inBar) / Double(bars) : 0.5
            swap = (swap * Double(bars) / 4).rounded() * 4 / Double(bars)
            let hi = Double(bars - 4) / Double(bars)
            swap = min(hi, max(min(0.5, hi), swap))
        } else {
            inBar = sIn.introEnd > 32 ? ((sIn.introEnd - 16) / 4) * 4 : 0
        }
        var p = MixPlan(style: style, bars: bars, swap: swap, inBar: inBar, startOffsetBars: style == .echo ? 1 : 0,
                        sync: style != .echo || d < 0.03, bpmDist: d, keyScore: ks)
        var outBar = style == .echo ? max(4, min(sOut.outroStart, sOut.nBars - bars)) : min(sOut.outroStart, sOut.nBars - bars)
        outBar = max(0, (outBar / 4) * 4)
        p.outBar = outBar
        return p
    }
}

public enum Ramp {
    public static func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }
    /// v0 → v1 while p goes p0…p1 (smoothstep), constant outside.
    public static func value(_ p: Double, _ p0: Double, _ p1: Double, _ v0: Double, _ v1: Double) -> Double {
        if p <= p0 { return v0 }
        if p >= p1 { return v1 }
        return v0 + (v1 - v0) * smooth((p - p0) / (p1 - p0))
    }
}

/// Mixer settings of both channels during a transition (values like the UI: EQ 0…1, filter -1…1, fader 0…1).
public struct ChannelTargets: Equatable {
    public var low: Double? = nil, mid: Double? = nil, high: Double? = nil, filter: Double? = nil, fader: Double? = nil
    public init() {}
}

public extension MixPlan {
    /// Automation curves for progress p (0…1). Returns (outgoing, incoming) targets.
    func automation(_ p: Double) -> (out: ChannelTargets, in: ChannelTargets) {
        let sw = swap, oneBeat = 1 / Double(bars * 4)
        var A = ChannelTargets(), B = ChannelTargets()
        let r = Ramp.value
        switch style {
        case .blend:
            B.fader = r(p, 0, 0.18, 0, 1)
            B.high = r(p, 0, sw, 0.2, 0.5)
            B.mid = r(p, 0.1, sw, 0.15, 0.5)
            B.low = r(p, sw, sw + oneBeat, 0, 0.5)
            A.low = r(p, sw, sw + oneBeat, 0.5, 0)
            A.mid = p < sw ? r(p, 0.3, sw, 0.5, 0.36) : r(p, sw, 1, 0.36, 0.12)
            A.high = p < sw ? r(p, sw * 0.6, sw, 0.5, 0.42) : r(p, sw, 1, 0.42, 0.18)
            A.filter = r(p, sw + (1 - sw) * 0.3, 1, 0, 0.35)
            A.fader = r(p, sw + (1 - sw) * 0.5, 1, 1, 0)
        case .filter:
            B.fader = r(p, 0, 0.15, 0, 1)
            B.filter = r(p, 0, sw, -0.75, 0)
            B.low = r(p, sw, sw + oneBeat, 0, 0.5)
            A.filter = r(p, 0.2, 1, 0, 0.65)
            A.low = r(p, sw, sw + oneBeat, 0.5, 0)
            A.fader = r(p, 0.8, 1, 1, 0)
        case .echo:
            A.filter = r(p, 1.0 / 3, 1, 0, 0.4)
        }
        return (A, B)
    }

    /// Pre-state of the incoming channel before the transition starts.
    var incomingStart: ChannelTargets {
        var t = ChannelTargets()
        switch style {
        case .blend: t.fader = 0; t.low = 0; t.mid = 0.15; t.high = 0.2; t.filter = 0
        case .filter: t.fader = 0; t.low = 0; t.mid = 0.5; t.high = 0.5; t.filter = -0.75
        case .echo: t.fader = 1; t.low = 0.5; t.mid = 0.5; t.high = 0.5; t.filter = 0
        }
        return t
    }
}

public enum TrackPicker {
    public struct Candidate { public var id: String; public var bpm: Double; public var camelot: String; public var energy: Int?
        public init(id: String, bpm: Double, camelot: String, energy: Int?) { self.id = id; self.bpm = bpm; self.camelot = camelot; self.energy = energy } }

    /// Smart selection: tempo (incl. half/double time), harmonic relation, gentle energy build with breathers.
    public static func pick(_ list: [Candidate], refBpm: Double, refKey: String, refEnergy: Int, setPos: Int, jitter: Bool = true) -> Candidate? {
        let target = min(10, max(1, Double(refEnergy) + (setPos % 4 == 3 ? -1 : 0.4)))
        var best: Candidate?
        var bestScore = -Double.infinity
        for t in list {
            let d = Harmony.bpmDistance(refBpm, t.bpm)
            var s = d < 0.06 ? 3 * (1 - d / 0.06) : d < 0.1 ? -1 : -5
            s += Harmony.keyScore(refKey, t.camelot) * 1.2
            s -= abs(Double(t.energy ?? 5) - target) * 0.5
            if jitter { s += Double.random(in: 0..<0.4) }
            if s > bestScore { bestScore = s; best = t }
        }
        return best
    }
}
