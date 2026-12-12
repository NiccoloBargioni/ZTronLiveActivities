#if os(iOS)
import Foundation
import ZTronLiveActivitiesCore

/// The wall clock (SPEC §5.6): the only place the package sleeps (§2.1).
package struct SystemTimeSource: TimeSource {
    package init() {}

    package var now: Date { Date() }

    package func sleep(until date: Date) async throws {
        let interval = date.timeIntervalSinceNow
        guard interval > 0 else { return }
        try await Task.sleep(nanoseconds: UInt64(min(interval, 3_600 * 24 * 365) * 1_000_000_000))
    }
}
#endif
