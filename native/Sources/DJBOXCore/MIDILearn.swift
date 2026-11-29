import Foundation

/// Generic MIDI-Learn: any note / CC / pitch-bend of any controller can drive any DJBOX control.
/// Keys use the Electron format (`note:<ch>:<d1>`, `cc:<ch>:<d1>`, plus `pb:<ch>` for pitch bend).
public enum MIDILearn {
    public enum Kind: String, Codable { case button, hold, range, relative }

    public struct Target: Identifiable, Hashable {
        public var id: String
        public var title: String
        public var group: String
        public var kind: Kind
    }

    /// Relative encoders: two's complement (1…63 = +, 65…127 = −) or centred on 64.
    public enum EncoderMode: String, Codable { case twos, center64 }

    public struct Binding: Codable, Equatable {
        public var target: String
        public var mode: EncoderMode?
        public init(target: String, mode: EncoderMode? = nil) { self.target = target; self.mode = mode }
    }

    public struct Message: Equatable {
        public var key: String
        public var kind: String          // note | cc | pb
        public var value: Int            // 0…127 (pb: 0…16383)
        public var status: UInt8, d1: UInt8, d2: UInt8
    }

    public enum Event: Equatable { case press, release, value(Double), delta(Int) }

    public static func parse(_ status: UInt8, _ d1: UInt8, _ d2: UInt8) -> Message? {
        let type = status & 0xf0, ch = Int(status & 0x0f)
        switch type {
        case 0x80: return Message(key: "note:\(ch):\(d1)", kind: "note", value: 0, status: status, d1: d1, d2: d2)
        case 0x90: return Message(key: "note:\(ch):\(d1)", kind: "note", value: Int(d2), status: status, d1: d1, d2: d2)
        case 0xb0: return Message(key: "cc:\(ch):\(d1)", kind: "cc", value: Int(d2), status: status, d1: d1, d2: d2)
        case 0xe0: return Message(key: "pb:\(ch)", kind: "pb", value: Int(d2) << 7 | Int(d1), status: status, d1: d1, d2: d2)
        default: return nil
        }
    }

    /// Human readable description of a key ("CC 7 · Kanal 1").
    public static func describe(_ key: String) -> String {
        let p = key.split(separator: ":")
        guard p.count >= 2, let ch = Int(p[1]) else { return key }
        switch p[0] {
        case "note": return "Note \(p.count > 2 ? String(p[2]) : "?") · Kanal \(ch + 1)"
        case "cc": return "CC \(p.count > 2 ? String(p[2]) : "?") · Kanal \(ch + 1)"
        case "pb": return "Pitch Bend · Kanal \(ch + 1)"
        default: return key
        }
    }

    /// Learning: does this message qualify (note-off / zero velocity is ignored), and how should it be bound?
    public static func learn(_ m: Message, for target: Target) -> Binding? {
        if m.kind == "note" && m.value == 0 { return nil }
        if target.kind == .relative {
            guard m.kind == "cc" else { return nil }
            let mode: EncoderMode = (56...72).contains(m.value) && m.value != 64 ? .center64 : .twos
            return Binding(target: target.id, mode: mode)
        }
        if target.kind == .range && m.kind == "note" { return nil }   // a fader needs a CC / pitch bend
        return Binding(target: target.id)
    }

    /// Translates a message for a bound control.
    public static func event(_ m: Message, _ b: Binding, kind: Kind) -> Event? {
        switch kind {
        case .button:
            return m.value > 0 ? .press : nil
        case .hold:
            return m.value > 0 ? .press : .release
        case .range:
            if m.kind == "pb" { return .value(Double(m.value) / 16383) }
            if m.kind == "cc" { return .value(Double(m.value) / 127) }
            return nil
        case .relative:
            guard m.kind == "cc" else { return nil }
            let d = b.mode == .center64 ? m.value - 64 : (m.value < 64 ? m.value : m.value - 128)
            return d == 0 ? nil : .delta(d)
        }
    }

