#if os(iOS)
import AudioToolbox
import Foundation
import ZTronLiveActivitiesCore

/// The Silent Mode probe (SPEC §7.5): the completion time of a 0.5 s silent system sound. `.unknown` on the
/// simulator, while the ringer plays, or between the thresholds. P7 implements the measurement.
package struct SilentModeProbe: Sendable {
    /// Completion at or below this means Silent Mode is on.
    package static let onThreshold: Span = .seconds(0.1)
    /// Completion at or above this means Silent Mode is off.
    package static let offThreshold: Span = .seconds(0.35)

    package init() {}

    package func probe() async -> Audibility.SilentMode { .unknown }
}
#endif
