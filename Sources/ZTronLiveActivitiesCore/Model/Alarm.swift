import Foundation

/// How long an alarm's sound plays (SPEC §1 "Grades", §4.2).
public enum Ringing: Hashable, Sendable, Codable {
    /// Chime-grade: the sound plays once.
    case once
    /// Alarm-grade: the sound loops until stopped, or until `timeout` (clamped to 10 s … 10 min) passes.
    case untilStopped(timeout: Span)

    /// True for `.untilStopped`.
    package var isUntilStopped: Bool {
        if case .untilStopped = self { return true }
        return false
    }
}

/// The chained value that describes an alarm (SPEC §4.2). Every verb returns a copy; inapplicable verbs return `self` (I-3).
///
/// ```swift
/// Alarm.countdown("pasta", .minutes(10)).sound(.bundled("ding.mp3")).ringsUntilStopped().liveActivity()
/// ```
public struct Alarm: Hashable, Sendable, Identifiable {
    /// Titles and subtitles keep at most this many characters (I-2).
    package static let titleLimit = 120
    /// Artwork names keep at most this many characters (I-2).
    package static let artworkNameLimit = 64
    /// The clamp applied to `ringsUntilStopped(timeout:)`.
    package static let timeoutRange: ClosedRange<Span> = .seconds(10) ... .minutes(10)

    /// The alarm's identity: the registry key and the root of every system identifier the package creates (§4.1).
    public let id: AlarmID
    /// When the alarm fires: set by the constructor, reshaped by `weekly`, `starting`, `ending` and `occurrences`.
    public private(set) var schedule: Schedule
    /// The title the alarm's notifications, system alarm and Live Activity show.
    /// Default `""`; at most 120 characters.
    public private(set) var title: String = ""
    /// The secondary text: the notification body and the Live Activity's subtitle.
    /// Default `""`; at most 120 characters.
    public private(set) var subtitle: String = ""
    /// The sound each fire plays (§4.4).
    /// Default `.system`.
    public private(set) var sound: AlarmSound = .system
    /// How long the sound plays at each fire: chime-grade or alarm-grade (§1 "Grades").
    /// Default `.once`.
    public private(set) var ringing: Ringing = .once
    /// Whether the engine requests a Live Activity (D-9); on rung A it requests none: the system owns the activity.
    /// Default `false`.
    public private(set) var wantsLiveActivity: Bool = false
    /// Default `nil`; a name stored with `AlarmCenter.storeArtwork(_:named:)`.
    public private(set) var artworkName: String? = nil

    init(id: AlarmID, schedule: Schedule) {
        self.id = id
        self.schedule = schedule
    }

    // MARK: Constructors — the mode is the verb

    /// A countdown that fires once, `span` after it is scheduled.
    public static func countdown(_ id: AlarmID = .unique(), _ span: Span) -> Alarm {
        Alarm(id: id, schedule: .countdown(span))
    }

    /// An alarm that fires once at `date`.
    public static func at(_ id: AlarmID = .unique(), _ date: Date) -> Alarm {
        Alarm(id: id, schedule: .fixed(date))
    }

    /// An alarm at the next `hour:minute` wall-clock time; add `weekly(_:)` to repeat.
    public static func at(_ id: AlarmID = .unique(), hour: Int, minute: Int) -> Alarm {
        Alarm(id: id, schedule: .clock(hour: hour, minute: minute, repeatsOn: []))
    }

    /// A periodic alarm every `interval`, starting now, until cancelled.
    public static func every(_ id: AlarmID = .unique(), _ interval: Span) -> Alarm {
        Alarm(id: id, schedule: .periodic(every: max(interval, .seconds(1)), from: nil, until: .never))
    }

    // Swift binds a lone unlabeled argument to the first parameter, so the defaulted id of the two-argument forms above
    // cannot be omitted at the call site; these forwarders give `Alarm.countdown(.minutes(10))` its fresh id (Appendix C-5).

