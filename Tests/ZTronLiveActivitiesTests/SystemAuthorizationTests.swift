#if os(iOS)
import ActivityKit
import Foundation
import Testing
import UserNotifications
@testable import ZTronLiveActivities
import ZTronLiveActivitiesCore

/// T-SYS-8 (R-18) and the simulator count check of R-17 (T-BUD-3, I-5).
@Suite(.serialized, .enabled("needs the test host with notifications granted") { await TestHostEnvironment.isGranted() })
struct SystemAuthorizationTests {
    @Test func authorizationReflectsTheGrantWithoutPrompting() async throws {
        try await withSystemHarness { h in
            let start = Date()
            let authorization = await h.engine.authorization()
            #expect(Date().timeIntervalSince(start) < 1)
            #expect(authorization.notifications == .authorized && authorization.bestRung == .notification)
            #expect(authorization.alarms == .unavailable)
            // The host declares NSSupportsLiveActivities: from P5 the presenter reports what the simulator allows (16.2+).
            if #available(iOS 16.2, *) {
                #expect(authorization.liveActivities == (ActivityAuthorizationInfo().areActivitiesEnabled ? .authorized : .denied))
            } else {
                #expect(authorization.liveActivities == .unavailable)
            }
            let settings = await h.notificationCenter.notificationSettings()
            #expect(settings.criticalAlertSetting == .notSupported && authorization.criticalAlerts == .unavailable)
            #expect(authorization.timeSensitive == NotificationRung.status(settings.timeSensitiveSetting))
            // Already granted: no alert appears, and a plain center never asks for `.criticalAlert`.
            let requested = await h.engine.requestAuthorization(critical: false)
            #expect(requested.notifications == .authorized && requested.criticalAlerts == .unavailable)
            #expect(await h.notificationCenter.notificationSettings().criticalAlertSetting == .notSupported)
        }
    }

    @Test func statusMappings() {
        #expect(NotificationRung.status(UNAuthorizationStatus.notDetermined) == .notDetermined)
        #expect(NotificationRung.status(UNAuthorizationStatus.denied) == .denied)
        #expect(NotificationRung.status(UNAuthorizationStatus.authorized) == .authorized)
        #expect(NotificationRung.status(UNAuthorizationStatus.provisional) == .provisional)
        #expect(NotificationRung.status(UNAuthorizationStatus.ephemeral) == .provisional)
        #expect(NotificationRung.status(UNNotificationSetting.enabled) == .authorized)
        #expect(NotificationRung.status(UNNotificationSetting.disabled) == .denied)
        #expect(NotificationRung.status(UNNotificationSetting.notSupported) == .unavailable)
    }

    @Test func criticalSpecsMapToCriticalContent() throws {
        let critical = NotificationRequestSpec(identifier: "ztron.c.1.0", trigger: .repeating(every: .seconds(10)), title: "C", body: "",
                                               threadIdentifier: "ztron.c", soundFileName: "ztron-0123456789abcdef.caf", critical: true,
                                               userInfo: ["ztron.id": "c", "ztron.occurrence": "0", "ztron.burst": "0"])
        let request = NotificationRung.request(for: critical)
        #expect(request.content.interruptionLevel == .critical && request.content.categoryIdentifier == "ZTRON_ALARM")
        let interval = try #require(request.trigger as? UNTimeIntervalNotificationTrigger)
        #expect(interval.repeats && interval.timeInterval == 60)
        let archive = try NSKeyedArchiver.archivedData(withRootObject: try #require(request.content.sound), requiringSecureCoding: true)
        #expect(String(decoding: archive, as: UTF8.self).contains("ztron-0123456789abcdef.caf"))
        let plain = NotificationRequestSpec(identifier: "ztron.d.1.0", trigger: .at(Date()), title: "D", body: "", threadIdentifier: "ztron.d",
                                            soundFileName: nil, critical: true, userInfo: [:])
        #expect(NotificationRung.request(for: plain).content.sound == .defaultCritical)
    }

    @Test func pendingCountNeverExceedsTheReserve() async throws {
        try await withSystemHarness { h in
            var exhausted = false
            for n in 0 ..< 60 {
                do {
                    _ = try await h.schedule(.countdown(AlarmID("budget-\(n)"), .minutes(Double(10 + n))).ringsUntilStopped(timeout: .minutes(2)))
                } catch AlarmError.budgetExhausted {
                    exhausted = true
                    break
                }
                let count = await h.pending().count
                #expect(count <= SlotBudget.reserved, "after alarm \(n): \(count) pending")
            }
            #expect(exhausted)
            let tickets = await h.engine.tickets
            #expect(tickets.count == SlotBudget.reserved && tickets.allSatisfy { $0.delivery.burstCount >= 1 })
            #expect(await h.pending().count <= SlotBudget.reserved)
        }
    }
}
#endif
