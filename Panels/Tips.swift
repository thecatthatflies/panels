import SwiftUI
import Observation

/// First time tips: a small bubble next to a feature the first time it is on screen, one at a time, each shown
/// once. They wait until onboarding is closed and the app has been quiet for a moment, never show in test runs,
/// and Help > Show Tips Again brings them back.
enum Tip: String, CaseIterable {
    case addPanel, layouts, palette, moveP, popOut, lockIn, youtube

    var title: String {
        switch self {
        case .addPanel: return "Add a panel"
        case .layouts: return "Layouts"
        case .palette: return "Find anything"
        case .moveP: return "Move panels"
        case .popOut: return "Pop out"
        case .lockIn: return "Lock in"
        case .youtube: return "Video only"
        }
    }

    var message: String {
        switch self {
        case .addPanel: return "Notes, terminals, web pages, tasks and a focus timer. Cmd N adds a note."
        case .layouts: return "Tile arranges panels for you. Manual lets you place them and drag the dividers. Cmd Option 1 and 2 switch."
        case .palette: return "Cmd K finds panels, workspaces, layouts, themes and commands."
        case .moveP: return "Drag a panel by its header onto another panel to dock it there. Double click the header to zoom."
        case .popOut: return "Puts this panel in its own window that stays on top, even on other desktops."
        case .lockIn: return "Hides everything but your panels and the timer. Cmd Shift L, Escape to leave."
        case .youtube: return "Hides the feed, comments and suggestions. Ads and sponsor segments are skipped too."
        }
    }
}

@Observable
final class Tips {
    static let shared = Tips()

    /// The tip on screen and the anchor it points at.
    private(set) var current: (tip: Tip, anchor: String)?

    @ObservationIgnored private var anchors: [Tip: [String]] = [:]
    @ObservationIgnored private var pending: DispatchWorkItem?
    @ObservationIgnored private let seenKey = "tipsSeen"

    private var seen: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: seenKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: seenKey) }
    }

    private var allowed: Bool { !TestMode.active && !Workspace.shared.onboardingOpen }

    func isShowing(_ tip: Tip, anchor: String) -> Bool { current?.tip == tip && current?.anchor == anchor }

    func register(_ tip: Tip, anchor: String) {
        guard !seen.contains(tip.rawValue) else { return }
        if !(anchors[tip] ?? []).contains(anchor) { anchors[tip, default: []].append(anchor) }
        schedule()
    }

    func unregister(_ tip: Tip, anchor: String) {
        anchors[tip]?.removeAll { $0 == anchor }
        if isShowing(tip, anchor: anchor) { current = nil; schedule() }
    }

    func dismiss(_ tip: Tip) {
        var s = seen
        s.insert(tip.rawValue)
        seen = s
        if current?.tip == tip { current = nil }
        schedule(after: 1.5)
    }

    func showAgain() {
        seen = []
        current = nil
        schedule(after: 0.5)
    }

    /// Picks the next tip after a quiet moment, in the order of `Tip.allCases`.
    func schedule(after delay: Double = 2.5) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.pickNext() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func pickNext() {
        guard current == nil else { return }
        guard allowed else { if !TestMode.active { schedule(after: 3) }; return }
        let done = seen
        for tip in Tip.allCases where !done.contains(tip.rawValue) {
            if let anchor = anchors[tip]?.first {
                withAnimation(Motion.quick) { current = (tip, anchor) }
                return
            }
        }
    }
}

private struct TipAnchor: ViewModifier {
    let tip: Tip
    let anchor: String
    let active: Bool
    let edge: Edge
    private var tips: Tips { Tips.shared }
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .onAppear { if active { tips.register(tip, anchor: anchor) } }
            .onDisappear { tips.unregister(tip, anchor: anchor) }
            .onChange(of: active) { _, on in
                if on { tips.register(tip, anchor: anchor) } else { tips.unregister(tip, anchor: anchor) }
            }
            .popover(isPresented: Binding(get: { tips.isShowing(tip, anchor: anchor) },
                                          set: { if !$0 && tips.isShowing(tip, anchor: anchor) { tips.dismiss(tip) } }),
                     arrowEdge: edge) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tip.title).font(Typo.ui(13, bold: true)).foregroundStyle(theme.textC)
                    Text(tip.message).font(Typo.ui(12)).foregroundStyle(theme.mutedC)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("Got it") { tips.dismiss(tip) }
                            .buttonStyle(.plain)
                            .font(Typo.ui(12, bold: true))
                            .foregroundStyle(theme.accentC)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(14)
                .frame(width: 250)
            }
    }
}

extension View {
    /// Points the first time tip `tip` at this view while `active`. `anchor` tells apart several views that can
    /// carry the same tip (the first one registered gets it).
    func tip(_ tip: Tip, anchor: String = "", active: Bool = true, edge: Edge = .bottom) -> some View {
        modifier(TipAnchor(tip: tip, anchor: anchor, active: active, edge: edge))
    }
}
