#if os(iOS)
import Foundation
import UserNotifications
import ZTronLiveActivitiesCore

/// Rungs C and D over `UNUserNotificationCenter.current()` (SPEC §5.2, §7.1): the authorization snapshot from the
/// center's settings, one `UNNotificationRequest` per spec, synchronous removal of pending and delivered requests, and
/// the `ZTRON_ALARM` category with its background Stop action.
package struct NotificationRung: NotificationScheduling {
    /// The category of every request (§7.1).
    package static let category = "ZTRON_ALARM"
    /// The background Stop action (F-12: no `.foreground` option, so the app is launched in the background to handle it).
    package static let stopAction = "ZTRON_STOP"

    package init() {}

    private var center: UNUserNotificationCenter { .current() }

    package func authorization() async -> Authorization {
        Self.authorization(from: await center.notificationSettings())
    }

    /// `[.alert, .sound]`, plus `.criticalAlert` only when the host declared the entitlement (§6.3; `.timeSensitive` is
    /// deprecated in favour of the entitlement, F-10). Never asks twice: a decided status is read back unchanged. The
    /// settings can lag the user's answer by a moment (iOS 18.2 simulator: `.notDetermined` right after the tap), so
    /// while they still say `.notDetermined` the answer itself stands in: granted ⇒ `.authorized`, else `.denied`.
    package func requestAuthorization(critical: Bool) async -> Authorization {
        var options: UNAuthorizationOptions = [.alert, .sound]
        if critical { options.insert(.criticalAlert) }
        let granted = (try? await center.requestAuthorization(options: options)) ?? false
        let settings = await center.notificationSettings()
        let read = Self.authorization(from: settings)
        guard read.notifications == .notDetermined else { return read }
        return Authorization(notifications: granted ? .authorized : .denied, timeSensitive: read.timeSensitive,
                             criticalAlerts: read.criticalAlerts, alarms: .unavailable, liveActivities: .unavailable,
                             focusStatus: .unavailable)
    }

    package func add(_ requests: [NotificationRequestSpec]) async throws {
        for spec in requests {
            do {
                try await center.add(Self.request(for: spec))
            } catch {
                throw AlarmError.backend("adding \(spec.identifier): \(error.localizedDescription)")
            }
        }
    }

    /// Pending and delivered, without awaiting (§7.1).
    package func remove(identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    package func pendingIdentifiers() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier)
    }

    package func deliveredIdentifiers() async -> [(identifier: String, date: Date)] {
        await center.deliveredNotifications().map { ($0.request.identifier, $0.date) }
    }

    /// `ZTRON_ALARM` with `ZTRON_STOP` ("Stop", options `[]`) and `.customDismissAction`, so dismissing the banner also
    /// reaches the delegate (§7.1).
    package func registerCategories() {
        let stop = UNNotificationAction(identifier: Self.stopAction, title: "Stop", options: [])
        let category = UNNotificationCategory(identifier: Self.category, actions: [stop], intentIdentifiers: [],
                                              options: [.customDismissAction])
        center.setNotificationCategories([category])
    }

    // MARK: Mapping

    /// `notifications`, `timeSensitive` and `criticalAlerts` from the settings (§6.3); the other fields `.unavailable`.
    package static func authorization(from settings: UNNotificationSettings) -> Authorization {
        Authorization(notifications: status(settings.authorizationStatus), timeSensitive: status(settings.timeSensitiveSetting),
                      criticalAlerts: status(settings.criticalAlertSetting), alarms: .unavailable,
                      liveActivities: .unavailable, focusStatus: .unavailable)
    }

    package static func status(_ status: UNAuthorizationStatus) -> Authorization.Status {
        switch status {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized: return .authorized
        case .provisional, .ephemeral: return .provisional
        @unknown default: return .unavailable
        }
    }

    /// `.enabled` ⇒ `.authorized`, `.disabled` ⇒ `.denied`, `.notSupported` ⇒ `.unavailable` (the host lacks the capability).
    package static func status(_ setting: UNNotificationSetting) -> Authorization.Status {
        switch setting {
        case .enabled: return .authorized
        case .disabled: return .denied
        case .notSupported: return .unavailable
        @unknown default: return .unavailable
        }
    }

    /// The request of a spec (§7.1, D-8): title, body, thread, userInfo, the category, `relevanceScore = 1`,
    /// `.timeSensitive` with the named or default sound (D), or `.critical` with the critical sound at full volume (C).
    package static func request(for spec: NotificationRequestSpec) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = spec.title
        content.body = spec.body
        content.threadIdentifier = spec.threadIdentifier
        content.categoryIdentifier = category
        content.userInfo = spec.userInfo
        content.relevanceScore = 1
        content.interruptionLevel = spec.critical ? .critical : .timeSensitive
        content.sound = sound(for: spec)
        return UNNotificationRequest(identifier: spec.identifier, content: content, trigger: trigger(for: spec.trigger))
    }

    package static func sound(for spec: NotificationRequestSpec) -> UNNotificationSound {
        guard let name = spec.soundFileName.map(UNNotificationSoundName.init(rawValue:)) else {
            return spec.critical ? .defaultCritical : .default
        }
        return spec.critical ? .criticalSoundNamed(name, withAudioVolume: 1.0) : UNNotificationSound(named: name)
    }

    /// §7.1 triggers: year … second, not repeating, for an exact date; weekday/hour/minute, repeating, for a weekly
    /// alarm; a repeating interval (≥ 60 s, F-11) for an unbounded periodic alarm.
    package static func trigger(for trigger: NotificationRequestSpec.Trigger,
                                calendar: Calendar = .autoupdatingCurrent) -> UNNotificationTrigger {
        switch trigger {
        case .at(let date):
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            return UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        case .weekly(let weekday, let hour, let minute):
            var components = DateComponents()
            components.weekday = weekday.rawValue
            components.hour = hour
            components.minute = minute
            return UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        case .repeating(let every):
            let interval = max(every.seconds, Materializer.minimumRepeatingInterval.seconds)
            return UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: true)
        }
    }
}
#endif
