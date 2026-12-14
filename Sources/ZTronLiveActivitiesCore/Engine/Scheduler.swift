import Foundation

/// The in-process fire loop's pure maths (SPEC §6.1): what is due, when to wake next, whether a fire is on time, when a
/// ring ends. The loop itself lives in `Engine+Firing.swift`; it sleeps only on `TimeSource`.
package enum Scheduler {
    /// A chime that fires later than this after its date was already rung by the system (§6.1).
    package static let chimeLateness: Span = .seconds(30)
    /// A ring ends this long before the next occurrence (`StopSource.nextOccurrence`).
    package static let nextOccurrenceMargin: Span = .seconds(1)

    /// The ring in progress.
    package struct Ring: Hashable, Sendable {
        package let id: AlarmID
        package let occurrence: Int
        package let fireDate: Date
        /// When the ring ends on its own.
        package let deadline: Date
        /// What the deadline means: `.timeout` for an alarm-grade ring, `.nextOccurrence` when the next occurrence cut
        /// it short, `nil` for a chime that simply finishes.
        package let source: StopSource?

        package init(id: AlarmID, occurrence: Int, fireDate: Date, deadline: Date, source: StopSource?) {
            self.id = id
            self.occurrence = occurrence
            self.fireDate = fireDate
            self.deadline = deadline
            self.source = source
        }
    }

    /// How late an in-process fire may be and still ring: the ringing timeout, or 30 s for a chime.
    package static func latenessLimit(for ringing: Ringing) -> Span {
        switch ringing {
        case .once: return chimeLateness
        case .untilStopped(let timeout): return timeout
        }
    }

    /// `now − fire ≤ latenessLimit`: the engine rings; otherwise the system already rang and only `.fired` is emitted.
    package static func isOnTime(fire: Date, now: Date, ringing: Ringing) -> Bool {
        now.timeIntervalSince(fire) <= latenessLimit(for: ringing).seconds
    }

    /// The ring of `alarm`'s occurrence: it ends at the timeout (alarm-grade) or after the sound (chime), or one second
    /// before `next` when that comes first, never before the fire date itself.
    package static func ring(for alarm: ScheduledAlarm, occurrence: Occurrence, next: Date?) -> Ring {
        let natural: Date
        var source: StopSource?
        switch alarm.ringing {
        case .once:
            natural = occurrence.date.addingTimeInterval(alarm.asset.duration.seconds)
        case .untilStopped(let timeout):
            natural = occurrence.date.addingTimeInterval(timeout.seconds)
            source = .timeout
        }
        var deadline = natural
        if let next, next.addingTimeInterval(-nextOccurrenceMargin.seconds) < natural {
            deadline = max(next.addingTimeInterval(-nextOccurrenceMargin.seconds), occurrence.date)
            source = .nextOccurrence
        }
        return Ring(id: alarm.id, occurrence: occurrence.index, fireDate: occurrence.date, deadline: deadline, source: source)
    }

    /// The occurrences fired since the fire loop read its current due list (I-6), each named by its alarm's id and
    /// generation (`scheduledAt`: a replacement or a re-schedule under the same id is another generation), its number
    /// and its date. Every path that fires an occurrence records it, so the loop can tell that an entry of a due list
    /// it read before it suspended was fired meanwhile, even after a refresh dropped it from the registry. The log is
    /// the list's own: the loop starts a new one right before it reads each list (`Engine.handleWake`). Every entry was
    /// unfired when the list was read and the registry never makes a fired occurrence unfired again, so a fire before
    /// that cannot concern an entry, and nothing is dropped while the list is worked through, however long the process
    /// was suspended meanwhile (no wall-clock pruning); between two wakes it holds what other paths fired.
    package struct FiredLog: Sendable {
        private struct Key: Hashable, Sendable {
            let id: AlarmID
            let generation: Date
            let index: Int
            let date: Date

            init(_ occurrence: Occurrence, of alarm: ScheduledAlarm) {
                id = alarm.id
                generation = alarm.scheduledAt
                index = occurrence.index
                date = occurrence.date
            }
        }

        private var recorded: Set<Key> = []

        package init() {}

        /// Whether `occurrence` of this generation of `alarm` was recorded.
        package func contains(_ occurrence: Occurrence, of alarm: ScheduledAlarm) -> Bool {
            recorded.contains(Key(occurrence, of: alarm))
        }

        /// Records that `occurrence` of `alarm` fired.
        package mutating func record(_ occurrence: Occurrence, of alarm: ScheduledAlarm) {
            recorded.insert(Key(occurrence, of: alarm))
        }
    }

    /// Whether the loop still fires `occurrence`, an entry of a due list read (with `snapshot`, its alarm as it was
    /// then) before the loop suspended, given `alarm`, the registry's alarm of that id now, and the list's fired log.
    /// The entry must belong to the alarm's current generation (a replacement or a re-schedule under the same id
    /// meanwhile is another alarm, R-24), no path may have fired it meanwhile (`log`: a stop, the clock's alert, a
    /// discovery or a refresh of a clock alarm, even if a refresh dropped it since), and, when the registry still holds
    /// it, it must be unfired. An occurrence a refresh dropped unfired (late beyond its window) still fires once (I-6),
    /// late: the fire judges lateness at the current time (`Engine.fire`), so it gets `.fired` only (§6.1).
    package static func stillDue(_ occurrence: Occurrence, of snapshot: ScheduledAlarm, in alarm: ScheduledAlarm,
                                 log: FiredLog) -> Bool {
        guard alarm.scheduledAt == snapshot.scheduledAt, !log.contains(occurrence, of: alarm) else { return false }
        return alarm.occurrences.first { $0.isSame(as: occurrence) }?.fired != true
    }

    /// The unfired occurrences at or before `now`, soonest first (ties by alarm id), each with its alarm.
    package static func due(_ alarms: [ScheduledAlarm], at now: Date) -> [(alarm: ScheduledAlarm, occurrence: Occurrence)] {
        alarms.flatMap { alarm in
            alarm.unfiredOccurrences(through: now).map { (alarm: alarm, occurrence: $0) }
        }.sorted { ($0.occurrence.date, $0.alarm.id.rawValue) < ($1.occurrence.date, $1.alarm.id.rawValue) }
    }

    /// The next instant the loop must wake: the soonest unfired occurrence or the ring deadline; `nil` with nothing to do.
    package static func nextWake(_ alarms: [ScheduledAlarm], ring: Ring?) -> Date? {
        let fires = alarms.flatMap { $0.occurrences.filter { !$0.fired }.map(\.date) }
        return (fires + (ring.map { [$0.deadline] } ?? [])).min()
    }
}
