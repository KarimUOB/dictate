import AppKit

// MARK: - Pill overlay (top centre, under the menu bar / notch)

final class PillView: NSView {
    var text = ""
    var mode = Job.Stage.recording
    var levels = [CGFloat](repeating: 0, count: 14)
    var spin: CGFloat = 0

    override func draw(_ r: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        NSColor(white: 0.06, alpha: 0.92).setFill(); path.fill()
        NSColor(white: 1, alpha: 0.18).setStroke(); path.lineWidth = 1; path.stroke()

        let midY = bounds.midY
        // status dot
        let dotColor: NSColor = mode == .recording ? .systemRed : (mode == .cleaning ? .systemPurple : .systemBlue)
        let dot = NSRect(x: 14, y: midY - 4, width: 8, height: 8)
        dotColor.setFill(); NSBezierPath(ovalIn: dot).fill()

        if mode == .recording {
            // live level bars
            let bw: CGFloat = 3, gap: CGFloat = 3
            var x: CGFloat = 32
            NSColor.white.setFill()
            for l in levels {
                let h = max(3, l * (bounds.height - 14))
                NSBezierPath(roundedRect: NSRect(x: x, y: midY - h / 2, width: bw, height: h), xRadius: 1.5, yRadius: 1.5).fill()
                x += bw + gap
            }
        } else {
            // bouncing dots while working
            for i in 0..<3 {
                let phase = spin + CGFloat(i) * 0.6
                let a = 0.35 + 0.65 * (0.5 + 0.5 * sin(phase))
                NSColor(white: 1, alpha: a).setFill()
                NSBezierPath(ovalIn: NSRect(x: 34 + CGFloat(i) * 10, y: midY - 3, width: 6, height: 6)).fill()
            }
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium),
                                                    .foregroundColor: NSColor(white: 1, alpha: 0.9)]
        let size = (text as NSString).size(withAttributes: attrs)
        (text as NSString).draw(at: NSPoint(x: bounds.maxX - size.width - 16, y: midY - size.height / 2), withAttributes: attrs)
    }
}

final class Pill {
    private var panel: NSPanel
    private let view = PillView()
    private var timer: Timer?

    init() {
        panel = Pill.makePanel(view)
        // A display change can leave the panel stuck off the active Space; rebuild it.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let wasVisible = self.panel.isVisible
            self.rebuild()
            if wasVisible { self.place(); self.panel.orderFrontRegardless() }
        }
    }

    private func rebuild() {
        panel.orderOut(nil)
        panel = Pill.makePanel(view)
    }

    private static func makePanel(_ view: NSView) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 230, height: 34),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = view
        return panel
    }

    private func place() {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        let f = panel.frame
        panel.setFrameOrigin(NSPoint(x: vf.midX - f.width / 2, y: vf.maxY - f.height - 8))
    }

    /// nil hides it.
    func show(_ stage: Job.Stage?) {
        guard let stage else { hide(); return }
        view.mode = stage
        switch stage {
        case .recording: view.text = "Listening"
        case .transcribing: view.text = "Transcribing"
        case .cleaning: view.text = "Cleaning · click to skip"
        }
        if !panel.isVisible {
            place(); panel.alphaValue = 1; panel.orderFrontRegardless()
            if !panel.isOnActiveSpace { // belt and braces: stuck off-Space for any reason -> fresh panel
                rebuild(); place(); panel.orderFrontRegardless()
                log("pill rebuilt: was off the active Space")
            }
            log("pill show \(stage) frame=\(panel.frame) visible=\(panel.isVisible) onActiveSpace=\(panel.isOnActiveSpace) occl=\(panel.occlusionState.contains(.visible))")
        }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.view.spin += 0.25
                self.view.needsDisplay = true
            }
        }
        view.needsDisplay = true
    }

    func level(_ l: Float) {
        view.levels.removeFirst()
        view.levels.append(CGFloat(l))
    }

    func hide() {
        timer?.invalidate(); timer = nil
        panel.orderOut(nil)
        view.levels = [CGFloat](repeating: 0, count: view.levels.count)
    }
}
