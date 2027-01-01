import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The few things that differ between the Mac and the iPad.
enum Platform {
    static var isPad: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    /// iPhone: compact layout.
    @MainActor static var isPhone: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .phone
        #else
        return false
        #endif
    }

    /// ⇧ held (fine adjustment on knobs, delete a hot cue). The iPad uses long press / context menus instead.
    @MainActor static var shiftPressed: Bool {
        #if os(macOS)
        return NSEvent.modifierFlags.contains(.shift)
        #else
        return false
        #endif
    }

    /// Folder the iPad app imports music into; visible in the Files app as "DJBOX / Musik".
    static var musicFolder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Musik", isDirectory: true)
    }

    /// Where recordings go: ~/Music/DJBOX Recordings on the Mac, "DJBOX / Aufnahmen" in the Files app on the iPad.
    static var recordingsFolder: URL {
        #if os(macOS)
        return FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("DJBOX Recordings", isDirectory: true)
        #else
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Aufnahmen", isDirectory: true)
        #endif
    }
}
