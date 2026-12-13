import AppKit
import DictateCore
import SwiftUI

// MARK: - The pill: a black island (spec §4 rules 1–2)
// On a notched screen (pill position Automatic) it grows out of the notch, sideways and down; elsewhere it
// floats 8 pt under the menu bar, or 80 pt above the bottom of the screen. It shows the newest dictation:
// Listening (red dot, level bars, timer), Transcribing (the bars freeze), Cleaning (a slow shimmer on the word).
// A Parakeet dictation that has recorded 10 s grows into a card with its latest words. Shape changes spring;
// with Reduce Motion they fade. When the dictation is done the pill shrinks away.
// Clicks go through the panel except on the X (shown while the mouse is over the pill) and, while a dictation
// is cleaning, its label.

/// What the pill shows. Set by `Pill`, on the main thread.
@MainActor final class PillModel: ObservableObject {
    enum State { case idle, listening, transcribing, cleaning }
    enum Placement: Hashable { case notch(width: CGFloat, height: CGFloat), top, bottom }

    @Published var state = State.idle
    @Published var liveText = ""
    @Published var levels = [CGFloat](repeating: 0, count: 12)
    @Published var elapsed: TimeInterval = 0 // whole seconds recorded
    @Published var label = ""
    @Published var skippable = false // the label skips cleanup when clicked
    @Published var live = false      // a Parakeet dictation with live words
    @Published var expanded = false  // the card with the latest words
    @Published var hovered = false   // the mouse is over the pill: the X shows
    @Published var presented = false // false: shrunk to a dot (or into the notch) and transparent
    @Published var placement = Placement.top

    // What the X and the label do, for VoiceOver (mouse clicks go through `Pill.click`). Set by `Pill`.
    var cancel: () -> Void = {}
    var skip: () -> Void = {}

    // Hit areas in the canvas (top-left origin), reported by the view; not published (no redraw).
    var xRect = CGRect.null
    var labelRect = CGRect.null
    var islandRect = CGRect.null

    /// Everything that changes the island's shape: a change springs (or, with Reduce Motion, fades).
    struct Form: Hashable {
        var presented, expanded, hovered: Bool
        var state: State
        var label: String
        var placement: Placement
    }
    var form: Form { Form(presented: presented, expanded: expanded, hovered: hovered, state: state, label: label, placement: placement) }

    /// The end of `liveText` that fits about three lines of the card, starting at a word.
    var liveTail: String {
        let limit = 120
        guard liveText.count > limit else { return liveText }
        let end = liveText.suffix(limit)
        let start = end.firstIndex(of: " ").map { end.index(after: $0) } ?? end.startIndex
        return "…" + end[start...]
    }
}

/// The panel the island lives in: never key, may sit over the menu bar, and hands its clicks to `onClick`
/// (window coordinates) instead of to the view.
final class IslandPanel: NSPanel {
    var onClick: ((NSPoint) -> Void)?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown: onClick?(event.locationInWindow)
        case .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp: break
        default: super.sendEvent(event)
        }
    }
}

@MainActor final class Pill {
    /// The panel's size: room for the widest island, the card and its shadow. Transparent outside the island.
    static let canvas = CGSize(width: 640, height: 170)
    static let bottomGap: CGFloat = 80 // .bottom: above the bottom of the visible screen
    static let shadowRoom: CGFloat = 14

    let model = PillModel()
    var onCancel: (() -> Void)?
    var onSkip: (() -> Void)?
    private var panel: IslandPanel
    private let host: NSHostingView<IslandView>
    private var timer: Timer? // 30 Hz while visible: mouse, timer, card
    private var shownID: UUID?
    private var started: Date? // the shown dictation's recording start
    private var hideToken = 0  // a newer show or hide cancels a pending hide's orderOut

