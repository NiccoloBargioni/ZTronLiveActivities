import Foundation

/// The notification slot allocator (SPEC D-7): 56 of the system's 64 pending requests, soonest fire date first.
package struct SlotBudget: Hashable, Sendable {
    /// The package's share of the 64 pending requests (F-11); 8 are left to the host.
    package static let reserved = 56
    /// The most burst elements one alarm-grade ring may hold.
    package static let maximumBurst = 8
    /// The most future occurrences a periodic alarm may hold at once.
    package static let maximumLookAhead = 24

    /// Identifiers currently held, by alarm.
    package private(set) var held: [AlarmID: [String]] = [:]

    package init() {}

    /// Slots not yet allocated.
    package var remaining: Int { Self.reserved - held.values.reduce(0) { $0 + $1.count } }

    // P1 implements the greedy soonest-first allocation and the share rules (D-7).
}
