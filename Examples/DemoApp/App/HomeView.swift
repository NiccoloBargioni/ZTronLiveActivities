import SwiftUI
import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// The demo's home: the one prompting call (`requestAuthorization()`, SPEC §6.3) behind a button, what the platform
/// allows now, the audibility the package reports (§7.5), the three demos, and every event of every alarm.
struct HomeView: View {
    @State private var authorization = "not asked yet"
    @State private var audibility = "audibility: not probed"
    @State private var artwork = "artwork: not stored"
    @State private var events: [String] = []

    var body: some View {
        NavigationView {
            List {
                Section("Permissions") {
                    Button("Allow notifications and alarms") {
                        Task { await requestAuthorization() }
                    }
                    .accessibilityIdentifier("allowButton")
                    Text(authorization).font(.footnote).accessibilityIdentifier("authorization")
                    Text(audibility).font(.footnote).accessibilityIdentifier("audibility")
                    Text(artwork).font(.footnote).accessibilityIdentifier("artwork")
                }
                Section("Demos") {
                    NavigationLink("Timer", destination: TimerDemo())
                    NavigationLink("Clock alarm", destination: ClockAlarmDemo())
                    NavigationLink("Interval trainer", destination: IntervalTrainerDemo())
                }
                Section("Events") {
                    Text(events.isEmpty ? "none yet" : events.suffix(12).joined(separator: "\n"))
                        .font(.footnote.monospaced())
                        .accessibilityIdentifier("events")
                }
            }
            .navigationTitle("Alarms")
        }
        .navigationViewStyle(.stack)
        .onAudibilityChange { audibility = "audibility: silent mode \($0.silentMode), focus \($0.focus)" }
        .onAlarmEvents { id, event in events.append("\(id): \(EventText.describe(event))") }
        .task { artwork = DemoArtwork.store() }
    }

    private func requestAuthorization() async {
        let granted = await AlarmCenter.system.requestAuthorization()
        authorization = "notifications: \(granted.notifications), time sensitive: \(granted.timeSensitive), "
            + "alarms: \(granted.alarms), live activities: \(granted.liveActivities), best rung: \(granted.bestRung)"
    }
}

/// One line per event, as the demos list them.
enum EventText {
    static func describe(_ event: AlarmEvent) -> String {
        switch event {
        case .scheduled(let delivery): return "scheduled \(delivery.rung)"
        case .fired(let occurrence, _): return "fired \(occurrence)"
        case .ringing(let occurrence): return "ringing \(occurrence)"
        case .stopped(let source): return "stopped \(source)"
        case .cancelled: return "cancelled"
        case .completed: return "completed"
        case .degraded(let from, let to, let reason): return "degraded \(from) → \(to): \(reason)"
        case .liveActivity(let status): return "live activity \(status)"
        case .failed(let error): return "failed \(error)"
        }
    }
}

/// The events of one alarm, newest last, for a demo screen (identifier `events-<id>` for the UI test).
struct EventList: View {
    let id: AlarmID
    @State private var events: [String] = []

    var body: some View {
        Text(events.isEmpty ? "no events" : events.joined(separator: " | "))
            .font(.footnote.monospaced())
            .accessibilityIdentifier("events-\(id.rawValue)")
            .onAlarmEvent(id) { events.append(EventText.describe($0)) }
    }
}
