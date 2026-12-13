import AppKit
import Combine

/// Dictate's mark: a "D" whose counter holds a short waveform. Drawn in code at 18×18 pt with 1.5 pt strokes,
/// as template images, so the menu bar tints them for light, dark and the selected highlight.
enum MenuBarIcon {
    enum Look {
        case outline                        // idle: the D outlined, its waveform inside
        case solid(levels: [CGFloat]?)      // recording: a solid D, the waveform cut out; three levels move it
        case dots                           // transcribing, cleaning: the waveform settles into three dots
    }

    private static let barX: [CGFloat] = [5.75, 8.75, 11.75] // bar edges on half points: crisp at 2x
    private static let restHeights: [CGFloat] = [4.5, 8, 5.5]

    static func image(_ look: Look) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            switch look {
            case .outline:
                let d = letter(inset: 0.75)
                d.lineWidth = 1.5
                d.stroke()
                for (x, h) in zip(barX, restHeights) { bar(x, h).fill() }
            case .solid(let levels):
                // The outline's outer edge, filled; the bars are holes (even-odd). A level (0...1) sets its bar
                // from 3 pt to that bar's tallest.
                let d = letter(inset: 0)
                let heights = levels.map { zip($0, [7, 10, 8] as [CGFloat]).map { 3 + min(1, max(0, $0)) * ($1 - 3) } }
                for (x, h) in zip(barX, heights ?? restHeights) { d.append(bar(x, h)) }
                d.windingRule = .evenOdd
                d.fill()
            case .dots:
                let d = letter(inset: 0.75)
                d.lineWidth = 1.5
                d.stroke()
                for x in barX { bar(x, 1.5).fill() }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Dictate"
        return image
    }

    /// The D, 13 × 15 pt: a stem with small rounded corners, flat top and bottom, then a half-ellipse bowl.
    /// `inset` 0.75 is the centre line of the 1.5 pt outline; 0 its outer edge.
    private static func letter(inset: CGFloat) -> NSBezierPath {
        let x0 = 2.5 + inset, y0 = 1.5 + inset, h = 15 - 2 * inset, corner = 2.5 - inset
        let bowl: CGFloat = 9.5, rx = 6 - inset, ry = h / 2, mid = y0 + ry // the bowl's centre and radii
        let k: CGFloat = 0.5523 // a quarter ellipse's handle length
        let p = NSBezierPath()
        p.move(to: NSPoint(x: x0 + corner, y: y0))
        p.line(to: NSPoint(x: bowl, y: y0))
        p.curve(to: NSPoint(x: bowl + rx, y: mid), controlPoint1: NSPoint(x: bowl + k * rx, y: y0),
                controlPoint2: NSPoint(x: bowl + rx, y: mid - k * ry))
        p.curve(to: NSPoint(x: bowl, y: y0 + h), controlPoint1: NSPoint(x: bowl + rx, y: mid + k * ry),
                controlPoint2: NSPoint(x: bowl + k * rx, y: y0 + h))
        p.appendArc(withCenter: NSPoint(x: x0 + corner, y: y0 + h - corner), radius: corner, startAngle: 90, endAngle: 180)
        p.appendArc(withCenter: NSPoint(x: x0 + corner, y: y0 + corner), radius: corner, startAngle: 180, endAngle: 270)
        p.close()
        return p
    }

    /// A rounded 1.5 pt bar centred on y = 9.
    private static func bar(_ x: CGFloat, _ height: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x - 0.75, y: 9 - height / 2, width: 1.5, height: height), xRadius: 0.75, yRadius: 0.75)
    }

    @MainActor private static var watch: AnyCancellable?

    /// While recording, `button`'s waveform follows `levels` (the pill's, newest last), at most 15 times a
    /// second; nil stops it.
    @MainActor static func follow(_ levels: Published<[CGFloat]>.Publisher?, on button: NSStatusBarButton?) {
        watch = levels?
            .throttle(for: .milliseconds(67), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak button] l in
                guard l.count >= 3 else { return }
                // The newest level in the middle, older ones to the sides.
                button?.image = image(.solid(levels: [l[l.count - 2], l[l.count - 1], l[l.count - 3]]))
            }
    }
}
