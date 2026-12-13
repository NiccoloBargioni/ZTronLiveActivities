#if os(iOS)
import Foundation
import Testing
import UserNotifications
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// Captures the notifications the system presents while installed, and lets every one of them through.
final class CapturingDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let captured = Locked<[UNNotification]>([])

    var notifications: [UNNotification] { captured.read { $0 } }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        captured.modify { $0.append(notification) }
        return [.banner, .list]
    }
}

/// T-SYS-7 (R-14): the delegate path. `UNNotificationResponse` has no public initialiser and `didReceive` fires only on a
/// user interaction, so `AlarmCenter.handle(_:)` is driven through what it forwards to, `handle(action:on:)`, with real
/// presented notifications (ours and a foreign one): the default tap only opens the app, the Stop action stops the
/// ringing alarm as the user (`.stopped(.user)`, no pending request left), a dismissal of a stopped alarm is a no-op,
/// a foreign notification is not ours. `presentationOptions(for:)` and the delegate object answer on the same
/// notifications.
@Suite(.serialized, .enabled("needs the test host with notifications granted") { await TestHostEnvironment.isGranted() })
struct SystemDelegateTests {
    @Test func presentationOptionsAndTheUserStop() async throws {
        try await withSystemHarness { h in
            let center = h.notificationCenter
            let previous = center.delegate
            let capturing = CapturingDelegate()
            center.delegate = capturing
            defer { center.delegate = previous }

            let id: AlarmID = "present"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.schedule(.countdown(id, .seconds(1)).ringsUntilStopped(timeout: .minutes(1)).titled("Present"))
            let content = UNMutableNotificationContent()
            content.title = "foreign"
            let foreignID = "foreign-\(UUID().uuidString)"
            try await center.add(UNNotificationRequest(identifier: foreignID, content: content,
                                                       trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)))
            #expect(await settle(seconds: 10) {
                capturing.notifications.contains { $0.request.identifier == foreignID }
                    && capturing.notifications.contains { $0.request.identifier == "ztron.present.1.0" }
            })
            let ours = try #require(capturing.notifications.first { $0.request.identifier == "ztron.present.1.0" })
            let foreign = try #require(capturing.notifications.first { $0.request.identifier == foreignID })

            let alarmCenter = h.center
            #expect(alarmCenter.presentationOptions(for: ours) == [.banner, .list])
            #expect(alarmCenter.presentationOptions(for: foreign) == nil)
            let delegate = NotificationDelegate(center: { alarmCenter })
            #expect(await delegate.userNotificationCenter(center, willPresent: ours) == [.banner, .list])
            #expect(await delegate.userNotificationCenter(center, willPresent: foreign) == [])
            #expect(AlarmCenter.alarmID(of: ours) == id && AlarmCenter.alarmID(of: foreign) == nil)

            await collect(&events, until: .ringing(occurrence: 1))
            #expect(await h.services.ringer.isRinging)
            #expect(alarmCenter.handle(action: UNNotificationDefaultActionIdentifier, on: ours), "ours: the tap opens the app")
            #expect(alarmCenter.handle(action: NotificationRung.stopAction, on: foreign) == false)
            #expect(await settle(seconds: 1) { await !h.services.ringer.isRinging } == false, "neither stops anything")
            #expect(alarmCenter.handle(action: NotificationRung.stopAction, on: ours))
            #expect(await next(&events) == .stopped(.user))
            #expect(await next(&events) == .completed)
            #expect(await events.next() == nil)
            #expect(await h.services.ringer.isRinging == false)
            #expect(await settle { await h.pending().isEmpty })
            #expect(alarmCenter.handle(action: UNNotificationDismissActionIdentifier, on: ours), "still ours, nothing left to stop")
            #expect(await h.engine.ticket(id) == nil)
            center.removePendingNotificationRequests(withIdentifiers: [foreignID])
            center.removeDeliveredNotifications(withIdentifiers: [foreignID])
        }
    }

    @Test func centerModesAreCopiesAndTheDelegateIsOwnedByTheServices() async throws {
        try await withSystemHarness { h in
            let plain = h.center
            #expect(plain.forwarding == false && plain.keepAlive == false && plain.criticalAlerts == false)
            #expect(plain.forwardingNotifications().forwarding && plain.keepingAliveInBackground().keepAlive)
            #expect(plain.delegate === h.services.delegate && AlarmCenter.system.delegate === SystemEngine.services.delegate)
            let registered = await h.notificationCenter.notificationCategories()
            let category = try #require(registered.first { $0.identifier == NotificationRung.category })
            #expect(category.actions.map(\.identifier) == [NotificationRung.stopAction])
            #expect(category.actions.first?.options == [] && category.options.contains(.customDismissAction))
        }
    }
}
#endif
