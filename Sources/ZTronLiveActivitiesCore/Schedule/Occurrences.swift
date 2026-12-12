import Foundation

/// Pure occurrence maths (SPEC §4.3, R-23): the same inputs always give the same dates.
public enum Occurrences {
    /// The first `limit` occurrences of `schedule` strictly after `now`.
    ///
    /// `.countdown` and `.fixed` give at most one date; `.clock` walks `calendar.nextDate` (DST rules in §4.3);
    /// `.periodic` gives `from + k·every` for `k ≥ 1`, skipping dates at or before `now` (they still count against
    /// `.count`) and stopping at the bound.
    public static func next(after now: Date, for schedule: Schedule, scheduledAt: Date, calendar: Calendar,
                            limit: Int) -> [Date] {
        // P1 implements §4.3; the P0 shell gives the trivial kinds only.
        guard limit > 0 else { return [] }
        switch schedule {
        case .countdown(let span):
            let fire = scheduledAt.addingTimeInterval(span.seconds)
            return fire > now ? [fire] : []
        case .fixed(let date):
            return date > now ? [date] : []
        case .clock, .periodic:
            return []
        }
    }
}
