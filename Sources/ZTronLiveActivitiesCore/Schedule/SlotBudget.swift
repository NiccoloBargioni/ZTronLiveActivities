import Foundation

/// A plan over the package's notification slots (SPEC D-7, R-17): 56 of the system's 64 pending requests (F-11),
/// computed from pure inputs, soonest fire date first. The same requests always give the same plan (R-23).
///
/// Shares: an alarm-grade one-shot bursts `min(ceil(timeout / notificationDuration), 8)` requests, a chime takes 1, a
/// weekly `.clock` one calendar trigger per day (≤ 7), a periodic look-ahead `min(remaining, 24)`. When demand exceeds
/// the budget the plan shrinks in a fixed order: every alarm keeps its soonest request first (nobody drops below one
/// slot while slots last), then weekly days, then periodic look-aheads, then burst elements — so bursts shrink before
/// look-aheads do and an alarm-grade ring never drops below one request. Within a pass the soonest fire date wins; ties
/// go to the smaller alarm id, occurrence and burst index.
package struct SlotBudget: Hashable, Sendable {
    /// The package's share of the 64 pending requests (F-11); 8 are left to the host.
    package static let reserved = 56
    /// The most burst elements one alarm-grade ring may hold (D-8).
    package static let maximumBurst = 8
    /// The most future occurrences a periodic alarm may hold at once.
    package static let maximumLookAhead = 24
    /// The most calendar triggers a weekly alarm may hold: one per day.
    package static let maximumWeekly = 7

    /// One future occurrence a request wants a slot for.
    package struct Fire: Hashable, Sendable {
        /// 1-based occurrence number; the materializer picks the numbering of weekly triggers.
        package let index: Int
        package let date: Date

        package init(index: Int, date: Date) {
            self.index = index
            self.date = date
        }
    }

    /// What one alarm asks the budget for.
    package struct Request: Hashable, Sendable {
        /// The share rule a request follows (D-7).
        package enum Shape: Hashable, Sendable {
            /// One ring at the first fire: alarm-grade alarms burst `share(for:notificationDuration:)` requests spaced
            /// `notificationDuration` apart (D-8); chimes take one request.
            case oneShot(ringing: Ringing, notificationDuration: Span)
            /// `.clock` weekly: one repeating calendar trigger per fire, at most 7.
            case weekly
            /// `.periodic`: one request per look-ahead fire, at most 24.
            case lookAhead
        }

        package let id: AlarmID
        package let shape: Shape
        /// The fires that want slots; the shape caps how many count. Any order; the plan sorts by date.
        package let fires: [Fire]

        package init(id: AlarmID, shape: Shape, fires: [Fire]) {
            self.id = id
            self.shape = shape
            self.fires = fires
        }
    }

    /// One pending request the plan grants.
    package struct Slot: Hashable, Sendable {
        package let occurrence: Int
        package let burst: Int
        package let date: Date
        /// `ztron.<id>.<occurrence>.<burst>` (SPEC §4.1).
        package let identifier: String
    }

    /// What one alarm received.
    package struct Allocation: Hashable, Sendable {
        package let id: AlarmID
        /// How many slots the alarm's share asked for.
        package let requested: Int
        /// Ascending by date, then occurrence, then burst index.
        package let slots: [Slot]

        package var count: Int { slots.count }
        package var identifiers: [String] { slots.map(\.identifier) }
        /// Asked for at least one slot and received none: the `AlarmError.budgetExhausted` case of D-7.
        package var isExhausted: Bool { requested > 0 && slots.isEmpty }
        /// The requests granted to the soonest occurrence: `Delivery.burstCount` for a one-shot.
        package var burstCount: Int { slots.first.map { identifiers(forOccurrence: $0.occurrence).count } ?? 0 }

        /// The identifiers granted to occurrence `index`, ascending by burst.
        package func identifiers(forOccurrence index: Int) -> [String] {
            slots.filter { $0.occurrence == index }.map(\.identifier)
        }
    }

    /// One allocation per request, in request order.
    package let allocations: [Allocation]

    /// Nothing planned: every slot free.
    package init() { allocations = [] }

    private init(allocations: [Allocation]) { self.allocations = allocations }

    /// Slots not granted to anybody.
    package var remaining: Int { Self.reserved - allocations.reduce(0) { $0 + $1.count } }

    /// Alarms that asked for a slot and received none.
    package var exhausted: [AlarmID] { allocations.filter(\.isExhausted).map(\.id) }

    package func allocation(for id: AlarmID) -> Allocation? { allocations.first { $0.id == id } }

    /// The allocation of `id`, or `AlarmError.budgetExhausted(remaining:)` when it holds no slot.
    package func admit(_ id: AlarmID) throws -> Allocation {
        guard let allocation = allocation(for: id), !allocation.slots.isEmpty else {
            throw AlarmError.budgetExhausted(remaining: remaining)
        }
        return allocation
    }

    // MARK: Shares (D-7)

    /// `min(ceil(timeout / notificationDuration), 8)`, at least 1; a zero duration takes the maximum.
    package static func burst(timeout: Span, notificationDuration: Span) -> Int {
        guard notificationDuration.seconds > 0 else { return maximumBurst }
        let ratio = (timeout.seconds / notificationDuration.seconds).rounded(.up)
        guard ratio < Double(maximumBurst) else { return maximumBurst }
        return max(Int(ratio), 1)
    }

    /// 1 for a chime, the burst for an alarm-grade ring.
    package static func share(for ringing: Ringing, notificationDuration: Span) -> Int {
        switch ringing {
        case .once: return 1
        case .untilStopped(let timeout): return burst(timeout: timeout, notificationDuration: notificationDuration)
        }
    }

    /// `min(remaining, 24)`; `nil` (unbounded) takes the maximum, a negative remainder is 0.
    package static func lookAhead(remaining: Int?) -> Int {
        guard let remaining else { return maximumLookAhead }
        return min(max(remaining, 0), maximumLookAhead)
    }

    /// `ztron.<id>.<occurrence>.<burst>` (SPEC §4.1, D-8).
    package static func identifier(for id: AlarmID, occurrence: Int, burst: Int) -> String {
        "ztron.\(id.rawValue).\(occurrence).\(burst)"
    }

    // MARK: Planning

    private enum Pass: CaseIterable { case floor, weekly, lookAhead, burst }

    private struct Candidate {
        let position: Int
        let id: String
        let occurrence: Int
        let burst: Int
        let date: Date
        let pass: Pass

        static func soonestFirst(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
            (lhs.date, lhs.id, lhs.occurrence, lhs.burst) < (rhs.date, rhs.id, rhs.occurrence, rhs.burst)
        }
    }

    /// Plans the budget for `requests` (one per alarm). Deterministic: the result depends on the requests only.
    package static func plan(_ requests: [Request]) -> SlotBudget {
        var candidates: [Candidate] = []
        for (position, request) in requests.enumerated() {
            let fires = request.fires.sorted { ($0.date, $0.index) < ($1.date, $1.index) }
            switch request.shape {
            case .oneShot(let ringing, let duration):
                guard let first = fires.first else { continue }
                for k in 0 ..< share(for: ringing, notificationDuration: duration) {
                    candidates.append(Candidate(position: position, id: request.id.rawValue, occurrence: first.index,
                                                burst: k, date: first.date.addingTimeInterval(Double(k) * duration.seconds),
                                                pass: k == 0 ? .floor : .burst))
                }
            case .weekly, .lookAhead:
                let weekly = request.shape == .weekly
                for (n, fire) in fires.prefix(weekly ? maximumWeekly : maximumLookAhead).enumerated() {
                    candidates.append(Candidate(position: position, id: request.id.rawValue, occurrence: fire.index,
                                                burst: 0, date: fire.date,
                                                pass: n == 0 ? .floor : (weekly ? .weekly : .lookAhead)))
                }
            }
        }
        var free = reserved
        var granted = [[Candidate]](repeating: [], count: requests.count)
        for pass in Pass.allCases {
            let wave = candidates.filter { $0.pass == pass }.sorted(by: Candidate.soonestFirst).prefix(free)
            free -= wave.count
            for candidate in wave { granted[candidate.position].append(candidate) }
        }
        let allocations = requests.indices.map { position in
            let slots = granted[position].sorted(by: Candidate.soonestFirst).map {
                Slot(occurrence: $0.occurrence, burst: $0.burst, date: $0.date,
                     identifier: identifier(for: requests[position].id, occurrence: $0.occurrence, burst: $0.burst))
            }
            let requested = candidates.reduce(0) { $0 + ($1.position == position ? 1 : 0) }
            return Allocation(id: requests[position].id, requested: requested, slots: slots)
        }
        return SlotBudget(allocations: allocations)
    }
}
