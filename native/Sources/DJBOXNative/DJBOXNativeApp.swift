import SwiftUI
import AppKit
import DJBOXCore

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

    init() {
        let env = ProcessInfo.processInfo.environment
        let root = env["DJBOX_NATIVE_DATA"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? LibraryStore.defaultRoot
        _model = StateObject(wrappedValue: AppModel(storeRoot: root))
    }

    var body: some Scene {
        WindowGroup("DJBOX Native") {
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
                Button("Bibliothek aus DJBOX übernehmen") { model.importFromElectronDJBOX() }
            }
            CommandMenu("Mix") {
                Button(model.recording ? "Aufnahme stoppen" : "Aufnahme starten") { model.toggleRecording() }.keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}

/// Automated end-to-end check used by CI: DJBOX_SELFTEST=<out dir>, DJBOX_SELFTEST_TRACKS=<a>:<b>:<c>
@MainActor
enum SelfTest {
    static func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    static func run(_ model: AppModel) async {
        let env = ProcessInfo.processInfo.environment
        let out = URL(fileURLWithPath: env["DJBOX_SELFTEST"] ?? NSTemporaryDirectory(), isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var report: [String: Any] = ["engineRunning": model.engine.running, "sampleRate": model.engine.sampleRate]
        var checks: [[String: Any]] = []
        func check(_ ok: Bool, _ msg: String) { checks.append(["ok": ok, "msg": msg]); NSLog("SELFTEST \(ok ? "OK  " : "FAIL") \(msg)") }

        let paths = (env["DJBOX_SELFTEST_TRACKS"] ?? "").split(separator: ":").map(String.init)
        model.addURLs(paths.map { URL(fileURLWithPath: $0) })
        var waited = 0.0
        while waited < 90 && (model.tracks.count < paths.count || model.tracks.contains { !$0.analyzed && $0.error == nil }) {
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
        await sleep(1.5)
        let p1 = A.position()
        report["deckAAdvance"] = p1 - p0
        check(model.engine.running, "AVAudioEngine running")
        check(abs((p1 - p0) - 1.5) < 0.25, "deck A plays in real time (\(String(format: "%.2f", p1 - p0)) s)")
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

        // UI snapshot of the window
        await sleep(0.5)
        if let win = NSApp.windows.first(where: { $0.isVisible }), let view = win.contentView,
           let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: out.appendingPathComponent("native-screenshot.png"))
                report["screenshot"] = true
            }
        }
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
