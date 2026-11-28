import Foundation

/// 3-band waveform (peak per bin, 0…255), stored base64 in JSON – same format as the Electron app.
public struct Waveform: Codable, Equatable {
    public var rate: Double
    public var low: Data
    public var mid: Data
    public var high: Data

    public init(rate: Double, low: Data, mid: Data, high: Data) {
        self.rate = rate; self.low = low; self.mid = mid; self.high = high
    }
    public var count: Int { low.count }
}

/// Result of a track analysis. JSON-compatible with DJBOX (Electron) `analysis/<id>.json` (v2).
public struct TrackAnalysis: Codable, Equatable {
    public var v: Int?
    public var duration: Double
    public var bpm: Double
    public var firstBeat: Double
    public var cue: Double
    public var key: String
    public var camelot: String
    public var loudness: Double
    public var peak: Double
    public var waveform: Waveform

    public var beatPeriod: Double { bpm > 0 ? 60 / bpm : 0 }
}

public enum Analyzer {
    public static let waveformRate = 120.0

    // MARK: - entry point

    /// Analyses a mono signal: 3-band waveform, BPM + beat grid (+ downbeat), key, loudness.
    public static func analyze(mono x: [Float], sampleRate sr: Double) -> TrackAnalysis {
        let n = x.count
        let duration = Double(n) / sr

        let aLow = onePole(180, sr), aHigh = onePole(2800, sr)
        var l1: Float = 0, l2: Float = 0, h1: Float = 0, h2: Float = 0
        let binSize = sr / waveformRate
        let bins = max(1, Int(ceil(Double(n) / binSize)))
        var wl = [Float](repeating: 0, count: bins), wm = wl, wh = wl
        let fps = 200.0
        let hop = sr / fps
        let frames = max(1, Int(ceil(Double(n) / hop)))
        var eLow = [Float](repeating: 0, count: frames), eHigh = eLow, eAll = eLow
        var sumSq: Double = 0
        var peak: Float = 0

        x.withUnsafeBufferPointer { px in
            for i in 0..<n {
                let s = px[i]
                l1 += aLow * (s - l1); l2 += aLow * (l1 - l2)
                h1 += aHigh * (s - h1); h2 += aHigh * (h1 - h2)
                let low = l2, high = s - h2, mid = s - low - high
                let b = min(bins - 1, Int(Double(i) / binSize))
                let al = abs(low), am = abs(mid), ah = abs(high)
                if al > wl[b] { wl[b] = al }
                if am > wm[b] { wm[b] = am }
                if ah > wh[b] { wh[b] = ah }
                let f = min(frames - 1, Int(Double(i) / hop))
                eLow[f] += low * low
                eHigh[f] += high * high
                eAll[f] += s * s
                sumSq += Double(s * s)
                if abs(s) > peak { peak = abs(s) }
            }
        }
        let loudness = sqrt(sumSq / Double(max(1, n)))

        var mx: Float = 1e-9
        for i in 0..<bins { mx = max(mx, wl[i], wm[i], wh[i]) }
        func toU8(_ a: [Float], _ gain: Float) -> Data {
            Data(a.map { UInt8(min(255, (pow($0 / mx * gain, 0.75) * 255).rounded())) })
        }
        let waveform = Waveform(rate: waveformRate, low: toU8(wl, 1), mid: toU8(wm, 1.15), high: toU8(wh, 1.6))

        // onset strength: positive log-energy flux of low + high band
        var onset = [Float](repeating: 0, count: frames)
        var onsetLow = onset
        var pl: Float = 0, ph: Float = 0
        for i in 0..<frames {
            let ll = log(1e-9 + eLow[i]), lh = log(1e-9 + eHigh[i])
            let dl = max(0, ll - pl), dh = max(0, lh - ph)
            pl = ll; ph = lh
            onsetLow[i] = dl
            onset[i] = dl + 0.6 * dh
        }
        let win = Int(fps * 0.3)
        var cs = [Double](repeating: 0, count: frames + 1)
        for i in 0..<frames { cs[i + 1] = cs[i] + Double(onset[i]) }
        for i in 0..<frames {
            let a = max(0, i - win), b = min(frames, i + win)
            let m = Float((cs[b] - cs[a]) / Double(b - a))
            onset[i] = max(0, onset[i] - m)
        }
        let maxAll = eAll.max() ?? 0
        let silence = maxAll * 1e-4
        var firstSound = 0.0
        for i in 0..<frames where eAll[i] > silence { firstSound = Double(i) / fps; break }
        for i in 0..<frames where eAll[i] < silence { onset[i] = 0 }

        let (bpm, phaseFrames) = detectTempo(onset, fps: fps)
        let periodFrames = 60 * fps / bpm
        let period = 60 / bpm

        // downbeat: beat (mod 4) with the strongest low-band onsets
        var barScore = [Float](repeating: 0, count: 4)
        let nBeats = Int((Double(frames) - phaseFrames) / periodFrames)
        if nBeats > 0 {
            for k in 0..<nBeats {
                let f = Int((phaseFrames + Double(k) * periodFrames).rounded())
                var v: Float = 0
                for j in -2...2 { let idx = f + j; if idx >= 0 && idx < frames { v += onsetLow[idx] } }
                barScore[k % 4] += v
            }
        }
        var bestBar = 0
        for b in 1..<4 where barScore[b] > barScore[bestBar] { bestBar = b }
        var firstBeat = phaseFrames / fps + Double(bestBar) * period
        while firstBeat - 4 * period >= -1e-6 { firstBeat -= 4 * period }
        var cue = firstBeat
        while cue + period * 0.5 < firstSound { cue += period }

        let key = detectKey(x, sampleRate: sr)
        return TrackAnalysis(v: 2, duration: duration, bpm: bpm, firstBeat: firstBeat, cue: cue,
                             key: key.name, camelot: key.camelot, loudness: loudness, peak: Double(peak),
                             waveform: waveform)
    }

