// Draws apps/macos/Resources/AppIcon.icns. Run with: swift scripts/make-icon.swift
import AppKit

func color(_ value: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
}

/// Drawn on a 1024-point canvas and scaled.
func draw(_ pixels: Int) -> Data {
    let image = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: color(0xD0693A), ending: color(0x9C3F14))!.draw(in: tile, angle: -90)

    // A page with a folded corner.
    let page = NSBezierPath()
    page.move(to: NSPoint(x: 300, y: 250))
    page.line(to: NSPoint(x: 300, y: 774))
    page.line(to: NSPoint(x: 600, y: 774))
    page.line(to: NSPoint(x: 724, y: 650))
    page.line(to: NSPoint(x: 724, y: 250))
    page.close()
    page.lineJoinStyle = .round
    page.lineWidth = 40
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = 36
    shadow.shadowOffset = NSSize(width: 0, height: -14)
    shadow.set()
    color(0xFCFBF7).set()
    page.stroke()
    NSGraphicsContext.restoreGraphicsState()
    color(0xFCFBF7).set()
    page.fill()
    page.stroke()
    let fold = NSBezierPath()
    fold.move(to: NSPoint(x: 596, y: 790))
    fold.line(to: NSPoint(x: 596, y: 646))
    fold.line(to: NSPoint(x: 740, y: 646))
    fold.close()
    color(0xE6DFCF).set()
    fold.fill()

    func line(_ y: CGFloat, _ width: CGFloat, _ ink: Int, _ height: CGFloat = 36) {
        color(ink).set()
        NSBezierPath(roundedRect: NSRect(x: 352, y: y, width: width, height: height), xRadius: height / 2, yRadius: height / 2).fill()
    }
    line(560, 180, 0x26241F, 48)
    line(460, 320, 0xBDB6A6)
    line(376, 320, 0xBDB6A6)
    line(292, 170, 0xBDB6A6)
    // The cursor, where the writing goes next.
    color(0xB4541E).set()
    NSBezierPath(roundedRect: NSRect(x: 552, y: 270, width: 22, height: 82), xRadius: 11, yRadius: 11).fill()
    return image.representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appending(path: "AppIcon-\(getpid()).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: set) }
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "apps/macos/Resources/AppIcon.icns"]
try tool.run()
tool.waitUntilExit()
exit(tool.terminationStatus)
