import AVFoundation
import Combine
import DJBOXCore

let hotCueColors = ["#ff3b5c", "#ff9f1a", "#ffd60a", "#3ddc84", "#2ec5ff", "#5b6cff", "#c45bff", "#ff5bd1"]
let loopSizes: [Double] = [1.0 / 32, 1.0 / 16, 1.0 / 8, 1.0 / 4, 1.0 / 2, 1, 2, 4, 8, 16, 32, 64]
let tempoRanges: [Double] = [0.06, 0.1, 0.16, 0.5]

struct LoopState: Equatable {
    var on = false
    var start: Double = 0      // samples
    var end: Double = 0
    var beats: Double = 4
    var pendingIn = false
}

enum FxType: String, CaseIterable, Identifiable {
    case echo = "Echo", reverb = "Reverb"
    var id: String { rawValue }
}

private var timebase: mach_timebase_info_data_t = {
    var tb = mach_timebase_info_data_t()
    mach_timebase_info(&tb)
    return tb
}()

func hostSeconds(_ t: UInt64) -> Double { Double(t) * Double(timebase.numer) / Double(timebase.denom) / 1e9 }

/// One deck: player + channel strip (key lock, EQ/filter, FX, fader).
final class Deck: ObservableObject, Identifiable {
    let index: Int
    var name: String { index == 0 ? "A" : "B" }
    var id: Int { index }
    let sampleRate: Double
    let core: PlayerCore
    let source: AVAudioSourceNode
    let timePitch = AVAudioUnitTimePitch()
    let eq = AVAudioUnitEQ(numberOfBands: 5)
    let delay = AVAudioUnitDelay()
    let reverb = AVAudioUnitReverb()
    let channel = AVAudioMixerNode()

    @Published var track: Track?
    @Published var analysis: TrackAnalysis?
    @Published var loading = false
    @Published var isPlaying = false
    @Published var pitch: Double = 0 { didSet { applyTempo() } }        // -1…1 of the range
    @Published var rangeIndex = 1 { didSet { applyTempo() } }
    @Published var keylock = true { didSet { applyTempo() } }
    @Published var syncOn = false
    @Published var isMaster = false
    @Published var quantize = true
    @Published var cuePoint: Double = 0
    @Published var hotCues: [HotCue?] = Array(repeating: nil, count: 8)
    @Published var loop = LoopState()
    @Published var loopSizeIndex = 7
    @Published var jumpBeats: Double = 4

    // mixer
    @Published var trim: Double = 0.5 { didSet { applyGain() } }
    @Published var high: Double = 0.5 { didSet { applyEQ() } }
    @Published var mid: Double = 0.5 { didSet { applyEQ() } }
    @Published var low: Double = 0.5 { didSet { applyEQ() } }
    @Published var filter: Double = 0 { didSet { applyEQ() } }
    @Published var fader: Double = 1 { didSet { applyVolume() } }
    var xfadeGain: Double = 1 { didSet { applyVolume() } }
    var autoGain: Double = 1 { didSet { applyGain() } }
    @Published var fxType: FxType = .echo { didSet { applyFx() } }
    @Published var fxOn = false { didSet { applyFx() } }
    @Published var fxAmount: Double = 0.5 { didSet { applyFx() } }
    @Published var fxBeats: Double = 0.5 { didSet { applyFx() } }

    /// Auto-Mix markers (seconds): transition range + bass swap, drawn in the waveforms.
    @Published var autoMark: (from: Double, to: Double, swap: Double)? = nil
    /// Echo-out: dry signal cut, only the echo tail rings out.
    var echoCut = false { didSet { applyFx() } }
    var headphoneCue = false

    var bend: Double = 0
    var scratching = false
    var cueHeld = false
    var cuePreviewing = false
    var playStartedAt: Double = 0
    /// Last tempo change by the DJ (fader, MIDI) – sent to Ableton Link.
    var pitchTouchedAt: Double = 0
    var syncBend: Double = 0
    var counted = false

    // meters (written by the tap thread)
    var peakL: Float = 0
    var peakR: Float = 0

    /// Length of the loaded track in samples. Taken from the last load command (the audio thread applies
    /// commands asynchronously, so `core.length` can still be 0 or the previous track right after a load).
    var length: Int { pendingLength }
    var loaded: Bool { track != nil && length > 0 }
    var duration: Double { Double(length) / sampleRate }