    /// A countdown with a fresh `AlarmID`.
    public static func countdown(_ span: Span) -> Alarm { countdown(.unique(), span) }

    /// A one-shot alarm at `date` with a fresh `AlarmID`.
    public static func at(_ date: Date) -> Alarm { at(.unique(), date) }

    /// A periodic alarm with a fresh `AlarmID`.
    public static func every(_ interval: Span) -> Alarm { every(.unique(), interval) }

    // MARK: Chain

    /// Sets the title, keeping its first 120 characters (I-2).
    public func titled(_ title: String) -> Alarm { with { $0.title = Self.clip(title, to: Self.titleLimit) } }

    /// Sets the subtitle, keeping its first 120 characters (I-2).
    public func subtitled(_ subtitle: String) -> Alarm { with { $0.subtitle = Self.clip(subtitle, to: Self.titleLimit) } }

    /// Sets the sound each fire plays. `AlarmCenter.schedule` prepares it (§4.4) and throws `.soundUnreadable` for a
    /// source it cannot read.
    public func sound(_ sound: AlarmSound) -> Alarm { with { $0.sound = sound } }

    /// Alarm-grade ringing (SPEC §1): loops until stopped or until `timeout`, clamped to 10 s … 10 min.
    public func ringsUntilStopped(timeout: Span = .minutes(2)) -> Alarm {
        with { $0.ringing = .untilStopped(timeout: min(max(timeout, Self.timeoutRange.lowerBound), Self.timeoutRange.upperBound)) }
    }

    /// Chime-grade ringing (the default).
    public func ringsOnce() -> Alarm { with { $0.ringing = .once } }

    /// Weekly repetition of a `.clock` alarm; a no-op on other schedules and with no days (I-3).
    public func weekly(_ days: Weekday...) -> Alarm {
        guard case .clock(let hour, let minute, _) = schedule, !days.isEmpty else { return self }
        return with { $0.schedule = .clock(hour: hour, minute: minute, repeatsOn: Set(days)) }
    }

    /// `.periodic`: the first occurrence is one interval after `date`. `.countdown`: becomes `.fixed(date + span)`. Others: no-op.
    public func starting(at date: Date) -> Alarm {
        switch schedule {
        case .periodic(let every, _, let until):
            return with { $0.schedule = .periodic(every: every, from: date, until: until) }
        case .countdown(let span):
            return with { $0.schedule = .fixed(date.addingTimeInterval(span.seconds)) }
        case .fixed, .clock:
            return self
        }
    }

    /// `.periodic`: stops after the last occurrence at or before `date`. Others: no-op.
    public func ending(at date: Date) -> Alarm {
        guard case .periodic(let every, let from, _) = schedule else { return self }
        return with { $0.schedule = .periodic(every: every, from: from, until: .date(date)) }
    }

    /// `.periodic`: stops after `count` occurrences (below 1 behaves as 1). Others: no-op.
    public func occurrences(_ count: Int) -> Alarm {
        guard case .periodic(let every, let from, _) = schedule else { return self }
        return with { $0.schedule = .periodic(every: every, from: from, until: .count(max(1, count))) }
    }

    /// Requests a Live Activity for this alarm (SPEC §8).
    public func liveActivity() -> Alarm { with { $0.wantsLiveActivity = true } }

    /// Withdraws the Live Activity request (no effect on rung A, SPEC D-9).
    public func noLiveActivity() -> Alarm { with { $0.wantsLiveActivity = false } }

    /// The artwork the Live Activity shows, by the name given to `AlarmCenter.storeArtwork(_:named:)`.
    public func artwork(_ name: String?) -> Alarm { with { $0.artworkName = name.map { Self.clip($0, to: Self.artworkNameLimit) } } }

    // MARK: Helpers

    private func with(_ change: (inout Alarm) -> Void) -> Alarm {
        var copy = self
        change(&copy)
        return copy
    }

    static func clip(_ text: String, to limit: Int) -> String {
        text.count <= limit ? text : String(text.prefix(limit))
    }
}
