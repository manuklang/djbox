import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import CoreMIDI
import Combine
import DJBOXCore

/// CoreMIDI connection to an AlphaTheta DDJ-GRV6 (auto-detected, hot-plug) incl. LED feedback.
@MainActor
final class MIDIController: ObservableObject {
    unowned let app: AppModel
    @Published private(set) var deviceName: String?
    /// All connected MIDI inputs (names).
    @Published private(set) var devices: [String] = []
    /// MIDI-Learn: target waiting for the next message.
    @Published var learnTarget: String?
    @Published private(set) var learnMap = MIDILearn.Map()
    /// Last raw messages (MIDI monitor).
    @Published private(set) var monitor: [String] = []
    let decoder = GRV6.Decoder()
    private let takeover = SoftTakeover()

    private var client = MIDIClientRef()
    private var inPort = MIDIPortRef()
    private var outPort = MIDIPortRef()
    private var source = MIDIEndpointRef()          // DDJ-GRV6 input
    private var dest = MIDIEndpointRef()
    private var connected: Set<MIDIEndpointRef> = []
    private var mapURL: URL { app.store.root.appendingPathComponent("midi-learn.json") }

    private var shift = [false, false, false, false]
    private var fxTargets = [0]
    private var jogLast = [0.0, 0.0]
    private var jogVel = [0.0, 0.0]
    private var jogTouch = [false, false]
    private var jogStop: [DispatchWorkItem?] = [nil, nil]
    private var bendStop: [DispatchWorkItem?] = [nil, nil]
    private var led: [Int: UInt8] = [:]
    private var ledTimer: Timer?
    /// Last handled actions (for the self-test / MIDI monitor).
    private(set) var log: [GRV6.Action] = []

    init(app: AppModel) {
        self.app = app
        decoder.invertTempo = app.grv6InvertTempo
        learnMap = MIDILearn.Map.load(app.store.root.appendingPathComponent("midi-learn.json"))
        setup()
    }

    // MARK: - CoreMIDI