    init() {
        host = NSHostingView(rootView: IslandView(model: model))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: Self.canvas)
        panel = Pill.makePanel(host)
        panel.onClick = { [weak self] p in self?.click(p) }
        model.cancel = { [weak self] in self?.onCancel?() }
        model.skip = { [weak self] in if self?.model.skippable == true { self?.onSkip?() } }
        // A display change can leave the panel stuck off the active Space; rebuild it.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let wasVisible = self.panel.isVisible
                self.rebuild()
                if wasVisible { self.place(); self.panel.orderFrontRegardless() }
            }
        }
    }

    private func rebuild() {
        panel.orderOut(nil)
        panel = Pill.makePanel(host)
        panel.onClick = { [weak self] p in self?.click(p) }
    }

    private static func makePanel(_ view: NSView) -> IslandPanel {
        let panel = IslandPanel(contentRect: NSRect(origin: .zero, size: canvas),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the island draws its own
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = view
        return panel
    }

    /// On the screen with the mouse: at the notch (Automatic, notched screen), under the menu bar, or near
    /// the bottom.
    private func place() {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens[0]
        let size = Self.canvas, vf = screen.visibleFrame
        let origin: NSPoint
        switch Store.shared.settings.pillPosition {
        case .auto where Self.notch(of: screen) != nil:
            let n = Self.notch(of: screen)!
            model.placement = .notch(width: n.width, height: n.height)
            origin = NSPoint(x: n.midX - size.width / 2, y: screen.frame.maxY - size.height)
        case .bottom:
            model.placement = .bottom
            origin = NSPoint(x: vf.midX - size.width / 2, y: vf.minY + Self.bottomGap - Self.shadowRoom)
        default:
            model.placement = .top
            origin = NSPoint(x: vf.midX - size.width / 2, y: vf.maxY - 8 - size.height)
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
    }

    /// The notch's width, height and centre, or nil for a screen without one.
    private static func notch(of screen: NSScreen) -> (width: CGFloat, height: CGFloat, midX: CGFloat)? {
        guard screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea else { return nil }
        let width = screen.frame.width - left.width - right.width
        guard width > 0 else { return nil }
        return (width, screen.safeAreaInsets.top, screen.frame.minX + left.width + width / 2)
    }

    /// Shows the newest dictation; nil shrinks the pill away.
    func show(_ job: Job?) {
        guard let job else { hide(); return }
        hideToken += 1
        if job.id != shownID {
            shownID = job.id
            started = job.stage == .recording ? Date() : nil
            model.elapsed = 0
            model.levels = [CGFloat](repeating: 0, count: model.levels.count)
            model.liveText = job.liveText
            model.live = job.live != nil
            model.expanded = false
        }
        switch job.stage {
        case .recording: model.state = .listening
        case .transcribing: model.state = .transcribing
        case .cleaning: model.state = .cleaning
        }
        model.label = Self.label(job)
        model.skippable = job.stage == .cleaning && job.kind == .dictate
        updateCard()
        if !panel.isVisible {
            place()
            model.presented = false
            panel.orderFrontRegardless()
            if !panel.isOnActiveSpace { // belt and braces: stuck off-Space for any reason -> fresh panel
                rebuild(); place(); panel.orderFrontRegardless()
                log("pill rebuilt: was off the active Space")
            }
            log("pill show \(job.stage) frame=\(panel.frame) visible=\(panel.isVisible) onActiveSpace=\(panel.isOnActiveSpace) occl=\(panel.occlusionState.contains(.visible))")
            let token = hideToken // a hide in this same turn must not be undone: it would re-present the pill
            DispatchQueue.main.async { if self.hideToken == token { self.model.presented = true } } // after the shrunk state is drawn: it grows
        } else {
            model.presented = true
        }
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(t, forMode: .common) // keeps running while a menu is open
            timer = t
        }
    }

    private static func label(_ job: Job) -> String {
        switch job.stage {
        case .recording: return "Listening"
        case .transcribing: return "Transcribing"
        case .cleaning:
            switch job.kind {
            case .dictate: return "Cleaning · click to skip"
            case .edit: return "Editing"
            case .translate: return "Translating"
            }
        }
    }

    /// The level bars while listening; they freeze after.
    func level(_ l: Float) {
        guard model.state == .listening else { return }
        var levels = model.levels
        levels.removeFirst()
        levels.append(CGFloat(l))
        model.levels = levels
    }

    /// The shown dictation's words so far.
    func setLiveText(_ text: String) {
        model.liveText = text
        updateCard()
    }

    /// The card opens only while listening; once open it stays until the dictation is done.
    private func updateCard() {
        let can = model.live && model.state != .idle && model.elapsed >= 10 && !model.liveText.isEmpty
        let want = can && (model.expanded || model.state == .listening)
        if want != model.expanded { model.expanded = want }
    }

    /// Shrinks the island away, then orders the panel out.
    private func hide() {
        shownID = nil
        started = nil
        guard panel.isVisible else { return }
        model.presented = false
        model.skippable = false
        panel.ignoresMouseEvents = true
        hideToken += 1
        let token = hideToken
        let delay = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.25 : 0.45
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.hideToken == token else { return }
            self.timer?.invalidate()
            self.timer = nil
            self.panel.orderOut(nil)
            let m = self.model
            m.state = .idle; m.liveText = ""; m.live = false; m.expanded = false; m.hovered = false; m.elapsed = 0
            m.levels = [CGFloat](repeating: 0, count: m.levels.count)
        }
    }

    private func tick() {
        if model.state == .listening, let started {
            let seconds = Date().timeIntervalSince(started).rounded(.down)
            if seconds != model.elapsed { model.elapsed = seconds; updateCard() }
        }
        trackMouse()
    }

    /// The X shows while the mouse is over the island; the panel takes clicks only on the X and on a
    /// skippable label.
    private func trackMouse() {
        let p = canvasPoint(panel.convertPoint(fromScreen: NSEvent.mouseLocation))
        let over = model.presented && model.islandRect.contains(p)
        if over != model.hovered {
            model.hovered = over
            if !over { model.xRect = .null }
        }
        let takes = over && (hitsX(p) || hitsLabel(p))
        if panel.ignoresMouseEvents == takes { panel.ignoresMouseEvents = !takes }
    }

    private func click(_ windowPoint: NSPoint) {
        let p = canvasPoint(windowPoint)
        guard model.presented else { return }
        if model.hovered && hitsX(p) { onCancel?() } else if hitsLabel(p) { onSkip?() }
    }

    private func hitsX(_ p: CGPoint) -> Bool { model.xRect.insetBy(dx: -4, dy: -4).contains(p) }
    private func hitsLabel(_ p: CGPoint) -> Bool { model.skippable && model.labelRect.contains(p) }

    /// Window coordinates (bottom-left origin) to the canvas's (top-left).
    private func canvasPoint(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x, y: Self.canvas.height - p.y) }
}

