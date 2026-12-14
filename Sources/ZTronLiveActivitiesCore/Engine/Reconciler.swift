import Foundation

/// The pure decisions of launch and foreground reconciliation (SPEC §4.6 steps 1 … 6); the engine applies them in
/// `Engine+Reconciliation.swift`. Idempotent by construction: every decision reads state that the action it leads to
/// changes (T-ENG-6).
package enum Reconciler {
    /// `ztron.<id>.<occurrence>.<burst>` taken apart; the id itself may contain dots, so the two numbers come from the end.
    package struct Identifier: Hashable, Sendable {
        package let id: AlarmID
        package let occurrence: Int
        package let burst: Int
    }

    /// Parses an identifier of ours; `nil` for anything else (the host's own notifications are never touched).
    package static func parse(_ identifier: String) -> Identifier? {
        let parts = identifier.components(separatedBy: ".")
        guard parts.count >= 4, parts[0] == "ztron", let burst = Int(parts[parts.count - 1]),
              let occurrence = Int(parts[parts.count - 2]) else { return nil }
        let raw = parts[1 ..< parts.count - 2].joined(separator: ".")
        guard !raw.isEmpty else { return nil }
        return Identifier(id: AlarmID(raw), occurrence: occurrence, burst: burst)
    }

    /// A calendar trigger names its date to the second (§7.1), so the system may deliver up to this long before the
    /// occurrence's own date; a delivery earlier than that belongs to another occurrence.
    package static let deliverySlack: Span = .seconds(1)

    /// A delivered `ztron.<id>.<n>.0` counts as a fire of occurrence `n` once: the occurrence must exist, be unfired and
    /// be dated at or before the delivery plus `deliverySlack` (a weekly trigger's occurrence that already moved to
    /// next week is not it; the tombstone of the one that fired is). The repeating interval trigger (`n == 0`) names its
    /// occurrence through the delivery date. Delivered notifications are never removed: the one seam removes pending
    /// requests too (§5.2).
    package static func firedOccurrence(for delivered: Identifier, at date: Date, in alarm: ScheduledAlarm,
                                        calendar: Calendar) -> Occurrence? {
        guard delivered.burst == 0 else { return nil }
        let index = delivered.occurrence == 0
            ? Materializer.index(of: date, in: alarm.schedule, scheduledAt: alarm.scheduledAt, calendar: calendar)
            : delivered.occurrence
        let latest = date.addingTimeInterval(deliverySlack.seconds)
        return alarm.occurrences.first { $0.index == index && !$0.fired && $0.date <= latest }
    }

    /// A clock alarm's alert (`ClockBackendUpdate.alerting`) is the fire of its latest occurrence dated at or before
    /// `now` plus `deliverySlack` (occurrences are kept soonest first). `nil` when that occurrence already fired (the
    /// in-process fire, Appendix C-18(d), or a stop came first) or none is due yet, so one ring never fires a second
    /// occurrence, such as next week's (I-6).
    package static func alertedOccurrence(of alarm: ScheduledAlarm, at now: Date) -> Occurrence? {
        let latest = now.addingTimeInterval(deliverySlack.seconds)
        let due = alarm.occurrences.last { $0.date <= latest }
        return due?.fired == false ? due : nil
    }

    /// The burst siblings `k > 0` of an occurrence (§4.6 step 2).
    package static func siblings(of occurrence: Occurrence) -> [String] {
        occurrence.requestIdentifiers.filter { parse($0).map { $0.burst > 0 } ?? false }
    }

    /// Step (1): a one-shot is complete once its occurrence fired or was missed beyond the lateness window
    /// (`ScheduledAlarm.missedOccurrences`); a recurring alarm once no unfired occurrence is left (its tombstone does
    /// not count).
    package static func isComplete(_ alarm: ScheduledAlarm, at now: Date) -> Bool {
        if alarm.isRecurring { return alarm.nextOccurrence == nil }
        return alarm.occurrences.allSatisfy {
            $0.fired || !Scheduler.isOnTime(fire: $0.date, now: now, ringing: alarm.ringing)
        }
    }

    /// The date an alarm finished at: its last occurrence, or `now` when it has none.
    package static func finishDate(of alarm: ScheduledAlarm, now: Date) -> Date {
        alarm.occurrences.last?.date ?? now
    }

    /// Step (5): activity ids the system holds that no alarm in the registry owns.
    package static func orphanActivities(active: [String], alarms: [ScheduledAlarm]) -> [String] {
        let owned = Set(alarms.compactMap(\.liveActivityID))
        return active.filter { !owned.contains($0) }
    }

    /// Step (4): clock-rung alarms the system no longer holds (the user stopped or deleted them).
    package static func missingFromClock(_ alarms: [ScheduledAlarm], held: Set<AlarmID>) -> [ScheduledAlarm] {
        alarms.filter { Ladder.usesClock($0.delivery.rung) && !held.contains($0.id) }
    }
}
