import Foundation
import Combine
import DJBOXCore

/// Auto-Mix: picks the next track (tempo, Camelot key, energy flow), plans the transition from both
/// song structures and executes it beat-locked to the outgoing deck by moving the mixer controls
/// (EQ bass swap, mids/highs, filter, faders, echo-out) – visible in the UI.
@MainActor
final class AutoMix: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable { case smart = "Smart", list = "Liste"; var id: String { rawValue } }
    enum State { case off, starting, waiting, transition }

    unowned let app: AppModel
    @Published private(set) var state: State = .off
    @Published var mode: Mode = .smart
    @Published private(set) var progress: Double = 0
    @Published private(set) var busy = false
    var maxBars = 32

    private(set) var cur: Deck?
    private(set) var next: Deck?
    private(set) var plan: MixPlan?
    private var sOut: SongStructure?
    private var sIn: SongStructure?
    private var t0: Double = 0
    private var started = false
    private var echoCutDone = false
    private var played = Set<String>()
    private var glide: (deck: Deck, from: Double, startBeat: Double, beats: Double)?
    private var timer: Timer?
    /// Lowest values the automation drove (for the self-test).
    private(set) var minLowOut: Double = 1

    var enabled: Bool { state != .off }

    init(app: AppModel) { self.app = app }

    // MARK: - controls

    func toggle() { enabled ? stop() : start() }

    func start() {
        guard !enabled else { return }
        state = .starting
        var c = app.decks.first { $0.isPlaying && $0.loaded }
        if c == nil {
            c = app.decks.first { $0.loaded }
            if c == nil {
                guard let t = pickNext(ref: nil) else {
                    app.showToast("Auto-Mix: keine analysierten Tracks in der aktuellen Liste"); state = .off; return
                }
                app.loadTrack(t, deck: 0) { [weak self] ok in
                    guard let self, ok, self.state == .starting else { self?.stop(); return }
                    self.begin(with: self.app.decks[0], startPlayback: true)
                }
                return
            }
            begin(with: c!, startPlayback: true)
        } else {
            begin(with: c!, startPlayback: false)
        }
    }

    private func begin(with deck: Deck, startPlayback: Bool) {
        if startPlayback {
            neutral(deck)
            deck.seek(max(0, deck.analysis?.cue ?? deck.cuePoint))
            deck.play()
            app.onPlay(deck)
        }
        app.setMaster(deck)
        cur = deck
        if let t = deck.track { played.insert(t.id) }
        state = .waiting
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        prepareNext()
    }

    func stop() {
        timer?.invalidate(); timer = nil
        glide = nil
        for d in app.decks { d.autoMark = nil }
        if let c = cur, c.echoCut { c.echoCut = false; c.fxOn = false }
        state = .off
        plan = nil; next = nil; cur = nil
        progress = 0
    }

    /// Start the transition at the next 4-bar boundary.
    func mixNow() {
        guard state == .waiting, var p = plan, let s = sOut, let c = cur else { return }
        let bar = s.barAt(c.position())
        let outBar = Int(ceil((bar + 0.5) / 4)) * 4
        let maxL = max(1, s.nBars - outBar)
        if p.style != .echo { p.bars = max(4, min(p.bars, 16, (maxL / 4) * 4 == 0 ? 4 : (maxL / 4) * 4)) }
        plan = p
        setOutPoint(outBar)
    }

    func skipNext() {
        guard state == .waiting, !busy else { return }
        let exclude = next?.track?.id
        next?.unload()
        next = nil; plan = nil
        prepareNext(exclude: exclude)
    }

    // MARK: - selection

    private func candidates(exclude: String?) -> [Track] {
        let loaded = Set(app.decks.compactMap { $0.track?.id })
        let rows = app.visibleTracks.isEmpty ? app.tracks : app.visibleTracks
        return rows.filter { $0.analyzed && $0.bpm > 0 && $0.error == nil && !loaded.contains($0.id) && !played.contains($0.id) && $0.id != exclude }
    }

    func pickNext(ref: Deck?, exclude: String? = nil) -> Track? {
        let list = candidates(exclude: exclude)
        guard !list.isEmpty else { return nil }
        guard let ref else { return list.min { abs(Double($0.energy ?? 5) - 5) < abs(Double($1.energy ?? 5) - 5) } }
        if mode == .list {
            let rows = app.visibleTracks
            if let id = ref.track?.id, let i = rows.firstIndex(where: { $0.id == id }) {
                for t in rows[(i + 1)...] where list.contains(where: { $0.id == t.id }) { return t }
            }
            return list.first
        }
        let cands = list.map { TrackPicker.Candidate(id: $0.id, bpm: $0.bpm, camelot: $0.camelot, energy: $0.energy) }
        let refKey = ref.analysis?.camelot ?? ref.track?.camelot ?? ""
        let refEnergy = ref.track?.energy ?? (ref.analysis.map { SongStructure($0).energy } ?? 5)
        guard let c = TrackPicker.pick(cands, refBpm: ref.currentBpm(), refKey: refKey, refEnergy: refEnergy, setPos: played.count) else { return nil }
        return list.first { $0.id == c.id }
    }

    // MARK: - planning

    private func prepareNext(exclude: String? = nil) {
        guard enabled, !busy, let c = cur else { return }
        let nd = app.decks.first { $0 !== c }!
        guard let t = pickNext(ref: c, exclude: exclude) else {
            NSLog("AUTOMIX no candidate")
            plan = nil; next = nil
            app.showToast("Auto-Mix: keine weiteren passenden Tracks – läuft aus")
            return
        }
        busy = true
        if nd.isPlaying { nd.pause() }      // Auto-Mix takes over the second deck
        nd.syncOn = false
        app.loadTrack(t, deck: nd.index) { [weak self] ok in
            guard let self else { return }
            self.busy = false
            NSLog("AUTOMIX loaded \(t.title) ok=\(ok) loaded=\(nd.loaded) enabled=\(self.enabled)")
            guard self.enabled, ok, nd.loaded, nd.track?.id == t.id, let cur = self.cur, cur.analysis != nil, nd.analysis != nil else { return }
            self.next = nd
            self.makePlan(cur, nd)
            self.prepareDeck()
        }
    }

    private func makePlan(_ c: Deck, _ n: Deck) {
        guard let ao = c.analysis, let ai = n.analysis else { return }
        let so = SongStructure(ao), si = SongStructure(ai)
        sOut = so; sIn = si
        plan = MixPlan.make(out: so, in: si, outBpm: c.currentBpm(), inBpm: n.bpm(), outKey: ao.camelot, inKey: ai.camelot, maxBars: maxBars)
        setOutPoint(plan!.outBar)
        if let p = plan { NSLog("AUTOMIX plan \(p.style.rawValue) bars=\(p.bars) swap=\(p.swap) in=\(p.inBar) out=\(p.outBar) introIn=\(si.introEnd) outroOut=\(so.outroStart)/\(so.nBars)") }
    }

    private func setOutPoint(_ bar: Int) {
        guard var p = plan, let s = sOut, let c = cur else { return }
        var outBar = bar
        let now = s.barAt(c.position())
        if Double(outBar) < now + 0.5 { outBar = Int(ceil((now + 0.5) / 4)) * 4 }
        let maxBars = max(1, s.nBars - outBar)
        if p.style != .echo && p.bars > maxBars { p.bars = max(4, (maxBars / 4) * 4) }
        p.outBar = outBar
        plan = p
        t0 = s.barTime(Double(outBar))
        c.autoMark = (t0, s.barTime(Double(outBar + p.bars)), s.barTime(Double(outBar) + Double(p.bars) * p.swap))
        if let n = next, let si = sIn {
            n.autoMark = (si.barTime(Double(p.inBar)), si.barTime(Double(p.inBar + p.bars - p.startOffsetBars)),
                          si.barTime(Double(p.inBar) + Double(p.bars) * p.swap))
        }
    }

    private func prepareDeck() {
        guard let p = plan, let n = next, let c = cur, let si = sIn else { return }
        n.pause()
        n.seek(max(0, si.barTime(Double(p.inBar))))
        if p.sync {
            app.setMaster(c)
            n.sync(to: c)
            n.syncOn = true
        } else {
            n.syncOn = false
            n.setPitch(0, fromSync: true)
        }
        apply(n, p.incomingStart)
        setOutPoint(p.outBar)
    }

    // MARK: - control helpers

    private func apply(_ d: Deck, _ t: ChannelTargets) {
        func set(_ kp: ReferenceWritableKeyPath<Deck, Double>, _ v: Double?) {
            guard let v, abs(d[keyPath: kp] - v) > 0.002 else { return }
            d[keyPath: kp] = v
        }
        set(\.low, t.low); set(\.mid, t.mid); set(\.high, t.high); set(\.filter, t.filter); set(\.fader, t.fader)
    }

    private func neutral(_ d: Deck) {
        var t = ChannelTargets()
        t.low = 0.5; t.mid = 0.5; t.high = 0.5; t.filter = 0; t.fader = 1
        apply(d, t)
    }

    // MARK: - realtime (100 Hz)

    private func tick() {
        guard enabled, let c = cur else { return }
        if glide != nil { runGlide() }
        guard c.loaded, let p = plan, let n = next, n.loaded else {
            if state == .waiting && !c.isPlaying && c.loaded && c.position() >= c.duration - 0.1 && !busy { stop() }
            return
        }
        let period = c.beatPeriod()
        guard period > 0 else { return }
        let beats = (c.position() - t0) / period
        let total = Double(p.bars * 4)

        if state == .waiting {
            guard c.isPlaying, beats >= 0 else { return }
            state = .transition
            started = false
            echoCutDone = false
            minLowOut = 1
            if p.style == .echo { c.fxType = .echo; c.fxBeats = 0.5; c.fxAmount = 0.35; c.fxOn = true }
        }
        guard state == .transition else { return }
        let prog = min(1, max(0, beats / total))
        if !started && beats >= Double(p.startOffsetBars * 4) {
            started = true
            n.play()
            app.onPlay(n)
            if p.sync { n.alignPhase(to: c) }
        }
        let (a, b) = p.automation(prog)
        apply(c, a)
        apply(n, b)
        minLowOut = min(minLowOut, c.low)
        if p.style == .echo {
            c.fxAmount = Ramp.value(prog, 0, 1.0 / 3, 0.35, 0.85)
            if beats >= 4 && !echoCutDone { echoCutDone = true; c.echoCut = true }
        }
        if abs(prog - progress) > 0.004 || prog >= 1 { progress = prog }
        if prog >= 1 || !c.isPlaying { finish() }
    }

    private func finish() {
        guard let a = cur, let b = next, let p = plan else { return }
        a.pause()
        if p.style == .echo { a.echoCut = false; a.fxOn = false }
        neutral(a); neutral(b)
        a.autoMark = nil; b.autoMark = nil
        a.syncOn = false; b.syncOn = false
        b.syncBend = 0
        b.setBend(0)
        app.setMaster(b)
        let r = b.tempoRatio()
        if abs(r - 1) > 0.003 && abs(r - 1) < 0.045 {
            glide = (b, r, b.beatIndex(at: b.position()), 64)
        }
        if let t = b.track { played.insert(t.id) }
        cur = b; next = nil; plan = nil
        state = .waiting
        progress = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.enabled else { return }
            self.prepareNext()
        }
    }

    private func runGlide() {
        guard let g = glide, g.deck.isPlaying, state != .transition else { return }
        let t = min(1, max(0, (g.deck.beatIndex(at: g.deck.position()) - g.startBeat) / g.beats))
        g.deck.setTempoRatio(g.from + (1 - g.from) * Ramp.smooth(t))
        if t >= 1 { g.deck.setTempoRatio(1); glide = nil }
    }

    // MARK: - status for the UI

    var statusText: String {
        switch state {
        case .off: return "Aus"
        case .starting: return "Startet …"
        case .transition: return "Übergang \(Int((progress * 100).rounded())) %"
        case .waiting:
            guard plan != nil, next != nil, let c = cur else { return busy ? "Wähle nächsten Track …" : "Spielt – keine weiteren Tracks" }
            let secs = max(0, (t0 - c.position()) / max(0.01, c.tempoRatio()))
            return String(format: "Mix in %d:%02d", Int(secs) / 60, Int(secs) % 60)
        }
    }

    var planInfo: String? { plan.map { "\($0.style.title) · \($0.bars) Takte" } }
    var nextTitle: String? { next?.track.map { $0.artist.isEmpty ? $0.title : "\($0.artist) – \($0.title)" } }
}
