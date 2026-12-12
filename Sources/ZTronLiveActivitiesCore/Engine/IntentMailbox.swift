import Foundation

/// The in-process seam between `StopAlarmIntent` and the engine (SPEC §6.1, §8.5), over Foundation's
/// `NotificationCenter.default`: the intent posts `stopRequest`, the engine stops the alarm and posts `stopHandled`.
package enum IntentMailbox {
    /// Posted by the intent; `userInfo[idKey]` is the alarm id's raw value.
    package static let stopRequest = Notification.Name("ztron.liveactivities.stopRequest")
    /// Posted by the engine once the stop ran; same `userInfo`.
    package static let stopHandled = Notification.Name("ztron.liveactivities.stopHandled")
    /// The `userInfo` key carrying `AlarmID.rawValue`.
    package static let idKey = "ztron.id"
    /// How long the intent waits for `stopHandled` before returning anyway (§8.5).
    package static let timeout: Span = .seconds(2)
}
