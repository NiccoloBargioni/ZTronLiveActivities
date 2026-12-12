import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-LAD-1 (SPEC R-16, R-12, R-13): rung selection over the whole authorization matrix and the D-3 guarantees.
@Suite struct LadderTests {
    static let statuses: [Authorization.Status] = [.notDetermined, .denied, .authorized, .provisional, .restricted, .unavailable]
    static let later = Harness.t0.addingTimeInterval(3_600)

    static func alarms(_ ringing: Ringing) -> [Alarm] {
        let kinds: [Alarm] = [.countdown("c", .minutes(5)), .at("f", later), .at("o", hour: 7, minute: 30),
                              .at("w", hour: 7, minute: 30).weekly(.monday, .friday), .every("p", .minutes(5))]
        return kinds.map { ringing.isUntilStopped ? $0.ringsUntilStopped() : $0.ringsOnce() }
    }

    static func authorization(notifications: Authorization.Status, critical: Authorization.Status, alarms: Authorization.Status,
                              timeSensitive: Authorization.Status = .authorized) -> Authorization {
        Authorization(notifications: notifications, timeSensitive: timeSensitive, criticalAlerts: critical, alarms: alarms,
                      liveActivities: .unavailable, focusStatus: .unavailable)
    }

    @Test func selectionMatrixFollowsD1ToD6() {
        var rows = 0
        for notifications in Self.statuses {
            for critical in [Authorization.Status.authorized, .denied, .unavailable] {
                for mode in [true, false] {
                    for alarms in [Authorization.Status.authorized, .denied, .notDetermined, .unavailable] {
                        for clockRung in [DeliveryRung?.none, .alarmKit, .privateClock] {
                            for ringing in [Ringing.once, .untilStopped(timeout: .minutes(2))] {
                                for alarm in Self.alarms(ringing) {
                                    let authorization = Self.authorization(notifications: notifications, critical: critical, alarms: alarms)
                                    let rungs = Ladder.eligibleRungs(for: alarm, authorization: authorization, clockRung: clockRung,
                                                                     criticalAlerts: mode)
                                    var expected: [DeliveryRung] = []
                                    let clockAllowed = ringing.isUntilStopped && !alarm.schedule.isPeriodic
                                    if clockAllowed, clockRung == .alarmKit, alarms == .authorized { expected.append(.alarmKit) }
                                    if clockAllowed, clockRung == .privateClock { expected.append(.privateClock) }
                                    if mode, notifications == .authorized, critical == .authorized { expected.append(.criticalNotification) }
                                    if notifications == .authorized || notifications == .provisional { expected.append(.notification) }
                                    expected.append(.inProcessOnly)
                                    #expect(rungs == expected, "\(alarm.schedule) \(ringing) \(authorization) \(String(describing: clockRung)) \(mode)")
                                    #expect(rungs == rungs.sorted(by: >))
                                    #expect(Ladder.allowsClockRungs(alarm) == clockAllowed)
                                    rows += 1
                                }
                            }
                        }
                    }
                }
            }
        }
        #expect(rows == 6 * 3 * 2 * 4 * 3 * 2 * 5)
    }

    @Test func bestRungAgreesWithTheLadderForAlarmGradeOneShots() {
        for notifications in Self.statuses {
            for critical in [Authorization.Status.authorized, .unavailable] {
                for alarms in [Authorization.Status.authorized, .unavailable] {
                    let authorization = Self.authorization(notifications: notifications, critical: critical, alarms: alarms)
                    let rungs = Ladder.eligibleRungs(for: .countdown("c", .minutes(1)).ringsUntilStopped(), authorization: authorization,
                                                     clockRung: .alarmKit, criticalAlerts: true)
                    #expect(rungs[0] == authorization.bestRung)
                }
            }
        }
    }

    @Test func deliveryRowsFollowD3() {
        let a = Ladder.delivery(rung: .alarmKit, authorization: .nothing, asset: Build.bundledAsset, burstCount: 3, materialized: 2)
        #expect(a == Delivery(rung: .alarmKit, survivesTermination: true, breaksThroughSilentMode: true, breaksThroughFocus: true,
                              customSoundInBackground: true, timeoutEnforced: false, precision: .seconds(1), burstCount: 0,
                              materializedOccurrences: 2))
        #expect(Ladder.delivery(rung: .alarmKit, authorization: .nothing, asset: .system, burstCount: 0, materialized: 1).customSoundInBackground == false)
        let b = Ladder.delivery(rung: .privateClock, authorization: .nothing, asset: Build.bundledAsset, burstCount: 0, materialized: 1)
        #expect(b.precision == .minutes(1) && b.customSoundInBackground == false && b.timeoutEnforced == false && b.burstCount == 0)
        #expect(b.survivesTermination && b.breaksThroughSilentMode && b.breaksThroughFocus && b.materializedOccurrences == 1)
        let c = Ladder.delivery(rung: .criticalNotification, authorization: .criticalOnly, asset: .system, burstCount: 5, materialized: 1)
        #expect(c == Delivery(rung: .criticalNotification, survivesTermination: true, breaksThroughSilentMode: true, breaksThroughFocus: true,
                              customSoundInBackground: true, timeoutEnforced: true, precision: .seconds(1), burstCount: 5,
                              materializedOccurrences: 1))
        let d = Ladder.delivery(rung: .notification, authorization: .notificationsOnly, asset: .system, burstCount: 1, materialized: 24)
        #expect(d == Delivery(rung: .notification, survivesTermination: true, breaksThroughSilentMode: false, breaksThroughFocus: true,
                              customSoundInBackground: true, timeoutEnforced: true, precision: .seconds(1), burstCount: 1,
                              materializedOccurrences: 24))
        let noFocus = Self.authorization(notifications: .authorized, critical: .unavailable, alarms: .unavailable, timeSensitive: .unavailable)
        #expect(Ladder.delivery(rung: .notification, authorization: noFocus, asset: .system, burstCount: 1, materialized: 1).breaksThroughFocus == false)
        let e = Ladder.delivery(rung: .inProcessOnly, authorization: .notificationsOnly, asset: Build.asset, burstCount: 4, materialized: 4)
        #expect(e == Delivery(rung: .inProcessOnly, survivesTermination: false, breaksThroughSilentMode: false, breaksThroughFocus: false,
                              customSoundInBackground: false, timeoutEnforced: true, precision: .seconds(1), burstCount: 0,
                              materializedOccurrences: 0))
        #expect(d.with(burstCount: 8, materializedOccurrences: 2) == Ladder.delivery(rung: .notification, authorization: .notificationsOnly,
                                                                                     asset: .system, burstCount: 8, materialized: 2))
    }

    @Test func rungPredicates() {
        #expect(Ladder.usesNotifications(.notification) && Ladder.usesNotifications(.criticalNotification))
        #expect(!Ladder.usesNotifications(.alarmKit) && !Ladder.usesNotifications(.privateClock) && !Ladder.usesNotifications(.inProcessOnly))
        #expect(Ladder.usesClock(.alarmKit) && Ladder.usesClock(.privateClock))
        #expect(!Ladder.usesClock(.notification) && !Ladder.usesClock(.criticalNotification) && !Ladder.usesClock(.inProcessOnly))
    }
}
