#if os(iOS)
import AppIntents
import Foundation
import ZTronLiveActivitiesCore

/// The Stop button of the Live Activity and the AlarmKit `stopIntent` (SPEC §8.5). Runs in the app process (F-7) and
/// reaches the engine through `IntentMailbox`, because this module cannot depend on the app module (§3.1).
@available(iOS 17.0, *)
public struct StopAlarmIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Stop Alarm"
    public static let isDiscoverable = false

    @Parameter(title: "Alarm")
    public var alarmID: String

    public init() {}

    public init(alarmID: AlarmID) {
        self.alarmID = alarmID.rawValue
    }

    /// Posts the stop request and returns; P5 adds the wait for `stopHandled` with the §8.5 timeout.
    public func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: IntentMailbox.stopRequest, object: nil,
                                        userInfo: [IntentMailbox.idKey: alarmID])
        return .result()
    }
}
#endif
