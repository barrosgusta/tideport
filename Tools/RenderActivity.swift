// SPDX-License-Identifier: GPL-2.0-or-later
import AppKit
import SwiftUI

// Exercise the extension's actual SwiftUI view with synthetic data. System presentation
// still needs an interactive check on macOS with Live Activities enabled.
@main @MainActor
enum RenderActivity {
    enum Failure: Error { case invalidCard, unchangedProgress }

    static func main() async throws {
        _ = NSApplication.shared
        for scheme in [ColorScheme.light, .dark] {
            let start = try await render(progress: 12, scheme: scheme)
            let end = try await render(progress: 87, scheme: scheme)
            // The center of the card contains the progress track, away from text and controls.
            // A changing percentage label alone must not make this test pass.
            let changed = zip(start, end).filter { $0 != $1 }.count
            guard changed > 100 else { throw Failure.unchangedProgress }
        }
        print("Live Activity card rendered and changed with progress in both appearances.")
    }

    private static func render(progress: Int, scheme: ColorScheme) async throws -> [NSColor] {
        let row = DownloadActivityState.Row(
            name: "Sample download", percent: progress, detail: "1 MB/s",
            token: "E1C26331-20BD-4F07-B383-2EEE80A1A950")
        let state = DownloadActivityState(rows: [row], count: 1, percent: progress, privateMode: false)
        let card = DownloadCard(state: state, stale: false)
            .frame(width: DownloadCard.preferredWidth)
            .background(scheme == .dark ? Color.black : Color.white)
            .environment(\.colorScheme, scheme)
        // ImageRenderer substitutes a placeholder for the AppKit progress indicator.
        let view = NSHostingView(rootView: card)
        let size = view.fittingSize
        guard size.width == DownloadCard.preferredWidth, size.height >= 100 else { throw Failure.invalidCard }
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = view
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds),
            let context = NSGraphicsContext(bitmapImageRep: rep), let layer = view.layer
        else { throw Failure.invalidCard }
        context.cgContext.translateBy(x: 0, y: size.height)
        context.cgContext.scaleBy(x: 1, y: -1)
        layer.render(in: context.cgContext)
        if let output = ProcessInfo.processInfo.environment["TIDEPORT_SNAPSHOTS"] {
            try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
            guard let bitmap = rep.representation(using: .png, properties: [:]) else {
                throw Failure.invalidCard
            }
            let file = "activity-\(scheme == .dark ? "dark" : "light")-\(progress).png"
            try bitmap.write(to: URL(fileURLWithPath: output).appending(path: file))
        }
        var pixels = [NSColor]()
        for y in (rep.pixelsHigh / 2)..<(rep.pixelsHigh * 5 / 6) {
            for x in (rep.pixelsWide / 3)..<(rep.pixelsWide * 2 / 3) {
                guard let color = rep.colorAt(x: x, y: y) else { throw Failure.invalidCard }
                pixels.append(color)
            }
        }
        return pixels
    }
}
