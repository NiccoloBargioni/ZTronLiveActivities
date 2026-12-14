import Foundation

/// `schedule`, `stop`, `cancel`, `cancelAll` (SPEC §6.1, §6.2, R-14, R-24).
///
/// Reentrancy: every `await` lets another call into the actor (a `cancel` from the host, a fire), so an alarm is
/// looked up again after each suspension and never addressed by a stale array position; where an alarm scheduled
/// again under the id meanwhile must be told apart, it is looked up by its generation as well (`index(of:)`).
extension Engine {
    /// Schedules `alarm` on the highest eligible rung (D-1 … D-5). Throws `.notActivated` before `activate()`,
    /// `.pastDate` with no occurrence ahead, `.soundUnreadable`, `.budgetExhausted`; every throw is also emitted as
    /// `.failed`. An id already scheduled is replaced: `.cancelled`, then `.scheduled` (R-24).
    package func schedule(_ alarm: Alarm, keepAlive: Bool, criticalAlerts: Bool) async throws -> AlarmTicket {
        do {
            return try await place(alarm, keepAlive: keepAlive, criticalAlerts: criticalAlerts)
        } catch {
            let failure = AlarmError.wrapping(error)
            emit(.failed(failure), for: alarm.id)
            throw failure
        }
    }

    private func place(_ alarm: Alarm, keepAlive: Bool, criticalAlerts: Bool) async throws -> AlarmTicket {
        guard isActivated else { throw AlarmError.notActivated }
        let now = services.time.now
        let occurrences = Materializer.initialOccurrences(for: alarm.schedule, scheduledAt: now, calendar: calendar)
        guard !occurrences.isEmpty else { throw AlarmError.pastDate(Materializer.pastDate(of: alarm.schedule, scheduledAt: now)) }
        if index(of: alarm.id) != nil { await cancel(alarm.id, finishing: false) }
        await removeStaleRequests(of: alarm.id)
        let asset = try SoundPipeline.prepare(alarm.sound, in: sounds)
        placing[asset.digest, default: 0] += 1
        defer { placing[asset.digest] = placing[asset.digest].map { $0 - 1 } }
        let authorization = await authorization()
        let rungs = Ladder.eligibleRungs(for: alarm, authorization: authorization, clockRung: await services.clock.rung,
                                         criticalAlerts: criticalAlerts)
        var candidate = ScheduledAlarm(alarm: alarm, asset: asset, scheduledAt: now,
                                       delivery: Ladder.delivery(rung: .inProcessOnly, authorization: authorization, asset: asset,
                                                                 burstCount: 0, materialized: 0),
                                       occurrences: occurrences, liveActivityID: nil, alarmKitID: nil,
                                       keepAlive: keepAlive, criticalAlerts: criticalAlerts)
        for (step, rung) in rungs.enumerated() {
            do {
                candidate = try await materialize(candidate, on: rung, authorization: authorization, now: now)
                break
            } catch {
                // D-5: a rung that fails at materialisation falls to the next one; the budget's refusal is final (D-7).
                // E is always last and never throws, so `step + 1` exists whenever a throw is caught.
                if case AlarmError.budgetExhausted = error { throw error }
                emit(.degraded(from: rung, to: rungs[step + 1], reason: String(describing: AlarmError.wrapping(error))), for: alarm.id)
            }
        }
        registry.alarms.append(candidate)
        emit(.scheduled(candidate.delivery), for: alarm.id)
        if Ladder.usesNotifications(candidate.delivery.rung) {
            await rematerialize(at: now, pending: Set(await services.notifications.pendingIdentifiers()), recovering: false)
        }
        await requestActivity(of: alarm.id, announcing: true)
        commit()
        await probe(force: true)
        await updateKeepAlive()
        // Cancelled while it was being placed: the ticket describes the alarm as it was scheduled.
        return Self.ticket(for: index(of: alarm.id).map { registry.alarms[$0] } ?? candidate)
    }

