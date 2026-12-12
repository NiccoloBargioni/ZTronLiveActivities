import Foundation
@testable import ZTronLiveActivitiesCore

/// Fixed calendars and instants for the schedule tests: never the machine's zone (SPEC §13.1 rule 6).
enum Fixtures {
    static let rome = calendar("Europe/Rome")
    static let newYork = calendar("America/New_York")
    static let utc = calendar("UTC")

    static func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    /// The instant `y-mo-d h:mi:s` in `calendar`'s zone (UTC by default).
    static func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0, in calendar: Calendar = utc) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }

    /// Brute force for `.periodic` (§4.3): walks `k` from 1 with the same `from + k·every` arithmetic.
    static func bruteForcePeriodic(after now: Date, every: Span, from: Date, until: Bound, limit: Int) -> [Date] {
        let interval = max(every.seconds, 1)
        var dates: [Date] = []
        var k = 1
        while dates.count < limit, k <= 1_000_000 {
            if case .count(let count) = until, k > max(count, 1) { break }
            let fire = from.addingTimeInterval(Double(k) * interval)
            if case .date(let deadline) = until, fire > deadline { break }
            if fire > now { dates.append(fire) }
            k += 1
        }
        return dates
    }

    /// Brute force for `.clock` away from DST transitions: every whole minute after `now` is tested against the
    /// clamped hour, minute and weekday filter; a one-shot stops at the first match.
    static func bruteForceClock(after now: Date, hour: Int, minute: Int, days: Set<Weekday>, calendar: Calendar,
                                limit: Int) -> [Date] {
        let hour = min(max(hour, 0), 23), minute = min(max(minute, 0), 59)
        var dates: [Date] = []
        var cursor = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60 + 60)
        let end = now.addingTimeInterval(Double(limit) * 8 * 86_400)
        while dates.count < limit, cursor < end {
            let parts = calendar.dateComponents([.hour, .minute, .weekday], from: cursor)
            if parts.hour == hour, parts.minute == minute, days.isEmpty || days.contains(where: { $0.rawValue == parts.weekday }) {
                dates.append(cursor)
                if days.isEmpty { break }
            }
            cursor = cursor.addingTimeInterval(60)
        }
        return dates
    }
}
