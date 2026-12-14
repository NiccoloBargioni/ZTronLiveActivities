#if os(iOS)
import SwiftUI
import ZTronLiveActivitiesCore

/// The remaining time of a scheduled alarm, in the app (SPEC §9.1 … §9.3): `Text(timerInterval:)` on iOS 16+,
/// `Text(_:style: .timer)` on 15, monospaced digits; "Ringing" once the alarm fires, "Done" once nothing is left,
/// "--:--" while the id is not scheduled. It reads the ticket on appear and follows the id's events: `.fired`/`.ringing`
/// → Ringing, `.completed` → Done, `.scheduled`/`.cancelled`/`.stopped` → the dates are read again. No timer, no polling.
public struct AlarmCountdown: View {
    /// What the countdown shows (Appendix C-22).
    package enum Phase: Hashable, Sendable {
        case idle
        case counting(start: Date, fire: Date)
        case ringing
        case done
    }

    private let id: AlarmID
    private let fixed: Phase?
    private var showsHours = false
    private var usesTimerInterval = true
    @Environment(\.alarmCenter) private var center
    @State private var phase = Phase.idle

    /// The countdown of `id` in the environment's `alarmCenter` (default `.system`): "--:--" until the ticket is read
    /// and while the id has no ticket, "Done" once it completed. The view only reads; it never schedules, stops or
    /// cancels.
    public init(_ id: AlarmID) {
        self.id = id
        fixed = nil
    }

    /// A countdown pinned to `phase` that never follows the engine (T-UI-4 renders "Ringing" and "Done").
    package init(_ id: AlarmID, fixed phase: Phase) {
        self.id = id
        fixed = phase
        _phase = State(initialValue: phase)
    }

    /// Always shows hours; by default they appear only from one hour up. SwiftUI's countdown texts show hours only
    /// above sixty minutes (`showsHours` means "when more than 60 minutes", on 15 the `.timer` style has no option at
    /// all), so while less than an hour remains a leading "0:" is drawn beside the live text and dropped at the hour
    /// boundary through an explicit `TimelineView` schedule, never by polling (Appendix C-22).
    public func showingHours() -> AlarmCountdown {
        var copy = self
        copy.showsHours = true
        return copy
    }

    /// `false` forces the iOS 15 branch (`Text(_:style: .timer)`) on 16+ so T-AVL-1 renders both (§9.3).
    package func usingTimerInterval(_ on: Bool) -> AlarmCountdown {
        var copy = self
        copy.usesTimerInterval = on
        return copy
    }

    /// The phase's text with monospaced digits. Unless pinned to a phase, a `.task(id:)` reads the ticket, then follows
    /// the id's events on the global `events` stream until the view goes away or the id changes (Appendix C-22).
    public var body: some View {
        CountdownLabel(phase: fixed ?? phase, showsHours: showsHours, usesTimerInterval: usesTimerInterval)
            .monospacedDigit()
            .task(id: id) {
                if fixed == nil { await follow() }
            }
    }

    /// The ticket first, then the id's events from the global stream (which outlives the id's lives).
    @MainActor private func follow() async {
        let events = center.events
        phase = Self.phase(for: await center.ticket(id))
        for await (eventID, event) in events where eventID == id {
            switch event {
            case .fired, .ringing:
                phase = .ringing
            case .completed:
                phase = .done
            case .scheduled, .cancelled, .stopped:
                phase = Self.phase(for: await center.ticket(id))
            case .degraded, .liveActivity, .failed:
                break
            }
        }
    }

    /// The phase a ticket shows: none → `.idle`; a next fire → counting to it; no fire left → its last occurrence rings.
    package static func phase(for ticket: AlarmTicket?) -> Phase {
        guard let ticket else { return .idle }
        guard let fire = ticket.nextFireDate else { return .ringing }
        return .counting(start: ticket.scheduledAt, fire: fire)
    }
}

/// The text of a phase.
struct CountdownLabel: View {
    let phase: AlarmCountdown.Phase
    let showsHours: Bool
    let usesTimerInterval: Bool

    var body: some View {
        switch phase {
        case .idle:
            Text("--:--")
        case .ringing:
            Text("Ringing")
        case .done:
            Text("Done")
        case .counting(let start, let fire):
            let interval = min(start, fire) ... fire
            if showsHours {
                HoursCountdown(interval: interval, usesTimerInterval: usesTimerInterval)
            } else {
                RemainingText(interval: interval, usesTimerInterval: usesTimerInterval)
            }
        }
    }
}

/// The live remaining time: `Text(timerInterval:countsDown:)` on 16+, `Text(_:style: .timer)` on 15 or when forced (§9.3).
struct RemainingText: View {
    let interval: ClosedRange<Date>
    let usesTimerInterval: Bool

    var body: some View {
        if usesTimerInterval, #available(iOS 16.0, *) {
            Text(timerInterval: interval, countsDown: true)
        } else {
            Text(interval.upperBound, style: .timer)
        }
    }
}

/// `showingHours()`: a leading "0:" while less than an hour remains, dropped exactly at the hour boundary.
struct HoursCountdown: View {
    let interval: ClosedRange<Date>
    let usesTimerInterval: Bool

    var body: some View {
        let boundary = interval.upperBound.addingTimeInterval(-3_600)
        TimelineView(.explicit([boundary])) { context in
            HStack(spacing: 0) {
                if context.date >= boundary { Text("0:") }
                RemainingText(interval: interval, usesTimerInterval: usesTimerInterval)
            }
        }
    }
}
#endif