    private func setup() {
        let status = MIDIClientCreateWithBlock("DJBOX" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.scan() } }
        }
        guard status == noErr else { return }
        MIDIInputPortCreateWithProtocol(client, "DJBOX In" as CFString, ._1_0, &inPort) { [weak self] list, refCon in
            let src = MIDIEndpointRef(truncatingIfNeeded: Int(bitPattern: refCon))
            var msgs: [(UInt8, UInt8, UInt8)] = []
            for packet in list.unsafeSequence() {
                let count = Int(packet.pointee.wordCount)
                let words = UnsafeRawPointer(packet).advanced(by: MemoryLayout<MIDIEventPacket>.offset(of: \.words)!)
                    .assumingMemoryBound(to: UInt32.self)
                for i in 0..<count {
                    let w = words[i]
                    guard w >> 28 == 0x2 else { continue }        // MIDI 1.0 channel voice
                    msgs.append((UInt8((w >> 16) & 0xff), UInt8((w >> 8) & 0x7f), UInt8(w & 0x7f)))
                }
            }
            guard !msgs.isEmpty else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { for m in msgs { self?.handle(m.0, m.1, m.2, from: src) } } }
        }
        MIDIOutputPortCreate(client, "DJBOX Out" as CFString, &outPort)
        scan()
        ledTimer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateLeds() }
        }
    }

    private static func name(_ e: MIDIObjectRef) -> String {
        var s: Unmanaged<CFString>?
        guard MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &s) == noErr, let v = s?.takeRetainedValue() else { return "" }
        return v as String
    }

    func scan() {
        var src = MIDIEndpointRef(), dst = MIDIEndpointRef()
        var all: [MIDIEndpointRef: String] = [:]
        for i in 0..<MIDIGetNumberOfSources() {
            let e = MIDIGetSource(i)
            let n = Self.name(e)
            all[e] = n
            if src == 0 && GRV6.matches(n) { src = e }
        }
        for i in 0..<MIDIGetNumberOfDestinations() {
            let e = MIDIGetDestination(i)
            if GRV6.matches(Self.name(e)) { dst = e; break }
        }
        for e in connected where all[e] == nil { MIDIPortDisconnectSource(inPort, e); connected.remove(e) }
        for (e, _) in all where !connected.contains(e) {
            MIDIPortConnectSource(inPort, e, UnsafeMutableRawPointer(bitPattern: Int(e)))
            connected.insert(e)
        }
        if src != source && src != 0 { app.showToast("DDJ-GRV6 verbunden") }
        source = src
        dest = dst
        led.removeAll()
        devices = all.values.sorted()
        deviceName = src != 0 ? "DDJ-GRV6" : (all.isEmpty ? nil : (all.count == 1 ? all.values.first! : "\(all.count) MIDI-Geräte"))
    }

    private func send(_ status: UInt8, _ d1: UInt8, _ value: UInt8) {
        guard dest != 0 else { return }
        let k = Int(status) << 8 | Int(d1)
        if led[k] == value { return }
        led[k] = value
        var list = MIDIEventList()
        var word: UInt32 = 0x2000_0000 | UInt32(status) << 16 | UInt32(d1) << 8 | UInt32(value)
        let port = outPort, dst = dest
        withUnsafeMutablePointer(to: &list) { lp in
            let pkt = MIDIEventListInit(lp, ._1_0)
            _ = MIDIEventListAdd(lp, MemoryLayout<MIDIEventList>.size, pkt, 0, 1, &word)
            MIDISendEventList(port, dst, lp)
        }
    }

    // MARK: - mapping

    /// `from`: source endpoint (0 = injected, treated as the DDJ-GRV6 when no other device is known).
    func handle(_ status: UInt8, _ d1: UInt8, _ d2: UInt8, from src: MIDIEndpointRef = 0) {
        if let m = MIDILearn.parse(status, d1, d2) {
            monitor.insert(String(format: "%02X %02X %02X  %@", status, d1, d2, MIDILearn.describe(m.key)), at: 0)
            if monitor.count > 12 { monitor.removeLast() }
            if let tid = learnTarget, let target = MIDILearn.targetById[tid] {
                if let b = MIDILearn.learn(m, for: target) {
                    learnMap.assign(m.key, b)
                    learnMap.save(mapURL)
                    learnTarget = nil
                    app.showToast("„\(target.title)“ (\(target.group)) → \(MIDILearn.describe(m.key))")
                }
                return
            }
            if let b = learnMap.bindings[m.key], let target = MIDILearn.targetById[b.target] {
                if let e = MIDILearn.event(m, b, kind: target.kind) { perform(target, e) }
                return
            }
        }
        guard src == 0 || src == source else { return }      // dedicated mapping only for the GRV6
        guard let a = decoder.decode(status, d1, d2) else { return }
        log.append(a)
        if log.count > 60 { log.removeFirst() }
        apply(a)
    }

    private func setRange(_ id: String, _ d: Deck, _ kp: ReferenceWritableKeyPath<Deck, Double>, _ v: Double) {
        if takeover.accept(id, hw: v, current: d[keyPath: kp]) { d[keyPath: kp] = v }
    }

    private func apply(_ a: GRV6.Action) {
        let decks = app.decks
        switch a {
        case let .play(d): app.togglePlay(decks[d])
        case let .toStart(d): decks[d].seek(0)
        case let .cueDown(d): decks[d].cueDown()
        case let .cueUp(d): decks[d].cueUp(); app.persist(decks[d])
        case let .stopToStart(d): decks[d].pause(); decks[d].seek(0)
        case let .sync(d): app.toggleSync(decks[d])
        case let .master(d): app.setMaster(decks[d])
        case let .keylock(d): decks[d].keylock.toggle()
        case let .tempoRange(d): decks[d].cycleRange()
        case let .loopIn(d): decks[d].loopIn()
        case let .autoLoop(d, b): decks[d].autoLoop(b)
        case let .loopOut(d): decks[d].loopOut()
        case let .reloop(d): decks[d].reloop()
        case let .exitLoop(d): if decks[d].loop.on { decks[d].exitLoop() }
        case let .callPrev(d): decks[d].loop.on ? decks[d].resizeLoop(0.5) : callCue(decks[d], -1)
        case let .callNext(d): decks[d].loop.on ? decks[d].resizeLoop(2) : callCue(decks[d], 1)
        case let .jump(d, dir): decks[d].beatJump(Double(dir) * decks[d].jumpBeats)
        case let .quantize(d): decks[d].quantize.toggle()
        case let .headphoneCue(d): decks[d].headphoneCue.toggle()
        case let .jogTouch(d, on): touch(d, on)
        case let .jog(d, ticks, mode): turn(d, ticks, mode)
        case let .tempo(d, p, ch):
            if takeover.accept("tempo\(ch)", hw: (p + 1) / 2, current: (decks[d].pitch + 1) / 2) { decks[d].setPitch(p) }
        case let .mixer(d, key, v):
            let id = "mixer\(d).\(key.rawValue)"
            switch key {
            case .trim: setRange(id, decks[d], \.trim, v)
            case .high: setRange(id, decks[d], \.high, v)
            case .mid: setRange(id, decks[d], \.mid, v)
            case .low: setRange(id, decks[d], \.low, v)
            case .fader: setRange(id, decks[d], \.fader, v)
            }
        case let .filter(d, v):
            if takeover.accept("filter\(d)", hw: v, current: (decks[d].filter + 1) / 2) { decks[d].filter = v * 2 - 1 }
        case let .hotCue(d, p): decks[d].hotCue(p); app.persist(decks[d])
        case let .deleteHotCue(d, p): decks[d].deleteHotCue(p); app.persist(decks[d])
        case let .padJump(d, b): decks[d].beatJump(b)
        case let .padLoop(d, b):
            decks[d].loopSizeIndex = loopSizes.firstIndex(of: b) ?? decks[d].loopSizeIndex
            decks[d].autoLoop(b)
        case let .browse(n): app.moveSelection(n)
        case let .load(d): if let t = app.selectedTrack { app.loadTrack(t, deck: d) }
        case .loadAuto: if let t = app.selectedTrack { app.loadTrack(t) }
        case let .crossfader(v):
            if takeover.accept("xfader", hw: v, current: (app.crossfader + 1) / 2) { app.crossfader = v * 2 - 1 }
        case let .masterVolume(v):
            if takeover.accept("master", hw: v, current: app.masterVolume) { app.masterVolume = v }
        case .phonesMix, .phonesVolume: break
        case let .fxType(name): if let t = FxType(rawValue: name) { for i in fxTargets { decks[i].fxType = t } }
        case let .fxTarget(t): fxTargets = t
        case .fxToggle: for i in fxTargets { decks[i].fxOn.toggle() }
        case let .fxBeat(dir):
            let steps: [Double] = [0.125, 0.25, 0.5, 0.75, 1, 2, 4]
            for i in fxTargets {
                let k = steps.firstIndex(of: decks[i].fxBeats) ?? 2
                decks[i].fxBeats = steps[max(0, min(steps.count - 1, k + dir))]
            }
        case let .fxAmount(v): for i in fxTargets { decks[i].fxAmount = v }
        case let .shift(ch, on): shift[ch] = on
        case .none: break
        }
    }

    // MARK: - MIDI-Learn

    func startLearning(_ id: String) { learnTarget = learnTarget == id ? nil : id }
    func clearBinding(_ id: String) { learnMap.remove(target: id); learnMap.save(mapURL) }
    func clearAllBindings() { learnMap = MIDILearn.Map(); learnMap.save(mapURL) }
    func binding(for id: String) -> String? { learnMap.key(for: id) }

    private func perform(_ t: MIDILearn.Target, _ e: MIDILearn.Event) {
        let parts = t.id.split(separator: ".")
        guard parts.count == 2 else { return }
        let scope = String(parts[0]), name = String(parts[1])
        let decks = app.decks
        let di: Int? = scope.hasSuffix("A") ? 0 : scope.hasSuffix("B") ? 1 : nil
        if case let .value(v) = e {
            if let i = di {
                let d = decks[i]
                let id = t.id
                switch name {
                case "pitch": if takeover.accept(id, hw: v, current: (d.pitch + 1) / 2) { d.setPitch(v * 2 - 1) }
                case "trim": setRange(id, d, \.trim, v)
                case "high": setRange(id, d, \.high, v)
                case "mid": setRange(id, d, \.mid, v)
                case "low": setRange(id, d, \.low, v)
                case "fader": setRange(id, d, \.fader, v)
                case "fxAmount": setRange(id, d, \.fxAmount, v)
                case "filter": if takeover.accept(id, hw: v, current: (d.filter + 1) / 2) { d.filter = v * 2 - 1 }
                default: break
                }
            } else if t.id == "mixer.crossfader" {
                if takeover.accept(t.id, hw: v, current: (app.crossfader + 1) / 2) { app.crossfader = v * 2 - 1 }
            } else if t.id == "master.volume" {
                if takeover.accept(t.id, hw: v, current: app.masterVolume) { app.masterVolume = v }
            }
            return
        }
        if case let .delta(n) = e {
            if t.id == "library.browse" { app.moveSelection(n) }
            else if let i = di, name == "jog" { turn(i, n * 4, .bend) }
            return
        }
        let press = e == .press
        if let i = di {
            let d = decks[i]
            switch name {
            case "cue": if press { d.cueDown() } else { d.cueUp(); app.persist(d) }
            case "bendDown": d.setBend(press ? -0.04 : 0)
            case "bendUp": d.setBend(press ? 0.04 : 0)
            default:
                guard press else { return }
                switch name {
                case "play": app.togglePlay(d)
                case "sync": app.toggleSync(d)
                case "master": app.setMaster(d)
                case "keylock": d.keylock.toggle()
                case "tempoRange": d.cycleRange()
                case "quantize": d.quantize.toggle()
                case "loop": d.autoLoop()
                case "loopHalf": d.resizeLoop(0.5)
                case "loopDouble": d.resizeLoop(2)
                case "loopIn": d.loopIn()
                case "loopOut": d.loopOut()
                case "reloop": d.reloop()
                case "jumpBack": d.beatJump(-d.jumpBeats)
                case "jumpForward": d.beatJump(d.jumpBeats)
                case "load": if let tr = app.selectedTrack { app.loadTrack(tr, deck: i) }
                case "fxOn": d.fxOn.toggle()
                default:
                    if name.hasPrefix("hotcue"), let k = Int(name.dropFirst(6)), (1...8).contains(k) {
                        if Platform.shiftPressed { d.deleteHotCue(k - 1) } else { d.hotCue(k - 1) }
                        app.persist(d)
                    }
                }
            }
            return
        }
        guard press else { return }
        switch t.id {
        case "automix.toggle": app.automix.toggle()
        case "automix.mixNow": app.automix.mixNow()
        case "link.toggle": app.link.toggle()
        case "rec.toggle": app.toggleRecording()
        default: break
        }
    }

    private func callCue(_ d: Deck, _ dir: Int) {
        let pos = d.position()
        let pts = ([d.cuePoint] + d.hotCues.compactMap { $0?.t }).sorted()
        let target = dir < 0 ? pts.last { $0 < pos - 0.05 } : pts.first { $0 > pos + 0.05 }
        if let target { d.seek(target) }
    }

    // MARK: - jog wheels

    private func touch(_ i: Int, _ on: Bool) {
        let d = app.decks[i]
        jogTouch[i] = on
        guard d.loaded else { return }
        if on { jogVel[i] = 0; jogLast[i] = CFAbsoluteTimeGetCurrent(); d.scratch(active: true, velocity: 0) }
        else { jogStop[i]?.cancel(); d.scratch(active: false, velocity: 0) }
    }

    private func turn(_ i: Int, _ ticks: Int, _ mode: GRV6.JogMode) {
        let d = app.decks[i]
        guard d.loaded, ticks != 0 else { return }
        let now = CFAbsoluteTimeGetCurrent()
        if mode == .search { d.seek(d.position() + Double(ticks) * 0.04); return }
        if mode == .scratch && jogTouch[i] {
            let dt = max(0.002, min(0.04, now - jogLast[i]))
            jogLast[i] = now
            let inst = Double(ticks) / 720 * 1.8 / dt
            jogVel[i] = jogVel[i] * 0.55 + inst * 0.45
            d.scratch(active: true, velocity: max(-8, min(8, jogVel[i])))
            jogStop[i]?.cancel()
            let w = DispatchWorkItem { [weak self] in
                guard let self, self.jogTouch[i] else { return }
                self.jogVel[i] = 0
                d.scratch(active: true, velocity: 0)
            }
            jogStop[i] = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: w)
            return
        }
        if d.isPlaying {
            d.setBend(max(-0.3, min(0.3, Double(ticks) * 0.012)))
            bendStop[i]?.cancel()
            let w = DispatchWorkItem { d.setBend(0) }
            bendStop[i] = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.07, execute: w)
        } else {
            d.seek(d.position() + Double(ticks) * 0.004)
        }
    }

    // MARK: - LEDs

    private func updateLeds() {
        guard dest != 0 else { return }
        let blink = Int(CFAbsoluteTimeGetCurrent() * 4) % 2 == 0
        for (di, d) in app.decks.enumerated() {
            let atCue = d.loaded && !d.isPlaying && abs(d.position() - d.cuePoint) < 0.02
            for ch in [di, di + 2] {
                let st = UInt8(0x90 + ch)
                let on: (Bool) -> UInt8 = { $0 ? 0x7f : 0 }
                send(st, 0x0b, on(d.isPlaying || (d.loaded && blink && !atCue)))
                send(st, 0x0c, on(atCue || d.cuePreviewing || (d.loaded && !d.isPlaying && blink)))
                send(st, 0x58, on(d.syncOn))
                send(st, 0x5c, on(d.isMaster))
                send(st, 0x1a, on(d.keylock))
                send(st, 0x10, on(d.loop.on || (d.loop.pendingIn && blink)))
                send(st, 0x11, on(d.loop.on))
                send(st, 0x4d, on(d.loop.on))
                send(st, 0x54, on(d.headphoneCue))
                send(st, 0x35, on(d.quantize))
            }
            for pc in [0x97 + 2 * di, 0x98 + 2 * di, 0x9b + 2 * di, 0x9c + 2 * di] {
                for p in 0..<8 {
                    send(UInt8(pc), UInt8(p), d.hotCues[p] != nil ? 0x7f : 0)
                    send(UInt8(pc), UInt8(0x60 + p), d.loop.on && abs(d.loop.beats - GRV6.beatLoopPads[p]) < 1e-6 ? 0x7f : 0)
                }
            }
            send(0x9f, UInt8(di), d.loaded ? 0x7f : 0)
            send(UInt8(0xb0 + di), 0x02, GRV6.vuValue(peak: Double(max(d.peakL, d.peakR))))
        }
    }
}
