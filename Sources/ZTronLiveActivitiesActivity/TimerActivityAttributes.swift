#if os(iOS)
import ActivityKit
import Foundation
import ZTronLiveActivitiesCore

/// The attributes of the package's own Live Activity (SPEC §8.1); their encoded size stays under 4 KB (I-2, T-ACT-2).
@available(iOS 16.2, *)
public struct TimerActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        public let phase: ActivityPhaseSnapshot

        package init(phase: ActivityPhaseSnapshot) { self.phase = phase }
    }

    public let alarmID: AlarmID
    public let title: String
    public let subtitle: String
    public let artworkName: String?
    public let ringing: Ringing
    /// `<scheme>://ztron-alarm/stop/<id>` when the host declares a scheme (§8.5).
    public let schemeStopURL: URL?

    package init(alarmID: AlarmID, title: String, subtitle: String, artworkName: String?, ringing: Ringing,
                schemeStopURL: URL?) {
        self.alarmID = alarmID
        self.title = title
        self.subtitle = subtitle
        self.artworkName = artworkName
        self.ringing = ringing
        self.schemeStopURL = schemeStopURL
    }
}

/// The 16.x Stop deep link, `<scheme>://ztron-alarm/stop/<id>` (SPEC §8.5): one definition for the presenter that
/// writes it into the attributes, the center that handles it, and the tests. The id travels percent-encoded, every
/// `/` included, so any `AlarmID` round-trips.
package enum StopLink {
    package static let host = "ztron-alarm"
    package static let action = "stop"

    /// `nil` without a scheme, or when the scheme does not form a URL.
    package static func url(scheme: String?, id: AlarmID) -> URL? {
        guard let scheme, !scheme.isEmpty else { return nil }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        guard let encoded = id.rawValue.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "\(scheme)://\(host)/\(action)/\(encoded)")
    }

    /// The id of a stop link of `scheme` (scheme and host compared case-insensitively); `nil` for any other URL.
    package static func alarmID(in url: URL, scheme: String?) -> AlarmID? {
        guard let scheme, !scheme.isEmpty,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.caseInsensitiveCompare(scheme) == .orderedSame,
              components.host?.caseInsensitiveCompare(host) == .orderedSame else { return nil }
        let parts = components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].isEmpty, parts[1] == action,
              let raw = String(parts[2]).removingPercentEncoding, !raw.isEmpty else { return nil }
        return AlarmID(raw)
    }
}
#endif
