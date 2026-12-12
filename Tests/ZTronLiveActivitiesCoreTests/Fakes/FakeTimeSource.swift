import Foundation
@testable import ZTronLiveActivitiesCore

/// A clock the test moves by hand (SPEC §12.1): `sleep(until:)` parks until `advance` reaches the date, or returns at
/// once for a date already reached; cancellation throws `CancellationError`. No real sleeping anywhere.
final class FakeTimeSource: TimeSource, @unchecked Sendable {
    private struct Sleeper {
        let date: Date
        let continuation: CheckedContinuation<Void, Error>
    }

    private struct State {
        var current: Date
        var sleepers: [UUID: Sleeper] = [:]
        var waiters: [CheckedContinuation<Date, Never>] = []
        var sleeps: [Date] = []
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
                let waiters: [CheckedContinuation<Date, Never>] = state.modify { state in
                    state.sleeps.append(date)
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return []
                    }
                    if date <= state.current {
                        continuation.resume()
                        return []
                    }
                    state.sleepers[id] = Sleeper(date: date, continuation: continuation)
                    let waiters = state.waiters
                    state.waiters = []
                    return waiters
                }
                for waiter in waiters { waiter.resume(returning: date) }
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

    /// Waits until a sleep is parked and returns its date: the instant the scheduler armed for.
    func armed() async -> Date {
        await withCheckedContinuation { (continuation: CheckedContinuation<Date, Never>) in
            let parked: Date? = state.modify { state in
                if let soonest = state.sleepers.values.map(\.date).min() { return soonest }
                state.waiters.append(continuation)
                return nil
            }
            if let parked { continuation.resume(returning: parked) }
        }
    }
}
