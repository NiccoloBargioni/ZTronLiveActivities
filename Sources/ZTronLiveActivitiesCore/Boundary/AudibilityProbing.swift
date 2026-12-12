import Foundation

/// The Silent Mode and Focus probes (SPEC §5.5, §7.5).
public protocol AudibilityProbing: Sendable {
    /// Never throws; `.unknown` is a valid answer.
    func probe() async -> Audibility
    func focusAuthorization() async -> Authorization.Status
    func requestFocusAuthorization() async -> Authorization.Status
}
