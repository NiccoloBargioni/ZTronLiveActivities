import Foundation
@testable import ZTronLiveActivitiesCore

/// A value behind a lock, for the fakes (tests may lock; library code may not, SPEC §2.1).
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func read<R>(_ body: (Value) throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body(value)
    }

    func modify<R>(_ body: (inout Value) throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }

    var current: Value {
        get { read { $0 } }
        set { modify { $0 = newValue } }
    }
}

/// One ordered log shared by every fake of a harness: the order of service calls is what T-AUTH-1 (§6.3) and T-ENG-3
/// (R-14: removal before any other hop) assert.
final class CallLog: Sendable {
    private let entries = Locked<[String]>([])

    func record(_ entry: String) { entries.modify { $0.append(entry) } }

    var all: [String] { entries.current }

    func clear() { entries.current = [] }

    /// The entries starting with `prefix`.
    func matching(_ prefix: String) -> [String] { all.filter { $0.hasPrefix(prefix) } }
}

/// An error no `AlarmError` case wraps, to exercise `AlarmError.wrapping`.
struct PlainFailure: Error, Hashable {
    let text: String
}

/// A door a test closes to park a fake inside one of its calls, so that another call into the engine actor can
/// interleave at that suspension (SPEC §12.1: the engine is reentrant at every `await`).
final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var closed = false
    private var budget = Int.max
    private var parked: [CheckedContinuation<Void, Never>] = []
    private var watchers: [CheckedContinuation<Void, Never>] = []

    /// Closes the door for the next `parking` callers; later callers pass (the interleaved call needs the same service).
    func close(parking: Int = .max) {
        lock.lock()
        closed = true
        budget = parking
        lock.unlock()
    }

    /// Opens the door and lets every parked caller through.
    func open() {
        lock.lock()
        closed = false
        let released = parked
        parked = []
        lock.unlock()
        for continuation in released { continuation.resume() }
    }

    /// Called by a fake: returns at once while open, else parks until `open()`.
    func pass() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if !closed || budget == 0 {
                lock.unlock()
                continuation.resume()
                return
            }
            budget -= 1
            parked.append(continuation)
            let watching = watchers
            watchers = []
            lock.unlock()
            for watcher in watching { watcher.resume() }
        }
    }

    /// Returns once a caller is parked at the closed door.
    func awaitParked() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if !parked.isEmpty {
                lock.unlock()
                continuation.resume()
                return
            }
            watchers.append(continuation)
            lock.unlock()
        }
    }
}

/// Yields until `condition` holds, at most `limit` times; returns whether it did.
@discardableResult
func settle(limit: Int = 10_000, until condition: () async -> Bool) async -> Bool {
    for _ in 0 ..< limit {
        if await condition() { return true }
        await Task.yield()
    }
    return await condition()
}
