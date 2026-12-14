#if os(iOS)
import AlarmKit
import Foundation
import ZTronLiveActivitiesCore

/// The metadata the AlarmKit rung attaches to its alarms (SPEC §8.1, §7.2).
@available(iOS 26.0, *)
public struct ZTronAlarmMetadata: AlarmMetadata {
    /// The package's id for the alarm, which AlarmKit itself knows only as `AlarmID.alarmKitUUID` (§4.1).
    public let alarmID: AlarmID
    /// The alarm's title, ≤ 120 characters (I-2).
    public let title: String
    /// The alarm's subtitle, ≤ 120 characters (I-2).
    public let subtitle: String
    /// The alarm's artwork name, ≤ 64 characters (I-2); `nil` without artwork.
    public let artworkName: String?

    package init(alarmID: AlarmID, title: String, subtitle: String, artworkName: String?) {
        self.alarmID = alarmID
        self.title = title
        self.subtitle = subtitle
        self.artworkName = artworkName
    }
}
#endif
