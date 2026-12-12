import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// Seeded oracle tests: `Occurrences.next` against brute-force enumeration (SPEC §13.2 P1).
@Suite struct OccurrenceOracleTests {
    @Test func periodicMatchesBruteForce() {
        var rng = SplitMix64()
        for _ in 0 ..< 400 {
            let every = Span.seconds(Double.random(in: 0.5 ... 7_200, using: &rng))
            let interval = max(every.seconds, 1)
            let origin = Date(timeIntervalSince1970: Double(Int.random(in: 0 ... 4_000_000_000, using: &rng)))
            let scheduledAt = origin.addingTimeInterval(Double.random(in: -100 ... 100, using: &rng))
            let from: Date? = Bool.random(using: &rng) ? origin : nil
            let base = from ?? scheduledAt
            let now = base.addingTimeInterval(interval * Double.random(in: -5 ... 1_000, using: &rng))
            let until: Bound
            switch Int.random(in: 0 ..< 3, using: &rng) {
            case 0: until = .never
            case 1: until = .count(Int.random(in: -2 ... 1_200, using: &rng))
            default: until = .date(base.addingTimeInterval(interval * Double.random(in: -1 ... 1_100, using: &rng)))
            }
            let limit = Int.random(in: 0 ... 30, using: &rng)
            let schedule = Schedule.periodic(every: every, from: from, until: until)
            let dates = Occurrences.next(after: now, for: schedule, scheduledAt: scheduledAt, calendar: Fixtures.utc, limit: limit)
            let expected = Fixtures.bruteForcePeriodic(after: now, every: every, from: base, until: until, limit: limit)
            #expect(dates == expected, "every \(every.seconds) from \(base) now \(now) until \(until) limit \(limit)")
            #expect(dates.allSatisfy { $0 > now })
            #expect(zip(dates, dates.dropFirst()).allSatisfy { $0 < $1 })
        }
    }

    /// Windows that contain no DST transition in either zone: the brute force is minute-exact there.
    static let windows: [(Calendar, Date, Date)] = [
        (Fixtures.rome, Fixtures.date(2026, 4, 10, 0, 0), Fixtures.date(2026, 10, 10, 0, 0)),
        (Fixtures.newYork, Fixtures.date(2026, 4, 10, 0, 0), Fixtures.date(2026, 10, 20, 0, 0)),
        (Fixtures.rome, Fixtures.date(2026, 11, 15, 0, 0), Fixtures.date(2027, 2, 20, 0, 0)),
        (Fixtures.newYork, Fixtures.date(2026, 11, 15, 0, 0), Fixtures.date(2027, 2, 20, 0, 0)),
    ]

    @Test func clockMatchesBruteForceAwayFromTransitions() {
        var rng = SplitMix64()
        for _ in 0 ..< 48 {
            let (calendar, start, end) = Self.windows[Int.random(in: 0 ..< Self.windows.count, using: &rng)]
            let now = Date(timeIntervalSince1970: Double(Int.random(in: Int(start.timeIntervalSince1970) ... Int(end.timeIntervalSince1970), using: &rng)))
            let hour = Int.random(in: -1 ... 24, using: &rng)
            let minute = Int.random(in: -1 ... 60, using: &rng)
            var days: Set<Weekday> = []
            for _ in 0 ..< Int.random(in: 0 ... 3, using: &rng) { days.insert(Weekday.allCases[Int.random(in: 0 ..< 7, using: &rng)]) }
            let limit = Int.random(in: 1 ... 3, using: &rng)
            let schedule = Schedule.clock(hour: hour, minute: minute, repeatsOn: days)
            let dates = Occurrences.next(after: now, for: schedule, scheduledAt: now, calendar: calendar, limit: limit)
            let expected = Fixtures.bruteForceClock(after: now, hour: hour, minute: minute, days: days, calendar: calendar, limit: limit)
            #expect(dates == expected, "\(calendar.timeZone.identifier) \(hour):\(minute) days \(days) now \(now) limit \(limit)")
            #expect(dates.count == (days.isEmpty ? 1 : limit))
        }
    }

    @Test func clockWeeklyNeverFiresOnAnotherDay() {
        var rng = SplitMix64()
        for _ in 0 ..< 200 {
            let calendar = Bool.random(using: &rng) ? Fixtures.rome : Fixtures.newYork
            let now = Date(timeIntervalSince1970: Double(Int.random(in: 1_767_225_600 ... 1_798_761_600, using: &rng)))   // 2026
            let day = Weekday.allCases[Int.random(in: 0 ..< 7, using: &rng)]
            let schedule = Schedule.clock(hour: Int.random(in: 0 ... 23, using: &rng), minute: Int.random(in: 0 ... 59, using: &rng), repeatsOn: [day])
            let dates = Occurrences.next(after: now, for: schedule, scheduledAt: now, calendar: calendar, limit: 3)
            #expect(dates.count == 3)
            #expect(dates.allSatisfy { calendar.component(.weekday, from: $0) == day.calendarWeekday })
            #expect(zip(dates, dates.dropFirst()).allSatisfy { $1.timeIntervalSince($0) >= 6 * 86_400 })
        }
    }
}
