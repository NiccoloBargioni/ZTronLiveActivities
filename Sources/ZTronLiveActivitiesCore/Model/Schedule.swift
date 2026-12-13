import Foundation

/// Where a periodic alarm stops (SPEC §4.2). `.count` below 1 behaves as `.count(1)`.
public enum Bound: Hashable, Sendable, Codable {
    /// The alarm repeats until it is cancelled.
    case never
    /// The alarm stops after this many occurrences, counted from the first one after `from`.
    case count(Int)
    /// The alarm stops after the last occurrence at or before this date.
    case date(Date)
}

/// When an alarm fires (SPEC §4.2, §4.3).
public enum Schedule: Hashable, Sendable, Codable {
    /// Fires once, `span` after scheduling (a zero span fires immediately).
    case countdown(Span)
    /// Fires once at the date; a date in the past is `AlarmError.pastDate`.
    case fixed(Date)
    /// Fires at the next matching wall-clock time; an empty `repeatsOn` means once, otherwise weekly on those days.
    case clock(hour: Int, minute: Int, repeatsOn: Set<Weekday>)
    /// Fires at `from + k·every` for `k ≥ 1`; `from == nil` means the scheduling time; `every` below one second is one second.
    case periodic(every: Span, from: Date?, until: Bound)

    /// True for `.periodic`.
    package var isPeriodic: Bool {
        if case .periodic = self { return true }
        return false
    }
}
