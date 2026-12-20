// SPDX-License-Identifier: GPL-2.0-or-later
import ServiceManagement
import SwiftUI
import TransferCore
import UserNotifications

struct IntegrationSettings: View {
    @Binding var options: IntegrationOptions
    @AppStorage("backgroundTransfers") private var background = false
    @AppStorage("showLiveDownloads") private var live = false
    @AppStorage("menuBarSpeeds") private var showSpeeds = false
    @AppStorage("hideTransferNames") private var hideNames = false
    @AppStorage("hideDockWhenClosed") private var hideDock = false
    @State private var status = SMAppService.mainApp.status
    @State private var updating = false
    @State private var error: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Form {
            Section {
                Toggle("Continue transfers in the menu bar", isOn: $background)
                    .disabled(status == .enabled || status == .requiresApproval)
                Toggle(
                    "Start in the menu bar at login",
                    isOn: Binding(
                        get: { status == .enabled || status == .requiresApproval }, set: setLogin)
                )
                .disabled(updating || !DesktopIntegration.bundled)
                if status == .requiresApproval {
                    Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                }
                if let error { Text(error).foregroundStyle(.red) }
            } header: {
                Text("Startup")
            } footer: {
                Text(
                    "Startup settings take effect immediately. Login requires the installed app and keeps the menu bar enabled."
                )
            }
            Section {
                if LiveDownloads.supported {
                    Toggle("Show downloads as a Live Activity", isOn: $live)
                        .disabled(!LiveDownloads.controls.authorized && !live)
                    if !LiveDownloads.controls.authorized {
                        Text("Allow Tideport in System Settings → Menu Bar → Live Activities.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Toggle("Hide transfer names in the menu bar and Live Activities", isOn: $hideNames)
                Toggle("Show speeds beside the menu bar icon", isOn: $showSpeeds)
                    .disabled(!background)
                Toggle("Hide Dock icon when all windows close", isOn: $hideDock)
                    .disabled(!background)
            } header: {
                Text("Menu Bar")
            } footer: {
                if LiveDownloads.supported {
                    Text(
                        "Live Activities show downloads while Tideport runs. Enable background transfers to keep it running after you close the last window."
                    )
                }
                Text("Choose Show Transfers to restore the Dock icon. Notification privacy is separate.")
            }
            Section("Dock") {
                Toggle("Show download progress", isOn: $options.dockProgress)
                Toggle("Show active download count", isOn: $options.dockCount)
            }
            Section("Power") {
                Toggle("Prevent idle sleep while downloading", isOn: $options.preventSleep)
                Toggle("Pause transfers on battery power", isOn: $options.onBattery)
                Text("When power returns, only transfers paused automatically can resume.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Download completed", isOn: $options.notifyCompletion)
                Toggle("Transfer failed", isOn: $options.notifyErrors)
                Toggle("Low disk space", isOn: $options.notifyStorage)
            } header: {
                Text("Notifications")
            } footer: {
                Text(
                    "Notifications can include file or folder names. Tideport asks for permission when you apply these settings."
                )
            }
        }
        .onChange(of: phase) { if phase == .active { status = SMAppService.mainApp.status } }
    }

    private func setLogin(_ enable: Bool) {
        updating = true
        error = nil
        Task {
            defer {
                status = SMAppService.mainApp.status
                updating = false
            }
            do {
                if enable {
                    try SMAppService.mainApp.register()
                    background = true
                } else {
                    try await SMAppService.mainApp.unregister()
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    static func authorize() async throws {
        guard DesktopIntegration.bundled else {
            throw EngineFailure.rejected("Enable notifications from the installed app.")
        }
        let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
        if !granted {
            throw EngineFailure.rejected(
                "Allow Tideport notifications in System Settings, or turn off notifications.")
        }
    }
}

struct ScheduleSettings: View {
    @Binding var schedule: SpeedSchedule
    var download = false
    private let calendar = Calendar.current

    var body: some View {
        Section {
            Toggle(
                download ? "Limit downloading to these times" : "Schedule alternative limits",
                isOn: $schedule.enabled)
            if schedule.enabled {
                HStack(spacing: 14) {
                    DatePicker("From", selection: time($schedule.start), displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: time($schedule.end), displayedComponents: .hourAndMinute)
                }
                HStack {
                    ForEach(0..<7, id: \.self) { offset in
                        let day = (calendar.firstWeekday - 1 + offset) % 7
                        Toggle(calendar.shortStandaloneWeekdaySymbols[day], isOn: weekday(day + 1))
                            .toggleStyle(.button).accessibilityLabel(calendar.standaloneWeekdaySymbols[day])
                    }
                }
                if !schedule.valid {
                    Text("Select at least one day and two different times.").foregroundStyle(.red)
                }
            }
        } header: {
            Text("Schedule")
        } footer: {
            if schedule.enabled {
                Text(
                    schedule.start > schedule.end
                        ? "Ends the following day. Days refer to the start time."
                        : "Uses the Mac’s local time.")
                Text(
                    download
                        ? "Manually stopped transfers stay stopped. Seeding is unrestricted."
                        : "Manual changes last until the next schedule boundary or relaunch.")
            }
        }
    }

    private func weekday(_ day: Int) -> Binding<Bool> {
        Binding(
            get: { schedule.weekdays.contains(day) },
            set: { enabled in
                if enabled { schedule.weekdays.insert(day) } else { schedule.weekdays.remove(day) }
            })
    }
    private func time(_ value: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                calendar.date(
                    bySettingHour: value.wrappedValue / 60, minute: value.wrappedValue % 60, second: 0,
                    of: .now) ?? Date.now
            },
            set: {
                value.wrappedValue =
                    calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0)
            })
    }
}
