import Foundation

/// Launch and foreground reconciliation (SPEC §4.6 steps 1 … 6, D-5), idempotent (T-ENG-6).
extension Engine {
    /// Runs the steps: delivered discovery first so a `.fired` precedes the `.completed` of step (1); then refresh,
    /// completion, degradation of revoked rungs, re-materialisation against the system's pending requests, the clock
    /// comparison, Live Activities, sound GC, the audibility probe.
    func runReconciliation() async {
        let now = services.time.now
        await discoverDelivered(at: now)
        refreshAll(at: now)
        await completeFinished(at: now)
        await degradeRevoked(at: now)
        await rematerialize(at: now, pending: Set(await services.notifications.pendingIdentifiers()), recovering: true)
        await compareClock()
        await reconcileActivities()
        collectSounds()
        commit()
        await probe(force: false)
        await updateKeepAlive()
    }

    /// Step (2): a delivered `ztron.<id>.<n>.0` is the fire of occurrence `n`, once (I-6: the `fired` flag, kept as a
    /// tombstone for recurring alarms, makes the next discovery a no-op); its burst siblings leave the system.
    private func discoverDelivered(at now: Date) async {
        for (identifier, date) in await services.notifications.deliveredIdentifiers() {
            guard let parsed = Reconciler.parse(identifier), let position = index(of: parsed.id),
                  let occurrence = Reconciler.firedOccurrence(for: parsed, at: date, in: registry.alarms[position], calendar: calendar)
            else { continue }
            let alarm = registry.alarms[position]
            registry.alarms[position] = alarm.marking(fired: occurrence.index)
            emit(.fired(occurrence: occurrence.index, at: date), for: alarm.id)
            let siblings = Reconciler.siblings(of: occurrence)
            if !siblings.isEmpty { services.notifications.remove(identifiers: siblings) }
        }
    }

    /// Step (1): alarms with nothing left ahead complete, unless they are ringing right now. Alarms are addressed by id
    /// because every removal suspends.
    private func completeFinished(at now: Date) async {
        for id in registry.alarms.map(\.id) {
            guard let position = index(of: id) else { continue }
            let alarm = registry.alarms[position]
            guard Reconciler.isComplete(alarm, at: now), ring?.id != id else { continue }
            let finished = Reconciler.finishDate(of: alarm, now: now)
            await remove(at: position, event: .completed, finished: .finished(at: finished),
                         dismissAfter: finished.addingTimeInterval(Self.dismissalGrace.seconds), clearing: false)
        }
    }

    /// D-5: an alarm whose rung is no longer eligible moves to the best rung that is, with `.degraded`. The target is
    /// never a clock rung (A and B exclude each other by platform), so only requests need materialising, which the
    /// re-materialisation that follows does.
    private func degradeRevoked(at now: Date) async {
        let authorization = await authorization()
        let clockRung = await services.clock.rung
        for position in registry.alarms.indices {
            let alarm = registry.alarms[position]
            let rungs = Ladder.eligibleRungs(for: alarm.alarm, authorization: authorization, clockRung: clockRung,
                                             criticalAlerts: alarm.criticalAlerts)
            guard !rungs.contains(alarm.delivery.rung) else { continue }
            let target = rungs[0]
            if Ladder.usesClock(alarm.delivery.rung) { try? services.clock.cancel(alarm.id) }
            let identifiers = alarm.requestIdentifiers
            if !identifiers.isEmpty { services.notifications.remove(identifiers: identifiers) }
            let delivery = Ladder.delivery(rung: target, authorization: authorization, asset: alarm.asset, burstCount: 0, materialized: 0)
            registry.alarms[position] = alarm.droppingIdentifiers().with(delivery: delivery, alarmKitID: nil)
            emit(.degraded(from: alarm.delivery.rung, to: target, reason: "the rung is no longer eligible"), for: alarm.id)
        }
    }

    /// Step (4): a clock-rung alarm the system no longer holds was stopped or deleted by the user.
    private func compareClock() async {
        guard let held = await services.clock.scheduledIDs() else { return }
        for id in Reconciler.missingFromClock(registry.alarms, held: held).map(\.id) {
            guard let position = index(of: id) else { continue }
            await userRemovedFromClock(at: position)
        }
    }

    /// Step (5): orphan activities end; activities the system dropped are forgotten; deferred ones are requested again.
    private func reconcileActivities() async {
        let active = await services.activities.activeIDs()
        for orphan in Reconciler.orphanActivities(active: active, alarms: registry.alarms) {
            await services.activities.end(orphan, phase: nil, dismissAfter: nil)
        }
        for id in registry.alarms.map(\.id) {
            guard let position = index(of: id) else { continue }
            let alarm = registry.alarms[position]
            if let activityID = alarm.liveActivityID, !active.contains(activityID) {
                registry.alarms[position] = alarm.with(liveActivityID: nil)
                emit(.liveActivity(.ended), for: id)
            }
            if registry.alarms[position].liveActivityID == nil { await requestActivity(of: id, announcing: false) }
        }
    }

    /// Step (6): sound files no alarm references are deleted (§4.4 rule 6); a placement in flight keeps its files.
    private func collectSounds() {
        do {
            let referenced = Set(registry.alarms.map(\.asset.digest)).union(placing.compactMap { $0.value > 0 ? $0.key : nil })
            try sounds.removeUnreferenced(keeping: referenced)
        } catch {
            emit(.failed(AlarmError.wrapping(error)), for: RegistryStore.sentinelID)
        }
    }
}
