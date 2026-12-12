import Foundation

/// Slots and requests for every alarm on rungs C and D (SPEC D-6 … D-8): the budget is re-planned over all alarms,
/// soonest first, and each alarm's pending requests are brought to the plan by adding and removing identifiers.
extension Engine {
    /// Refreshes every alarm's occurrence list at `now` (`Materializer.refreshed`).
    func refreshAll(at now: Date) {
        for position in registry.alarms.indices {
            let alarm = registry.alarms[position]
            registry.alarms[position] = alarm.with(occurrences: Materializer.refreshed(alarm, after: now, calendar: calendar))
        }
    }

    /// Plans the budget over every notification-rung alarm and brings their requests to the plan. The system's pending
    /// identifiers are the truth about what is held: missing requests are added, pending requests of ours the plan no
    /// longer wants are removed (fired occurrences, shrunk bursts, the one-shots a repeating trigger replaces). When
    /// `recovering` (a reconciliation), a repeating trigger the system lost leaves repeating mode until the next
    /// in-process fire (D-6); a top-up right after a fire is where the trigger is first added, so it never recovers.
    /// An alarm whose add fails keeps its registry state and gets `.failed`; one that asked for slots and got none gets
    /// `.failed(.budgetExhausted)`.
    func rematerialize(at now: Date, pending: Set<String>, recovering: Bool) async {
        for position in registry.alarms.indices where recovering {
            let alarm = registry.alarms[position]
            if Materializer.isRepeating(alarm), !pending.contains(Materializer.repeatingIdentifier(for: alarm.id)) {
                registry.alarms[position] = alarm.droppingIdentifiers()
            }
        }
        let requests = registry.alarms.compactMap(Materializer.request(for:))
        budget = SlotBudget.plan(requests)
        for allocation in budget.allocations {
            await bring(allocation, now: now, pending: pending)
        }
    }

    /// One alarm's requests to its allocation: adds the missing specs, then removes the pending requests of this alarm
    /// the plan no longer wants. Delivered notifications are never touched here: a fired occurrence's `.0` stays as the
    /// record of the fire. The alarm is looked up by id before and after the add: a concurrent cancel may have taken it.
    private func bring(_ allocation: SlotBudget.Allocation, now: Date, pending: Set<String>) async {
        guard let position = index(of: allocation.id) else { return }
        let alarm = registry.alarms[position]
        if allocation.isExhausted { emit(.failed(.budgetExhausted(remaining: budget.remaining)), for: alarm.id) }
        let held = Set(alarm.requestIdentifiers).intersection(pending)
        let occurrences = Materializer.assigning(allocation, to: alarm, after: now, held: held)
        let wanted = Set(occurrences.flatMap(\.requestIdentifiers))
        let specs = Materializer.specs(for: alarm, allocation: allocation, adding: wanted.subtracting(held), after: now)
        do {
            if !specs.isEmpty { try await services.notifications.add(specs) }
        } catch {
            emit(.failed(AlarmError.wrapping(error)), for: alarm.id)
            return
        }
        let stale = pending.filter { Reconciler.parse($0)?.id == alarm.id }.subtracting(wanted)
        if !stale.isEmpty { services.notifications.remove(identifiers: stale.sorted()) }
        guard let current = index(of: alarm.id) else {
            // Cancelled while the requests were being added: they must not outlive the alarm.
            if !specs.isEmpty { services.notifications.remove(identifiers: specs.map(\.identifier)) }
            return
        }
        let delivery = alarm.delivery.with(burstCount: allocation.burstCount,
                                           materializedOccurrences: Materializer.materialized(occurrences, allocation: allocation))
        registry.alarms[current] = registry.alarms[current].with(occurrences: occurrences).with(delivery: delivery, alarmKitID: alarm.alarmKitID)
    }

    /// The top-up at every in-process fire, stop and cancel (D-6): refresh, re-plan against the system, persist.
    func topUp(at now: Date) async {
        refreshAll(at: now)
        await rematerialize(at: now, pending: Set(await services.notifications.pendingIdentifiers()), recovering: false)
        commit()
    }

    /// Admits a new notification-rung alarm: plans the budget with it, throws `budgetExhausted` when it gets no slot,
    /// adds its requests (a failure propagates so the ladder can fall to rung E) and returns it with its slots.
    func admit(_ candidate: ScheduledAlarm, now: Date) async throws -> ScheduledAlarm {
        let requests = (registry.alarms + [candidate]).compactMap(Materializer.request(for:))
        let plan = SlotBudget.plan(requests)
        let allocation = try plan.admit(candidate.id)
        let occurrences = Materializer.assigning(allocation, to: candidate, after: now, held: [])
        let wanted = Set(occurrences.flatMap(\.requestIdentifiers))
        try await services.notifications.add(Materializer.specs(for: candidate, allocation: allocation, adding: wanted, after: now))
        let delivery = candidate.delivery.with(burstCount: allocation.burstCount,
                                               materializedOccurrences: Materializer.materialized(occurrences, allocation: allocation))
        return candidate.with(occurrences: occurrences).with(delivery: delivery, alarmKitID: nil)
    }
}