    /// All learnable DJBOX controls.
    public static let targets: [Target] = {
        var t: [Target] = []
        for n in ["A", "B"] {
            let g = "Deck \(n)"
            t += [
                Target(id: "deck\(n).play", title: "Play / Pause", group: g, kind: .button),
                Target(id: "deck\(n).cue", title: "Cue", group: g, kind: .hold),
                Target(id: "deck\(n).sync", title: "Sync", group: g, kind: .button),
                Target(id: "deck\(n).master", title: "Master", group: g, kind: .button),
                Target(id: "deck\(n).pitch", title: "Pitch-Fader", group: g, kind: .range),
                Target(id: "deck\(n).bendDown", title: "Pitch Bend −", group: g, kind: .hold),
                Target(id: "deck\(n).bendUp", title: "Pitch Bend +", group: g, kind: .hold),
                Target(id: "deck\(n).jog", title: "Jog-Wheel (Bend / Suchen)", group: g, kind: .relative),
                Target(id: "deck\(n).keylock", title: "Key Lock", group: g, kind: .button),
                Target(id: "deck\(n).tempoRange", title: "Tempo-Bereich", group: g, kind: .button),
                Target(id: "deck\(n).quantize", title: "Quantize", group: g, kind: .button),
                Target(id: "deck\(n).loop", title: "Auto-Loop an/aus", group: g, kind: .button),
                Target(id: "deck\(n).loopHalf", title: "Loop ½", group: g, kind: .button),
                Target(id: "deck\(n).loopDouble", title: "Loop 2×", group: g, kind: .button),
                Target(id: "deck\(n).loopIn", title: "Loop In", group: g, kind: .button),
                Target(id: "deck\(n).loopOut", title: "Loop Out", group: g, kind: .button),
                Target(id: "deck\(n).reloop", title: "Reloop / Exit", group: g, kind: .button),
                Target(id: "deck\(n).jumpBack", title: "Beat Jump ◀", group: g, kind: .button),
                Target(id: "deck\(n).jumpForward", title: "Beat Jump ▶", group: g, kind: .button),
            ]
            for i in 1...8 { t.append(Target(id: "deck\(n).hotcue\(i)", title: "Hot Cue \(Array("ABCDEFGH")[i - 1])", group: g, kind: .button)) }
            t += [
                Target(id: "deck\(n).load", title: "Gewählten Track laden", group: g, kind: .button),
                Target(id: "deck\(n).fxOn", title: "FX an/aus", group: g, kind: .button),
                Target(id: "deck\(n).fxAmount", title: "FX-Anteil", group: g, kind: .range),
            ]
            let m = "Mixer \(n)"
            t += [
                Target(id: "mixer\(n).trim", title: "Trim", group: m, kind: .range),
                Target(id: "mixer\(n).high", title: "EQ Hi", group: m, kind: .range),
                Target(id: "mixer\(n).mid", title: "EQ Mid", group: m, kind: .range),
                Target(id: "mixer\(n).low", title: "EQ Low", group: m, kind: .range),
                Target(id: "mixer\(n).filter", title: "Filter", group: m, kind: .range),
                Target(id: "mixer\(n).fader", title: "Kanal-Fader", group: m, kind: .range),
            ]
        }
        t += [
            Target(id: "mixer.crossfader", title: "Crossfader", group: "Master", kind: .range),
            Target(id: "master.volume", title: "Master-Lautstärke", group: "Master", kind: .range),
            Target(id: "library.browse", title: "Bibliothek blättern (Encoder)", group: "Global", kind: .relative),
            Target(id: "automix.toggle", title: "Auto-Mix an/aus", group: "Global", kind: .button),
            Target(id: "automix.mixNow", title: "Auto-Mix: jetzt mischen", group: "Global", kind: .button),
            Target(id: "link.toggle", title: "Ableton Link an/aus", group: "Global", kind: .button),
            Target(id: "rec.toggle", title: "Aufnahme an/aus", group: "Global", kind: .button),
        ]
        return t
    }()

    public static let targetById: [String: Target] = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0) })

    /// Persistent mapping (`<library>/midi-learn.json`).
    public struct Map: Codable, Equatable {
        public var bindings: [String: Binding] = [:]
        public init() {}

        /// Assigns a key; a control has at most one key, a key drives one control.
        public mutating func assign(_ key: String, _ b: Binding) {
            bindings = bindings.filter { $0.value.target != b.target }
            bindings[key] = b
        }
        public func key(for target: String) -> String? { bindings.first { $0.value.target == target }?.key }
        public mutating func remove(target: String) { bindings = bindings.filter { $0.value.target != target } }

        public static func load(_ url: URL) -> Map {
            guard let d = try? Data(contentsOf: url), let m = try? JSONDecoder().decode(Map.self, from: d) else { return Map() }
            return m
        }
        public func save(_ url: URL) {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let d = try? enc.encode(self) { try? d.write(to: url, options: .atomic) }
        }
    }
}
