import Foundation

/// A day of the week, numbered as `Calendar` numbers its `.weekday` component (Sunday = 1), SPEC §4.2.
public enum Weekday: Int, Hashable, Sendable, Codable, CaseIterable {
    case sunday = 1, monday, tuesday, wednesday, thursday, friday, saturday

    /// The `Calendar.component(.weekday, from:)` value of this day.
    public var calendarWeekday: Int { rawValue }

    /// The day for a `Calendar` weekday number; `nil` outside 1…7.
    public init?(calendarWeekday: Int) { self.init(rawValue: calendarWeekday) }
}
