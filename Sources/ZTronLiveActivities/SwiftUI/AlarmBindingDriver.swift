#if os(iOS)
import Foundation
import ZTronLiveActivitiesCore

/// The pure transitions of `.alarm(_:isActive:)` (SPEC §9.2, Appendix C-24), kept apart from SwiftUI so T-UI-1 and
/// T-UI-2 can drive them: the modifier asks the registry whether the id is scheduled, hands the answer and the
/// binding's value in, and performs the `Action` it gets back. The driver remembers the last binding value the modifier
/// itself wrote (`applied`), so the modifier's own writes never echo back as commands, and the alarm value it last
/// worked with, so a changed `Alarm` while active re-schedules (replace, §4.1).
package struct AlarmBindingDriver: Hashable, Sendable {
    /// What the modifier does next.
    package enum Action: Hashable, Sendable {
        case schedule
        case reschedule
        case cancel
        case none
    }

    /// Whether the binding has been synced to the registry since the view appeared.
    package private(set) var appeared = false
    /// The last `isActive` value the modifier wrote; a binding change equal to it is the modifier's own echo.
    package private(set) var applied: Bool?
    /// The alarm value the modifier last worked with.
    package private(set) var alarm: Alarm?
    /// A re-schedule is under way: the `.cancelled` it causes is the replacement's, not a cancellation.
    package private(set) var replacing = false

    package init() {}

    /// On appear the binding takes the registry's answer; returns the value to write.
    package mutating func appear(scheduled: Bool, alarm: Alarm) -> Bool {
        appeared = true
        applied = scheduled
        self.alarm = alarm
        replacing = false
        return scheduled
    }

    /// Disappearing never cancels (R-07, T-UI-2): no engine action; the next appearance syncs again.
    package mutating func disappear() -> Action {
        appeared = false
        return .none
    }

    /// The binding or the alarm value changed after appear; `scheduled` is the registry's answer now. A change equal to
    /// the modifier's own last write is ignored unless the alarm changed; otherwise `true` schedules when nothing is
    /// scheduled, re-schedules when the alarm changed, `false` cancels what is scheduled.
    package mutating func transition(wanted: Bool, alarm: Alarm, scheduled: Bool) -> Action {
        let alarmChanged = self.alarm != alarm
        self.alarm = alarm
        if wanted == applied, !alarmChanged { return .none }
        if wanted, !scheduled {
            applied = nil
            return .schedule
        }
        if wanted, scheduled, alarmChanged {
            applied = nil
            replacing = true
            return .reschedule
        }
        if !wanted, scheduled {
            applied = nil
            return .cancel
        }
        return .none
    }

    /// A schedule the modifier issued failed (the engine emitted `.failed`): the binding goes back to `false`.
    package mutating func failed() -> Bool {
        applied = false
        replacing = false
        return false
    }

    /// An event of the id arrived: `.scheduled` puts the binding to `true` (the registry holds it, whoever scheduled),
    /// `.cancelled` and `.completed` to `false`; the `.cancelled` of a re-schedule under way is the replacement's and
    /// changes nothing. Returns the value to write, if any.
    package mutating func observe(_ event: AlarmEvent) -> Bool? {
        switch event {
        case .scheduled:
            replacing = false
            applied = true
            return true
        case .cancelled:
            if replacing {
                replacing = false
                return nil
            }
            applied = false
            return false
        case .completed:
            replacing = false
            applied = false
            return false
        case .fired, .ringing, .stopped, .degraded, .liveActivity, .failed:
            return nil
        }
    }
}
#endif
