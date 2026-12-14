import Foundation

/// A day of the week, numbered as `Calendar` numbers its `.weekday` component (Sunday = 1), SPEC §4.2.
public enum Weekday: Int, Hashable, Sendable, Codable, CaseIterable {
    /// Sunday, `Calendar` weekday 1.
    case sunday = 1
    /// Monday, weekday 2.
    case monday
    /// Tuesday, weekday 3.
    case tuesday
    /// Wednesday, weekday 4.
    case wednesday
    /// Thursday, weekday 5.
    case thursday
    /// Friday, weekday 6.
    case friday
    /// Saturday, weekday 7.
    case saturday

    /// The `Calendar.component(.weekday, from:)` value of this day.
    package var calendarWeekday: Int { rawValue }

    /// The day for a `Calendar` weekday number; `nil` outside 1…7.
    package init?(calendarWeekday: Int) { self.init(rawValue: calendarWeekday) }
}
