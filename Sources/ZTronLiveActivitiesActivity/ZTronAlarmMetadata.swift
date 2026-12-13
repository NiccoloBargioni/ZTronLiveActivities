#if os(iOS)
import AlarmKit
import Foundation
import ZTronLiveActivitiesCore

/// The metadata the AlarmKit rung attaches to its alarms (SPEC §8.1, §7.2).
@available(iOS 26.0, *)
public struct ZTronAlarmMetadata: AlarmMetadata {
    public let alarmID: AlarmID
    public let title: String
    public let subtitle: String
    public let artworkName: String?

    package init(alarmID: AlarmID, title: String, subtitle: String, artworkName: String?) {
        self.alarmID = alarmID
        self.title = title
        self.subtitle = subtitle
        self.artworkName = artworkName
    }
}
#endif
