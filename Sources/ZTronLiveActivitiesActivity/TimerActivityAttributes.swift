#if os(iOS)
import ActivityKit
import Foundation
import ZTronLiveActivitiesCore

/// The attributes of the package's own Live Activity (SPEC §8.1); their encoded size stays under 4 KB (I-2, T-ACT-2).
@available(iOS 16.2, *)
public struct TimerActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public let phase: ActivityPhaseSnapshot

        public init(phase: ActivityPhaseSnapshot) { self.phase = phase }
    }

    public let alarmID: AlarmID
    public let title: String
    public let subtitle: String
    public let artworkName: String?
    public let ringing: Ringing
    /// `<scheme>://ztron-alarm/stop/<id>` when the host declares a scheme (§8.5).
    public let schemeStopURL: URL?

    public init(alarmID: AlarmID, title: String, subtitle: String, artworkName: String?, ringing: Ringing,
                schemeStopURL: URL?) {
        self.alarmID = alarmID
        self.title = title
        self.subtitle = subtitle
        self.artworkName = artworkName
        self.ringing = ringing
        self.schemeStopURL = schemeStopURL
    }
}
#endif
