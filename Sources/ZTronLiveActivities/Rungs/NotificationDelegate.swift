#if os(iOS)
import Foundation
import UserNotifications

/// The `UNUserNotificationCenterDelegate` object `AlarmCenter.activate()` installs unless the center forwards (SPEC §7.1):
/// `willPresent` answers through `AlarmCenter.presentationOptions(for:)`, `didReceive` through `AlarmCenter.handle(_:)`,
/// and notifications that are not ours get `[]` / nothing. The object is owned by `SystemServices`, which the engine
/// owns (§2.1); `center` is resolved at every callback, so the delegate exists before the engine does.
package final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let resolve: @Sendable () -> AlarmCenter

    package init(center resolve: @escaping @Sendable () -> AlarmCenter) {
        self.resolve = resolve
    }

    package func userNotificationCenter(_ center: UNUserNotificationCenter,
                                        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        resolve().presentationOptions(for: notification) ?? []
    }

    package func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        _ = resolve().handle(response)
    }
}
#endif
