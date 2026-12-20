// SPDX-License-Identifier: GPL-2.0-or-later
import AppIntents
import SwiftUI
import WidgetKit

struct DownloadCard: View {
    let state: DownloadActivityState
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Tideport", systemImage: "sailboat.fill")
                Spacer()
                if !stale && state.outcome == nil { Text(state.title) }
            }
            .font(.caption).foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
            DownloadRows(state: state, stale: stale)
                .font(.callout)
        }.padding(12)
    }
}

struct DownloadRows: View {
    let state: DownloadActivityState
    let stale: Bool

    var body: some View {
        if let message = state.outcome {
            Text(message).accessibilityLabel(message)
        } else if stale {
            Text("Open Tideport for current progress.")
                .accessibilityLabel("Download progress is out of date. Open Tideport to refresh.")
        } else {
            ForEach(state.rows.indices, id: \.self) { index in
                let row = state.rows[index]
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(row.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text("\(row.percent)%").monospacedDigit().foregroundStyle(.secondary)
                        }
                        Text(row.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.accessibilitySummary)
                    if let token = row.token {
                        let icon = Image(systemName: row.paused == true ? "play.fill" : "pause.fill")
                            .frame(width: 24, height: 24)
                            .accessibilityLabel("\(row.action) \(row.name)")
                        #if TIDEPORT_ADHOC || DOCUMENTATION_APP
                            if let url = DownloadLink.url(token) {
                                Link(destination: url) { icon }
                                    .buttonStyle(.bordered).buttonBorderShape(.circle)
                            }
                        #else
                            Button(intent: ControlDownloadIntent(token: token)) { icon }
                                .buttonStyle(.bordered).buttonBorderShape(.circle)
                        #endif
                    }
                }
            }
        }
    }
}
