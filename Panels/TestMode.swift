import AppKit

/// True while the self test or the snapshot tool runs the app. Those runs must be silent, invisible and must
/// never write the owner's preferences (they once played timer chimes, flashed the window and rewrote sound settings).
enum TestMode {
    static let active: Bool = {
        let e = ProcessInfo.processInfo.environment
        return e["PANELS_SELFTEST"] == "1" || e["PANELS_SNAPSHOTS"] != nil || e["PANELS_BENCH"] != nil
    }()

    /// Invisible and click-through: the window still lays out and renders for the tests.
    static func hide(_ w: NSWindow) {
        if w.alphaValue != 0 { w.alphaValue = 0 }
        w.ignoresMouseEvents = true
        w.hasShadow = false
    }

    /// Catch-all for test runs: any window that gets ordered on screen (pop-outs, Settings, About, sheets) is
    /// hidden at once. Earlier only the main window was hidden, so self test pop-outs flashed on the owner's screen.
    static func hideAllWindows() {
        guard active else { return }
        let nc = NotificationCenter.default
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification,
                     NSWindow.didBecomeMainNotification, NSWindow.didUpdateNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { note in
                if let w = note.object as? NSWindow { hide(w) }
            }
        }
        NSApp.windows.forEach(hide)
    }
}