    init(index: Int, sampleRate: Double) {
        self.index = index
        self.sampleRate = sampleRate
        let core = PlayerCore(sampleRate: sampleRate)
        self.core = core
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        source = AVAudioSourceNode(format: format) { _, timestamp, frameCount, abl -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(abl)
            guard buffers.count >= 2,
                  let l = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let ts = timestamp.pointee
            let host = (ts.mFlags.contains(.hostTimeValid) && ts.mHostTime != 0) ? ts.mHostTime : mach_absolute_time()
            core.render(l, r, frames: Int(frameCount), hostTime: host)
            return noErr
        }
        setupEQ()
        delay.delayTime = 0.25
        delay.feedback = 45
        delay.lowPassCutoff = 7000
        delay.wetDryMix = 0
        delay.bypass = true
        reverb.loadFactoryPreset(.largeHall)
        reverb.wetDryMix = 0
        reverb.bypass = true
        timePitch.bypass = true
    }

    func attach(to engine: AVAudioEngine, mixer: AVAudioMixerNode) {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        for n in [source, timePitch, eq, delay, reverb, channel] as [AVAudioNode] { engine.attach(n) }
        engine.connect(source, to: timePitch, format: format)
        engine.connect(timePitch, to: eq, format: format)
        engine.connect(eq, to: delay, format: format)
        engine.connect(delay, to: reverb, format: format)
        engine.connect(reverb, to: channel, format: format)
        engine.connect(channel, to: mixer, format: format)
        channel.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buf, _ in
            guard let self, let d = buf.floatChannelData else { return }
            var pl: Float = 0, pr: Float = 0
            let n = Int(buf.frameLength)
            for i in 0..<n { pl = max(pl, abs(d[0][i])); pr = max(pr, abs(d[1][i])) }
            self.peakL = pl; self.peakR = pr
        }
        applyGain(); applyEQ(); applyVolume()
    }

    // MARK: - channel strip

    private func setupEQ() {
        let b = eq.bands
        b[0].filterType = .lowShelf; b[0].frequency = 220; b[0].gain = 0; b[0].bypass = false
        b[1].filterType = .parametric; b[1].frequency = 1100; b[1].bandwidth = 1.3; b[1].gain = 0; b[1].bypass = false
        b[2].filterType = .highShelf; b[2].frequency = 3600; b[2].gain = 0; b[2].bypass = false
        b[3].filterType = .lowPass; b[3].frequency = 20000; b[3].bandwidth = 0.6; b[3].bypass = true
        b[4].filterType = .highPass; b[4].frequency = 20; b[4].bandwidth = 0.6; b[4].bypass = true
    }

    static func eqDb(_ v: Double) -> Float {
        if v >= 0.5 { return Float((v - 0.5) / 0.5 * 6) }
        let t = (0.5 - v) / 0.5
        if t >= 0.98 { return -90 }
        return Float(-pow(t, 1.6) * 30)
    }

    func applyEQ() {
        let b = eq.bands
        b[0].gain = Deck.eqDb(low)
        b[1].gain = Deck.eqDb(mid)
        b[2].gain = Deck.eqDb(high)
        if abs(filter) < 0.03 {
            b[3].bypass = true; b[4].bypass = true
        } else if filter < 0 {
            b[3].bypass = false; b[4].bypass = true
            b[3].frequency = Float(20000 * pow(70.0 / 20000, min(1, -filter)))
        } else {
            b[4].bypass = false; b[3].bypass = true
            b[4].frequency = Float(20 * pow(9000.0 / 20, min(1, filter)))
        }
    }

    func applyGain() {
        let db = (trim - 0.5) * 24 + 20 * log10(max(0.01, autoGain))
        eq.globalGain = Float(max(-24, min(24, db)))
    }

    func applyVolume() {
        channel.outputVolume = Float(pow(max(0, fader), 2.2) * xfadeGain)
    }

    func applyFx() {
        let bpm = currentBpm() > 0 ? currentBpm() : 120
        delay.delayTime = min(2, 60 / bpm * fxBeats)
        delay.feedback = Float(35 + fxAmount * 35)
        let echo = fxOn && fxType == .echo
        let rev = fxOn && fxType == .reverb
        delay.wetDryMix = echo ? Float(fxAmount * 55) : 0
        delay.bypass = !echo
        if echoCut && echo {
            delay.wetDryMix = 100
            delay.feedback = Float(min(80, 45 + fxAmount * 35))
        }
        reverb.wetDryMix = rev ? Float(fxAmount * 60) : 0
        reverb.bypass = !rev
    }

    // MARK: - tempo

    var range: Double { tempoRanges[rangeIndex] }
    func tempoRatio() -> Double { 1 + pitch * range }
    func bpm() -> Double { analysis?.bpm ?? 0 }
    func currentBpm() -> Double { bpm() * tempoRatio() }

    func applyTempo() {
        let r = tempoRatio()
        core.send(.tempo(r))
        let effective = r + bend
        let useLock = keylock && !scratching && abs(effective - 1) > 0.002
        timePitch.bypass = !useLock
        timePitch.pitch = useLock ? Float(-1200 * log2(effective)) : 0
        if fxOn { applyFx() }
    }

    func setPitch(_ p: Double, fromSync: Bool = false) {
        pitch = max(-1, min(1, p))
        if !fromSync { pitchTouchedAt = hostSeconds(mach_absolute_time()) }
        if !fromSync && syncOn && !isMaster { syncOn = false }
    }

    func setTempoRatio(_ r: Double) {
        while abs(r - 1) > range && rangeIndex < tempoRanges.count - 1 { rangeIndex += 1 }
        setPitch((r - 1) / range, fromSync: true)
    }

    func cycleRange() {
        let ratio = tempoRatio()
        rangeIndex = (rangeIndex + 1) % tempoRanges.count
        pitch = abs(ratio - 1) > range ? (ratio > 1 ? 1 : -1) : (ratio - 1) / range
    }

    func setBend(_ b: Double) {
        bend = b
        core.send(.bend(b))
        if keylock { applyTempo() }
    }

    func scratch(active: Bool, velocity: Double) {
        let was = scratching
        scratching = active
        core.send(.scratch(active: active, velocity: velocity))
        if was != active { applyTempo() }
    }

    // MARK: - loading / position

    func load(track: Track, left: [Float], right: [Float], analysis: TrackAnalysis?, autoGainOn: Bool) {
        pause()
        core.send(.load(left: left, right: right))
        self.track = track
        self.analysis = analysis
        loop = LoopState(beats: loopSizes[loopSizeIndex])
        hotCues = track.hotCues.count == 8 ? track.hotCues : Array(repeating: nil, count: 8)
        cuePoint = track.cue ?? analysis?.cue ?? 0
        syncOn = false
        counted = false
        if autoGainOn, let a = analysis, a.loudness > 0 {
            autoGain = max(0.35, min(2.5, 0.2 / a.loudness))
        } else { autoGain = 1 }
        // the load command clears the core asynchronously; seek after it
        core.send(.seek(cuePoint * sampleRate))
        pendingLength = left.count
        loadPosition = cuePoint
        applyTempo()
    }

    private var pendingLength = 0
    private var loadPosition: Double = 0

    func unload() {
        pause()
        core.send(.unload)
        pendingLength = 0
        track = nil
        analysis = nil
    }

    /// Estimated play position in seconds, interpolated between audio callbacks.
    func position() -> Double {
        let len = length
        guard len > 0 else { return 0 }
        if core.length != len { return loadPosition }      // load not applied by the audio thread yet
        let dt = max(0, min(0.1, hostSeconds(mach_absolute_time()) - hostSeconds(core.reportedHostTime)))
        var p = core.reportedPos + (core.reportedHostTime == 0 ? 0 : dt * core.reportedRate * sampleRate)
        if loop.on && core.reportedRate > 0 && loop.end > loop.start && p >= loop.end {
            p = loop.start + (p - loop.start).truncatingRemainder(dividingBy: loop.end - loop.start)
        }
        return max(0, min(Double(len), p)) / sampleRate
    }

    // MARK: - transport

    func play() {
        guard loaded else { return }
        if !isPlaying { playStartedAt = hostSeconds(mach_absolute_time()) }
        isPlaying = true
        core.send(.play)
    }

    func pause() {
        isPlaying = false
        core.send(.pause)
    }

    func togglePlay() {
        if cuePreviewing { cuePreviewing = false; return }
        isPlaying ? pause() : play()
    }

    func seek(_ seconds: Double) { core.send(.seek(seconds * sampleRate)) }

    // MARK: - beat grid

    func beatPeriod() -> Double { bpm() > 0 ? 60 / bpm() : 0 }
    func firstBeat() -> Double { analysis?.firstBeat ?? 0 }
    func beatIndex(at t: Double) -> Double { beatPeriod() > 0 ? (t - firstBeat()) / beatPeriod() : 0 }
    func nearestBeat(_ t: Double) -> Double {
        let p = beatPeriod()
        guard p > 0 else { return t }
        return firstBeat() + ((t - firstBeat()) / p).rounded() * p
    }
    func quantized(_ t: Double) -> Double { quantize && beatPeriod() > 0 ? nearestBeat(t) : t }

    // MARK: - cue

    func cueDown() {
        guard loaded else { return }
        if isPlaying && !cuePreviewing { pause(); seek(cuePoint); return }
        let pos = position()
        if abs(pos - cuePoint) < 0.03 {
            cueHeld = true; cuePreviewing = true; play()
        } else {
            setCue(quantized(pos)); seek(cuePoint)
        }
    }

    func cueUp() {
        if cuePreviewing && cueHeld { cuePreviewing = false; pause(); seek(cuePoint) }
        cueHeld = false
    }

    func setCue(_ t: Double) {
        cuePoint = t
        track?.cue = t
    }

    // MARK: - hot cues

    func hotCue(_ i: Int) {
        guard loaded else { return }
        if let c = hotCues[i] {
            if loop.on && (c.t < loop.start / sampleRate || c.t >= loop.end / sampleRate) { exitLoop() }
            seek(c.t)
            if !isPlaying { play() }
        } else {
            hotCues[i] = HotCue(t: quantized(position()), color: hotCueColors[i])
            track?.hotCues = hotCues
        }
    }

    func deleteHotCue(_ i: Int) {
        hotCues[i] = nil
        track?.hotCues = hotCues
    }

    // MARK: - loops

    func autoLoop(_ beatsArg: Double? = nil) {
        let beats = beatsArg ?? loopSizes[loopSizeIndex]
        guard loaded, beatPeriod() > 0 else { return }
        if loop.on && abs(loop.beats - beats) < 1e-9 { exitLoop(); return }
        let pos = position()
        var start = pos
        if quantize {
            let unit = beatPeriod() * min(1, beats)
            start = firstBeat() + ((pos - firstBeat()) / unit + 1e-6).rounded(.down) * unit
        }
        let s = max(0, start * sampleRate)
        setLoop(start: s, end: s + beats * beatPeriod() * sampleRate, beats: beats)
    }

    func setLoop(start: Double, end: Double, beats: Double) {
        loop = LoopState(on: true, start: start, end: end, beats: beats)
        core.send(.loop(on: true, start: start, end: end, jumpIn: true))
    }

    func loopIn() {
        guard loaded else { return }
        loop = LoopState(on: false, start: quantized(position()) * sampleRate, end: 0, beats: 0, pendingIn: true)
    }

    func loopOut() {
        guard loaded else { return }
        let t = quantized(position()) * sampleRate
        if t > loop.start + 64 {
            let beats = beatPeriod() > 0 ? (t - loop.start) / sampleRate / beatPeriod() : 0
            setLoop(start: loop.start, end: t, beats: beats)
        }
    }

    func exitLoop() {
        loop.on = false
        core.send(.loop(on: false, start: loop.start, end: loop.end, jumpIn: false))
    }

    func reloop() {
        if loop.on { exitLoop(); return }
        if loop.end > loop.start {
            loop.on = true
            core.send(.loop(on: true, start: loop.start, end: loop.end, jumpIn: false))
            core.send(.seek(loop.start))
            if !isPlaying { play() }
        }
    }

    func resizeLoop(_ factor: Double) {
        loopSizeIndex = max(0, min(loopSizes.count - 1, loopSizeIndex + (factor > 1 ? 1 : -1)))
        if loop.on {
            let len = (loop.end - loop.start) * factor
            guard len >= 32 else { return }
            loop.end = loop.start + len
            loop.beats *= factor
            core.send(.loop(on: true, start: loop.start, end: loop.end, jumpIn: true))
        } else {
            loop.beats = loopSizes[loopSizeIndex]
        }
    }

    func beatJump(_ beats: Double) {
        guard loaded, beatPeriod() > 0 else { return }
        let d = beats * beatPeriod() * sampleRate
        if loop.on {
            loop.start += d; loop.end += d
            core.send(.loop(on: true, start: loop.start, end: loop.end, jumpIn: false))
        }
        core.send(.seek(position() * sampleRate + d))
    }

    // MARK: - sync

    func phase() -> Double { let b = beatIndex(at: position()); return b - floor(b) }

    func phaseError(to master: Deck) -> Double {
        let ratio = master.currentBpm() / max(1e-9, currentBpm())
        var mp = master.phase()
        if ratio > 1.45 || ratio < 0.69 {
            let mb = master.beatIndex(at: master.position()) / (ratio > 1 ? 2 : 0.5)
            mp = mb - floor(mb)
        }
        var d = mp - phase()
        if d > 0.5 { d -= 1 }
        if d < -0.5 { d += 1 }
        return d
    }

    @discardableResult
    func sync(to master: Deck) -> Bool {
        guard loaded, master.loaded, bpm() > 0, master.bpm() > 0 else { return false }
        var target = master.currentBpm()
        while target / bpm() > 1.45 { target /= 2 }
        while target / bpm() < 0.69 { target *= 2 }
        setTempoRatio(target / bpm())
        alignPhase(to: master)
        return true
    }

    func alignPhase(to master: Deck) {
        guard master.loaded, master.bpm() > 0 else { return }
        seek(position() + phaseError(to: master) * beatPeriod())
    }
}