// MARK: - Views

struct IslandView: View {
    @ObservedObject var model: PillModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private static let space = "pill"
    private static let labelFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let timerFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private static let barsWidth: CGFloat = 12 * 3 + 11 * 2
    private static let cardWidth: CGFloat = 360

    private var spring: Animation { .spring(response: 0.3, dampingFraction: 0.75) }
    private var listening: Bool { model.state == .listening }
    private var notch: (width: CGFloat, height: CGFloat)? {
        if case .notch(let w, let h) = model.placement { return (w, h) }
        return nil
    }
    private var bottom: Bool { model.placement == .bottom }

    var body: some View {
        ZStack(alignment: bottom ? .bottom : .top) {
            if reduceMotion {
                island.id(model.form).transition(.opacity) // a plain fade between shapes
            } else {
                island
            }
        }
        .padding(.bottom, bottom ? Pill.shadowRoom : 0)
        .frame(width: Pill.canvas.width, height: Pill.canvas.height, alignment: bottom ? .bottom : .top)
        .coordinateSpace(.named(Self.space))
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : spring, value: model.form)
        .animation(reduceMotion ? nil : spring, value: model.liveText)
    }

    // MARK: Island

    private var island: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: notch == nil ? 17 : 0,
                                           bottomLeadingRadius: model.expanded ? 18 : notchRadius,
                                           bottomTrailingRadius: model.expanded ? 18 : notchRadius,
                                           topTrailingRadius: notch == nil ? 17 : 0, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            if notch != nil { notchRow } else { floatingRow }
            if model.expanded { liveLines }
        }
        .padding(.bottom, model.expanded ? 12 : 0)
        .frame(width: islandWidth)
        .background(shape.fill(Color.black))
        .overlay {
            if contrast == .increased { shape.strokeBorder(Color.white.opacity(0.6), lineWidth: 1) }
        }
        .clipShape(shape)
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .scaleEffect(model.presented || notch != nil || reduceMotion ? 1 : 0.3, anchor: bottom ? .bottom : .top)
        .opacity(model.presented ? 1 : 0)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { model.islandRect = $0 }
    }

    private var notchRadius: CGFloat { notch.map { min(14, $0.height / 2) } ?? 17 }

    /// nil = as wide as the row (a compact floating pill).
    private var islandWidth: CGFloat? {
        if let notch {
            let row = notch.width + 2 * (model.presented ? wing : 0) + 28
            return model.expanded ? max(row, Self.cardWidth) : row
        }
        return model.expanded ? Self.cardWidth : nil
    }

    // MARK: Rows

    /// Floating: dot, bars, label, timer, X.
    private var floatingRow: some View {
        HStack(spacing: 10) {
            dot
            bars(maxHeight: 16)
            if model.expanded { Spacer(minLength: 8) }
            HStack(spacing: 8) {
                labelView
                if listening { timer }
                if model.hovered { closeButton }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
    }

    /// Notch: dot and bars to the left of the notch, label, timer and X to its right, both wings as wide.
    private var notchRow: some View {
        let height = notch?.height ?? 34, width = notch?.width ?? 0
        return HStack(spacing: 0) {
            HStack(spacing: 8) { dot; bars(maxHeight: min(16, height - 14)) }
                .frame(width: model.presented ? wing : 0, alignment: .leading)
            Color.clear.frame(width: width)
            HStack(spacing: 8) {
                labelView
                if listening { timer }
                if model.hovered { closeButton }
            }
            .frame(width: model.presented ? wing : 0, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: height)
        .frame(maxWidth: .infinity) // centred on the notch when the card is wider
        .clipped()
    }

    /// One notch wing: the wider of its two sides' contents, so the notch stays centred.
    private var wing: CGFloat {
        let left = 8 + 8 + Self.barsWidth
        var right = Self.width(model.label, Self.labelFont)
        if listening { right += 8 + Self.width(Self.clock(model.elapsed), Self.timerFont) }
        if model.hovered { right += 8 + 16 }
        return max(left, right)
    }

    private static func width(_ s: String, _ font: NSFont) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: font]).width) + 2
    }

    // MARK: Parts

    private var dot: some View {
        Circle()
            .fill(listening ? Color(nsColor: .systemRed) : Color.white.opacity(0.45))
            .frame(width: 8, height: 8)
    }

    private func bars(maxHeight: CGFloat) -> some View {
        let opacity = listening ? (contrast == .increased ? 1 : 0.7) : 0.35
        return HStack(alignment: .center, spacing: 2) {
            ForEach(model.levels.indices, id: \.self) { i in
                Capsule()
                    .fill(Color.white.opacity(opacity))
                    .frame(width: 3, height: max(3, model.levels[i] * maxHeight))
            }
        }
        .frame(height: maxHeight)
        .animation(reduceMotion ? nil : .linear(duration: 0.08), value: model.levels)
    }

    private var labelView: some View {
        Group {
            if model.state == .cleaning && !reduceMotion {
                ShimmerText(text: model.label)
            } else {
                Text(model.label).foregroundStyle(Color.white.opacity(0.92))
            }
        }
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1)
        .fixedSize()
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { model.labelRect = $0 }
        .accessibilityAddTraits(model.skippable ? .isButton : [])
        .accessibilityAction { model.skip() }
    }

    private var timer: some View {
        Text(Self.clock(model.elapsed))
            .font(.system(size: 12, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(Color.white.opacity(0.6))
            .fixedSize()
    }

    private static func clock(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private var closeButton: some View {
        Image(systemName: "xmark")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(Color.white.opacity(0.9))
            .frame(width: 16, height: 16)
            .background(Circle().fill(Color.white.opacity(0.2)))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { model.xRect = $0 }
            .accessibilityLabel("Cancel")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.cancel() }
    }

    private var liveLines: some View {
        Text(model.liveTail)
            .font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.88))
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .transition(.opacity)
    }
}

/// "Cleaning": the word at half white, with a brighter band sweeping across it slowly. No spinner.
private struct ShimmerText: View {
    let text: String
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let period = 2.2
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
            Text(text)
                .foregroundStyle(Color.white.opacity(0.5))
                .overlay {
                    GeometryReader { g in
                        Text(text)
                            .foregroundStyle(Color.white)
                            .mask {
                                LinearGradient(colors: [.clear, .white, .clear], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: g.size.width * 0.5)
                                    .offset(x: (phase * 1.5 - 0.5) * g.size.width)
                            }
                    }
                }
        }
    }
}
