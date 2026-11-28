import Foundation
import os

/// Real-time deck renderer. The UI thread sends commands; the audio thread calls `render`.
/// Variable rate (tempo + bend or scratch velocity), Hermite interpolation, sample-accurate
/// loops and a short crossfade on jumps. Key lock is applied downstream (AVAudioUnitTimePitch).
public final class PlayerCore: @unchecked Sendable {
    public enum Command {
        case load(left: [Float], right: [Float])
        case unload
        case play, pause
        case seek(Double)               // samples
        case tempo(Double)
        case bend(Double)
        case scratch(active: Bool, velocity: Double)
        case loop(on: Bool, start: Double, end: Double, jumpIn: Bool)
    }

    public let sampleRate: Double
    private var left: [Float] = []
    private var right: [Float] = []
    private var graveyard: [[Float]] = []

    // audio-thread state
    private var pos: Double = 0
    private var playing = false
    private var tempo: Double = 1
    private var bend: Double = 0
    private var eff: Double = 0
    private var scratching = false
    private var scratchVel: Double = 0
    private var loopOn = false
    private var loopStart: Double = 0
    private var loopEnd: Double = 0
    private var fadeOld: Double = -1
    private var fadeN = 0
    private let xfade = 256
    private let smooth: Double
    private let smoothFast: Double

    private var pending: [Command] = []
    private let lock = OSAllocatedUnfairLock()

    // published for the UI (written by the audio thread)
    public private(set) var reportedPos: Double = 0
    public private(set) var reportedRate: Double = 0
    public private(set) var reportedHostTime: UInt64 = 0
    public private(set) var length: Int = 0
    public private(set) var endedFlag = false

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        smooth = 1 - exp(-1 / (sampleRate * 0.012))
        smoothFast = 1 - exp(-1 / (sampleRate * 0.004))
    }

    public func send(_ c: Command) {
        lock.withLock { pending.append(c) }
    }

    /// Called from the UI thread to release replaced sample buffers outside the audio thread.
    public func collectGarbage() {
        lock.withLock { graveyard.removeAll() }
    }

    public func consumeEnded() -> Bool {
        if endedFlag { endedFlag = false; return true }
        return false
    }

    private func drain() {
        guard lock.lockIfAvailable() else { return }
        let cmds = pending
        pending.removeAll(keepingCapacity: true)
        lock.unlock()
        for c in cmds { apply(c) }
    }

    private func apply(_ c: Command) {
        switch c {
        case let .load(l, r):
            graveyard.append(left); graveyard.append(right)
            left = l; right = r.isEmpty ? l : r
            length = left.count
            pos = 0; playing = false; eff = 0; loopOn = false; fadeN = 0
        case .unload:
            graveyard.append(left); graveyard.append(right)
            left = []; right = []; length = 0; playing = false; eff = 0
        case .play: playing = true
        case .pause: playing = false
        case let .seek(p): seek(p)
        case let .tempo(t): tempo = t
        case let .bend(b): bend = b
        case let .scratch(active, v): scratching = active; scratchVel = v
        case let .loop(on, s, e, jumpIn):
            loopOn = on; loopStart = s; loopEnd = e
            if on && jumpIn && (pos >= loopEnd || pos < loopStart) { seek(loopStart) }
        }
    }

    private func seek(_ p: Double) {
        guard length > 0 else { return }
        let target = max(0, min(Double(length - 1), p))
        if eff != 0 { fadeOld = pos; fadeN = xfade }
        pos = target
    }

    @inline(__always)
    private func read(_ buf: UnsafeBufferPointer<Float>, _ p: Double) -> Float {
        let i = Int(p.rounded(.down))
        let n = buf.count
        if i < 1 || i >= n - 2 {
            return (i >= 0 && i < n) ? buf[i] : 0
        }
        let f = Float(p - Double(i))
        let xm1 = buf[i - 1], x0 = buf[i], x1 = buf[i + 1], x2 = buf[i + 2]
        let c1 = 0.5 * (x1 - xm1)
        let c2 = xm1 - 2.5 * x0 + 2 * x1 - 0.5 * x2
        let c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1)
        return ((c3 * f + c2) * f + c1) * f + x0
    }

    /// Renders `frames` samples into two (non-interleaved) channel buffers.
    public func render(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, frames: Int, hostTime: UInt64 = 0) {
        drain()
        guard length > 0 else {
            outL.update(repeating: 0, count: frames)
            outR.update(repeating: 0, count: frames)
            reportedRate = 0
            return
        }
        left.withUnsafeBufferPointer { L in
            right.withUnsafeBufferPointer { R in
                for i in 0..<frames {
                    let target = scratching ? scratchVel : (playing ? tempo + bend : 0)
                    eff += (target - eff) * (scratching ? smoothFast : smooth)
                    if !playing && !scratching && abs(eff) < 1e-4 { eff = 0 }
                    var l: Float = 0, r: Float = 0
                    if eff != 0 {
                        l = read(L, pos); r = read(R, pos)
                        if fadeN > 0 {
                            let t = Float(fadeN) / Float(xfade)
                            l = l * (1 - t) + read(L, fadeOld) * t
                            r = r * (1 - t) + read(R, fadeOld) * t
                            fadeOld += eff
                            fadeN -= 1
                        }
                        pos += eff
                        if loopOn && loopEnd > loopStart {
                            if eff > 0 && pos >= loopEnd { pos -= loopEnd - loopStart }
                            else if eff < 0 && pos < loopStart && pos > loopStart - 4096 { pos += loopEnd - loopStart }
                        }
                        if pos < 0 { pos = 0; if !scratching { eff = 0 } }
                        if pos >= Double(length - 1) {
                            pos = Double(length - 1); playing = false; eff = 0; endedFlag = true
                        }
                    }
                    outL[i] = l
                    outR[i] = r
                }
            }
        }
        reportedPos = pos
        reportedRate = eff
        reportedHostTime = hostTime
    }
}
