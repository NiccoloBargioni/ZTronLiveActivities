import Foundation

/// `Library/Application Support/ZTronLiveActivities/registry.json`, versioned, atomic (SPEC §4.6). P3.
package struct Registry: Hashable, Sendable, Codable {
    /// The format's major version; a newer file is `AlarmError.registryIncompatible`.
    package static let version = 1

    package var version: Int = Registry.version
    package var alarms: [ScheduledAlarm] = []

    package init() {}
}