    /// Puts the candidate on `rung`: the clock backend for A and B, the slot budget and the notification center for C
    /// and D, nothing for E. Throws what the backend throws (the ladder degrades) or `budgetExhausted`.
    private func materialize(_ candidate: ScheduledAlarm, on rung: DeliveryRung, authorization: Authorization,
                             now: Date) async throws -> ScheduledAlarm {
        let delivery = Ladder.delivery(rung: rung, authorization: authorization, asset: candidate.asset, burstCount: 0,
                                       materialized: Ladder.usesClock(rung) ? candidate.occurrences.count : 0)
        let placed = candidate.with(delivery: delivery, alarmKitID: rung == .alarmKit ? candidate.id.alarmKitUUID : nil)
        if Ladder.usesClock(rung) {
            try await services.clock.schedule(placed, sound: placed.asset)
            return placed
        }
        if Ladder.usesNotifications(rung) {
            return try await admit(Materializer.repeatsImmediately(placed.schedule) ? placed.enteringRepeatingMode() : placed, now: now)
        }
        return placed
    }

    /// Requests of a previous life of `id` (pending or delivered) must not be mistaken for the new alarm's.
    private func removeStaleRequests(of id: AlarmID) async {
        let pending = await services.notifications.pendingIdentifiers()
        let delivered = await services.notifications.deliveredIdentifiers().map(\.identifier)
        let stale = (pending + delivered).filter { Reconciler.parse($0)?.id == id }
        if !stale.isEmpty { services.notifications.remove(identifiers: stale) }
    }

    // MARK: Stop and cancel

    /// Silences the ring, cancels the remaining burst, stops the system alarm, ends or updates the activity. A
    /// periodic or weekly alarm keeps its future occurrences (and completes when none is left); a one-shot completes.
    /// Every unfired occurrence the registry holds dated at or before now (it rang on the system, or simply came due,
    /// inside its lateness window or beyond it) counts as fired first, `.fired` at its date (`countPastAsFired`), so
    /// the fire loop never fires it again (I-6). One `.stopped(source)` then ends what was ringing
    /// (`endStoppedRing`): rung E's ring, the occurrence an in-process fire marked fired and is about to ring on rung E
    /// (that fire rings it no further: its ringer never starts, or is silenced at once if it was starting), the
    /// system's ring an `.alerting` reported, or the occurrences just counted. Nothing else gets one: a stop with
    /// nothing ringing emits none (a chime the scene's background left to its notification's sound, §6.4, included),
    /// and so does a stop of a ring that another path already reported with `.fired` (a late fire, a refresh that
    /// reported a missed occurrence) while the system still rang it. An occurrence a refresh dropped unfired before the
    /// stop (a reconciliation's: one with no delivered notification as evidence) is not counted: the fire loop may
    /// still report it, late and `.fired` only, after the `.stopped`. Once the loop runs, the stop's own top-up reports
    /// every rung's missed occurrences (`refreshAll`): another alarm's get their after-step from the loop, and this
    /// alarm's (they passed their window while the stop waited) the stop's own. A one-shot is completed after the
    /// ringer was awaited only if it is still the alarm the stop found: one scheduled again under its id meanwhile is
    /// another alarm (R-24) and is left alone. Idempotent, never throws; the system calls are issued before the first
    /// suspension (R-14).
    package func stop(_ id: AlarmID) async {
        await stop(id, by: .host)
    }

    /// `stop` with its `StopSource`: `.user` for the notification Stop action, a dismissal or the Stop intent.
    package func stop(_ id: AlarmID, by source: StopSource) async {
        guard let position = index(of: id) else { return }
        let now = services.time.now
        let counted = countPastAsFired(at: position, now: now)
        let alarm = registry.alarms[position]
        if alarm.isRecurring {
            // The burst of the occurrence that rang goes; a standing weekly or repeating trigger stays.
            let ended = alarm.occurrences.filter { $0.fired || $0.date <= now }.flatMap(\.requestIdentifiers)
                .filter { !Materializer.isStanding($0, of: alarm) }
            if !ended.isEmpty { services.notifications.remove(identifiers: ended) }
            if Ladder.usesClock(alarm.delivery.rung) { try? services.clock.stop(id) }
            await endStoppedRing(of: id, source: source, counted: counted)
            await topUp(everyRung: loopRuns)
            // This stop runs the alarm's after-step, also for what its own top-up just reported of it.
            owedAfterSteps.removeAll { $0.id == id }
            guard let current = index(of: id) else { return }
            let refreshed = registry.alarms[current]
            if Reconciler.isComplete(refreshed, at: now) {
                await remove(at: current, event: .completed, finished: nil, dismissAfter: nil, clearing: true)
            } else {
                await showNextOccurrence(of: refreshed)
            }
        } else {
            let identifiers = alarm.requestIdentifiers
            if !identifiers.isEmpty { services.notifications.remove(identifiers: identifiers) }
            if Ladder.usesClock(alarm.delivery.rung) { try? services.clock.cancel(id) }
            await endStoppedRing(of: id, source: source, counted: counted)
            guard let current = index(of: alarm) else { return }
            await remove(at: current, event: .completed, finished: nil, dismissAfter: nil, clearing: true)
            await topUp(everyRung: loopRuns)
        }
        await updateKeepAlive()
    }