    static func onePole(_ fc: Double, _ sr: Double) -> Float { Float(1 - exp(-2 * Double.pi * fc / sr)) }

    // MARK: - tempo

    static func detectTempo(_ onset: [Float], fps: Double) -> (Double, Double) {
        let N = onset.count
        let minLag = Int(floor(60 * fps / 200)), maxLag = Int(ceil(60 * fps / 60))
        var acf = [Double](repeating: 0, count: maxLag + 2)
        onset.withUnsafeBufferPointer { o in
            for lag in minLag...(maxLag + 1) where lag < N {
                var s: Double = 0
                for i in lag..<N { s += Double(o[i] * o[i - lag]) }
                acf[lag] = s / Double(N - lag)
            }
        }
        func acfAt(_ lag: Double) -> Double {
            let i = Int(floor(lag)), f = lag - Double(i)
            if i < minLag || i + 1 > maxLag + 1 { return 0 }
            return acf[i] * (1 - f) + acf[i + 1] * f
        }
        var best = 120.0, bestScore = -Double.infinity
        var bpm = 70.0
        while bpm <= 180 {
            let lag = 60 * fps / bpm
            var s = acfAt(lag) + 0.5 * acfAt(lag * 2 <= Double(maxLag) ? lag * 2 : lag)
                + 0.25 * acfAt(lag / 2 >= Double(minLag) ? lag / 2 : lag)
            let oct = log2(bpm / 122)
            s *= exp(-0.5 * pow(oct / 0.9, 2))
            if s > bestScore { bestScore = s; best = bpm }
            bpm += 0.1
        }
        func comb(_ bpm: Double, steps: Int) -> (Double, Double) {
            let P = 60 * fps / bpm
            var bestPh = 0.0, bestS = -Double.infinity
            onset.withUnsafeBufferPointer { o in
                for k in 0..<steps {
                    let ph = Double(k) / Double(steps) * P
                    var s: Double = 0
                    var t = ph
                    while t < Double(N - 1) {
                        let i = Int(t), f = t - Double(i)
                        s += Double(o[i]) * (1 - f) + Double(o[i + 1]) * f
                        t += P
                    }
                    if s > bestS { bestS = s; bestPh = ph }
                }
            }
            return (bestS, bestPh)
        }
        var fine = best, fineScore = -Double.infinity, finePh = 0.0
        var b = best - 0.6
        while b <= best + 0.6 {
            let r = comb(b, steps: 48)
            if r.0 > fineScore { fineScore = r.0; fine = b; finePh = r.1 }
            b += 0.02
        }
        let result = abs(fine - fine.rounded()) < 0.08 ? fine.rounded() : (fine * 100).rounded() / 100
        let ph = comb(result, steps: 200).1
        _ = finePh
        return (result, ph)
    }

    // MARK: - key

