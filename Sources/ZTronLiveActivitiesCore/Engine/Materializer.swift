import Foundation

/// Occurrences → notification requests (SPEC D-6 … D-8, §7.1), as pure functions the engine composes with
/// `Occurrences` and `SlotBudget`. The same alarm and `now` always give the same specs (R-23, T-DET-1).
///
/// Identifiers follow §4.1: `ztron.<id>.<occurrence>.<burst>`. Occurrence numbers are 1-based `k` for periodic alarms,
/// the Calendar weekday (1 … 7) for weekly `.clock` triggers, 1 for every other one-shot; the single repeating interval
/// trigger of D-6 is `ztron.<id>.0.0` (Appendix C-11).
package enum Materializer {
    /// `userInfo` keys of every request (§7.1).
    package static let idKey = "ztron.id"
    package static let occurrenceKey = "ztron.occurrence"
    package static let burstKey = "ztron.burst"
    /// A repeating `UNTimeIntervalNotificationTrigger` needs at least this interval (F-11).
    package static let minimumRepeatingInterval: Span = .seconds(60)

    /// `"ztron.<id>"`, the thread of every request of an alarm (D-8).
    package static func threadIdentifier(for id: AlarmID) -> String { "ztron.\(id.rawValue)" }

    /// `"ztron.<id>.0.0"`: the one repeating trigger of an unbounded periodic alarm (D-6).
    package static func repeatingIdentifier(for id: AlarmID) -> String {
        SlotBudget.identifier(for: id, occurrence: 0, burst: 0)
    }

    /// D-6: unbounded and `every ≥ 60 s`, so one repeating trigger can stand for every occurrence.
    package static func canRepeat(_ schedule: Schedule) -> Bool {
        guard case .periodic(let every, _, .never) = schedule else { return false }
        return every >= minimumRepeatingInterval
    }

    /// D-6: `canRepeat` with `from == nil`, so the trigger added at scheduling time is exactly aligned.
    package static func repeatsImmediately(_ schedule: Schedule) -> Bool {
        guard case .periodic(_, nil, _) = schedule else { return false }
        return canRepeat(schedule)
    }

    /// Whether the alarm currently holds the repeating trigger.
    package static func isRepeating(_ alarm: ScheduledAlarm) -> Bool {
        alarm.occurrences.contains { $0.requestIdentifiers.contains(repeatingIdentifier(for: alarm.id)) }
    }

    /// How many future occurrences a schedule materialises (D-7): 24 for periodic, one per weekday for weekly, else 1.
    package static func lookAhead(for schedule: Schedule) -> Int {
        switch schedule {
        case .periodic: return SlotBudget.maximumLookAhead
        case .clock(_, _, let days): return max(days.count, 1)
        case .countdown, .fixed: return 1
        }
    }

    /// The occurrence number of `date` (§4.1): `k` for periodic alarms, the weekday for weekly alarms, 1 otherwise.
    package static func index(of date: Date, in schedule: Schedule, scheduledAt: Date, calendar: Calendar) -> Int {
        switch schedule {
        case .periodic(let every, let from, _):
            let origin = from ?? scheduledAt
            return max(Int((date.timeIntervalSince(origin) / max(every.seconds, 1)).rounded()), 1)
        case .clock(_, _, let days) where !days.isEmpty:
            return calendar.component(.weekday, from: date)
        case .clock, .countdown, .fixed:
            return 1
        }
    }

    /// The occurrences at scheduling time. A countdown fires at `scheduledAt + span` even for a zero span (§4.2), so it
    /// is computed directly; everything else comes from `Occurrences.next`. Empty means `AlarmError.pastDate`.
    package static func initialOccurrences(for schedule: Schedule, scheduledAt: Date, calendar: Calendar) -> [Occurrence] {
        if case .countdown(let span) = schedule {
            return [Occurrence(date: scheduledAt.addingTimeInterval(span.seconds), index: 1, requestIdentifiers: [], fired: false)]
        }
        return Occurrences.next(after: scheduledAt, for: schedule, scheduledAt: scheduledAt, calendar: calendar,
                                limit: lookAhead(for: schedule)).map {
            Occurrence(date: $0, index: index(of: $0, in: schedule, scheduledAt: scheduledAt, calendar: calendar),
                       requestIdentifiers: [], fired: false)
        }
    }

    /// The date `AlarmError.pastDate` names when a schedule has no occurrence left: the fixed date, the periodic
    /// deadline, else the scheduling time.
    package static func pastDate(of schedule: Schedule, scheduledAt: Date) -> Date {
        switch schedule {
        case .fixed(let date): return date
        case .periodic(_, _, .date(let deadline)): return deadline
        case .periodic, .clock, .countdown: return scheduledAt
        }
    }

    /// A standing request outlives the occurrence it fired for: the repeating interval trigger and a weekly alarm's
    /// calendar triggers (`.n.0`). Everything else (one-shot dates, burst elements) belongs to one occurrence.
    package static func isStanding(_ identifier: String, of alarm: ScheduledAlarm) -> Bool {
        if identifier == repeatingIdentifier(for: alarm.id) { return true }
        guard case .clock(_, _, let days) = alarm.schedule, !days.isEmpty else { return false }
        return Reconciler.parse(identifier)?.burst == 0
    }

    /// Refreshes the occurrence list at a top-up or reconciliation. One-shots keep their single occurrence. Periodic and
    /// weekly alarms keep the latest fired occurrence as a tombstone (holding only its standing identifiers), so a
    /// delivered notification discovered again is not a second fire (I-6); keep the due occurrences, unfired and still
    /// inside the lateness window (the scheduler will fire them); drop the rest of the past (the missed occurrences
    /// among it); and recompute the future from `Occurrences.next`, carrying identifiers over by occurrence number
    /// (weekly triggers and look-ahead requests keep their slots). A refresh never makes a fired occurrence unfired
    /// again, which the fire loop's fired log, started anew at every wake, relies on (I-6): the future starts after the
    /// tombstone when that one lies ahead of `now` (an alert or a delivery up to `Reconciler.deliverySlack` early fired
    /// it, or another path did while a reconciliation that had read `now` earlier was suspended). Soonest first (I-4).
    package static func refreshed(_ alarm: ScheduledAlarm, after now: Date, calendar: Calendar) -> [Occurrence] {
        guard alarm.isRecurring else { return alarm.occurrences }
        let tombstone = alarm.occurrences.filter(\.fired).suffix(1).map {
            Occurrence(date: $0.date, index: $0.index, requestIdentifiers: $0.requestIdentifiers.filter { isStanding($0, of: alarm) }, fired: true)
        }
        let due = alarm.dueOccurrences(at: now)
        let start = max(now, tombstone.first?.date ?? now)
        let future = Occurrences.next(after: start, for: alarm.schedule, scheduledAt: alarm.scheduledAt,
                                      calendar: calendar, limit: lookAhead(for: alarm.schedule)).map { date in
            let index = index(of: date, in: alarm.schedule, scheduledAt: alarm.scheduledAt, calendar: calendar)
            let carried = alarm.occurrences.first { $0.index == index }?.requestIdentifiers ?? []
            return Occurrence(date: date, index: index, requestIdentifiers: carried, fired: false)
        }
        return (tombstone + due + future).sorted { $0.date < $1.date }
    }

    /// What the alarm asks the slot budget for (D-7); `nil` on rungs A, B and E, which hold no notification slots.
    /// A repeating alarm asks for its one trigger; periodic one-shots ask for their unfired look-ahead.
    package static func request(for alarm: ScheduledAlarm) -> SlotBudget.Request? {
        guard Ladder.usesNotifications(alarm.delivery.rung) else { return nil }
        let duration = alarm.asset.notificationDuration
        switch alarm.schedule {
        case .periodic where isRepeating(alarm):
            let fires = alarm.occurrences.filter { !$0.fired }.prefix(1).map { SlotBudget.Fire(index: 0, date: $0.date) }
            return SlotBudget.Request(id: alarm.id, shape: .oneShot(ringing: .once, notificationDuration: duration), fires: fires)
        case .periodic:
            let fires = alarm.occurrences.filter { !$0.fired }.map { SlotBudget.Fire(index: $0.index, date: $0.date) }
            return SlotBudget.Request(id: alarm.id, shape: .lookAhead, fires: fires)
        case .clock(_, _, let days) where !days.isEmpty:
            let fires = alarm.occurrences.filter { !$0.fired }.map { SlotBudget.Fire(index: $0.index, date: $0.date) }
            return SlotBudget.Request(id: alarm.id, shape: .weekly, fires: fires)
        case .clock, .countdown, .fixed:
            return SlotBudget.Request(id: alarm.id, shape: .oneShot(ringing: alarm.ringing, notificationDuration: duration),
                                      fires: alarm.occurrences.map { .init(index: $0.index, date: $0.date) })
        }
    }

    /// The occurrences with the identifiers `allocation` grants. Fired occurrences keep what they hold; a granted slot
    /// whose date has passed is kept only when it is already held (`held`), never added late. A repeating allocation
    /// (occurrence 0) marks every unfired occurrence with the repeating identifier.
    package static func assigning(_ allocation: SlotBudget.Allocation, to alarm: ScheduledAlarm, after now: Date,
                                  held: Set<String>) -> [Occurrence] {
        let repeating = allocation.slots.contains { $0.occurrence == 0 }
        return alarm.occurrences.map { occurrence in
            if occurrence.fired { return occurrence }
            let slots = allocation.slots.filter { $0.occurrence == (repeating ? 0 : occurrence.index) }
            let identifiers = slots.filter { $0.date > now || held.contains($0.identifier) }.map(\.identifier)
            return Occurrence(date: occurrence.date, index: occurrence.index, requestIdentifiers: identifiers, fired: false)
        }
    }

    /// `Delivery.materializedOccurrences`: 1 while the repeating trigger stands (D-6), else the future occurrences
    /// holding a slot.
    package static func materialized(_ occurrences: [Occurrence], allocation: SlotBudget.Allocation) -> Int {
        allocation.slots.contains { $0.occurrence == 0 } ? 1 : occurrences.filter { !$0.fired && !$0.requestIdentifiers.isEmpty }.count
    }

    /// The specs for the slots of `allocation` whose identifiers are in `adding` (§7.1 trigger kinds): the repeating
    /// interval trigger for occurrence 0, a weekly calendar trigger per weekday of a weekly alarm, an exact date
    /// otherwise; past dates are never added.
    package static func specs(for alarm: ScheduledAlarm, allocation: SlotBudget.Allocation, adding: Set<String>,
                              after now: Date) -> [NotificationRequestSpec] {
        var specs: [NotificationRequestSpec] = []
        for slot in allocation.slots where adding.contains(slot.identifier) {
            switch alarm.schedule {
            case .periodic(let every, _, _) where slot.occurrence == 0:
                specs.append(spec(for: alarm, slot: slot, trigger: .repeating(every: every)))
            case .clock(let hour, let minute, let days) where !days.isEmpty:
                for day in days where day.rawValue == slot.occurrence {
                    specs.append(spec(for: alarm, slot: slot, trigger: .weekly(weekday: day, hour: hour, minute: minute)))
                }
            case .periodic, .clock, .countdown, .fixed:
                if slot.date > now { specs.append(spec(for: alarm, slot: slot, trigger: .at(slot.date))) }
            }
        }
        return specs
    }

    private static func spec(for alarm: ScheduledAlarm, slot: SlotBudget.Slot,
                             trigger: NotificationRequestSpec.Trigger) -> NotificationRequestSpec {
        NotificationRequestSpec(identifier: slot.identifier, trigger: trigger, title: alarm.title, body: alarm.subtitle,
                                threadIdentifier: threadIdentifier(for: alarm.id), soundFileName: alarm.asset.notificationFileName,
                                critical: alarm.delivery.rung == .criticalNotification,
                                userInfo: [idKey: alarm.id.rawValue, occurrenceKey: String(slot.occurrence), burstKey: String(slot.burst)])
    }
}

