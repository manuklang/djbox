import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import DJBOXCore

#if os(macOS)
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct DJBOXNativeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model: AppModel
    @AppStorage("darkLibrary") private var darkLibrary = false

    init() {
        let env = ProcessInfo.processInfo.environment
        let root = env["DJBOX_NATIVE_DATA"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? LibraryStore.defaultRoot
        _model = StateObject(wrappedValue: AppModel(storeRoot: root))
    }

    var body: some Scene {
        WindowGroup("DJBOX") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 1180, minHeight: 760)
                .task {
                    if ProcessInfo.processInfo.environment["DJBOX_SELFTEST"] != nil { await SelfTest.run(model) }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1480, height: 920)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Dateien / Ordner importieren …") { model.importFiles() }.keyboardShortcut("o")
                Button("Bibliothek aus DJBOX (Electron) übernehmen") { model.importFromElectronDJBOX() }
                Menu("Bibliothek importieren") {
                    Button("Rekordbox (XML-Export) …") { model.importLibrary(.rekordbox) }
                    Button("Traktor (collection.nml)") { model.importLibrary(.traktor) }
                    Button("Serato (Datenbank + Crates)") { model.importLibrary(.serato) }
                }
                Divider()
                Button("Auswahl im Auto-Tagger bearbeiten") { model.openInAutoTagger(model.selection) }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                    .disabled(model.selection.isEmpty)
            }
            CommandGroup(before: .toolbar) {
                Toggle("Dunkle Bibliothek", isOn: $darkLibrary)
                Divider()
            }
            CommandMenu("Mix") {
                Button(model.recording ? "Aufnahme stoppen" : "Aufnahme starten") { model.toggleRecording() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                Button("Auto-Mix an/aus") { model.automix.toggle() }.keyboardShortcut("a", modifiers: [.command, .shift])
                Button("Auto-Mix: jetzt mischen") { model.automix.mixNow() }.keyboardShortcut("m", modifiers: [.command, .shift])
                Button("Auto-Mix: anderen nächsten Track") { model.automix.skipNext() }
                Divider()
                Button("Ableton Link an/aus") { model.link.toggle() }.keyboardShortcut("l", modifiers: [.command, .shift])
            }
            CommandMenu("Controller") {
                Button("MIDI-Learn …") { model.showMIDILearn = true }.keyboardShortcut("k", modifiers: [.command, .shift])
                Divider()
                Toggle("DDJ-GRV6: Tempo-Fader umkehren", isOn: $model.grv6InvertTempo)
                Button("MIDI-Geräte neu suchen") { model.midi?.scan() }
            }
        }
    }
}

#endif

