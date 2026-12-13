#if os(iOS)
import ActivityKit
import Foundation
import ZTronLiveActivitiesActivity
import ZTronLiveActivitiesCore

/// Live Activities over ActivityKit, 16.2+ (SPEC §7.3, D-9, §8.6). Below 16.2, or with `available == false`, `enabled()`
/// is `.unavailable` and every other call is a no-op (`request` throws `.backend`), the branch T-AVL-1 exercises.
package struct ActivityKitPresenter: ActivityPresenting {
    package let manifest: HostManifest
    /// Whether the running OS has ActivityKit 16.2; tests force `false` to walk the fallback branch (§8.7).
    package let available: Bool

    package init(manifest: HostManifest, available: Bool = Self.platformHasActivities) {
        self.manifest = manifest
        self.available = available
    }

    /// `true` from iOS 16.2.
    package static var platformHasActivities: Bool {
        if #available(iOS 16.2, *) { return true }
        return false
    }

    /// `.unavailable` below 16.2 or without `NSSupportsLiveActivities`; else what the user allows this app.
    package func enabled() async -> Authorization.Status {
        guard available, manifest.supportsLiveActivities else { return .unavailable }
        if #available(iOS 16.2, *) {
            return ActivityAuthorizationInfo().areActivitiesEnabled ? .authorized : .denied
        }
        return .unavailable
    }

    /// `Activity.request(attributes:content:pushType: nil)` with `relevanceScore: 1`; any ActivityKit error, `.visibility`
    /// included, becomes `AlarmError.backend` with its description.
    package func request(_ alarm: ScheduledAlarm, phase: ActivityPhaseSnapshot, staleDate: Date?) async throws -> String {
        guard available else { throw AlarmError.backend("live activities need iOS 16.2") }
        if #available(iOS 16.2, *) {
            let attributes = TimerActivityAttributes(
                alarmID: alarm.id, title: alarm.title, subtitle: alarm.subtitle, artworkName: alarm.artworkName,
                ringing: alarm.ringing, schemeStopURL: StopLink.url(scheme: manifest.urlScheme, id: alarm.id)
            )
            let content = ActivityContent(state: TimerActivityAttributes.ContentState(phase: phase), staleDate: staleDate,
                                          relevanceScore: 1)
            do {
                return try Activity.request(attributes: attributes, content: content, pushType: nil).id
            } catch {
                throw AlarmError.backend(String(describing: error))
            }
        }
        throw AlarmError.backend("live activities need iOS 16.2")
    }

    package func update(_ activityID: String, phase: ActivityPhaseSnapshot, staleDate: Date?) async {
        guard available else { return }
        if #available(iOS 16.2, *) {
            guard let activity = Self.activity(activityID) else { return }
            await activity.update(ActivityContent(state: TimerActivityAttributes.ContentState(phase: phase),
                                                  staleDate: staleDate, relevanceScore: 1))
        }
    }

    /// `.immediate` without `dismissAfter`, else `.after(dismissAfter)` showing the final phase (§8.6).
    package func end(_ activityID: String, phase: ActivityPhaseSnapshot?, dismissAfter: Date?) async {
        guard available else { return }
        if #available(iOS 16.2, *) {
            guard let activity = Self.activity(activityID) else { return }
            let content = phase.map {
                ActivityContent(state: TimerActivityAttributes.ContentState(phase: $0), staleDate: nil, relevanceScore: 1)
            }
            await activity.end(content, dismissalPolicy: dismissAfter.map { .after($0) } ?? .immediate)
        }
    }

    package func activeIDs() async -> [String] {
        guard available else { return [] }
        if #available(iOS 16.2, *) {
            return Activity<TimerActivityAttributes>.activities.map(\.id)
        }
        return []
    }

    @available(iOS 16.2, *)
    private static func activity(_ id: String) -> Activity<TimerActivityAttributes>? {
        Activity<TimerActivityAttributes>.activities.first { $0.id == id }
    }
}
#endif
