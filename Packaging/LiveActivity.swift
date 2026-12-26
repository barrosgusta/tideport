// SPDX-License-Identifier: GPL-2.0-or-later
import ActivityKit
import SwiftUI
import WidgetKit

@main struct TideportActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadAttributes.self) { context in
            DownloadCard(state: context.state, stale: context.isStale)
        } dynamicIsland: { context in
            let state = context.state
            let label = context.isStale ? "Download progress is out of date" : state.summary
            let progress =
                context.isStale
                ? "—" : state.outcome == nil ? "\(state.percent)%" : (state.percent == 100 ? "✓" : "—")
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Tideport", systemImage: "sailboat.fill").accessibilityLabel("Tideport")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(progress).monospacedDigit().accessibilityLabel(label)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        DownloadRows(state: state, stale: context.isStale, isCard: false)
                    }.font(.callout)
                }
            } compactLeading: {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.cyan)
                    .accessibilityLabel("Tideport")
            } compactTrailing: {
                Text(progress).monospacedDigit().accessibilityLabel(label)
            } minimal: {
                Image(systemName: "arrow.down.circle.fill").accessibilityLabel("Tideport, \(label)")
            }
        }
    }
}