    static let majorProfile: [Double] = [7.24, 3.5, 3.58, 2.85, 5.82, 4.56, 2.45, 6.99, 3.39, 4.56, 4.07, 4.46]
    static let minorProfile: [Double] = [7.0, 3.14, 4.36, 5.4, 3.67, 4.09, 3.91, 6.2, 3.63, 2.87, 5.35, 3.83]
    public static let keyNames = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

    public static func camelot(pitchClass pc: Int, minor: Bool) -> String {
        let major = minor ? (pc + 3) % 12 : pc
        let num = ((major * 7) % 12 + 7) % 12 + 1
        return "\(num)\(minor ? "A" : "B")"
    }

    static func fft(_ re: inout [Double], _ im: inout [Double]) {
        let n = re.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { re.swapAt(i, j); im.swapAt(i, j) }
        }
        var len = 2
        while len <= n {
            let ang = -2 * Double.pi / Double(len)
            let wr = cos(ang), wi = sin(ang)
            var i = 0
            while i < n {
                var cr = 1.0, ci = 0.0
                for k in 0..<(len / 2) {
                    let a = i + k, b = i + k + len / 2
                    let br = re[b] * cr - im[b] * ci
                    let bi = re[b] * ci + im[b] * cr
                    re[b] = re[a] - br; im[b] = im[a] - bi
                    re[a] += br; im[a] += bi
                    let t = cr * wr - ci * wi
                    ci = cr * wi + ci * wr
                    cr = t
                }
                i += len
            }
            len <<= 1
        }
    }

    public static func detectKey(_ x: [Float], sampleRate sr: Double) -> (name: String, camelot: String) {
        let factor = max(1, Int((sr / 5512).rounded()))
        let dsr = sr / Double(factor)
        let m = x.count / factor
        var d = [Double](repeating: 0, count: m)
        x.withUnsafeBufferPointer { px in
            for i in 0..<m {
                var s: Float = 0
                let o = i * factor
                for j in 0..<factor { s += px[o + j] }
                d[i] = Double(s) / Double(factor)
            }
        }
        let N = 8192, H = 4096
        var hann = [Double](repeating: 0, count: N)
        for i in 0..<N { hann[i] = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(N)) }
        var pcOf = [Int](repeating: -1, count: N / 2)
        for k in 1..<(N / 2) {
            let f = Double(k) * dsr / Double(N)
            if f < 38 || f > 1800 { continue }
            let midi = 69 + 12 * log2(f / 440)
            let r = midi.rounded()
            if abs(midi - r) > 0.35 { continue }
            pcOf[k] = ((Int(r) % 12) + 12) % 12
        }
        var chroma = [Double](repeating: 0, count: 12)
        var re = [Double](repeating: 0, count: N), im = re
        var o = 0
        while o + N <= m {
            var energy = 0.0
            for i in 0..<N { re[i] = d[o + i] * hann[i]; im[i] = 0; energy += re[i] * re[i] }
            if energy >= 1e-6 {
                fft(&re, &im)
                var c = [Double](repeating: 0, count: 12)
                var tot = 0.0
                for k in 1..<(N / 2) {
                    let pc = pcOf[k]
                    if pc < 0 { continue }
                    let mag = sqrt(re[k] * re[k] + im[k] * im[k])
                    c[pc] += mag; tot += mag
                }
                if tot > 0 { for p in 0..<12 { chroma[p] += c[p] / tot } }
            }
            o += H
        }
        func corr(_ a: [Double], _ b: [Double]) -> Double {
            let ma = a.reduce(0, +) / 12, mb = b.reduce(0, +) / 12
            var num = 0.0, da = 0.0, db = 0.0
            for i in 0..<12 { num += (a[i] - ma) * (b[i] - mb); da += pow(a[i] - ma, 2); db += pow(b[i] - mb, 2) }
            return num / sqrt(da * db + 1e-12)
        }
        var best = (s: -Double.infinity, pc: 0, minor: false)
        for pc in 0..<12 {
            let rot = (0..<12).map { chroma[($0 + pc) % 12] }
            let sM = corr(rot, majorProfile), sm = corr(rot, minorProfile)
            if sM > best.s { best = (sM, pc, false) }
            if sm > best.s { best = (sm, pc, true) }
        }
        return (keyNames[best.pc] + (best.minor ? "m" : ""), camelot(pitchClass: best.pc, minor: best.minor))
    }
}
