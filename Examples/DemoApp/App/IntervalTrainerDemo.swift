import SwiftUI
import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// An interval trainer: a periodic alarm with a count (SPEC §4.2 `every(_:_:)` + `occurrences(_:)`), a beep rendered in
/// code (`AlarmSound.pcm`), and a Live Activity in its `.waiting` phase between rounds. Periodic alarms are chime-grade
/// in the background and never use AlarmKit (D-6). The screen schedules through `keepingAliveInBackground()`, so the
/// in-process ringer stays alive behind the lock screen for the next two hours (§6.4; the host declares
/// `UIBackgroundModes: audio` — README, App Review risk).
struct IntervalTrainerDemo: View {
    static let id: AlarmID = "demo.intervals"

    /// Two short beeps.
    static let beep = PCMTrack.mono()
        .appendingSine(frequency: 880, duration: .seconds(0.15))
        .appendingSilence(.seconds(0.1))
        .appendingSine(frequency: 880, duration: .seconds(0.15))

    @State private var seconds = 30
    @State private var rounds = 8
    @State private var isRunning = false

    private var alarm: Alarm {
        Alarm.every(Self.id, .seconds(Double(seconds)))
            .occurrences(rounds)
            .titled("Intervals")
            .subtitled("\(rounds) × \(seconds) s")
            .sound(.pcm(Self.beep))
            .liveActivity()
    }

    var body: some View {
        Form {
            Section("Rounds") {
                Stepper("Every \(seconds) s", value: $seconds, in: 10 ... 300, step: 5)
                Stepper("\(rounds) rounds", value: $rounds, in: 1 ... 24)
            }
            Section("Trainer") {
                Toggle("Running", isOn: $isRunning)
                    .accessibilityIdentifier("intervalToggle")
                    .alarm(alarm, isActive: $isRunning)
                AlarmCountdown(Self.id).font(.largeTitle.monospacedDigit())
                EventList(id: Self.id)
            }
        }
        .alarmCenter(.system.keepingAliveInBackground())
        .navigationTitle("Interval trainer")
    }
}
