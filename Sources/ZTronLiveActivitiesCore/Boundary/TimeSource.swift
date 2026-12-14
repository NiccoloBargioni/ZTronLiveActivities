import Foundation

/// The wall clock (SPEC §5.6): the only place the package sleeps.
public protocol TimeSource: Sendable {
    /// The current wall-clock date; the engine reads the time nowhere else, so tests inject it (R-23).
    var now: Date { get }
    /// Returns once `now` reaches `date`, at once if it already has; `.distantFuture` (nothing due) waits for
    /// cancellation (§6.1).
    /// Throws `CancellationError` only.
    func sleep(until date: Date) async throws
}