/// Automated end-to-end check used by CI: DJBOX_SELFTEST=<out dir>, DJBOX_SELFTEST_TRACKS=<a>:<b>:<c>
@MainActor
enum SelfTest {
    static func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    static func snapshot(_ out: URL, _ report: inout [String: Any], name: String = "native-screenshot.png") {
        #if os(iOS)
        // iPad: render the key window (sheets included) into a PNG
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let win = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first else { return }
        let r = UIGraphicsImageRenderer(bounds: win.bounds)
        let img = r.image { _ in win.drawHierarchy(in: win.bounds, afterScreenUpdates: true) }
        if let png = img.pngData() {
            try? png.write(to: out.appendingPathComponent(name.replacingOccurrences(of: "native-", with: Platform.isPhone ? "iphone-" : "ipad-")))
            report[name] = true
        }
        #else
        guard let win = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }), let view = win.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: out.appendingPathComponent(name))
            report[name] = true
        }
        #endif
    }

    static func run(_ model: AppModel) async {
        let env = ProcessInfo.processInfo.environment
        let out = URL(fileURLWithPath: env["DJBOX_SELFTEST"] ?? NSTemporaryDirectory(), isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var report: [String: Any] = ["engineRunning": model.engine.running, "sampleRate": model.engine.sampleRate]
        var checks: [[String: Any]] = []
        func check(_ ok: Bool, _ msg: String) { checks.append(["ok": ok, "msg": msg]); NSLog("SELFTEST \(ok ? "OK  " : "FAIL") \(msg)") }

        model.masterVolume = 0      // silent: all checks measure before the master volume
        let paths = (env["DJBOX_SELFTEST_TRACKS"] ?? "").split(separator: ":").map(String.init)
        model.addURLs(paths.map { URL(fileURLWithPath: $0) })
        var waited = 0.0
        while waited < 180 && (model.tracks.count < paths.count || model.tracks.contains { !$0.analyzed && $0.error == nil }) {
            await sleep(0.25); waited += 0.25
        }
        report["tracks"] = model.tracks.map { ["title": $0.title, "artist": $0.artist, "bpm": $0.bpm, "key": $0.camelot, "error": $0.error ?? ""] }
        check(model.tracks.count == paths.count && model.tracks.allSatisfy { $0.analyzed }, "import + analysis of \(paths.count) tracks (\(String(format: "%.1f", waited)) s)")
        let night = model.tracks.first { $0.title.contains("Night Drive") }
        let sun = model.tracks.first { $0.title.contains("Sunrise") }
        let rain = model.tracks.first { $0.title.contains("Rain") }
        check(abs((night?.bpm ?? 0) - 124) < 0.05 && night?.camelot == "8A", "Night Drive: 124 BPM, 8A")
        check(abs((sun?.bpm ?? 0) - 128) < 0.05 && sun?.camelot == "8B", "Sunrise: 128 BPM, 8B")
        if let rain { check(abs(rain.bpm - 174) < 0.05 && rain.camelot == "9A", "Rain (AIFF): 174 BPM, 9A") }

        let A = model.decks[0], B = model.decks[1]
        if let night { model.loadTrack(night, deck: 0) }
        if let sun { model.loadTrack(sun, deck: 1) }
        waited = 0
        while waited < 20 && !(A.loaded && B.loaded && !A.loading && !B.loading) { await sleep(0.1); waited += 0.1 }
        check(A.loaded && B.loaded, "both decks loaded")
        check(abs(A.cuePoint - 0.348) < 0.03, "cue placed on first beat (\(String(format: "%.3f", A.cuePoint)))")

        model.togglePlay(A)
        let p0 = A.position()
        let w0 = Date()
        await sleep(1.5)
        let p1 = A.position()
        let wall = Date().timeIntervalSince(w0)      // a slow simulator can sleep much longer than asked
        report["deckAAdvance"] = p1 - p0
        check(model.engine.running, "AVAudioEngine running")
        check(abs((p1 - p0) - wall) < 0.25, "deck A plays in real time (\(String(format: "%.2f", p1 - p0)) s in \(String(format: "%.2f", wall)) s)")
        check(A.peakL > 0.02, "audio signal on channel A (peak \(A.peakL))")

        model.toggleSync(B)
        model.togglePlay(B)
        await sleep(2.5)
        let err = B.phaseError(to: A)
        report["syncPhaseError"] = err
        check(abs(B.currentBpm() - 124) < 0.01, "B synced to 124 BPM (\(String(format: "%.2f", B.currentBpm())))")
        check(abs(err) < 0.03, "B phase aligned (\(String(format: "%.1f", err * 60000 / 124)) ms)")

        A.setPitch(0.5)  // +5 % with key lock
        await sleep(0.8)
        check(abs(A.currentBpm() - 130.2) < 0.05 && abs(B.currentBpm() - A.currentBpm()) < 0.05, "tempo change + sync follow (\(String(format: "%.2f", B.currentBpm())))")
        A.setPitch(0)
        A.hotCue(0)
        A.autoLoop(4)
        let loop = A.loop
        await sleep(4.5)
        let pl = A.position() * A.sampleRate
        check(loop.on && pl >= loop.start - 1 && pl <= loop.end + 1, "4-beat loop holds the playhead")
        check(A.hotCues[0] != nil, "hot cue set")
        model.persist(A)

        // ---------- DDJ-GRV6 mapping (MIDI messages injected into the controller path) ----------
        if let midi = model.midi {
            A.exitLoop()
            midi.handle(0xB0, 0x0F, 0x40); midi.handle(0xB0, 0x2F, 0x00)       // LOW ch1 = centre (picks up)
            midi.handle(0xB0, 0x0F, 0x30); midi.handle(0xB0, 0x2F, 0x00)       // LOW ch1 -> 0.375
            check(abs(A.low - 0.375) < 0.01, "GRV6: 14-bit EQ LOW moves deck A (\(String(format: "%.3f", A.low)))")
            midi.handle(0xB6, 0x1F, 0x40); midi.handle(0xB6, 0x3F, 0x00)
            midi.handle(0xB6, 0x1F, 0x00); midi.handle(0xB6, 0x3F, 0x00)
            check(model.crossfader < -0.99, "GRV6: crossfader (\(String(format: "%.2f", model.crossfader)))")
            midi.handle(0xB6, 0x1F, 0x40); midi.handle(0xB6, 0x3F, 0x00)
            midi.handle(0xB0, 0x00, 0x7F); midi.handle(0xB0, 0x20, 0x7F)       // tempo fader far away -> soft takeover
            check(abs(A.pitch) < 1e-9, "GRV6: soft takeover blocks tempo jump")
            midi.handle(0x97, 0x01, 0x7F)
            check(A.hotCues[1] != nil, "GRV6: hot cue pad B on deck A")
            midi.handle(0x97, 0x64, 0x7F)
            check(A.loop.on && abs(A.loop.beats - 4) < 1e-9, "GRV6: beat-loop pad 4")
            midi.handle(0x97, 0x64, 0x7F)
            midi.handle(0x91, 0x0B, 0x7F); midi.handle(0x91, 0x0B, 0x00)
            check(!B.isPlaying, "GRV6: PLAY on deck 2 pauses deck B")
            midi.handle(0xB0, 0x0F, 0x40); midi.handle(0xB0, 0x2F, 0x00)       // back to centre
            report["grv6Actions"] = midi.log.count
        }

        // ---------- MIDI-Learn for any controller ----------
        if let midi = model.midi {
            midi.clearAllBindings()
            midi.startLearning("mixerA.low")
            midi.handle(0x89, 0x10, 0x00, from: 4242)                 // note-off: ignored while learning
            midi.handle(0xB9, 0x10, 0x40, from: 4242)                 // CC 16 on channel 10 -> learned
            check(midi.learnTarget == nil && midi.binding(for: "mixerA.low") == "cc:9:16", "MIDI-Learn: CC assigned to EQ Low A")
            midi.handle(0xB9, 0x10, 0x40, from: 4242)                 // picks up at the current value (soft takeover)
            midi.handle(0xB9, 0x10, 0x00, from: 4242)
            check(A.low < 0.01, "MIDI-Learn: learned knob drives EQ Low A (\(String(format: "%.2f", A.low)))")
            midi.handle(0xB9, 0x10, 0x40, from: 4242)
            midi.startLearning("deckB.play")
            midi.handle(0x99, 0x24, 0x7F, from: 4242)
            let wasPlaying = B.isPlaying
            midi.handle(0x99, 0x24, 0x7F, from: 4242); midi.handle(0x89, 0x24, 0x00, from: 4242)
            check(B.isPlaying != wasPlaying, "MIDI-Learn: learned pad toggles Play B")
            if B.isPlaying != wasPlaying { midi.handle(0x99, 0x24, 0x7F, from: 4242) }
            midi.startLearning("deckA.hotcue3")
            midi.handle(0x99, 0x26, 0x7F, from: 4242)
            midi.handle(0x99, 0x26, 0x7F, from: 4242)
            check(A.hotCues[2] != nil, "MIDI-Learn: learned pad sets hot cue C")
            midi.startLearning("mixer.crossfader")
            midi.handle(0x99, 0x30, 0x7F, from: 4242)                 // a note can't drive a fader
            check(midi.learnTarget == "mixer.crossfader", "MIDI-Learn: fader ignores note messages while learning")
            midi.handle(0xE9, 0x00, 0x40, from: 4242)                 // pitch bend centre -> learned
            midi.handle(0xE9, 0x00, 0x40, from: 4242)
            midi.handle(0xE9, 0x7F, 0x7F, from: 4242)
            check(model.crossfader > 0.99, "MIDI-Learn: 14-bit pitch bend drives the crossfader")
            midi.handle(0xE9, 0x00, 0x40, from: 4242)
            midi.handle(0x97, 0x04, 0x7F, from: 4242)                 // GRV6 pad message from another device: no effect
            check(A.hotCues[4] == nil, "MIDI-Learn: GRV6 mapping only reacts to the GRV6 itself")
            let saved = MIDILearn.Map.load(model.store.root.appendingPathComponent("midi-learn.json"))
            check(saved.bindings.count == 4 && saved.bindings["pb:9"]?.target == "mixer.crossfader", "MIDI-Learn: mapping saved (\(saved.bindings.count) entries)")
            model.showMIDILearn = true
            await sleep(0.6)
            snapshot(out, &report, name: "native-midi-learn.png")
            model.showMIDILearn = false
            await sleep(0.3)
        }

        // ---------- Auto-Mix: smart pick + bass-swap blend ----------
        B.unload()
        let am = model.automix!
        am.maxBars = 4
        am.start()
        waited = 0
        while waited < 15 && (am.nextTitle == nil || am.planInfo == nil) { await sleep(0.1); waited += 0.1 }
        report["automixPlan"] = am.planInfo ?? ""
        report["automixNext"] = am.nextTitle ?? ""
        check(am.nextTitle?.contains("Sunrise") == true, "Auto-Mix picks the harmonic match (\(am.nextTitle ?? "–"))")
        check(am.planInfo?.hasPrefix("Bass-Swap-Blend") == true, "Auto-Mix plan: \(am.planInfo ?? "–")")
        check(B.syncOn && abs(B.currentBpm() - A.currentBpm()) < 0.05, "Auto-Mix syncs the incoming deck")
        am.mixNow()
        waited = 0
        while waited < 12 && am.state != .transition { await sleep(0.05); waited += 0.05 }
        check(am.state == .transition, "Auto-Mix transition starts on the 4-bar boundary")
        var bothPlaying = false
        var shot = false
        waited = 0
        while waited < 20 && am.state == .transition {
            if A.isPlaying && B.isPlaying { bothPlaying = true }
            if !shot && am.progress > 0.55 { snapshot(out, &report); shot = true }
            await sleep(0.05); waited += 0.05
        }
        check(bothPlaying, "both decks play during the transition")
        check(B.isPlaying && !A.isPlaying && B.isMaster, "transition finished: B is master, A stopped")
        check(am.minLowOut < 0.05, "bass swap: EQ LOW of A pulled out (min \(String(format: "%.2f", am.minLowOut)))")
        check(abs(B.low - 0.5) < 0.01 && abs(B.fader - 1) < 0.01 && abs(A.filter) < 0.01, "mixer back to neutral after the mix")
        await sleep(1.5)
        report["automixFollowUp"] = am.nextTitle ?? ""
        check(am.nextTitle?.contains("Rain") == true, "Auto-Mix queues the following track (\(am.nextTitle ?? "–"))")
        am.stop()
        if !shot { snapshot(out, &report) }

        // ---------- Rekordbox / Traktor / Serato imports (same fixtures as the Electron tests) ----------
        if let dir = env["DJBOX_SELFTEST_IMPORT"] {
            let night = model.tracks.first { $0.title.contains("Night Drive") }
            do {
                let rb = try LibraryImport.rekordbox(URL(fileURLWithPath: dir + "/rekordbox.xml"))
                check(rb.tracks.count == 3 && rb.tracks.filter(\.exists).count == 2, "Rekordbox XML: 3 tracks, missing file detected")
                let st = model.applyImport(rb)
                report["importRekordbox"] = st.summary
                let n = night.flatMap { model.track($0.id) }
                check(st.updated == 2 && st.missing == 1 && n?.importGrid?.bpm == 124 && n?.camelot == "8A",
                      "Rekordbox: tracks matched by path, beat grid + key taken over")
                check(n?.hotCues[3]?.t == 52.6 && n?.hotCues[3]?.color == "#e62828", "Rekordbox: hot cue D with colour")
                if let n, let a = model.store.loadAnalysis(n.id) {
                    check(abs(a.firstBeat - 0.348) < 0.002 && a.bpm == 124, "Rekordbox grid normalised into the analysis (first beat \(String(format: "%.3f", a.firstBeat)))")
                }
                check(model.playlists.contains { $0.name == "Rekordbox: Gigs / Friday Warmup" && $0.trackIds.count == 2 }, "Rekordbox: playlist inside folder")
            } catch { check(false, "Rekordbox import: \(error)") }
            do {
                let tr = try LibraryImport.traktor(URL(fileURLWithPath: dir + "/collection.nml"))
                let st = model.applyImport(tr)
                report["importTraktor"] = st.summary
                let s = model.tracks.first { $0.title.contains("Sunrise") }
                check(tr.tracks.count == 2 && st.updated == 2, "Traktor NML: 2 tracks from VOLUME/DIR/FILE")
                check(s?.hotCues[1]?.t == 15 && s?.hotCues[1]?.name == "Break" && s?.hotCues[2]?.t == 30, "Traktor: hot cue + loop (CUE_V2)")
                check(model.playlists.contains { $0.name == "Traktor: Peak Time" && $0.trackIds.count == 2 } && !model.playlists.contains { $0.name.contains("_RECORDINGS") },
                      "Traktor: playlist, system playlists skipped")
            } catch { check(false, "Traktor import: \(error)") }
            do {
                let se = try LibraryImport.serato([(dir + "/_Serato_", "/")])
                let st = model.applyImport(se)
                report["importSerato"] = st.summary
                check(se.tracks.first?.camelot == "8A" && se.tracks.first?.bpm == 124 && se.tracks.first?.exists == true, "Serato: database V2 (UTF-16 tags)")
                check(model.playlists.contains { $0.name == "Serato: House / Deep" }, "Serato: subcrate House%%Deep")
                if let mp3 = se.tracks.first(where: { $0.path.hasSuffix(".mp3") }) {
                    check(mp3.cues.count == 2 && mp3.cues[0].t == 1.875 && mp3.cues[0].color == "#cc0000" && mp3.cues[1].num == 4 && mp3.cues[1].name == "Drop",
                          "Serato: cue points from the \"Serato Markers2\" ID3 tag")
                }
            } catch { check(false, "Serato import: \(error)") }
        }

        #if os(macOS)
        // ---------- Ableton Link: app session + a second peer in the network ----------
        let link = model.link!
        let m = model.master
        report["linkMaster"] = m?.name ?? "-"
        link.setEnabled(true)
        await sleep(1.5)
        let ext = LinkPeer(bpm: 133)
        ext.start()
        waited = 0
        while waited < 8 && !(ext.numPeers == 1 && link.peers == 1) { await sleep(0.1); waited += 0.1 }
        check(ext.numPeers == 1 && link.peers == 1, "Link: peers discover each other (\(ext.numPeers)/\(link.peers))")
        waited = 0
        while waited < 5 && abs(ext.bpm - (m?.currentBpm() ?? 0)) > 0.05 { await sleep(0.1); waited += 0.1 }
        check(abs(ext.bpm - (m?.currentBpm() ?? 0)) < 0.05, "Link: new peer joins the DJBOX session at the deck tempo (\(String(format: "%.2f", ext.bpm)))")
        await sleep(1.0)
        if let p = link.peer {
            let t = LinkPeer.nowMicros()
            var d = (ext.beatAt(host: t) - p.beatAt(host: t)).truncatingRemainder(dividingBy: 4)
            if d > 2 { d -= 4 }; if d < -2 { d += 4 }
            report["linkPeerPhase"] = d
            check(abs(d) < 0.01, "Link: session beat identical on both peers (\(String(format: "%.2f", d * 60000 / ext.bpm)) ms)")
        }
        let pe = link.phaseError() ?? 9
        report["linkDeckPhase"] = pe
        check(abs(pe) < 0.06, "Link: master deck on the session grid (\(String(format: "%.1f", pe * 60000 / ext.bpm)) ms)")
        ext.setTempo(126)
        waited = 0
        while waited < 4 && abs((m?.currentBpm() ?? 0) - 126) > 0.05 { await sleep(0.1); waited += 0.1 }
        check(abs((m?.currentBpm() ?? 0) - 126) < 0.05, "Link: deck follows a tempo change from the network (\(String(format: "%.2f", m?.currentBpm() ?? 0)))")
        m?.setPitch((m?.pitch ?? 0) + 0.1)          // DJ moves the pitch fader
        let want = m?.currentBpm() ?? 0
        waited = 0
        while waited < 3 && abs(ext.bpm - want) > 0.05 { await sleep(0.1); waited += 0.1 }
        check(abs(ext.bpm - want) < 0.05, "Link: pitch fader change reaches the other peer (\(String(format: "%.2f", ext.bpm)))")
        ext.stop()
        waited = 0
        while waited < 3 && link.peers != 0 { await sleep(0.1); waited += 0.1 }
        check(link.peers == 0, "Link: bye-bye removes the peer")
        link.setEnabled(false)
        #endif

        report["checks"] = checks
        let failed = checks.filter { !($0["ok"] as? Bool ?? false) }.count
        report["failed"] = failed
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: out.appendingPathComponent("selftest.json"))
        }
        model.decks.forEach { $0.pause() }
        await sleep(0.3)
        exit(failed == 0 ? 0 : 1)
    }
}
