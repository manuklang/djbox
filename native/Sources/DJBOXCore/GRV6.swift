import Foundation

/// AlphaTheta / Pioneer DJ DDJ-GRV6: decodes raw MIDI into DJ actions.
/// Same message map as the Electron mapping (`controllers/ddj-grv6.js`):
/// controller decks 1/3 drive deck A (0), decks 2/4 drive deck B (1); mixer channels 1/2 drive the strips.
public enum GRV6 {
    public static func matches(_ name: String) -> Bool { name.range(of: "GRV6", options: .caseInsensitive) != nil }

    public enum JogMode: Equatable { case scratch, bend, search }
    public enum MixerKey: String, Equatable { case trim, high, mid, low, fader }

    public enum Action: Equatable {
        case play(Int), toStart(Int), cueDown(Int), cueUp(Int), stopToStart(Int)
        case sync(Int), master(Int), keylock(Int), tempoRange(Int)
        case loopIn(Int), autoLoop(Int, Double), loopOut(Int), reloop(Int), exitLoop(Int)
        case callPrev(Int), callNext(Int), jump(Int, Int), quantize(Int), headphoneCue(Int)
        case jogTouch(Int, Bool), jog(Int, Int, JogMode)
        case tempo(Int, Double, Int)          // -1…1 (top = slower)
        case mixer(Int, MixerKey, Double)               // 0…1
        case filter(Int, Double)                         // 0…1 (0.5 = off)
        case hotCue(Int, Int), deleteHotCue(Int, Int), padJump(Int, Double), padLoop(Int, Double)
        case browse(Int), load(Int), loadAuto
        case crossfader(Double), masterVolume(Double), phonesMix(Double), phonesVolume(Double)
        case fxType(String), fxTarget([Int]), fxToggle, fxBeat(Int), fxAmount(Double)
        case shift(Int, Bool)
        case none                                        // known message without an effect
    }

    public static let beatJumpPads: [Double] = [-1, 1, -2, 2, -4, 4, -8, 8]
    public static let beatLoopPads: [Double] = [0.25, 0.5, 1, 2, 4, 8, 16, 32]
    static let fxForSlot = ["Echo", "Echo", "Echo", "Echo", "Reverb", "Echo", "Echo", "Echo", "Echo", "Echo", "Echo", "Reverb", "Echo", "Echo"]
    static let padChannels: [Int: (Int, Bool)] = [0x7: (0, false), 0x8: (0, true), 0x9: (1, false), 0xa: (1, true),
                                                   0xb: (0, false), 0xc: (0, true), 0xd: (1, false), 0xe: (1, true)]

    /// VU LED value (5 steps: -24/-18/-12/-6/0 dBFS) for CC 0x02 on channels 0xB0/0xB1.
    public static func vuValue(peak: Double) -> UInt8 {
        let db = 20 * log10(peak + 1e-9)
        for (th, v) in [(0.0, 0x77), (-6, 0x65), (-12, 0x57), (-18, 0x41), (-24, 0x26)] where db >= th { return UInt8(v) }
        return 0
    }

    public final class Decoder {
        public var invertTempo = false
        private var msb: [Int: Int] = [:]
        public init() {}

        /// 14-bit CC: 0…1, or nil while waiting for the MSB.
        func hires(_ status: UInt8, _ cc: UInt8, _ value: UInt8) -> Double? {
            if cc < 0x20 { msb[Int(status) << 8 | Int(cc)] = Int(value); return Double(value) / 127 }
            guard let m = msb[Int(status) << 8 | Int(cc - 0x20)] else { return nil }
            return Double(m << 7 | Int(value)) / 16383
        }

