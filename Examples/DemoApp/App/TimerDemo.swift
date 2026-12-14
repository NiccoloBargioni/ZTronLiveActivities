import SwiftUI
import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// A kitchen timer: a countdown bound to a toggle through `.alarm(_:isActive:)` (SPEC §9.2), with the bundled chime,
/// a Live Activity carrying the stored artwork, and `AlarmCountdown` for the in-app remaining time. A chime rings once
/// on rungs C/D/E (D-2); "Ring until stopped" makes it alarm-grade, which takes AlarmKit on iOS 26 once allowed (D-1).
/// Changing the length while it runs re-schedules it (replacement, §4.1); the binding turns off when it completes.
struct TimerDemo: View {
    static let id: AlarmID = "demo.timer"

    @State private var minutes = 0
    @State private var seconds = 10
    @State private var untilStopped = false
    @State private var isRunning = false

    private var alarm: Alarm {
        let countdown = Alarm.countdown(Self.id, .minutes(Double(minutes)) + .seconds(Double(seconds)))
            .titled("Pasta")
            .subtitled("Al dente")
            .sound(.bundled("demo-chime.caf"))
            .liveActivity()
            .artwork(DemoArtwork.name)
        return untilStopped ? countdown.ringsUntilStopped(timeout: .minutes(1)) : countdown
    }

    var body: some View {
        Form {
            Section("Length") {
                Stepper("\(minutes) min", value: $minutes, in: 0 ... 120)
                Stepper("\(seconds) s", value: $seconds, in: 0 ... 55, step: 5)
                Toggle("Ring until stopped", isOn: $untilStopped)
            }
            Section("Timer") {
                Toggle("Running", isOn: $isRunning)
                    .accessibilityIdentifier("timerToggle")
                    .alarm(alarm, isActive: $isRunning)
                AlarmCountdown(Self.id)
                    .font(.largeTitle.monospacedDigit())
                    .accessibilityIdentifier("timerCountdown")
                Button("Stop the ring") { AlarmCenter.system.stop(Self.id) }
                EventList(id: Self.id)
            }
        }
        .navigationTitle("Timer")
    }
}
