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
NSGradient(starting: NSColor(srgbRed: 0x1B / 255, green: 0x1E / 255, blue: 0x26 / 255, alpha: 1),
           ending: NSColor(srgbRed: 0x0E / 255, green: 0x10 / 255, blue: 0x14 / 255, alpha: 1))!
    .draw(in: shape.bounds, angle: -90)
// A 2 px lighter edge along the top: the plate minus itself shifted down 2 px.
let sliver = NSBezierPath()
sliver.append(shape)
let down = plate(NSRect(x: 100, y: 98, width: 824, height: 824))
sliver.append(down)
sliver.windingRule = .evenOdd
NSColor(white: 1, alpha: 0.10).setFill()
sliver.fill()
NSGraphicsContext.restoreGraphicsState()

// Five bars, 56 px wide with 40 px gaps, centred on the canvas.
NSColor.white.setFill()
let heights: [CGFloat] = [130, 230, 340, 230, 130]
let left: CGFloat = 512 - 220
for (i, h) in heights.enumerated() {
    let x = left + CGFloat(i) * 96
    NSBezierPath(roundedRect: NSRect(x: x, y: 512 - h / 2, width: 56, height: h), xRadius: 28, yRadius: 28).fill()
}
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
