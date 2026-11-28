import AppKit
import Darwin

/// Developer benchmark. Launch with PANELS_BENCH=<output file> and PANELS_DATA_DIR pointing at a scratch copy
/// of a workspace. It measures main thread time per keystroke in the note editor, per window resize step and
/// while idle with the timer running, writes one line per measurement and quits. It never runs in normal use.
enum Bench {
    static var output: String? { ProcessInfo.processInfo.environment["PANELS_BENCH"] }

    private static var lines: [String] = []

    private static func log(_ s: String) {
        lines.append(s)
        guard let path = output else { return }
        try? lines.joined(separator: "\n").appending("\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    /// CPU time the calling thread has used, in milliseconds. Called on the main thread.
    private static func threadMS() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000 }

    /// CPU time the whole process has used, in milliseconds.
    private static func processMS() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        let user = Double(u.ru_utime.tv_sec) * 1000 + Double(u.ru_utime.tv_usec) / 1000
        let sys = Double(u.ru_stime.tv_sec) * 1000 + Double(u.ru_stime.tv_usec) / 1000
        return user + sys
    }

    private static func sleep(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    static func runIfRequested() {
        guard output != nil else { return }
        Task { @MainActor in
            await sleep(5)   // let the workspace, web pages and fonts settle
            await typing(label: "note as saved", repeatText: 1)
            await typing(label: "note x10 long", repeatText: 10)
            await resize()
            await idle()
            log("DONE")
            await sleep(0.3)
            NSApp.terminate(nil)
        }
    }

    @MainActor
    private static func typing(label: String, repeatText: Int) async {
        guard let note = Workspace.shared.space.panels.first(where: { $0.kind == .note }) else { log("typing \(label): no note"); return }
        let original = note.text
        let seed = original.isEmpty ? String(repeating: "Some **bold** text and a [link](https://example.com) here.\n", count: 60) : original
        note.text = Array(repeating: seed, count: repeatText).joined(separator: "\n")
        await sleep(1)
        let host = Runtime.shared.noteHost(for: note)
        let tv = host.textView
        tv.window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length / 2, length: 0))
        await sleep(0.5)

        let chars = Array("the quick brown fox jumps over the lazy dog, **again** and again. ")
        let count = 200
        var syncTotal = 0.0, syncMax = 0.0
        let t0 = threadMS(), p0 = processMS(), w0 = Date()
        for i in 0..<count {
            let s = Date()
            tv.insertText(String(chars[i % chars.count]), replacementRange: tv.selectedRange())
            let d = Date().timeIntervalSince(s) * 1000
            syncTotal += d; syncMax = max(syncMax, d)
            await sleep(0.02)   // 50 keys per second, the runloop runs SwiftUI and TextKit work in between
        }
        let main = threadMS() - t0, proc = processMS() - p0
        let wall = Date().timeIntervalSince(w0) * 1000 - Double(count) * 20
        log(String(format: "typing %@ (%d chars): main %.2f ms/key, process %.2f ms/key, insert avg %.2f ms max %.2f ms, overrun %.0f ms",
                   label, (tv.string as NSString).length, main / Double(count), proc / Double(count),
                   syncTotal / Double(count), syncMax, wall))
        note.text = original
        await sleep(0.5)
    }

    @MainActor
    private static func resize() async {
        guard let w = WindowChrome.mainWindow else { log("resize: no window"); return }
        let start = w.contentRect(forFrameRect: w.frame).size
        let steps = 60
        let t0 = threadMS(), p0 = processMS()
        for i in 0..<steps {
            let dx = CGFloat(i % 2 == 0 ? 40 : 0)
            w.setContentSize(NSSize(width: start.width + dx, height: start.height + dx / 2))
            await sleep(0.02)
        }
        w.setContentSize(start)
        log(String(format: "resize (%d steps): main %.2f ms/step, process %.2f ms/step",
                   steps, (threadMS() - t0) / Double(steps), (processMS() - p0) / Double(steps)))
    }

    @MainActor
    private static func idle() async {
        let timers = Workspace.shared.space.panels.filter { $0.kind == .timer }.map { Runtime.shared.timer(for: $0) }
        timers.forEach { $0.start() }
        await sleep(1)
        let secs = 8.0
        let t0 = threadMS(), p0 = processMS()
        await sleep(secs)
        log(String(format: "idle with timer running (%.0f s): main %.1f ms/s, process %.1f ms/s",
                   secs, (threadMS() - t0) / secs, (processMS() - p0) / secs))
        timers.forEach { $0.reset() }
    }
}
