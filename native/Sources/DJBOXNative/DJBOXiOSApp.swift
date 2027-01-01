#if os(iOS)
import SwiftUI
import UIKit
import DJBOXCore

/// DJBOX on the iPad and the iPhone: the same decks, mixer and library as on the Mac, in landscape, full screen.
/// The iPhone gets a compact layout (`CompactContentView`).
@main
struct DJBOXiOSApp: App {
    @StateObject private var model: AppModel
    @Environment(\.scenePhase) private var phase

    init() {
        let env = ProcessInfo.processInfo.environment
        let root = env["DJBOX_NATIVE_DATA"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? LibraryStore.defaultRoot
        _model = StateObject(wrappedValue: AppModel(storeRoot: root))
        UIApplication.shared.isIdleTimerDisabled = true      // the screen stays on during a set
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if UIDevice.current.userInterfaceIdiom == .phone { CompactContentView() } else { ContentView() }
            }
                .environmentObject(model)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                .task {
                    if ProcessInfo.processInfo.environment["DJBOX_SELFTEST"] != nil { await SelfTest.run(model) }
                }
        }
        .onChange(of: phase) { _, p in
            if p == .active { model.scanMusicFolder(); model.engine.start() }
        }
    }
}
#endif
