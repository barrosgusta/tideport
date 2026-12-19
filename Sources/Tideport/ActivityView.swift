// SPDX-License-Identifier: GPL-2.0-or-later
import Charts
import SwiftUI
import TransferCore

struct SpeedHistory: View {
    let library: Library
    @State private var duration = 60

    var body: some View {
        let end = library.history.last?.date ?? .now
        let start = end.addingTimeInterval(-Double(duration))
        let samples = library.history.filter { $0.date >= start }
        let peak = samples.reduce(Int64(0)) { max($0, $1.download, $1.upload) }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ViewThatFits(in: .horizontal) {
                    Label("Transfer Speeds", systemImage: "chart.xyaxis.line").font(.headline)
                    Text("Speeds").font(.headline)
                }
                Spacer()
                Picker("Time range", selection: $duration) {
                    Text("1 min").tag(60)
                    Text("5 min").tag(300)
                }.labelsHidden().fixedSize().pickerStyle(.segmented).controlSize(.small)
                Button("Hide Speeds", systemImage: "xmark.circle.fill") { library.showSpeeds = false }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
            Chart(samples) { sample in
                LineMark(
                    x: .value("Time", sample.date), y: .value("Down", sample.download),
                    series: .value("Direction", "Download")
                )
                .foregroundStyle(.blue)
                LineMark(
                    x: .value("Time", sample.date), y: .value("Up", sample.upload),
                    series: .value("Direction", "Upload")
                )
                .foregroundStyle(.green).lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 3]))
            }
            .chartXScale(domain: start...end)
            .chartYScale(domain: 0...max(1024, Double(peak) * 1.1))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.minute().second())
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let speed = value.as(Double.self) { Text(rate(Int64(speed))) }
                    }
                }
            }
            HStack(spacing: 14) {
                Label(rate(samples.last?.download ?? 0), systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(.blue)
                Label(rate(samples.last?.upload ?? 0), systemImage: "arrow.up.circle.fill").foregroundStyle(
                    .green)
                Spacer()
                ViewThatFits {
                    Text("Peak \(rate(peak))").foregroundStyle(.secondary)
                    EmptyView()
                }
            }.font(.caption).monospacedDigit().lineLimit(1)
        }
        .padding(.horizontal, 16).padding(.vertical, 10).frame(height: 168)
    }
}

struct TransferProgress: View {
    let torrent: Torrent
    var body: some View {
        let fraction = max(0, min(1, torrent.progress))
        GeometryReader { proxy in
            Capsule().fill(.quaternary).overlay(alignment: .leading) {
                Capsule().fill(torrent.tint.gradient).frame(width: proxy.size.width * fraction)
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue(fraction.formatted(.percent))
    }
}

struct PieceMap: View {
    let states: [Int]
    let availability: [Int]

    var body: some View {
        let complete = states.count { $0 == 2 }
        VStack(alignment: .leading, spacing: 8) {
            Text("\(complete) of \(states.count) pieces complete").monospacedDigit()
            Canvas { context, size in
                let columns = max(1, Int(size.width / 6))
                let count = min(states.count, columns * 8)
                for tile in 0..<count {
                    let range = (tile * states.count / count)..<((tile + 1) * states.count / count)
                    let block = states[range]
                    let color: Color
                    if block.allSatisfy({ $0 == 2 }) {
                        color = .green
                    } else if block.contains(1) {
                        color = .blue
                    } else if availability.count == states.count
                        && range.contains(where: {
                            states[$0] == 0 && availability[$0] == 0
                        })
                    {
                        color = .orange
                    } else {
                        color = .secondary.opacity(0.3)
                    }
                    let rect = CGRect(x: (tile % columns) * 6, y: (tile / columns) * 6, width: 5, height: 5)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
                }
            }.frame(height: 48).accessibilityHidden(true)
            HStack {
                Label("Have", systemImage: "square.fill").foregroundStyle(.green)
                Label("Getting", systemImage: "square.fill").foregroundStyle(.blue)
                if !availability.isEmpty {
                    Label("No peer", systemImage: "square.fill").foregroundStyle(.orange)
                }
            }.font(.caption)
        }.help("Gray indicates missing pieces. Each square can represent several pieces.")
    }
}
