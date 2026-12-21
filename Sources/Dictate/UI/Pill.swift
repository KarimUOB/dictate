import AppKit
import DictateCore
import SwiftUI

// MARK: - The pill: a small glass capsule (spec §4 rules 1–2)
// The menu-bar panel's look: translucent dark glass, a hairline border, white content. On a notched screen
// (pill position Automatic) it floats just under the notch, centred on it; elsewhere it sits at one of eight
// spots around the visible screen (Settings, or drag it: it snaps to the nearest). It shows the newest dictation: listening (five white dots that move
// with the voice), transcribing (the dots rest and a slow pulse runs through them), cleaning (a slow shimmer
// on the word). A Parakeet dictation that has recorded 10 s grows into a card with its latest words. Shape
// changes spring; with Reduce Motion they fade and the dots follow the voice without bouncing. When the
// dictation is done the pill shrinks away.
// Clicks go through the panel except while the mouse is over the pill: a press there drags it, and a click
// (released without moving) on the X (shown while the mouse is over the pill) or, while a dictation is
// cleaning, its label runs that. A message (a short line for 2.5 s: what went wrong, and what to do) takes the
// pill's place; with an action, a click on it runs that.

/// What the pill shows. Set by `Pill`, on the main thread.
@MainActor final class PillModel: ObservableObject {
    enum State { case idle, listening, transcribing, cleaning, message }

    @Published var state = State.idle
    @Published var liveText = ""
    @Published var levels = [CGFloat](repeating: 0, count: 12)
    var elapsed: TimeInterval = 0 // whole seconds recorded (for the card; not shown, so not published)
    @Published var label = "" // shown while cleaning; otherwise what VoiceOver reads for the dots
    @Published var skippable = false // the label skips cleanup when clicked
    @Published var locked = false    // a held recording locked on with Space: a small lock beside the dots
    @Published var button: String?   // a message's button ("Add"): what a click on the message does
    @Published var icon: String?     // a message's symbol, before its line (a tip's light bulb)
    @Published var live = false      // a Parakeet dictation with live words
    @Published var expanded = false  // the card with the latest words
    @Published var hovered = false   // the mouse is over the pill: the X shows
    @Published var presented = false // false: shrunk to a dot (or into the notch) and transparent
    @Published var placement = PillPosition.top // where it sits; never .auto

    // What the X and the label do, for VoiceOver (mouse clicks go through `Pill.click`). Set by `Pill`.
    var cancel: () -> Void = {}
    var skip: () -> Void = {}
    var messageAction: (() -> Void)? // what a click on the message does (state .message), if anything

    // Hit areas in the canvas (top-left origin), reported by the view; not published (no redraw).
    var xRect = CGRect.null
    var labelRect = CGRect.null
    var islandRect = CGRect.null

    /// Everything that changes the pill's shape: a change springs (or, with Reduce Motion, fades).
    struct Form: Hashable {
        var presented, expanded, hovered, locked: Bool
        var state: State
        var label: String
        var placement: PillPosition
    }
    var form: Form { Form(presented: presented, expanded: expanded, hovered: hovered, locked: locked, state: state, label: label, placement: placement) }

    /// The end of `liveText` that fits about three lines of the card, starting at a word.
    var liveTail: String {
        let limit = 120
        guard liveText.count > limit else { return liveText }
        let end = liveText.suffix(limit)
        let start = end.firstIndex(of: " ").map { end.index(after: $0) } ?? end.startIndex
        return "…" + end[start...]
    }
}

/// The panel the island lives in: never key, may sit over the menu bar, and hands its left-button events to
/// `onMouse` instead of to the view.
final class IslandPanel: NSPanel {
    var onMouse: ((NSEvent) -> Void)?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp: onMouse?(event)
        case .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp: break
        default: super.sendEvent(event)
        }
    }
}

@MainActor final class Pill {
    /// The panel's size: room for the card and its shadow. Transparent outside the pill.
    static let canvas = CGSize(width: 400, height: 170)
    static let topGap: CGFloat = 8     // under the menu bar, or the notch
    static let bottomGap: CGFloat = 80 // the bottom spots: above the bottom of the visible screen
    static let shadowRoom: CGFloat = 14
    static let sideGap: CGFloat = 12   // between a left or right spot and the screen's edge

