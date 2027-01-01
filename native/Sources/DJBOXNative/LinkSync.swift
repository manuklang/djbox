import Foundation
import Combine
import DJBOXCore

/// Ableton Link on the app side (port of `link-sync.js`):
///  - the master deck follows the session tempo and bar phase (quantum 4),
///  - tempo changes by the DJ (pitch fader / MIDI) are sent to the session,
///  - alone in the session, the playing master deck defines tempo and phase.
@MainActor
final class LinkSync: ObservableObject {
    unowned let app: AppModel
    @Published private(set) var enabled = false
    @Published private(set) var peers = 0
    @Published private(set) var sessionBpm: Double = 0
    private(set) var peer: LinkPeer?

    private let quantum = 4.0
    private var lastPushAt = 0.0
    private var lastForceAt = 0.0
    private var seenTouch: [Int: Double] = [:]
    private var lastPeers = 0
    private var peersChangedAt = 0.0
    private var enabledAt = 0.0
    private var linkBend: [Int: Double] = [:]

    init(app: AppModel) { self.app = app }

    private func now() -> Double { hostSeconds(mach_absolute_time()) }
    private func wrap(_ d: Double) -> Double {
        let q = quantum
        return ((d.truncatingRemainder(dividingBy: q) + q * 1.5).truncatingRemainder(dividingBy: q)) - q / 2
    }

    func toggle() { setEnabled(!enabled) }

    func setEnabled(_ on: Bool) {
        if on == enabled { return }
        if on {
            let m = app.master
            let bpm = (m?.loaded == true && (m?.bpm() ?? 0) > 0) ? m!.currentBpm() : 120
            let p = LinkPeer(bpm: bpm)
            p.onChange = { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
            }
            p.start()
            peer = p
            enabled = true
            enabledAt = now()
            refresh()
            app.showToast("Ableton Link an")
        } else {
            peer?.stop()
            peer = nil
            enabled = false
            peers = 0
            for d in app.decks where (linkBend[d.index] ?? 0) != 0 { linkBend[d.index] = 0; d.setBend(0) }
            app.showToast("Ableton Link aus")
        }
    }

    private func refresh() {
        guard let p = peer else { return }
        peers = p.numPeers
        sessionBpm = p.bpm
    }

    /// 60 Hz from the app tick.
    func tick() {
        guard enabled, let p = peer else { return }
        let count = p.numPeers
        if count != peers { peers = count }            // also catches changes without a notification
        let n = peers
        let sBpm = p.bpm
        if abs(sBpm - sessionBpm) > 0.005 { sessionBpm = sBpm }
        guard let m = app.master, m.loaded, m.isPlaying, m.bpm() > 0 else { return }
        let t = now()
        if n != lastPeers { lastPeers = n; peersChangedAt = t }
        var target = sBpm
        while target / m.currentBpm() > 1.45 { target /= 2 }
        while target / m.currentBpm() < 0.69 { target *= 2 }
        let fold = target / sBpm

        // 1) tempo
        if m.pitchTouchedAt > (seenTouch[m.index] ?? 0) {
            seenTouch[m.index] = m.pitchTouchedAt
            p.setTempo(m.currentBpm() / fold)
            lastPushAt = t
        } else if n == 0 {
            if abs(m.currentBpm() / fold - sBpm) > 0.005 && t - lastPushAt > 0.1 {
                p.setTempo(m.currentBpm() / fold)
                lastPushAt = t
            }
        } else if t - lastPushAt > 0.4 {
            let ratio = target / m.bpm()
            if abs(ratio - m.tempoRatio()) > 1e-5 { m.setTempoRatio(ratio) }
        }

        // 2) phase: audible beat of the deck vs. session beat
        let latency = app.engine.outputLatency
        let deckBeat = m.beatIndex(at: m.position() - latency * m.tempoRatio())
        let linkBeat = p.beatAt() * fold
        let err = wrap(linkBeat - deckBeat)
        if n == 0 {
            if abs(err) > 0.02 && t - lastForceAt > 0.5 {
                p.forceBeat(deckBeat / fold)
                lastForceAt = t
            }
            if (linkBend[m.index] ?? 0) != 0 { linkBend[m.index] = 0; m.setBend(0) }
            return
        }
        let justStarted = t - m.playStartedAt < 1.5 || t - peersChangedAt < 1.5 || t - enabledAt < 1.5
        if justStarted && abs(err) > 0.1 {
            m.seek(m.position() + err * m.beatPeriod())
            return
        }
        let bend = abs(err) < 0.004 ? 0 : max(-0.04, min(0.04, err * 0.5))
        if abs(bend - (linkBend[m.index] ?? 0)) > 1e-4 { linkBend[m.index] = bend; m.setBend(bend) }
    }

    /// Phase difference (beats, -2…2) between the master deck and the session, for the self-test.
    func phaseError() -> Double? {
        guard let p = peer, let m = app.master, m.bpm() > 0 else { return nil }
        var target = p.bpm
        while target / m.currentBpm() > 1.45 { target /= 2 }
        while target / m.currentBpm() < 0.69 { target *= 2 }
        let deckBeat = m.beatIndex(at: m.position() - app.engine.outputLatency * m.tempoRatio())
        return wrap(p.beatAt() * (target / p.bpm) - deckBeat)
    }
}
