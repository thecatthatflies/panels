import SwiftUI
import AppKit
import WebKit

/// Keeps live, non-serializable objects (shells, web views, editors, timers) alive
/// independently of SwiftUI view identity so layout changes never kill a session.
final class Runtime {
    static let shared = Runtime()

    private var terminals: [UUID: TerminalController] = [:]
    private var webs: [UUID: WebController] = [:]
    private var notes: [UUID: NoteEditorHost] = [:]
    private var timers: [UUID: TimerModel] = [:]

    // MARK: factories

    func terminal(for panel: Panel) -> TerminalController {
        if let t = terminals[panel.id] { return t }
        let t = TerminalController(panel: panel)
        let id = panel.id
        t.view.onFocus = { Workspace.shared.focus(id, grabFirstResponder: false) }
        terminals[id] = t
        return t
    }

    func web(for panel: Panel, configuration: WKWebViewConfiguration? = nil) -> WebController {
        if let w = webs[panel.id] { return w }
        let w = WebController(panel: panel, configuration: configuration)
        let id = panel.id
        w.webView.onFocus = { Workspace.shared.focus(id, grabFirstResponder: false) }
        webs[id] = w
        return w
    }

    func noteHost(for panel: Panel) -> NoteEditorHost {
        if let h = notes[panel.id] { return h }
        let h = NoteEditorHost(panel: panel)
        notes[panel.id] = h
        return h
    }

    func timer(for panel: Panel) -> TimerModel {
        if let t = timers[panel.id] { return t }
        let t = TimerModel(panel: panel)
        timers[panel.id] = t
        return t
    }

    // MARK: lifecycle

    func release(_ id: UUID) {
        terminals[id]?.terminate()
        terminals[id] = nil
        webs[id]?.webView.stopLoading()
        webs[id] = nil
        notes[id] = nil
        timers[id]?.pause()
        timers[id] = nil
    }

    /// A closed web panel stays loaded (media paused) while it can still be brought back with undo, so
    /// reopening it returns the same page, scroll and video position instead of a fresh load.
    func park(_ id: UUID) {
        if let w = webs[id] {
            w.webView.evaluateJavaScript("document.querySelectorAll('video,audio').forEach(function(m){m.pause()})", completionHandler: nil)
            let keep = w
            terminals[id]?.terminate(); terminals[id] = nil
            notes[id] = nil
            timers[id]?.pause(); timers[id] = nil
            webs[id] = keep
        } else {
            release(id)
        }
    }

    func releaseWeb(_ id: UUID) {
        webs[id]?.webView.stopLoading()
        webs[id] = nil
    }

    func terminateAll() {
        terminals.values.forEach { $0.terminate() }
    }

    func makeFirstResponder(for id: UUID) {
        let view: NSView?
        if let t = terminals[id] { view = t.view }
        else if let w = webs[id] { view = w.webView }
        else if let n = notes[id] { view = n.textView }
        else { view = nil }
        guard let v = view, let window = v.window else { return }
        window.makeFirstResponder(v)
    }

    /// Native views swallow drag sessions, so hide them while a panel is being dragged.
    func setDragging(_ on: Bool) {
        terminals.values.forEach { $0.view.isHidden = on }
        webs.values.forEach { $0.webView.isHidden = on }
        notes.values.forEach { $0.scrollView.isHidden = on }
    }
}