    /// I-6 at a stop, as at a removal from the clock (`userRemovedFromClock`): every unfired occurrence the registry
    /// holds for the alarm at `position` dated at or before `now` (`ScheduledAlarm.unfiredOccurrences(through:)`, what
    /// a due list read now would hold, on time or late) rang on the system or simply came due, so it counts as fired,
    /// `.fired` at its date, once. One that a refresh already dropped is not in the registry and is not counted, though
    /// a due list the fire loop read earlier may still hold it. Synchronous: the system calls that follow are still
    /// the stop's first effects outside the actor (R-14). Returns whether it counted any.
    func countPastAsFired(at position: Int, now: Date) -> Bool {
        let past = registry.alarms[position].unfiredOccurrences(through: now)
        for occurrence in past { markFired(occurrence, at: position) }
        return !past.isEmpty
    }

    /// The one `.stopped(source)` of a stop or a removal from the clock, for what it ends: rung E's ring (`endRing`
    /// emits it), else the occurrence an in-process fire marked fired and is about to ring on rung E (`firing`: that
    /// fire then returns, silencing its ringer at once if it was starting), the occurrences it just `counted` as fired,
    /// or the system's ring an `.alerting` reported; the fire and the alert are forgotten, and so is the after-step a
    /// report owes the alarm (`owedAfterSteps`): the stop or the removal runs it. With nothing ringing (before the
    /// fire, or after a stop already ended the ring) it emits none.
    func endStoppedRing(of id: AlarmID, source: StopSource, counted: Bool) async {
        owedAfterSteps.removeAll { $0.id == id }
        let alerting = alerted.removeValue(forKey: id) != nil
        let inFlight = firing.removeValue(forKey: id) != nil
        if ring?.id == id {
            await endRing(source: source)
        } else if counted || alerting || inFlight {
            emit(.stopped(source), for: id)
        }
    }

    /// Everything `stop` does plus the removal of every future occurrence: `.cancelled`, registry removal, budget
    /// re-plan. A fire of the alarm in flight rings no further (its ringer never starts, or is silenced at once if it
    /// was starting). Idempotent, never throws; the system calls are issued before the first suspension (R-14).
    package func cancel(_ id: AlarmID) async {
        await cancel(id, finishing: true)
    }

    /// `finishing == false` keeps the id's event streams open: the id is being replaced (R-24). After the ringer was
    /// awaited the alarm is removed only if it is still the one the cancel found: a replacement placed meanwhile stays.
    /// A cancel that ends the alarm's ring forgets the after-step a report owes it (`owedAfterSteps`) before it awaits
    /// the ringer, as a stop does: a wake ending meanwhile must not complete or advance an alarm going `.cancelled`.
    private func cancel(_ id: AlarmID, finishing: Bool) async {
        guard let position = index(of: id) else { return }
        let alarm = registry.alarms[position]
        let identifiers = alarm.requestIdentifiers
        if !identifiers.isEmpty { services.notifications.remove(identifiers: identifiers) }
        if Ladder.usesClock(alarm.delivery.rung) { try? services.clock.cancel(id) }
        if ring?.id == id {
            owedAfterSteps.removeAll { $0.id == id }
            await endRing(source: .host)
        }
        guard let current = index(of: alarm) else { return }
        await remove(at: current, event: .cancelled, finished: nil, dismissAfter: nil, clearing: true, finishing: finishing)
        await topUp(everyRung: loopRuns)
        await updateKeepAlive()
    }

    package func cancelAll() async {
        for id in registry.alarms.map(\.id) { await cancel(id) }
    }
}
