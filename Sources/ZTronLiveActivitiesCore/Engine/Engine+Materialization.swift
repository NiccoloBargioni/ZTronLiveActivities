import Foundation

/// Slots and requests for every alarm on rungs C and D (SPEC D-6 … D-8): the budget is re-planned over all alarms,
/// soonest first, and each alarm's pending requests are brought to the plan by adding and removing identifiers.
extension Engine {
    /// Refreshes every alarm's occurrence list at `now` (`Materializer.refreshed`). A periodic or weekly alarm on a
    /// clock rung (A, B) first reports the missed occurrences the refresh is about to drop: the system clock rang them
    /// while the engine did not run them, so each is that occurrence's fire, `.fired` at its date, once (I-6). Every
    /// top-up refreshes, so whichever path tops up first (a fire, a stop, a cancel, a replacing `schedule`,
    /// reconciliation) reports them, and the fire loop's stale due list then skips them. With `everyRung`, in the fire
    /// loop's own top-ups (`topUp(everyRung:)`) and, once the loop runs (`loopRuns`), in a stop's or a cancel's (the
    /// cancel inside a replacing `schedule` included), a recurring alarm on C, D or E reports them as well: they came
    /// due while the process was alive but the loop did not run (it was suspended in the middle of a wake, or before
    /// it), and the loop's next wake would have fired them late, `.fired` only (§6.1), had the refresh kept them.
    /// Reconciliation, and a stop or a cancel before the loop starts (inside activation's reconciliation) or after a
    /// shutdown, report only the clock rungs' here: reconciliation reports a missed C or D occurrence only through its
    /// delivered notification (step (2)), and a relaunch never invents an in-process fire. An alarm it reported then
    /// owes the after-fire step those fires did not get (`owedAfterSteps`), which the fire loop runs at the end of its
    /// wake (`settleReported`), whichever path reported it.
    func refreshAll(at now: Date, everyRung: Bool) {
        for position in registry.alarms.indices {
            let alarm = registry.alarms[position]
            if alarm.isRecurring, everyRung || Ladder.usesClock(alarm.delivery.rung) {
                let missed = alarm.missedOccurrences(at: now)
                for occurrence in missed { markFired(occurrence, at: position) }
                if !missed.isEmpty { owedAfterSteps.append((id: alarm.id, generation: alarm.scheduledAt)) }
            }
            let current = registry.alarms[position]
            let refreshed = Materializer.refreshed(current, after: now, calendar: calendar)
            registry.alarms[position] = current.with(occurrences: refreshed)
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
    /// record of the fire. The alarm is looked up by id before and after the add, which suspends: a concurrent cancel
    /// or replacement (another `scheduledAt`) may have taken it, and then the requests just added go too and nothing is
    /// written (a replacement already removed the old alarm's requests when it was placed, and its own may share their
    /// identifiers, so the stale ones are not removed then); otherwise only the granted identifiers are written into
    /// the alarm as it is now, whose occurrences and `fired` flags a fire, stop or refresh during the add may have
    /// changed (I-6: a stop's marks are never undone).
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
        let found = index(of: alarm.id)
        let replaced = found.map { registry.alarms[$0].scheduledAt != alarm.scheduledAt } ?? false
        let stale = pending.filter { Reconciler.parse($0)?.id == alarm.id }.subtracting(wanted)
        if !stale.isEmpty, !replaced { services.notifications.remove(identifiers: stale.sorted()) }
        guard let current = found, !replaced else {
            // Cancelled or replaced while the requests were being added: they must not outlive the alarm they were for.
            if !specs.isEmpty { services.notifications.remove(identifiers: specs.map(\.identifier)) }
            return
        }
        let granted = registry.alarms[current].granting(identifiersOf: occurrences)
        let delivery = alarm.delivery.with(burstCount: allocation.burstCount,
                                           materializedOccurrences: Materializer.materialized(granted.occurrences,
                                                                                              allocation: allocation))
        registry.alarms[current] = granted.with(delivery: delivery, alarmKitID: alarm.alarmKitID)
    }

    /// The top-up at every in-process fire, ring end, stop and cancel (D-6): refresh, re-plan against the system,
    /// persist, at the current time. Never at a `now` the caller read before one of its suspensions: after a long
    /// process suspension that `now` lies far back, and a refresh there would neither report nor keep a clock alarm's
    /// occurrences that passed meanwhile when a later one already fired (I-6). The fire loop's own top-ups (a fire's,
    /// a ring end's), and a stop's or a cancel's once the loop runs, pass `everyRung`: at the current time their
    /// refresh drops what came due on C, D or E during such a suspension, so it reports those occurrences fired first,
    /// as the next wake's late fires would have (`refreshAll`); the after-step those fires would have run follows at
    /// the end of a wake (`settleReported`).
    func topUp(everyRung: Bool) async {
        let now = services.time.now
        refreshAll(at: now, everyRung: everyRung)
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
