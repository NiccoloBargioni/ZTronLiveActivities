import Foundation

/// Every failure the package reports (SPEC §4.2). Bad input never traps; it is one of these or a documented no-op.
public enum AlarmError: Error, Hashable, Sendable {
    /// A `.fixed` date, or a periodic `from`/`until`, that leaves no occurrence in the future.
    case pastDate(Date)
    /// The sound source could not be decoded; the text describes the source.
    case soundUnreadable(String)
    /// Not even one notification slot is free (D-7).
    case budgetExhausted(remaining: Int)
    /// AlarmKit reported `maximumLimitReached` and the fallback rungs also failed (D-5). The v1 engine never throws it:
    /// `schedule` hands the alarm to the next rung with `.degraded`, down to E, which cannot fail; a full notification
    /// budget throws `.budgetExhausted` instead (Appendix C-30).
    case alarmLimitReached
    /// `schedule` was called before `activate()`.
    case notActivated
    /// The registry on disk has a newer major version; the engine runs with an empty registry.
    case registryIncompatible(version: Int)
    /// Any other system failure, message preserved.
    case backend(String)
}
