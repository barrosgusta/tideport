// SPDX-License-Identifier: GPL-2.0-or-later
import ActivityKit
import SwiftUI
import WidgetKit

@main struct TideportActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadAttributes.self) { context in
            let state = context.state
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Tideport", systemImage: "sailboat.fill")
                    Spacer()
                    Text(state.count == 1 ? "1 download" : "\(state.count) downloads")
                }.font(.caption).foregroundStyle(.secondary)
                if context.isStale {
                    Text("Open Tideport for current progress.").font(.callout)
                } else {
                    ForEach(state.rows.indices, id: \.self) { index in
                        let row = state.rows[index]
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(row.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 6)
                                Text("\(row.percent)%").monospacedDigit().foregroundStyle(.secondary)
                            }
                            Text(row.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }.font(.callout)
                    }
                }
            }.padding(12)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Tideport", systemImage: "sailboat.fill")
                }
                DynamicIslandExpandedRegion(.trailing) { Text("\(state.percent)%").monospacedDigit() }
                DynamicIslandExpandedRegion(.bottom) {
                    if let row = state.rows.first {
                        VStack(alignment: .leading) {
                            Text(row.name).lineLimit(1).truncationMode(.middle)
                            Text(row.detail).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } compactLeading: {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.cyan)
            } compactTrailing: {
                Text("\(state.percent)%").monospacedDigit()
            } minimal: {
                Image(systemName: "arrow.down.circle.fill")
            }
        }
    }
}
