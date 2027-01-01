#if os(macOS)
import AppKit
import DJBOXCore

/// Connection to Auto-Tagger: opens tracks there and reads the messages it leaves in the inbox.
@MainActor
final class AutoTaggerLink {
    static let bundleID = "local.autotagger"
    /// First version that accepts files from other apps.
    static let minimumVersion = "1.3"

    private unowned let app: AppModel

    init(app: AppModel) {
        self.app = app
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(messageArrived), name: TagInbox.notification,
                                                            object: nil, suspensionBehavior: .deliverImmediately)
        NotificationCenter.default.addObserver(self, selector: #selector(messageArrived),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
        readInbox()
    }

    @objc nonisolated private func messageArrived() {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.readInbox() } }
    }

    func readInbox() {
        for message in TagInbox.take(from: app.store.root) { app.receive(message) }
    }

    func open(_ tracks: [Track]) {
        let files = tracks.compactMap(\.path).filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
        guard !files.isEmpty else {
            app.showToast(tracks.count == 1 ? "Die Datei wurde nicht gefunden" : "Die Dateien wurden nicht gefunden")
            return
        }
        guard let url = Self.newestApp() else {
            app.showToast("Dafür brauchst du Auto-Tagger \(Self.minimumVersion) oder neuer")
            return
        }
        NSWorkspace.shared.open(files, withApplicationAt: url, configuration: NSWorkspace.OpenConfiguration()) { [weak app] _, error in
            guard let error else { return }
            let text = error.localizedDescription
            Task { @MainActor in app?.showToast("Auto-Tagger konnte nicht geöffnet werden: \(text)") }
        }
        if files.count < tracks.count { app.showToast("\(tracks.count - files.count) Dateien wurden nicht gefunden") }
    }

    /// The newest installed copy (an older one may be kept as a backup), if it is new enough.
    private static func newestApp() -> URL? {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID)
            .map { ($0, Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0") }
            .filter { $0.1.compare(minimumVersion, options: .numeric) != .orderedAscending }
            .max { $0.1.compare($1.1, options: .numeric) == .orderedAscending }?.0
    }
}
#endif
