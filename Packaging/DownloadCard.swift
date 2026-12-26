// SPDX-License-Identifier: GPL-2.0-or-later
import AppIntents
import SwiftUI
import WidgetKit

struct DownloadCard: View {
    // macOS 27.3 displays a 390-point proposal at 312 points in the menu bar.
    // Accept narrower proposals and let the content determine the height.
    static let preferredWidth: CGFloat = 390

    let state: DownloadActivityState
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Tideport", systemImage: "sailboat.fill")
                Spacer()
                if !stale && state.outcome == nil { Text(state.cardTitle) }
            }
            .font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 0) {
                DownloadRows(state: state, stale: stale, isCard: true)
            }
            .font(.system(size: 16, weight: .medium))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 17)
        .frame(
            minWidth: 0, idealWidth: Self.preferredWidth, maxWidth: Self.preferredWidth, alignment: .leading)
    }
}

struct DownloadRows: View {
    let state: DownloadActivityState
    let stale: Bool
    let isCard: Bool

    var body: some View {
        if let message = state.outcome {
            Text(message).accessibilityLabel(message)
        } else if stale {
            Text("Open Tideport for current progress.")
                .accessibilityLabel("Download progress is out of date. Open Tideport to refresh.")
        } else {
            ForEach(state.rows.indices, id: \.self) { index in
                let row = state.rows[index]
                if isCard && index > 0 {
                    Rectangle().fill(.primary.opacity(0.2)).frame(height: 1).padding(.vertical, 11)
                        .accessibilityHidden(true)
                }
                HStack(spacing: isCard ? 14 : 8) {
                    if let token = row.token, let url = DownloadLink.url(token, destination: .show) {
                        Link(destination: url) { details(row) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(row.accessibilitySummary)
                            .accessibilityHint("Show this transfer in Tideport")
                    } else {
                        details(row)
                    }
                    if let token = row.token {
                        control(row, token: token)
                            .accessibilityLabel("\(row.action) \(row.name)")
                    }
                }
            }
            if !isCard && state.additionalCount > 0 {
                Text("+\(state.additionalCount) more").font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func control(_ row: DownloadActivityState.Row, token: String) -> some View {
        let icon = Image(systemName: row.paused == true ? "play.fill" : "pause.fill")
        let label = Group {
            if isCard {
                icon.font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .background(.primary.opacity(0.15), in: Circle())
                    .contentShape(Circle())
                    .accessibilityElement(children: .ignore)
            } else {
                icon.frame(width: 24, height: 24)
            }
        }
        #if TIDEPORT_ADHOC || DOCUMENTATION_APP
            if let url = DownloadLink.url(token) {
                styled(Link(destination: url) { label })
            }
        #else
            styled(Button(intent: ControlDownloadIntent(token: token)) { label })
        #endif
    }

    @ViewBuilder private func styled(_ control: some View) -> some View {
        if isCard {
            control.buttonStyle(.plain)
        } else {
            control.buttonStyle(.bordered).buttonBorderShape(.circle)
        }
    }

    private func details(_ row: DownloadActivityState.Row) -> some View {
        VStack(alignment: .leading, spacing: isCard ? 5 : 4) {
            HStack {
                Text(row.name)
                    .font(isCard ? .system(size: 16.5, weight: .medium) : .callout.weight(.semibold))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: isCard ? 8 : 4)
                Text("\(row.percent)%")
                    .font(isCard ? .system(size: 14, weight: .medium) : .callout.weight(.medium))
                    .monospacedDigit().fixedSize()
                    .foregroundStyle(isCard ? .secondary : .primary)
            }
            ProgressView(value: Double(row.percent), total: 100)
                .progressViewStyle(.linear)
                .controlSize(.mini)
                .tint(row.paused == true ? Color.gray : .accentColor)
                .accessibilityHidden(true)
            Text(row.detail)
                .font(isCard ? .system(size: 13.5, weight: .medium) : .caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(isCard ? .secondary : .primary).opacity(isCard ? 1 : 0.82).lineLimit(1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilitySummary)
    }
}