extension ScheduledAlarm {
    /// Periodic or weekly: the alarm keeps future occurrences after a fire (§6.1 stop semantics).
    package var isRecurring: Bool {
        if case .clock(_, _, let days) = schedule { return !days.isEmpty }
        return schedule.isPeriodic
    }

    /// The soonest unfired occurrence.
    package var nextOccurrence: Occurrence? { occurrences.first { !$0.fired } }

    /// The unfired occurrences dated at or before `now`, due or missed: the fire loop fires them (late beyond the
    /// lateness window), a stop or a removal from the clock counts them as fired (I-6).
    package func unfiredOccurrences(through now: Date) -> [Occurrence] {
        occurrences.filter { !$0.fired && $0.date <= now }
    }

    /// The due occurrences: unfired, at or before `now` and still inside the lateness window (`Scheduler.isOnTime`).
    /// The fire loop rings them and a refresh keeps them.
    package func dueOccurrences(at now: Date) -> [Occurrence] {
        occurrences.filter {
            !$0.fired && $0.date <= now && Scheduler.isOnTime(fire: $0.date, now: now, ringing: ringing)
        }
    }

    /// The missed occurrences: unfired and beyond the lateness window at `now`. A refresh drops them and a one-shot
    /// counts as complete with them; on a clock rung the system clock rang them, so the engine reports them fired
    /// (a recurring alarm's at the refresh that drops them, a one-shot's at reconciliation); the fire loop's refreshes,
    /// and a stop's or a cancel's once the loop runs, report a recurring alarm's on every rung (`Engine.refreshAll`).
    package func missedOccurrences(at now: Date) -> [Occurrence] {
        occurrences.filter { !$0.fired && !Scheduler.isOnTime(fire: $0.date, now: now, ringing: ringing) }
    }

