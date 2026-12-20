// SPDX-License-Identifier: GPL-2.0-or-later
// Usage: xcrun swift Tools/SocialPreview.swift path/to/Tideport.app output.png
import AppKit

func drawCard(app: URL, output: URL) throws {
    guard let icon = NSImage(contentsOf: app.appending(path: "Contents/Resources/Tideport.icns")),
        let screenshot = NSImage(contentsOfFile: "docs/screenshots/transfers-dark.png"),
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 640,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: bitmap)
    else { throw CocoaError(.fileReadCorruptFile) }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    let navy = NSColor(srgbRed: 0.025, green: 0.085, blue: 0.18, alpha: 1)
    let ocean = NSColor(srgbRed: 0.025, green: 0.41, blue: 0.64, alpha: 1)
    NSGradient(starting: navy, ending: ocean)?.draw(
        in: NSRect(x: 0, y: 0, width: 1280, height: 640), angle: 20)
    icon.draw(in: NSRect(x: 48, y: 350, width: 166, height: 166))
    func label(_ text: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight) {
        (text as NSString).draw(
            at: NSPoint(x: 64, y: y),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: NSColor.white,
            ])
    }
    label("Tideport", y: 267, size: 80, weight: .bold)
    label("Native BitTorrent", y: 206, size: 37, weight: .medium)
    label("for macOS", y: 161, size: 37, weight: .medium)
    let width: CGFloat = 850
    let height = width * screenshot.size.height / screenshot.size.width
    screenshot.draw(in: NSRect(x: 420, y: (640 - height) / 2, width: width, height: height))
    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: output, options: .withoutOverwriting)
}

guard CommandLine.arguments.count == 3 else { throw CocoaError(.fileReadInvalidFileName) }
try drawCard(
    app: URL(fileURLWithPath: CommandLine.arguments[1]),
    output: URL(fileURLWithPath: CommandLine.arguments[2]))
