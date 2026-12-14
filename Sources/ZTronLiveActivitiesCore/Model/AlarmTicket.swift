import Foundation

/// What `AlarmCenter.schedule` returns and `tickets` lists (SPEC §4.2): a snapshot, never a handle. Actions go through the center.
public struct AlarmTicket: Hashable, Sendable, Identifiable {
    /// The alarm's id, `alarm.id`.
    public let id: AlarmID
    /// The alarm as scheduled; a `.pcm` sound reads as `.prepared(asset)` (§4.6).
    public let alarm: Alarm
    /// The rung the alarm is on and what it guarantees, as of this snapshot (D-3).
    public let delivery: Delivery
    /// When the alarm was scheduled: the origin of a `.countdown` and of a `.periodic` without `from` (§4.3).
    public let scheduledAt: Date
    /// The date of the soonest occurrence that has not fired; `nil` once no occurrence is left to fire, e.g. while the
    /// last one rings (a completed alarm has no ticket).
    public let nextFireDate: Date?
    /// The materialised dates that have not fired yet, soonest first: up to 24 for a periodic alarm, one per weekday
    /// for a weekly alarm, else one, plus any due dates still inside their lateness window, whether or not they hold a
    /// system slot; on C and D `delivery.materializedOccurrences` counts those that do.
    public let occurrences: [Date]
    /// The id of the activity the engine holds for the alarm (`.requested(id:)`); `nil` when it holds none, as on
    /// rung A (D-9).
    public let liveActivityID: String?

    package init(id: AlarmID, alarm: Alarm, delivery: Delivery, scheduledAt: Date, nextFireDate: Date?,
                 occurrences: [Date], liveActivityID: String?) {
        self.id = id
        self.alarm = alarm
        self.delivery = delivery
        self.scheduledAt = scheduledAt
        self.nextFireDate = nextFireDate
        self.occurrences = occurrences
        self.liveActivityID = liveActivityID
    }
}
