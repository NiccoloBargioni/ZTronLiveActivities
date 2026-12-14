import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-AUTH-1 (SPEC R-18, §6.3): request order, composition, and that nothing but `requestAuthorization` prompts.
@Suite struct AuthorizationTests {
    @Test func requestsInTheSpecifiedOrderAndComposes() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .notDetermined, requested: .authorized)
            h.notifications.set(.notificationsOnly, requested: .criticalOnly)
            h.probe.set(focus: .notDetermined, requested: .authorized)
            h.log.clear()
            let result = await h.engine.requestAuthorization(critical: true)
            #expect(h.log.all == ["notifications.requestAuthorization(critical: true)", "clock.rung", "clock.requestAuthorization",
                                  "probe.requestFocusAuthorization", "activities.enabled"])
            #expect(result == Authorization(notifications: .authorized, timeSensitive: .authorized, criticalAlerts: .authorized,
                                            alarms: .authorized, liveActivities: .authorized, focusStatus: .authorized))
            #expect(result.bestRung == .alarmKit)
            h.log.clear()
            _ = await h.engine.requestAuthorization(critical: false)
            #expect(h.log.all.first == "notifications.requestAuthorization(critical: false)")
        }
    }

    /// §6.3: `criticalAlerts` reads `.unavailable` outside `withCriticalAlerts()` mode, so `bestRung` never names C there.
    @Test func criticalAlertsAreUnavailableOutsideCriticalMode() async throws {
        try await withHarness { h in
            h.notifications.set(.criticalOnly, requested: .criticalOnly)
            let plain = await h.engine.authorization(critical: false)
            let critical = await h.engine.authorization(critical: true)
            #expect(plain.criticalAlerts == .unavailable && plain.bestRung == .notification)
            #expect(critical.criticalAlerts == .authorized && critical.bestRung == .criticalNotification)
            #expect(await h.engine.requestAuthorization(critical: false).criticalAlerts == .unavailable)
            #expect(await h.engine.requestAuthorization(critical: true).criticalAlerts == .authorized)
        }
    }

    @Test func skipsAlarmKitAndFocusWithoutTheirUsageDescriptions() async throws {
        let manifest = HostManifest(supportsLiveActivities: true, hasAlarmKitUsageDescription: false, hasFocusUsageDescription: false,
                                    hasAudioBackgroundMode: false, urlScheme: nil, appGroup: nil)
        try await withHarness(manifest: manifest) { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            h.probe.set(focus: .denied, requested: .authorized)
            h.activities.set(enabled: .denied)
            h.log.clear()
            let result = await h.engine.requestAuthorization(critical: false)
            #expect(h.log.all == ["notifications.requestAuthorization(critical: false)", "clock.rung", "probe.focusAuthorization",
                                  "activities.enabled"])
            #expect(result.alarms == .unavailable && result.focusStatus == .denied && result.liveActivities == .denied)
            #expect(result.notifications == .authorized && result.criticalAlerts == .unavailable)
            #expect(result.bestRung == .notification)
        }
    }

    @Test func skipsAlarmKitWithoutRungA() async throws {
        try await withHarness { h in
            for rung in [DeliveryRung?.none, .privateClock] {
                h.clock.set(rung: rung, authorization: .authorized)
                h.log.clear()
                let result = await h.engine.requestAuthorization(critical: false)
                #expect(!h.log.all.contains("clock.requestAuthorization") && !h.log.all.contains("clock.authorization"))
                #expect(result.alarms == .unavailable)
            }
        }
    }

    @Test func readingNeverPrompts() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .denied)
            h.notifications.set(.criticalOnly)
            h.probe.set(focus: .authorized)
            h.activities.set(enabled: .notDetermined)
            h.log.clear()
            let result = await h.engine.authorization()
            #expect(h.log.all == ["notifications.authorization", "clock.rung", "clock.authorization", "activities.enabled",
                                  "probe.focusAuthorization"])
            #expect(result == Authorization(notifications: .authorized, timeSensitive: .authorized, criticalAlerts: .authorized,
                                            alarms: .denied, liveActivities: .notDetermined, focusStatus: .authorized))
            #expect(!h.log.all.contains { $0.contains("request") })
        }
    }

    @Test func lifecycleAndSchedulingNeverPrompt() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .notDetermined)
            let id: AlarmID = "quiet"
            _ = try await h.engine.schedule(.countdown(id, .minutes(1)).ringsUntilStopped(), keepAlive: false, criticalAlerts: true)
            #expect(await h.engine.ticket(id)?.delivery.rung == .notification)
            await h.engine.stop(id)
            _ = try await h.engine.schedule(.countdown(id, .minutes(1)), keepAlive: false, criticalAlerts: false)
            await h.engine.cancel(id)
            await h.engine.reconcile()
            #expect(!h.log.all.contains { $0.contains("request") })
        }
    }
}
