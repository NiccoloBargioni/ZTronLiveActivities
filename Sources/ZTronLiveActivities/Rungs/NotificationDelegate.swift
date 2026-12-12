#if os(iOS)
import Foundation
import UserNotifications

/// The `UNUserNotificationCenterDelegate` object `activate()` installs unless the center forwards (SPEC §7.1):
/// `willPresent` through `presentationOptions(for:)`, `didReceive` through `handle(_:)`, ignoring notifications that
/// are not ours. P4.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {}
#endif
