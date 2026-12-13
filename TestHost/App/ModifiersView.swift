import SwiftUI
import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// The P7 modifiers screen (`--ui`, SPEC §9, Appendix C-25), driven by `ModifiersUITests`: a toggle bound through
/// `.alarm(_:isActive:)` to an 8 s chime with id `ui`, an `AlarmCountdown("ui")`, the events of `ui` and the count of
/// every event, the audibility, a button that cancels from the engine, and `reconcileCount`: the emissions of
/// `audibility` since the screen appeared. Every reconciliation ends with a probe whose `Audibility` carries a fresh
/// `probedAt` (§7.5, `Engine.probe`), so while nothing is scheduled each activation is exactly one emission (T-UI-3).
struct ModifiersView: View {
    let lines: AsyncStream<String>
    @Environment(\.alarmCenter) private var center
    @State private var isActive = false
    @State private var events: [String] = []
    @State private var eventCount = 0
    @State private var audibility = "unprobed"
    @State private var reconcileCount = 0
    @State private var log: [String] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Alarm", isOn: $isActive)
                    .accessibilityIdentifier("alarmToggle")
                    .alarm(Alarm.countdown("ui", .seconds(8)).titled("UI alarm").subtitled("eight seconds"), isActive: $isActive)
                AlarmCountdown("ui")
                    .font(.title.monospacedDigit())
                    .accessibilityIdentifier("countdown")
                Text("last: \(events.isEmpty ? "none" : events.joined(separator: " | "))")
                    .accessibilityIdentifier("lastEvent")
                Text("events: \(eventCount)")
                    .accessibilityIdentifier("eventCount")
                Text("audibility: \(audibility)")
                    .accessibilityIdentifier("audibility")
                Text("reconcile: \(reconcileCount)")
                    .accessibilityIdentifier("reconcileCount")
                Button("Cancel from engine") { center.cancel("ui") }
                    .accessibilityIdentifier("cancelButton")
                Text(log.isEmpty ? "log: empty" : log.joined(separator: "\n"))
                    .font(.footnote.monospaced())
                    .accessibilityIdentifier("log")
            }
            .padding()
        }
        .onAlarmEvent("ui") { events.append(EventText.describe($0)) }
        .onAlarmEvents { _, _ in eventCount += 1 }
        .onAudibilityChange { audibility = "\($0.silentMode)/\($0.focus)" }
        .task {
            for await _ in center.audibility { reconcileCount += 1 }
        }
        .task {
            for await line in lines { log.append(line) }
        }
    }
}
