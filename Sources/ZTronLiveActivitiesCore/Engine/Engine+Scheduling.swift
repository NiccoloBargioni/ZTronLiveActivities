import Foundation

/// `schedule`, `stop`, `cancel`, `cancelAll` (SPEC §6.1, §6.2, R-14, R-24).
///
/// Reentrancy: every `await` lets another call into the actor (a `cancel` from the host, a fire), so an alarm is
/// looked up by id again after each suspension and never addressed by a stale array position.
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
    /// Idempotent, never throws; the system calls are issued before the first suspension (R-14).
    package func stop(_ id: AlarmID) async {
        await stop(id, by: .host)
    }

    /// `stop` with its `StopSource`: `.user` for the notification Stop action, a dismissal or the Stop intent.
    package func stop(_ id: AlarmID, by source: StopSource) async {
        guard let position = index(of: id) else { return }
        let alarm = registry.alarms[position]
        let now = services.time.now
        if alarm.isRecurring {
            // The burst of the occurrence that rang goes; a standing weekly or repeating trigger stays.
            let ended = alarm.occurrences.filter { $0.fired || $0.date <= now }.flatMap(\.requestIdentifiers)
                .filter { !Materializer.isStanding($0, of: alarm) }
            if !ended.isEmpty { services.notifications.remove(identifiers: ended) }
            if Ladder.usesClock(alarm.delivery.rung) { try? services.clock.stop(id) }
            if ring?.id == id { await endRing(source: source) }
            await topUp(at: now)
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
            if ring?.id == id { await endRing(source: source) }
            guard let current = index(of: id) else { return }
            await remove(at: current, event: .completed, finished: nil, dismissAfter: nil, clearing: true)
            await topUp(at: now)
        }
        await updateKeepAlive()
    }

    /// Everything `stop` does plus the removal of every future occurrence: `.cancelled`, registry removal, budget
    /// re-plan. Idempotent, never throws; the system calls are issued before the first suspension (R-14).
    package func cancel(_ id: AlarmID) async {
        await cancel(id, finishing: true)
    }

    /// `finishing == false` keeps the id's event streams open: the id is being replaced (R-24).
    private func cancel(_ id: AlarmID, finishing: Bool) async {
        guard let position = index(of: id) else { return }
        let alarm = registry.alarms[position]
        let identifiers = alarm.requestIdentifiers
        if !identifiers.isEmpty { services.notifications.remove(identifiers: identifiers) }
        if Ladder.usesClock(alarm.delivery.rung) { try? services.clock.cancel(id) }
        if ring?.id == id { await endRing(source: .host) }
        guard let current = index(of: id) else { return }
        await remove(at: current, event: .cancelled, finished: nil, dismissAfter: nil, clearing: true, finishing: finishing)
        await topUp(at: services.time.now)
        await updateKeepAlive()
    }

    package func cancelAll() async {
        for id in registry.alarms.map(\.id) { await cancel(id) }
    }
}