    let model = PillModel()
    var onCancel: (() -> Void)?
    var onSkip: (() -> Void)?
    private var panel: IslandPanel
    private let host: NSHostingView<IslandView>
    private var timer: Timer? // 30 Hz while visible: mouse, timer, card
    private var shownID: UUID?
    private var started: Date? // the shown dictation's recording start
    private var hideToken = 0  // a newer show or hide cancels a pending hide's orderOut
    private var messageToken = 0 // a newer message or dictation cancels a message's timer
    var current: () -> Job? = { nil } // the newest dictation in progress (set by App)
    private var messageActive = false // a message is on show: `hide` waits for its timer
    private var press: (mouse: NSPoint, origin: NSPoint, dragging: Bool)? // the left button is down on the pill

    init() {
        host = NSHostingView(rootView: IslandView(model: model))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: Self.canvas)
        panel = Pill.makePanel(host)
        panel.onMouse = { [weak self] e in self?.mouse(e) }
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
        panel.onMouse = { [weak self] e in self?.mouse(e) }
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

    /// On the screen with the mouse: under the notch (Automatic, notched screen), else at the chosen spot.
    /// `animated`: glides there (after a drop).
    private func place(animated: Bool = false) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens.first
        else { return } // no display attached
        let size = Self.canvas, vf = screen.visibleFrame
        let origin: NSPoint
        let position = Store.shared.settings.pillPosition
        if position == .auto, let n = Self.notch(of: screen) {
            model.placement = .top
            origin = NSPoint(x: n.midX - size.width / 2, y: screen.frame.maxY - n.height - Self.topGap - size.height)
        } else {
            let spot = position == .auto ? PillPosition.top : position, u = spot.unit
            model.placement = spot
            let y = u.y == 0 ? vf.maxY - Self.topGap - size.height
                : u.y == 1 ? vf.minY + Self.bottomGap - Self.shadowRoom
                : vf.midY - size.height / 2
            origin = NSPoint(x: vf.minX + Self.sideGap + (vf.width - 2 * Self.sideGap - size.width) * u.x, y: y)
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true, animate: animated)
    }

    /// The notch's height and centre, or nil for a screen without one.
    private static func notch(of screen: NSScreen) -> (height: CGFloat, midX: CGFloat)? {
        guard screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea else { return nil }
        let width = screen.frame.width - left.width - right.width
        guard width > 0 else { return nil }
        return (screen.safeAreaInsets.top, screen.frame.minX + left.width + width / 2)
    }

    /// Shows the newest dictation; nil shrinks the pill away.
    func show(_ job: Job?) {
        guard let job else { hide(); return }
        hideToken += 1
        messageToken += 1; messageActive = false; model.messageAction = nil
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
        model.locked = job.locked && job.stage == .recording
        model.button = nil; model.icon = nil
        model.skippable = job.stage == .cleaning && job.kind == .dictate
        updateCard()
        present()
    }

    /// Shows the panel (it grows in) and starts the 30 Hz timer.
    private func present() {
        if !panel.isVisible {
            place()
            model.presented = false
            panel.orderFrontRegardless()
            if !panel.isOnActiveSpace { // belt and braces: stuck off-Space for any reason -> fresh panel
                rebuild(); place(); panel.orderFrontRegardless()
                log("pill rebuilt: was off the active Space")
            }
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
        case .recording: return job.locked ? "Listening, locked on" : "Listening"
        case .transcribing: return "Transcribing"
        case .cleaning:
            switch job.kind {
            case .dictate: return "Cleaning · click to skip"
            case .edit: return "Editing"
            case .translate: return "Translating"
            }
        }
    }

    /// A short line in the pill's place for `seconds`, then it shrinks away. `action`: what a click on it does.
    /// `button`: a button drawn after the line, naming what the click does. VoiceOver reads the line out.
    /// Fixed words only, never dictated text (a correction's offer names the one word the person typed).
    func say(_ text: String, seconds: TimeInterval = 2.5, icon: String? = nil, button: String? = nil, action: (() -> Void)? = nil) {
        hideToken += 1; messageToken += 1
        let token = messageToken
        shownID = nil; started = nil
        messageActive = true
        let m = model
        m.live = false; m.expanded = false; m.liveText = ""; m.skippable = false; m.locked = false
        m.messageAction = action; m.button = action == nil ? nil : button; m.icon = icon
        m.label = text; m.state = .message
        present()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.messageToken == token else { return }
            self.messageActive = false
            m.messageAction = nil
            self.show(self.current()) // a dictation still in progress gets its pill back; none: hides
        }
    }

    /// The voice levels the dots follow while listening; they rest after.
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

    /// Shrinks the pill away, then orders the panel out.
    private func hide() {
        guard !messageActive else { return } // a message hides itself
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
            self.press = nil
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

    /// The X shows while the mouse is over the pill; the panel takes mouse events anywhere on the island
    /// (a press there drags it). Not while a press is in progress.
    private func trackMouse() {
        if let pr = press {
            // The button is up but its release hasn't arrived: it is still queued behind the drag's events (this
            // timer can run first, most often while the pill is slow to move), or it went missing. Finish the
            // drag here, or the pill would stay where it was let go; the late release then finds no press.
            if NSEvent.pressedMouseButtons & 1 == 0 {
                press = nil
                if pr.dragging { drop() }
            }
            return
        }
        let p = canvasPoint(panel.convertPoint(fromScreen: NSEvent.mouseLocation))
        let over = model.presented && model.islandRect.contains(p)
        if over != model.hovered {
            model.hovered = over
            if !over { model.xRect = .null }
        }
        if panel.ignoresMouseEvents == over { panel.ignoresMouseEvents = !over }
    }

    /// Press, drag (after 4 pt), release: a drag moves the panel and drops it on the nearest spot; a click
    /// is handled on release.
    private func mouse(_ event: NSEvent) {
        let m = NSEvent.mouseLocation
        switch event.type {
        case .leftMouseDown: press = (m, panel.frame.origin, false)
        case .leftMouseDragged:
            guard var pr = press else { return }
            if !pr.dragging && hypot(m.x - pr.mouse.x, m.y - pr.mouse.y) >= 4 { pr.dragging = true; press = pr }
            if pr.dragging { panel.setFrameOrigin(NSPoint(x: pr.origin.x + m.x - pr.mouse.x, y: pr.origin.y + m.y - pr.mouse.y)) }
        case .leftMouseUp:
            guard let pr = press else { return }
            press = nil
            if pr.dragging { drop() } else { click(event.locationInWindow) }
        default: break
        }
    }

    /// Snaps the dragged pill to the nearest spot, remembers it and glides there.
    private func drop() {
        let r = model.islandRect, f = panel.frame
        let c = NSPoint(x: f.minX + r.midX, y: f.minY + Self.canvas.height - r.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(c) })
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens.first
        else { return }
        let vf = screen.visibleFrame
        let spot = PillPosition.nearest(x: min(max((c.x - vf.minX) / vf.width, 0), 1),
                                        y: min(max((vf.maxY - c.y) / vf.height, 0), 1))
        Store.shared.settings.pillPosition = spot
        log("pill moved to \(spot.rawValue)")
        model.placement = spot
        place(animated: true)
    }

    private func click(_ windowPoint: NSPoint) {
        let p = canvasPoint(windowPoint)
        guard model.presented else { return }
        if model.hovered && hitsX(p) { onCancel?() } else if hitsLabel(p) { onSkip?() } else if hitsMessage(p) {
            let action = model.messageAction
            messageToken += 1; messageActive = false; model.messageAction = nil
            hide()
            action?()
        }
    }

    private func hitsX(_ p: CGPoint) -> Bool { model.state != .message && model.xRect.insetBy(dx: -4, dy: -4).contains(p) }
    private func hitsMessage(_ p: CGPoint) -> Bool { model.state == .message && model.messageAction != nil && model.islandRect.contains(p) }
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
    private static let cardWidth: CGFloat = 360

    private var spring: Animation { .spring(response: 0.3, dampingFraction: 0.75) }
    private var unit: (x: Double, y: Double) { model.placement.unit }
    private var alignment: Alignment {
        Alignment(horizontal: unit.x == 0 ? .leading : unit.x == 1 ? .trailing : .center,
                  vertical: unit.y == 0 ? .top : unit.y == 1 ? .bottom : .center)
    }

    var body: some View {
        ZStack(alignment: alignment) {
            if reduceMotion {
                island.id(model.form).transition(.opacity) // a plain fade between shapes
            } else {
                island
            }
        }
        .padding(.bottom, unit.y == 1 ? Pill.shadowRoom : 0)
        .frame(width: Pill.canvas.width, height: Pill.canvas.height, alignment: alignment)
        .coordinateSpace(.named(Self.space))
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : spring, value: model.form)
        .animation(reduceMotion ? nil : spring, value: model.liveText)
    }

    /// The panel's glass, tinted dark so white reads on any background, with its hairline border.
    private var island: some View {
        let shape = RoundedRectangle(cornerRadius: model.expanded ? 18 : 16, style: .continuous)
        let increased = contrast == .increased
        return VStack(alignment: .leading, spacing: 4) {
            row
            if model.expanded { liveLines }
        }
        .padding(.bottom, model.expanded ? 12 : 0)
        .frame(width: model.expanded ? Self.cardWidth : nil)
        .clipShape(shape)
        .background(shape.fill(Color.black.opacity(increased ? 0.6 : 0.35)))
        .glassEffect(.regular, in: shape)
        .overlay(shape.strokeBorder(Color.white.opacity(increased ? 0.6 : 0.14), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .scaleEffect(model.presented || reduceMotion ? 1 : 0.3, anchor: UnitPoint(x: unit.x, y: unit.y))
        .opacity(model.presented ? 1 : 0)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { model.islandRect = $0 }
    }

    /// The dots (cleaning: the word), then the X while the mouse is over the pill.
    private var row: some View {
        HStack(spacing: 10) {
            if model.state == .cleaning {
                labelView
            } else if model.state == .message {
                messageView
            } else {
                if model.locked {
                    Image(systemName: "lock.fill").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.9)).accessibilityHidden(true)
                }
                Dots(levels: model.levels, state: model.state, reduceMotion: reduceMotion)
                    .accessibilityElement()
                    .accessibilityLabel(model.label)
            }
            if model.expanded { Spacer(minLength: 8) }
            if model.hovered && model.state != .message { closeButton }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 32)
    }

    private var labelView: some View {
        Group {
            if reduceMotion {
                Text(model.label).foregroundStyle(Color.white.opacity(0.92))
            } else {
                ShimmerText(text: model.label)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1)
        .fixedSize()
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { model.labelRect = $0 }
        .onDisappear { model.labelRect = .null }
        .accessibilityAddTraits(model.skippable ? .isButton : [])
        .accessibilityAction { model.skip() }
    }

    /// A message: up to two lines, as wide as its words (300 pt at most), then its button if it has one.
    /// A click anywhere on it runs its action.
    private var messageView: some View {
        HStack(spacing: 10) {
            if let icon = model.icon {
                // A yellow fill cut to the symbol's shape: the glass draws a symbol's own colour as plain white.
                let symbol = Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                symbol.hidden().overlay(Color.yellow.mask(symbol)).accessibilityHidden(true)
            }
            AtMost(width: 300) {
                Text(model.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let button = model.button {
                Text(button)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.92)))
                    .fixedSize()
                    .accessibilityHidden(true) // the message itself is the button
            }
        }
            .padding(.vertical, 6)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { model.labelRect = $0 }
            .onDisappear { model.labelRect = .null }
            .accessibilityAddTraits(model.messageAction != nil ? .isButton : [])
            .accessibilityAction { model.messageAction?() }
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
            .padding(.horizontal, 14)
            .transition(.opacity)
    }
}

