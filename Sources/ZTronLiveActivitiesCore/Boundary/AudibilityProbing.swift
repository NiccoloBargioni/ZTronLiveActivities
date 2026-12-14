import Foundation

/// The Silent Mode and Focus probes (SPEC §5.5, §7.5).
public protocol AudibilityProbing: Sendable {
    /// Never throws; `.unknown` is a valid answer.
    func probe() async -> Audibility
    /// The Focus status permission (F-13), read without prompting; it fills `Authorization.focusStatus` (§6.3).
    func focusAuthorization() async -> Authorization.Status
    /// May prompt for the Focus status permission and returns the result; the engine calls it only from
    /// `AlarmCenter.requestAuthorization()` when the host declares `NSFocusStatusUsageDescription` (§6.3 step 3).
    func requestFocusAuthorization() async -> Authorization.Status
}
