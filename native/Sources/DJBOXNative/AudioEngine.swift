import AVFoundation
import AudioToolbox

/// AVAudioEngine graph: 2 decks → main mixer → peak limiter → output, plus a recorder tap.
final class AudioEngine {
    let engine = AVAudioEngine()
    let sampleRate: Double
    let decks: [Deck]
    let limiter: AVAudioUnitEffect
    private(set) var running = false
    /// Output latency (s) between the rendered and the audible sample.
    var outputLatency: Double { max(0, engine.outputNode.presentationLatency) }
    var masterPeakL: Float = 0
    var masterPeakR: Float = 0
    private var recordFile: AVAudioFile?
    private let recordLock = NSLock()

    init() {
        let outRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        sampleRate = outRate > 0 ? outRate : 48000
        decks = [Deck(index: 0, sampleRate: sampleRate), Deck(index: 1, sampleRate: sampleRate)]
        let desc = AudioComponentDescription(componentType: kAudioUnitType_Effect,
                                             componentSubType: kAudioUnitSubType_PeakLimiter,
                                             componentManufacturer: kAudioUnitManufacturer_Apple,
                                             componentFlags: 0, componentFlagsMask: 0)
        limiter = AVAudioUnitEffect(audioComponentDescription: desc)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let mixer = engine.mainMixerNode
        for d in decks { d.attach(to: engine, mixer: mixer) }
        engine.attach(limiter)
        engine.disconnectNodeOutput(mixer)
        engine.connect(mixer, to: limiter, format: format)
        engine.connect(limiter, to: engine.outputNode, format: format)
        limiter.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buf, _ in
            guard let self, let d = buf.floatChannelData else { return }
            var pl: Float = 0, pr: Float = 0
            for i in 0..<Int(buf.frameLength) { pl = max(pl, abs(d[0][i])); pr = max(pr, abs(d[1][i])) }
            self.masterPeakL = pl; self.masterPeakR = pr
            self.recordLock.lock()
            if let f = self.recordFile { try? f.write(from: buf) }
            self.recordLock.unlock()
        }
        engine.prepare()
        start()
    }

    func start() {
        guard !running else { return }
        do { try engine.start(); running = true } catch { running = false; NSLog("DJBOX: engine start failed: \(error)") }
    }

    var masterVolume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = newValue }
    }

    // MARK: - recording (WAV, 24 bit)

    var isRecording: Bool { recordLock.lock(); defer { recordLock.unlock() }; return recordFile != nil }

    func startRecording() throws -> URL {
        let dir = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("DJBOX Recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = dir.appendingPathComponent("DJBOX-Native-Mix-\(stamp).wav")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
                                       AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let f = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        recordLock.lock(); recordFile = f; recordLock.unlock()
        return url
    }

    func stopRecording() -> URL? {
        recordLock.lock()
        let url = recordFile?.url
        recordFile = nil
        recordLock.unlock()
        return url
    }
}
