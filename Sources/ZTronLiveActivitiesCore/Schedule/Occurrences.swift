import Foundation

/// Pure occurrence maths (SPEC §4.3, R-23): the same inputs always give the same dates.
///
/// Time comes in as arguments. Nothing here reads the clock, sleeps or schedules; all arithmetic is on `Date` and
/// `TimeInterval` except `.clock`, which is calendar-based.
package enum Occurrences {
    /// Periodic maths treats a schedule whose origin lies more than this many intervals before `now` as finished
    /// (about 31 million years at one second): its occurrence index is no longer meaningfully representable.
    static let farthestStep: Double = 1e15

    /// The first `limit` occurrences of `schedule` strictly after `now`.
    ///
    /// - `.countdown(s)` → `[scheduledAt + s]` if after `now`, else `[]`.
    /// - `.fixed(d)` → `[d]` if after `now`, else `[]`.
    /// - `.clock(h, m, days)` → `calendar.nextDate` with `.nextTimePreservingSmallerComponents` and `.first`,
    ///   iterated; only dates whose weekday is in `days` count when `days` is non-empty; an empty set gives one date.
    ///   Hour and minute are clamped to 0…23 and 0…59. DST: a non-existent local time (spring forward) resolves to the
    ///   next existing time with the same minute (02:30 → 03:30); a repeated time (fall back) fires at its first
    ///   occurrence (Appendix C-4).
    /// - `.periodic(e, from, until)` → `f + k·e` for `k ≥ 1` with `f = from ?? scheduledAt`; dates at or before `now`
    ///   are skipped but still count against `.count`; `.date(d)` stops at the last date ≤ `d`; `e` below one second
    ///   is one second; `.count` below 1 behaves as 1.
    ///
    /// `limit ≤ 0` gives `[]`.
    package static func next(after now: Date, for schedule: Schedule, scheduledAt: Date, calendar: Calendar,
                            limit: Int) -> [Date] {
        guard limit > 0 else { return [] }
        switch schedule {
        case .countdown(let span):
            let fire = scheduledAt.addingTimeInterval(span.seconds)
            return fire > now ? [fire] : []
        case .fixed(let date):
            return date > now ? [date] : []
        case .clock(let hour, let minute, let days):
            return clock(after: now, hour: hour, minute: minute, days: days, calendar: calendar, limit: limit)
        case .periodic(let every, let from, let until):
            return periodic(after: now, every: every, from: from ?? scheduledAt, until: until, limit: limit)
        }
    }

    /// `.clock` maths: `calendar.nextDate` iterated, filtered by weekday when `days` is non-empty.
    static func clock(after now: Date, hour: Int, minute: Int, days: Set<Weekday>, calendar: Calendar,
                      limit: Int) -> [Date] {
        let components = DateComponents(hour: min(max(hour, 0), 23), minute: min(max(minute, 0), 59), second: 0)
        var dates: [Date] = []
        var cursor = now
        // `nextDate` is strictly after `cursor`, so the cursor advances every turn; it returns nil only for instants
        // the calendar cannot work with (far beyond `Date.distantFuture`, non-finite), which ends the walk.
        while dates.count < limit,
              let next = calendar.nextDate(after: cursor, matching: components,
                                           matchingPolicy: .nextTimePreservingSmallerComponents,
                                           repeatedTimePolicy: .first, direction: .forward) {
            if days.isEmpty { return [next] }
            let weekday = calendar.component(.weekday, from: next)
            if days.contains(where: { $0.calendarWeekday == weekday }) { dates.append(next) }
            cursor = next
        }
        return dates
    }

    /// `.periodic` maths on `TimeInterval` arithmetic: `from + k·every`, `k ≥ 1`.
    static func periodic(after now: Date, every: Span, from: Date, until: Bound, limit: Int) -> [Date] {
        let interval = max(every.seconds, 1)
        var lastIndex = Int.max
        var deadline: Date?
        switch until {
        case .never: break
        case .count(let count): lastIndex = max(count, 1)
        case .date(let date): deadline = date
        }
        // Start two steps before the closed-form first index so floating-point rounding can never skip an
        // occurrence; the loop below walks past the dates at or before `now`.
        let steps = (now.timeIntervalSince(from) / interval).rounded(.down)
        guard steps.isFinite, steps < farthestStep else { return [] }
        var index = max(Int(max(steps, 0)) - 2, 1)
        var dates: [Date] = []
        while dates.count < limit, index <= lastIndex {
            let fire = from.addingTimeInterval(Double(index) * interval)
            guard fire.timeIntervalSinceReferenceDate.isFinite else { break }
            if let deadline, fire > deadline { break }
            if fire > now { dates.append(fire) }
            index += 1
        }
        return dates
    }
}
