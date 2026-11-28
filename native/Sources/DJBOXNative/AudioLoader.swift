import AVFoundation

enum AudioLoaderError: LocalizedError {
    case unreadable(String)
    var errorDescription: String? {
        switch self { case let .unreadable(s): return "Datei konnte nicht gelesen werden: \(s)" }
    }
}

/// Decodes any file AVFoundation can read (MP3, AAC/M4A, ALAC, WAV, AIFF, FLAC, CAF…)
/// into two float channels at the engine sample rate.
enum AudioLoader {
    static func decode(url: URL, sampleRate: Double) throws -> (left: [Float], right: [Float]) {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw AudioLoaderError.unreadable(url.lastPathComponent) }
        let inFormat = file.processingFormat
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0, let inBuf = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: frames) else {
            throw AudioLoaderError.unreadable(url.lastPathComponent)
        }
        try file.read(into: inBuf)
        let channels = Int(inFormat.channelCount)

        var buffer = inBuf
        if abs(inFormat.sampleRate - sampleRate) > 0.5 {
            guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                                channels: AVAudioChannelCount(channels), interleaved: false),
                  let converter = AVAudioConverter(from: inFormat, to: outFormat) else {
                throw AudioLoaderError.unreadable(url.lastPathComponent)
            }
            converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            let cap = AVAudioFrameCount(Double(frames) * sampleRate / inFormat.sampleRate) + 4096
            guard let outBuf = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else {
                throw AudioLoaderError.unreadable(url.lastPathComponent)
            }
            var fed = false
            var err: NSError?
            let status = converter.convert(to: outBuf, error: &err) { _, outStatus in
                if fed { outStatus.pointee = .endOfStream; return nil }
                fed = true
                outStatus.pointee = .haveData
                return inBuf
            }
            if status == .error { throw AudioLoaderError.unreadable(url.lastPathComponent) }
            buffer = outBuf
        }
        guard let data = buffer.floatChannelData else { throw AudioLoaderError.unreadable(url.lastPathComponent) }
        let n = Int(buffer.frameLength)
        let left = Array(UnsafeBufferPointer(start: data[0], count: n))
        let right = channels > 1 ? Array(UnsafeBufferPointer(start: data[1], count: n)) : left
        return (left, right)
    }

    static func mono(_ l: [Float], _ r: [Float]) -> [Float] {
        var m = [Float](repeating: 0, count: l.count)
        for i in 0..<l.count { m[i] = (l[i] + r[i]) * 0.5 }
        return m
    }

    /// Title / artist / album / genre / duration from the file's metadata.
    static func metadata(url: URL) async -> (title: String?, artist: String?, album: String?, genre: String?, duration: Double) {
        let asset = AVURLAsset(url: url)
        var title: String?, artist: String?, album: String?, genre: String?
        var duration = 0.0
        if let d = try? await asset.load(.duration) { duration = d.seconds.isFinite ? d.seconds : 0 }
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey else { continue }
                let value: String? = (try? await item.load(.stringValue)) ?? nil
                switch key {
                case .commonKeyTitle: title = value
                case .commonKeyArtist: artist = value
                case .commonKeyAlbumName: album = value
                case .commonKeyType: genre = value
                default: break
                }
            }
        }
        return (title, artist, album, genre, duration)
    }
}
