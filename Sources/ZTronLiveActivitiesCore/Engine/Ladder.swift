import Foundation

/// Rung selection, rules D-1 … D-5 (SPEC §4.5), as pure functions over the authorization snapshot, the clock backend's
/// rung and the alarm. The engine walks the eligible rungs highest first and falls to the next one when a rung fails
/// at materialisation (D-5); E is always last and never fails.
package enum Ladder {
    /// Alarm-grade one-shots and weekly alarms may use the clock rungs A and B; chimes (D-2) and periodic alarms (D-6)
    /// never do.
    package static func allowsClockRungs(_ alarm: Alarm) -> Bool {
        alarm.ringing.isUntilStopped && !alarm.schedule.isPeriodic
    }

    /// The rungs `alarm` may take right now, highest first; the last element is always `.inProcessOnly` (D-1).
    ///
    /// - A ⇔ the clock backend reports `.alarmKit` ∧ `authorization.alarms == .authorized`.
    /// - B ⇔ the clock backend reports `.privateClock` (it reports the rung only once its own eligibility holds, §7.6).
    /// - C ⇔ `criticalAlerts` mode ∧ `notifications == .authorized` ∧ `authorization.criticalAlerts == .authorized`.
    /// - D ⇔ `notifications ∈ {authorized, provisional}`.
    /// `.notDetermined` never counts (D-4).
    package static func eligibleRungs(for alarm: Alarm, authorization: Authorization, clockRung: DeliveryRung?,
                                      criticalAlerts: Bool) -> [DeliveryRung] {
        var rungs: [DeliveryRung] = []
        if allowsClockRungs(alarm) {
            if clockRung == .alarmKit, authorization.alarms == .authorized { rungs.append(.alarmKit) }
            if clockRung == .privateClock { rungs.append(.privateClock) }
        }
        let notifications = authorization.notifications
        if criticalAlerts, notifications == .authorized, authorization.criticalAlerts == .authorized {
            rungs.append(.criticalNotification)
        }
        if notifications == .authorized || notifications == .provisional { rungs.append(.notification) }
        rungs.append(.inProcessOnly)
        return rungs
    }

    /// The `Delivery` snapshot of an alarm on `rung` (D-3). `burstCount` and `materialized` come from the slot plan on
    /// C/D and are 0 on A, B and E (`materialized` counts the system alarm's occurrences on A and B).
    ///
    /// Custom sound in the background: C and D play the prepared CAF; A plays a bundled caf/wav/aiff by name (A2, the
    /// frozen default of §7.2 while the G6 probe has not shown `Library/Sounds` to be honoured), B plays a system tone.
    package static func delivery(rung: DeliveryRung, authorization: Authorization, asset: SoundAsset, burstCount: Int,
                                 materialized: Int) -> Delivery {
        switch rung {
        case .alarmKit, .privateClock:
            return Delivery(rung: rung, survivesTermination: true, breaksThroughSilentMode: true, breaksThroughFocus: true,
                            customSoundInBackground: rung == .alarmKit && asset.bundledFileName != nil,
                            timeoutEnforced: false, precision: rung == .privateClock ? .minutes(1) : .seconds(1),
                            burstCount: 0, materializedOccurrences: materialized)
        case .criticalNotification:
            return Delivery(rung: rung, survivesTermination: true, breaksThroughSilentMode: true, breaksThroughFocus: true,
                            customSoundInBackground: true, timeoutEnforced: true, precision: .seconds(1),
                            burstCount: burstCount, materializedOccurrences: materialized)
        case .notification:
            return Delivery(rung: rung, survivesTermination: true, breaksThroughSilentMode: false,
                            breaksThroughFocus: authorization.timeSensitive == .authorized, customSoundInBackground: true,
                            timeoutEnforced: true, precision: .seconds(1), burstCount: burstCount,
                            materializedOccurrences: materialized)
        case .inProcessOnly:
            return Delivery(rung: rung, survivesTermination: false, breaksThroughSilentMode: false, breaksThroughFocus: false,
                            customSoundInBackground: false, timeoutEnforced: true, precision: .seconds(1), burstCount: 0,
                            materializedOccurrences: 0)
        }
    }

    /// Whether `rung` is a notification rung, where the materializer holds slots.
    package static func usesNotifications(_ rung: DeliveryRung) -> Bool {
        rung == .notification || rung == .criticalNotification
    }

    /// Whether `rung` is a clock rung, where the system holds the alarm.
    package static func usesClock(_ rung: DeliveryRung) -> Bool {
        rung == .alarmKit || rung == .privateClock
    }
}

extension Delivery {
    /// The same guarantees with a new slot count (re-planned budgets, D-7).
    package func with(burstCount: Int, materializedOccurrences: Int) -> Delivery {
        Delivery(rung: rung, survivesTermination: survivesTermination, breaksThroughSilentMode: breaksThroughSilentMode,
                 breaksThroughFocus: breaksThroughFocus, customSoundInBackground: customSoundInBackground,
                 timeoutEnforced: timeoutEnforced, precision: precision, burstCount: burstCount,
                 materializedOccurrences: materializedOccurrences)
    }
}