    /// Every request identifier the alarm holds.
    package var requestIdentifiers: [String] { occurrences.flatMap(\.requestIdentifiers) }

    package func with(occurrences: [Occurrence]) -> ScheduledAlarm {
        ScheduledAlarm(alarm: alarm, asset: asset, scheduledAt: scheduledAt, delivery: delivery, occurrences: occurrences,
                       liveActivityID: liveActivityID, alarmKitID: alarmKitID, keepAlive: keepAlive, criticalAlerts: criticalAlerts)
    }

    package func with(delivery: Delivery, alarmKitID: UUID?) -> ScheduledAlarm {
        ScheduledAlarm(alarm: alarm, asset: asset, scheduledAt: scheduledAt, delivery: delivery, occurrences: occurrences,
                       liveActivityID: liveActivityID, alarmKitID: alarmKitID, keepAlive: keepAlive, criticalAlerts: criticalAlerts)
    }

    package func with(liveActivityID: String?) -> ScheduledAlarm {
        ScheduledAlarm(alarm: alarm, asset: asset, scheduledAt: scheduledAt, delivery: delivery, occurrences: occurrences,
                       liveActivityID: liveActivityID, alarmKitID: alarmKitID, keepAlive: keepAlive, criticalAlerts: criticalAlerts)
    }

