#if os(iOS)
import Foundation
import ZTronLiveActivitiesCore

/// The wall clock (SPEC §5.6): the only place the package sleeps (§2.1).
package struct SystemTimeSource: TimeSource {
    package init() {}

    package var now: Date { Date() }

    /// Sleeps in stages until `date` (R-02: an in-process fire within 100 ms). The system may defer a sleep by up to a
    /// tenth of its length (Appendix C-29), so each stage sleeps 90 % of what is left and cannot wake past the date; the
    /// last stage, 100 ms or less, leaves at most a few milliseconds of slack. `date` is read again before every stage.
    package func sleep(until date: Date) async throws {
        while true {
            let remaining = date.timeIntervalSinceNow
            guard remaining > 0 else { return }
            let stage = remaining > Self.finalStage ? remaining * 0.9 : remaining
            try await Task.sleep(nanoseconds: UInt64(min(stage, 3_600 * 24 * 365) * 1_000_000_000))
        }
    }

    /// What is left when a stage sleeps all of it.
    static let finalStage: TimeInterval = 0.1
}
#endif