/// Its one child, offered `width` at most: a short line stays as narrow as its words, a long one wraps.
/// (`frame(maxWidth:)` would stretch the short line's pill to the full width.)
private struct AtMost: Layout {
    let width: CGFloat
    private func capped(_ p: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: min(p.width ?? width, width), height: p.height)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(capped(proposal)) ?? .zero
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Five white dots. Listening: each stretches with the voice, the newest level in the middle and older ones
/// outward, so the row ripples. Transcribing: they rest and a slow pulse runs through them. With Reduce
/// Motion they follow the voice without bouncing, and rest still and dimmed while transcribing.
private struct Dots: View {
    let levels: [CGFloat]
    let state: PillModel.State
    let reduceMotion: Bool

    private static let lag = [3, 1, 0, 2, 4] // how many levels back each dot shows
    private static let weight: [CGFloat] = [0.6, 0.9, 1, 0.85, 0.65]
    private static let size: CGFloat = 5, tallest: CGFloat = 18

    var body: some View {
        let pulsing = state == .transcribing
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !pulsing || reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<5, id: \.self) { i in
                    // 0...1: a wave running left to right through the dots every 1.4 s
                    let w = 0.5 + 0.5 * sin(t / 1.4 * 2 * .pi - Double(i) * 0.7)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: Self.size, height: height(i))
                        .scaleEffect(pulsing && !reduceMotion ? 0.85 + 0.3 * w : 1)
                        .opacity(!pulsing ? 1 : reduceMotion ? 0.5 : 0.35 + 0.65 * w)
                }
            }
            .frame(height: Self.tallest)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.55), value: levels)
    }

    private func height(_ i: Int) -> CGFloat {
        guard state == .listening, levels.count > Self.lag[i] else { return Self.size }
        let level = levels[levels.count - 1 - Self.lag[i]]
        let v = max(0, (level - 0.1) / 0.9) * Self.weight[i] // under 0.1 is room noise: the dot rests
        return Self.size + v * (Self.tallest - Self.size)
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