    /// The copy with `occurrence` flagged `fired`: that occurrence alone, matched by number and date, never another
    /// one with its number (next week's occurrence of a weekly alarm shares this week's weekday number, C-11).
    package func marking(fired occurrence: Occurrence) -> ScheduledAlarm {
        with(occurrences: occurrences.map {
            guard $0.isSame(as: occurrence) else { return $0 }
            return Occurrence(date: $0.date, index: $0.index, requestIdentifiers: $0.requestIdentifiers, fired: true)
        })
    }

    /// The copy holding the request identifiers that `assigned` grants, an occurrence list computed from an earlier
    /// copy of this alarm before a suspension (`Engine.bring` awaits the system's add): the copy keeps its own
    /// occurrences and `fired` flags, which a fire, a stop or a refresh may have changed meanwhile (I-6); each unfired
    /// occurrence takes the identifiers of the same occurrence in `assigned`, or keeps its own when `assigned` has
    /// none.
    package func granting(identifiersOf assigned: [Occurrence]) -> ScheduledAlarm {
        with(occurrences: occurrences.map { occurrence in
            guard !occurrence.fired, let granted = assigned.first(where: { $0.isSame(as: occurrence) }) else {
                return occurrence
            }
            return Occurrence(date: occurrence.date, index: occurrence.index,
                              requestIdentifiers: granted.requestIdentifiers, fired: false)
        })
    }

    /// The copy with every request identifier dropped (the slots were released or never held).
    package func droppingIdentifiers() -> ScheduledAlarm {
        with(occurrences: occurrences.map { Occurrence(date: $0.date, index: $0.index, requestIdentifiers: [], fired: $0.fired) })
    }

    /// The copy that asks for the repeating trigger (D-6): every unfired occurrence carries `ztron.<id>.0.0`.
    package func enteringRepeatingMode() -> ScheduledAlarm {
        let identifier = Materializer.repeatingIdentifier(for: id)
        return with(occurrences: occurrences.map {
            $0.fired ? $0 : Occurrence(date: $0.date, index: $0.index, requestIdentifiers: [identifier], fired: false)
        })
    }
}

extension Occurrence {
    /// The same occurrence: the same number at the same date. A number alone is ambiguous, because a weekly occurrence
    /// is numbered by its weekday (Appendix C-11): this week's and next week's Friday share it.
    package func isSame(as other: Occurrence) -> Bool { index == other.index && date == other.date }
}
