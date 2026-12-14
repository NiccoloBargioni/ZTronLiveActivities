import Foundation

/// What the package reads once from the host's `Info.plist` (SPEC §4.2, Appendix D); tests build it directly.
public struct HostManifest: Hashable, Sendable {
    /// `NSSupportsLiveActivities`.
    public let supportsLiveActivities: Bool
    /// `NSAlarmKitUsageDescription` is present.
    public let hasAlarmKitUsageDescription: Bool
    /// `NSFocusStatusUsageDescription` is present.
    public let hasFocusUsageDescription: Bool
    /// `UIBackgroundModes` contains `audio`.
    public let hasAudioBackgroundMode: Bool
    /// `ZTronLiveActivitiesURLScheme`.
    public let urlScheme: String?
    /// `ZTronLiveActivitiesAppGroup`.
    public let appGroup: String?

    /// Stores each value as given; the app module reads them from `Bundle.main`, tests pass them directly.
    public init(supportsLiveActivities: Bool, hasAlarmKitUsageDescription: Bool, hasFocusUsageDescription: Bool,
                hasAudioBackgroundMode: Bool, urlScheme: String?, appGroup: String?) {
        self.supportsLiveActivities = supportsLiveActivities
        self.hasAlarmKitUsageDescription = hasAlarmKitUsageDescription
        self.hasFocusUsageDescription = hasFocusUsageDescription
        self.hasAudioBackgroundMode = hasAudioBackgroundMode
        self.urlScheme = urlScheme
        self.appGroup = appGroup
    }

    /// A manifest with nothing declared.
    package static let empty = HostManifest(supportsLiveActivities: false, hasAlarmKitUsageDescription: false,
                                           hasFocusUsageDescription: false, hasAudioBackgroundMode: false,
                                           urlScheme: nil, appGroup: nil)
}
