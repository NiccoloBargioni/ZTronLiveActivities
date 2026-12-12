import Foundation

/// The wall clock (SPEC §5.6): the only place the package sleeps.
public protocol TimeSource: Sendable {
    var now: Date { get }
    /// Throws `CancellationError` only.
    func sleep(until date: Date) async throws
}
