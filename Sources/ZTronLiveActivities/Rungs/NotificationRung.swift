#if os(iOS)
import Foundation
import UserNotifications
import ZTronLiveActivitiesCore

/// Rungs C and D over `UNUserNotificationCenter.current()` (SPEC §7.1). P4.
package struct NotificationRung: NotificationScheduling {
    /// The category of every request (§7.1).
    package static let category = "ZTRON_ALARM"
    /// The background Stop action.
    package static let stopAction = "ZTRON_STOP"

    package init() {}

    package func authorization() async -> Authorization { .unavailable }

    package func requestAuthorization(critical: Bool) async -> Authorization { .unavailable }

    package func add(_ requests: [NotificationRequestSpec]) async throws {
        throw AlarmError.backend("the notification rung arrives at P4")
    }

    package func remove(identifiers: [String]) {}

    package func pendingIdentifiers() async -> [String] { [] }

    package func deliveredIdentifiers() async -> [(identifier: String, date: Date)] { [] }

    package func registerCategories() {}
}
#endif
