// SPDX-License-Identifier: GPL-2.0-or-later
import AppKit

// Finder supplies the two draggable icons and their labels over this background.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
// Anchor the layout to the top. With fewer Finder bars, more of the gradient is visible.
let canvas = NSRect(x: 0, y: 0, width: 620, height: 484)
let iconCenterY = canvas.height - 188
let ink = NSColor(srgbRed: 0.08, green: 0.18, blue: 0.33, alpha: 1)
let blue = NSColor(srgbRed: 0.04, green: 0.43, blue: 0.84, alpha: 1)

func label(_ text: String, top: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
    let value = NSAttributedString(
        string: text,
        attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
        ])
    value.draw(
        at: NSPoint(x: canvas.midX - value.size().width / 2, y: canvas.height - top - value.size().height))
}

for scale in [1, 2] {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(canvas.width) * scale,
        pixelsHigh: Int(canvas.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = canvas.size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGradient(starting: .white, ending: NSColor(srgbRed: 0.88, green: 0.94, blue: 1, alpha: 1))?
        .draw(in: canvas, angle: 70)
    blue.withAlphaComponent(0.08).setStroke()
    for center in [NSPoint(x: -40, y: canvas.height - 10), NSPoint(x: 647, y: canvas.height - 365)] {
        for radius: CGFloat in stride(from: 65, to: 190, by: 15) {
            let arc = NSBezierPath(
                ovalIn: NSRect(
                    x: center.x - radius, y: center.y - radius,
                    width: 2 * radius, height: 2 * radius))
            arc.lineWidth = 1.5
            arc.stroke()
        }
    }
    label("Install Tideport", top: 32, size: 27, weight: .bold, color: ink)
    label("Drag the app to Applications.", top: 73, size: 16, weight: .regular, color: ink)
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 282, y: iconCenterY))
    arrow.line(to: NSPoint(x: 338, y: iconCenterY))
    arrow.move(to: NSPoint(x: 322, y: iconCenterY + 16))
    arrow.line(to: NSPoint(x: 338, y: iconCenterY))
    arrow.line(to: NSPoint(x: 322, y: iconCenterY - 16))
    arrow.lineWidth = 5
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    blue.setStroke()
    arrow.stroke()
    label(
        "Apple silicon  ·  macOS 27 or later", top: 313, size: 12, weight: .medium,
        color: ink.withAlphaComponent(0.78))
    NSGraphicsContext.restoreGraphicsState()
    let file = scale == 1 ? "background.png" : "background@2x.png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appending(path: file))
}
