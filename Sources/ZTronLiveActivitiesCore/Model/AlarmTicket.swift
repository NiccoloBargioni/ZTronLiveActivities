import Foundation

/// What `AlarmCenter.schedule` returns and `tickets` lists (SPEC §4.2): a snapshot, never a handle. Actions go through the center.
public struct AlarmTicket: Hashable, Sendable, Identifiable {
    public let id: AlarmID
    public let alarm: Alarm
    public let delivery: Delivery
    public let scheduledAt: Date
    /// `nil` once completed.
    public let nextFireDate: Date?
    /// The future dates that hold a system slot (≤ the budget share, D-7).
    public let occurrences: [Date]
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
