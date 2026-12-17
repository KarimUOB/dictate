// Draws Dictate's app icon and writes Resources/AppIcon-1024.png and Resources/AppIcon.icns.
//   swift scripts/make-icon.swift
// AppKit only. The .iconset is built in a temporary directory and removed afterwards.
import AppKit

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let out = root.appendingPathComponent("Resources")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func bitmap(_ px: Int) -> NSBitmapImageRep {
    NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
}

func png(_ rep: NSBitmapImageRep, to url: URL) throws {
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

func rgb(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// A superellipse (exponent 5): the continuous-corner "squircle" of the macOS icon grid.
func plate(_ rect: NSRect) -> NSBezierPath {
    let n = 5.0, steps = 720
    let p = NSBezierPath()
    for i in 0..<steps {
        let t = Double(i) / Double(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = rect.midX + rect.width / 2 * CGFloat(c.magnitude < 1e-12 ? 0 : (c < 0 ? -1 : 1) * pow(c.magnitude, 2 / n))
        let y = rect.midY + rect.height / 2 * CGFloat(s.magnitude < 1e-12 ? 0 : (s < 0 ? -1 : 1) * pow(s.magnitude, 2 / n))
        i == 0 ? p.move(to: NSPoint(x: x, y: y)) : p.line(to: NSPoint(x: x, y: y))
    }
    p.close()
    return p
}

let master = bitmap(1024)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: master)
let shape = plate(NSRect(x: 100, y: 100, width: 824, height: 824))

NSGraphicsContext.saveGraphicsState()
shape.addClip()
NSGradient(starting: rgb(0xFF7A4D), ending: rgb(0xE8413C))!.draw(in: shape.bounds, angle: -90)
// A 2 px lighter edge along the top: the plate minus itself shifted down 2 px.
let sliver = NSBezierPath()
sliver.append(shape)
let down = plate(NSRect(x: 100, y: 98, width: 824, height: 824))
sliver.append(down)
sliver.windingRule = .evenOdd
NSColor(white: 1, alpha: 0.22).setFill()
sliver.fill()
NSGraphicsContext.restoreGraphicsState()

// The mark: the menu-bar icon's D (13 × 15 units, see MenuBarIcon.swift) at 33 px a unit, white, with its
// three bars cut out. Its box sits 6 px right of centre: the flat stem is heavier than the bowl.
let u: CGFloat = 33, x0 = 518 - 6.5 * u, y0 = 512 - 7.5 * u
func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x0 + x * u, y: y0 + y * u) }
let k: CGFloat = 0.5523, corner: CGFloat = 2.5, bowl: CGFloat = 7, rx: CGFloat = 6, ry: CGFloat = 7.5
let d = NSBezierPath()
d.move(to: pt(corner, 0))
d.line(to: pt(bowl, 0))
d.curve(to: pt(bowl + rx, ry), controlPoint1: pt(bowl + k * rx, 0), controlPoint2: pt(bowl + rx, ry - k * ry))
d.curve(to: pt(bowl, 15), controlPoint1: pt(bowl + rx, ry + k * ry), controlPoint2: pt(bowl + k * rx, 15))
d.appendArc(withCenter: pt(corner, 15 - corner), radius: corner * u, startAngle: 90, endAngle: 180)
d.appendArc(withCenter: pt(corner, corner), radius: corner * u, startAngle: 180, endAngle: 270)
d.close()
let barWidth: CGFloat = 1.7
for (x, h) in zip([3.25, 6.25, 9.25] as [CGFloat], [5, 9, 6.5] as [CGFloat]) {
    d.append(NSBezierPath(roundedRect: NSRect(x: x0 + (x - barWidth / 2) * u, y: 512 - h / 2 * u, width: barWidth * u, height: h * u),
                          xRadius: barWidth / 2 * u, yRadius: barWidth / 2 * u))
}
d.windingRule = .evenOdd
NSGraphicsContext.saveGraphicsState()
d.addClip()
NSGradient(starting: .white, ending: rgb(0xFFF1EA))!.draw(in: d.bounds, angle: -90)
NSGraphicsContext.restoreGraphicsState()
NSGraphicsContext.restoreGraphicsState()
try png(master, to: out.appendingPathComponent("AppIcon-1024.png"))

let masterImage = NSImage(size: NSSize(width: 1024, height: 1024))
masterImage.addRepresentation(master)

let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmp) }
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = size * scale
        let rep = bitmap(px)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        masterImage.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        try png(rep, to: tmp.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", tmp.path, "-o", out.appendingPathComponent("AppIcon.icns").path]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
