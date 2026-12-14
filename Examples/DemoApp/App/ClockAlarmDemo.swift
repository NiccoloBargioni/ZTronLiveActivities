import SwiftUI
import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// A wake-up alarm: a wall-clock time, once or weekly (SPEC §4.2 `at(_:hour:minute:)` + `weekly(_:)`), alarm-grade
/// like the Clock app's alarms (`ringsUntilStopped()`), scheduled programmatically with `schedule(_:)` and cancelled
/// with `cancel(_:)`. The ticket shows the rung the ladder chose and what it guarantees (`Delivery`, D-3).
struct ClockAlarmDemo: View {
    static let id: AlarmID = "demo.clock"

    enum Repeat: String, CaseIterable, Identifiable {
        case once = "Once", weekdays = "Weekdays", weekends = "Weekends", everyDay = "Every day"
        var id: String { rawValue }
    }

    @State private var time = Date().addingTimeInterval(5 * 60)
    @State private var repeats = Repeat.once
    @State private var ticket = "not scheduled"

    private var alarm: Alarm {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        let alarm = Alarm.at(Self.id, hour: parts.hour ?? 7, minute: parts.minute ?? 0)
            .titled("Wake up")
            .subtitled(repeats.rawValue)
            .ringsUntilStopped()
            .liveActivity()
        switch repeats {
        case .once: return alarm
        case .weekdays: return alarm.weekly(.monday, .tuesday, .wednesday, .thursday, .friday)
        case .weekends: return alarm.weekly(.saturday, .sunday)
        case .everyDay: return alarm.weekly(.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday)
        }
    }

    var body: some View {
        Form {
            Section("Alarm") {
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                Picker("Repeat", selection: $repeats) {
                    ForEach(Repeat.allCases) { Text($0.rawValue).tag($0) }
                }
                Button("Schedule") { Task { await schedule() } }
                    .accessibilityIdentifier("clockSchedule")
                Button("Cancel") { AlarmCenter.system.cancel(Self.id) }
                    .accessibilityIdentifier("clockCancel")
                Text(ticket).font(.footnote).accessibilityIdentifier("clockTicket")
                AlarmCountdown(Self.id).showingHours().font(.title.monospacedDigit())
                EventList(id: Self.id)
            }
        }
        .navigationTitle("Clock alarm")
    }

    private func schedule() async {
        do {
            let scheduled = try await AlarmCenter.system.schedule(alarm)
            let delivery = scheduled.delivery
            ticket = "rung \(delivery.rung); survives termination \(delivery.survivesTermination), silent mode "
                + "\(delivery.breaksThroughSilentMode), focus \(delivery.breaksThroughFocus)"
        } catch {
            ticket = "failed: \(error)"
        }
    }
}
