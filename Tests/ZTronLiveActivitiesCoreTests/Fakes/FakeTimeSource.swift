import Foundation
@testable import ZTronLiveActivitiesCore

/// A clock the test moves by hand (SPEC §12.1): `sleep(until:)` parks until `advance` reaches the date, or returns at
/// once for a date already reached; cancellation throws `CancellationError`. No real sleeping anywhere.
final class FakeTimeSource: TimeSource, @unchecked Sendable {
    private struct Sleeper {
        let date: Date
        let continuation: CheckedContinuation<Void, Error>
    }

    /// A test waiting in `armed(within:)`, with the sleeps that may still end without parking before it gives up.
    private struct Waiter {
        let continuation: CheckedContinuation<Date?, Never>
        var budget: Int
    }

    private struct State {
        var current: Date
        var sleepers: [UUID: Sleeper] = [:]
        var waiters: [Waiter] = []
        var sleeps: [Date] = []

        /// One sleep ended without parking: every waiter's budget shrinks; the waiters whose budget ran out leave.
        mutating func spend() -> [CheckedContinuation<Date?, Never>] {
            var exhausted: [CheckedContinuation<Date?, Never>] = []
            waiters = waiters.compactMap { waiter in
                var waiter = waiter
                waiter.budget -= 1
                if waiter.budget > 0 { return waiter }
                exhausted.append(waiter.continuation)
                return nil
            }
            return exhausted
        }
    }

    private let state: Locked<State>

    init(now: Date) { state = Locked(State(current: now)) }

    var now: Date { state.read(\.current) }

    /// Every date a sleep was requested for, in order.
    var sleepHistory: [Date] { state.read(\.sleeps) }

    /// The dates of the sleeps parked right now.
    var parked: [Date] { state.read { $0.sleepers.values.map(\.date).sorted() } }

    func sleep(until date: Date) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let answers: [(waiter: CheckedContinuation<Date?, Never>, date: Date?)] = state.modify { state in
                    state.sleeps.append(date)
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return state.spend().map { ($0, nil) }
                    }
                    if date <= state.current {
                        continuation.resume()
                        return state.spend().map { ($0, nil) }
                    }
                    state.sleepers[id] = Sleeper(date: date, continuation: continuation)
                    let waiters = state.waiters
                    state.waiters = []
                    return waiters.map { ($0.continuation, date) }
                }
                for answer in answers { answer.waiter.resume(returning: answer.date) }
            }
        } onCancel: {
            let sleeper = state.modify { $0.sleepers.removeValue(forKey: id) }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves the clock forward (never back) and resumes every sleep due by then.
    func advance(to date: Date) {
        let due: [Sleeper] = state.modify { state in
            state.current = max(state.current, date)
            let due = state.sleepers.filter { $0.value.date <= state.current }
            for key in due.keys { state.sleepers[key] = nil }
            return due.values.sorted { $0.date < $1.date }
        }
        for sleeper in due { sleeper.continuation.resume() }
    }

    func advance(by seconds: TimeInterval) { advance(to: now.addingTimeInterval(seconds)) }

    /// Waits until a sleep is parked and returns its date: the instant the scheduler armed for. `nil` once `limit`
    /// sleeps ended meanwhile without parking (their date was already reached, or they were cancelled first): a fire
    /// loop that never goes back to sleep fails the test instead of hanging it. The bound counts the scheduler's own
    /// sleeps, not the test's turns, so a slow runner changes nothing.
    func armed(within limit: Int = 100) async -> Date? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Date?, Never>) in
            let parked: Date? = state.modify { state in
                if let soonest = state.sleepers.values.map(\.date).min() { return soonest }
                state.waiters.append(Waiter(continuation: continuation, budget: limit))
                return nil
            }
            if let parked { continuation.resume(returning: parked) }
        }
    }
}
