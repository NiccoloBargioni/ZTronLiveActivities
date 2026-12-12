#if os(iOS)
import ActivityKit
import Foundation
import ZTronLiveActivitiesCore

/// Live Activities over ActivityKit, 16.2+ (SPEC §7.3); below 16.2 every call is a no-op and `enabled()` is `.unavailable`. P5.
package struct ActivityKitPresenter: ActivityPresenting {
    package init() {}

    package func enabled() async -> Authorization.Status { .unavailable }

    package func request(_ alarm: ScheduledAlarm, phase: ActivityPhaseSnapshot, staleDate: Date?) async throws -> String {
        throw AlarmError.backend("the ActivityKit presenter arrives at P5")
    }

    package func update(_ activityID: String, phase: ActivityPhaseSnapshot, staleDate: Date?) async {}

    package func end(_ activityID: String, phase: ActivityPhaseSnapshot?, dismissAfter: Date?) async {}

    package func activeIDs() async -> [String] { [] }
}
#endif
