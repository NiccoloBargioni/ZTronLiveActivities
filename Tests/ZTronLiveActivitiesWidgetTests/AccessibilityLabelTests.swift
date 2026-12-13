#if os(iOS)
import Foundation
import Testing
import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore
@testable import ZTronLiveActivitiesWidget

/// T-WDG-3 (R-27): "Timer <title>, <remaining> remaining" while counting, waiting or paused; "Timer <title> finished"
/// once ringing, stale or done. The remaining span is the system's own wording, so the tests compare against it.
@Suite struct AccessibilityLabelTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func snapshot(_ phase: ActivityPhase, title: String = "Tea", stale: Bool = false) -> ActivitySnapshot {
        ActivitySnapshot(alarmID: "tea", title: title, subtitle: "", artworkName: nil, phase: phase, isStale: stale, stopURL: nil)
    }

    static func label(_ phase: ActivityPhase, title: String = "Tea", stale: Bool = false) -> String {
        CountdownPresentation.accessibilityLabel(for: snapshot(phase, title: title, stale: stale), now: now)
    }

    @Test func countingReadsTheRemainingSpan() {
        let label = Self.label(.counting(start: Self.now.addingTimeInterval(-60), fire: Self.now.addingTimeInterval(299)))
        #expect(label.hasPrefix("Timer Tea, ") && label.hasSuffix(" remaining"))
        #expect(label == "Timer Tea, \(CountdownPresentation.remaining(299)) remaining")
        #expect(CountdownPresentation.remaining(299).contains("4") && CountdownPresentation.remaining(299).contains("59"))
        #expect(!CountdownPresentation.remaining(299).contains("hour"))
        #expect(CountdownPresentation.remaining(0) == "0 seconds" || !CountdownPresentation.remaining(0).isEmpty)
        #expect(CountdownPresentation.remaining(-5) == CountdownPresentation.remaining(0))
        #expect(CountdownPresentation.remaining(3_600).contains("1"))
    }

    @Test func finishedRingingAndStaleReadFinished() {
        #expect(Self.label(.finished(at: Self.now)) == "Timer Tea finished")
        #expect(Self.label(.ringing(since: Self.now)) == "Timer Tea finished")
        #expect(Self.label(.ringing(since: Self.now), stale: true) == "Timer Tea finished")
        #expect(Self.label(.counting(start: Self.now, fire: Self.now.addingTimeInterval(60)), stale: true) == "Timer Tea finished")
        #expect(Self.label(.finished(at: Self.now), title: "") == "Timer finished")
    }

    @Test func waitingAndPausedReadTheirRemainder() {
        let waiting = Self.label(.waiting(next: Self.now.addingTimeInterval(90), interval: .minutes(2), occurrence: 2, total: 5))
        #expect(waiting == "Timer Tea, \(CountdownPresentation.remaining(90)) remaining")
        let paused = Self.label(.paused(remaining: .seconds(45)))
        #expect(paused == "Timer Tea, \(CountdownPresentation.remaining(45)) remaining")
        #expect(Self.label(.paused(remaining: .seconds(45)), title: "") == "Timer, \(CountdownPresentation.remaining(45)) remaining")
    }
}
#endif