        /// Returns nil for messages the mapping does not know.
        public func decode(_ status: UInt8, _ d1: UInt8, _ d2: UInt8) -> Action? {
            let type = status & 0xf0, ch = Int(status & 0x0f)
            if type == 0x80 { return decode(0x90 | UInt8(ch), d1, 0) }
            let on = type == 0x90 && d2 > 0
            let deckFor = [0, 1, 0, 1]

            // deck buttons
            if type == 0x90 && ch <= 3 {
                let d = deckFor[ch]
                switch d1 {
                case 0x3f: return .shift(ch, on)
                case 0x0b: return on ? .play(d) : Action.none
                case 0x47: return on ? .toStart(d) : Action.none
                case 0x0c: return on ? .cueDown(d) : .cueUp(d)
                case 0x48: return on ? .stopToStart(d) : Action.none
                case 0x58: return on ? .sync(d) : Action.none
                case 0x5c: return on ? .master(d) : Action.none
                case 0x1a: return on ? .keylock(d) : Action.none
                case 0x60: return on ? .tempoRange(d) : Action.none
                case 0x10: return on ? .loopIn(d) : Action.none
                case 0x4c: return on ? .autoLoop(d, 4) : Action.none
                case 0x11: return on ? .loopOut(d) : Action.none
                case 0x4d: return on ? .reloop(d) : Action.none
                case 0x50: return on ? .exitLoop(d) : Action.none
                case 0x51: return on ? .callPrev(d) : Action.none
                case 0x53: return on ? .callNext(d) : Action.none
                case 0x3d: return on ? .jump(d, -1) : Action.none
                case 0x3e: return on ? .jump(d, 1) : Action.none
                case 0x35: return on ? .quantize(d) : Action.none
                case 0x54: return on ? .headphoneCue(d) : Action.none
                case 0x36, 0x67: return .jogTouch(d, on)
                default: return nil
                }
            }

            // deck + mixer CCs
            if type == 0xb0 && ch <= 3 {
                let d = deckFor[ch]
                switch d1 {
                case 0x00, 0x20:
                    guard let v = hires(status, d1, d2), d1 == 0x20 else { return Action.none }
                    let p = (v * 2 - 1) * (invertTempo ? -1 : 1)
                    return .tempo(d, p, ch)
                case 0x22: return .jog(d, Int(d2) - 64, .scratch)
                case 0x21, 0x23: return .jog(d, Int(d2) - 64, .bend)
                case 0x29, 0x26: return .jog(d, Int(d2) - 64, .search)
                default: break
                }
                let keys: [UInt8: MixerKey] = [0x04: .trim, 0x07: .high, 0x0b: .mid, 0x0f: .low, 0x13: .fader]
                guard let key = keys[d1 & 0x1f], d1 < 0x40 else { return nil }
                guard ch <= 1 else { return Action.none }      // mixer channels 3/4 unused
                guard let v = hires(status, d1, d2) else { return Action.none }
                return .mixer(d, key, v)
            }

            // performance pads
            if type == 0x90, let (d, shifted) = GRV6.padChannels[ch] {
                guard on else { return Action.none }
                let pad = Int(d1 & 0x07), bank = d1 & 0xf8
                switch bank {
                case 0x00, 0x30: return shifted ? .deleteHotCue(d, pad) : .hotCue(d, pad)
                case 0x20: return .padJump(d, GRV6.beatJumpPads[pad] * (shifted ? 4 : 1))
                case 0x60: return .padLoop(d, GRV6.beatLoopPads[pad])
                default: return nil
                }
            }

            // global mixer
            if type == 0xb0 && ch == 6 {
                if d1 == 0x40 { return .browse(d2 < 64 ? Int(d2) : Int(d2) - 128) }
                let base = d1 & 0x1f
                guard let v = hires(status, d1, d2) else { return Action.none }
                switch base {
                case 0x1f: return .crossfader(v)
                case 0x08: return .masterVolume(v)
                case 0x0c: return .phonesMix(v)
                case 0x0d: return .phonesVolume(v)
                case 0x17, 0x18: return .filter(Int(base - 0x17), v)
                case 0x19, 0x1a: return Action.none
                default: return nil
                }
            }
            if type == 0x90 && ch == 6 {
                guard on else { return Action.none }
                if (0x46...0x49).contains(d1) { return .load(Int(d1 - 0x46) % 2) }
                if d1 == 0x41 || d1 == 0x42 { return .loadAuto }
                if d1 == 0x65 || d1 == 0x7a { return Action.none }
                return nil
            }

            // Beat FX
            if ch == 4 {
                if type == 0x90 {
                    guard on else { return Action.none }
                    if (0x20...0x2d).contains(d1) { return .fxType(GRV6.fxForSlot[Int(d1 - 0x20)]) }
                    if (0x10...0x1b).contains(d1) {
                        let t: [UInt8: [Int]] = [0x10: [0], 0x11: [1], 0x12: [0], 0x13: [1]]
                        return .fxTarget(t[d1] ?? [0, 1])
                    }
                    if d1 == 0x47 { return .fxToggle }
                    if d1 == 0x4a || d1 == 0x4b { return .fxBeat(d1 == 0x4a ? -1 : 1) }
                    return nil
                }
                if type == 0xb0 && (d1 == 0x02 || d1 == 0x22) {
                    guard let v = hires(status, d1, d2) else { return Action.none }
                    return .fxAmount(v)
                }
            }
            return nil
        }
    }
}

/// Soft takeover: a hardware fader/knob only takes effect once it meets the software value.
public final class SoftTakeover {
    private var last: [String: Double] = [:]
    public init() {}
    public func accept(_ id: String, hw: Double, current: Double) -> Bool {
        let prev = last[id]
        last[id] = hw
        if abs(hw - current) < 0.04 { return true }
        guard let prev else { return abs(hw - current) < 0.15 }
        if abs(prev - current) < 0.04 { return true }          // already picked up: follow
        return (prev - current) * (hw - current) <= 0          // crossed over
    }
}
