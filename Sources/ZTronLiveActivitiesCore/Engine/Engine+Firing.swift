import Foundation

/// The in-process fire loop (SPEC §6.1): one task that sleeps on `TimeSource` until the soonest fire or ring deadline
/// and is re-armed by every registry mutation. Rung E is layered on every rung whenever the app is alive at fire time.
extension Engine {
    func startScheduler() {
        schedulerTask = Task { await self.run() }
    }

    /// `while true { sleep(until: next); fire }`. The sleep is its own task so that `rearm()` cancels only the sleep:
    /// a cancelled sleep makes the loop compute the next wake again; cancelling the loop task ends it. An after-step
    /// owed by a report made outside a wake (activation, a stop, a cancel, a reconciliation) makes the next wake now.
    private func run() async {
        while !Task.isCancelled {
            let wake = owedAfterSteps.isEmpty
                ? (Scheduler.nextWake(registry.alarms, ring: ring) ?? .distantFuture) : services.time.now
            let task = Task.detached { [time = services.time] in try await time.sleep(until: wake) }
            sleeper = task
            let outcome = await task.result
            sleeper = nil
            guard case .success = outcome else { continue }
            await withBackgroundTime("ztron.fire") { await handleWake() }
        }
    }

    /// Cancels the current sleep so the loop re-arms on the registry as it is now.
    func rearm() {
        sleeper?.cancel()
    }

    /// Ends a ring whose deadline passed, fires every due occurrence, runs the after-steps reports owe, persists. The
    /// fired log starts anew right before the due list is read, so it holds exactly what was fired since, which is
    /// what the list's entries are checked against (`Scheduler.stillDue`), and it never outgrows one wake.
    func handleWake() async {
        let now = services.time.now
        if let ring, ring.deadline <= now {
            await endRing(source: ring.source)
            await afterRing(id: ring.id, fireDate: ring.fireDate)
        }
        firedLog = Scheduler.FiredLog()
        for due in Scheduler.due(registry.alarms, at: now) { await fire(due.alarm, occurrence: due.occurrence) }
        await settleReported()
        commit()
    }

    /// Runs the after-fire step each report owes (`owedAfterSteps`), in report order, at the end of a wake, when no
    /// fire is in flight: an alarm still registered under the generation reported completes or shows its next
    /// occurrence (`afterRing`, at the current time), unless rung E rings it (the ring's end runs the step), AlarmKit's
    /// alert reported its ring (the stop or removal that ends it runs it) or one of its occurrences is still due (that
    /// fire runs it). An alarm removed or replaced meanwhile needs nothing. Each entry is paid or dropped once, and a
    /// report the step's own top-up makes is paid in the same wake.
    private func settleReported() async {
        while let owed = owedAfterSteps.first {
            owedAfterSteps.removeAll { $0 == owed }
            guard let position = index(of: owed.id), registry.alarms[position].scheduledAt == owed.generation,
                  ring?.id != owed.id, alerted[owed.id] == nil,
                  registry.alarms[position].unfiredOccurrences(through: services.time.now).isEmpty
            else { continue }
            let finished = Reconciler.finishDate(of: registry.alarms[position], now: services.time.now)
            await afterRing(id: owed.id, fireDate: finished)
        }
    }

    /// I-6, the one way an occurrence fires, whichever path reports it (the fire loop, the clock's alert, a delivered
    /// notification, a clock alarm's missed occurrence, a stop, a removal from the clock): flags it fired in the
    /// registry, records it in the fired log and emits `.fired`, dated `date` when a delivered notification names its
    /// delivery date, else the occurrence's own date. Synchronous.
    func markFired(_ occurrence: Occurrence, at position: Int, reported date: Date? = nil) {
        let alarm = registry.alarms[position].marking(fired: occurrence)
        registry.alarms[position] = alarm
        firedLog.record(occurrence, of: alarm)
        emit(.fired(occurrence: occurrence.index, at: date ?? occurrence.date), for: alarm.id)
    }

    /// An in-process fire: `.fired` first, before the first suspension, then the look-ahead is topped up at the
    /// current time, as the fire loop's own top-up (`topUp(everyRung:)`; D-6: an unbounded periodic alarm on C/D
    /// switches to its repeating trigger at its first on-time fire). On time → rung E rings, the activity shows
    /// `.ringing`, `.ringing`; late beyond the lateness window → the system already rang, `.fired` only (§6.1); a chime
    /// on C/D while the scene is not active → the notification's sound is its one sound, `.fired` only (§6.4).
    /// Lateness is judged at the current time as the fire starts, not at the wake's `now`, which the loop read before
    /// it suspended on earlier fires, and again right before and right after the ringer starts: an occurrence that
    /// passed its window while the process was suspended in the fire ends as a late fire, and one that passed it while
    /// the ringer started has that ringer silenced at once. The scene is judged once, as the fire starts.
    /// A fire that rung E will ring records its occurrence (`firing`) until it sets the ring: a stop or a removal from
    /// the clock landing at one of its suspensions ends it with the one `.stopped` (`endStoppedRing`), a cancel or a
    /// replacement forgets it, and the fire then returns: its ringer never starts, or is silenced at once if it was
    /// starting. Once the ring is set, `.ringing` follows the activity update only if the ring is still this fire's: a
    /// stop, cancel or removal that ended it during the update already emitted its `.stopped`. The due list was read
    /// before the loop suspended on an earlier fire: an entry of an alarm replaced meanwhile, or one that another path
    /// fired meanwhile, is skipped (`Scheduler.stillDue`, I-6); one that a refresh dropped unfired meanwhile is late
    /// by now and gets `.fired` only. The fire also forgets an alert left from the alarm's previous occurrence
    /// (`alerted`): from here on a stop ends this fire's ring, if any, and nothing older.
    func fire(_ snapshot: ScheduledAlarm, occurrence: Occurrence) async {
        guard let position = index(of: snapshot.id),
              Scheduler.stillDue(occurrence, of: snapshot, in: registry.alarms[position], log: firedLog)
        else { return }
        alerted[snapshot.id] = nil
        // `.fired` goes out before the first suspension: a reconciliation interleaving with the top-up below sees the
        // occurrence fired and may complete the alarm, and its `.completed` must follow the `.fired` (§4.6, R-08).
        markFired(occurrence, at: position)
        var alarm = registry.alarms[position]
        let onTime = Scheduler.isOnTime(fire: occurrence.date, now: services.time.now, ringing: alarm.ringing)
        // §6.4: background-alive on C/D, the system's notification sound is the one sound of a chime; an alarm-grade
        // alarm rings (the Clock app's loop) and the extra notification sound is accepted.
        let chime = !foreground && Ladder.usesNotifications(alarm.delivery.rung) && !alarm.ringing.isUntilStopped
        if onTime, !chime { firing[alarm.id] = occurrence }
        if onTime, Materializer.canRepeat(alarm.schedule), Ladder.usesNotifications(alarm.delivery.rung), !Materializer.isRepeating(alarm) {
            alarm = alarm.enteringRepeatingMode()
            registry.alarms[position] = alarm
        }
        await topUp(everyRung: true)
        await updateKeepAlive()
        guard onTime, !chime else {
            await afterRing(id: alarm.id, fireDate: occurrence.date)
            return
        }
        guard isFiring(occurrence, of: alarm.id) else { return }
        if let current = ring {
            // One voice: a later fire takes the ringer from the ring in progress.
            await endRing(source: .nextOccurrence)
            await afterRing(id: current.id, fireDate: current.fireDate)
            guard isFiring(occurrence, of: alarm.id) else { return }
        }
        guard Scheduler.isOnTime(fire: occurrence.date, now: services.time.now, ringing: alarm.ringing) else {
            // Past the window by now (the process was suspended in the fire): the system rang it, a late fire (§6.1).
            firing[alarm.id] = nil
            await afterRing(id: alarm.id, fireDate: occurrence.date)
            return
        }
        let loops = alarm.ringing.isUntilStopped
        do {
            try await services.ringer.ring(alarm.asset, loop: loops, ducking: loops)
        } catch {
            firing[alarm.id] = nil
            emit(.failed(AlarmError.wrapping(error)), for: alarm.id)
            await afterRing(id: alarm.id, fireDate: occurrence.date)
            return
        }
        guard isFiring(occurrence, of: alarm.id), let current = index(of: alarm.id) else {
            await services.ringer.stop()
            return
        }
        firing[alarm.id] = nil
        guard Scheduler.isOnTime(fire: occurrence.date, now: services.time.now, ringing: alarm.ringing) else {
            // Past the window by now (the process was suspended while the ringer started): the system rang it, a late
            // fire (§6.1); the ringer just started is silenced at once.
            await services.ringer.stop()
            await afterRing(id: alarm.id, fireDate: occurrence.date)
            return
        }
        let ringing = registry.alarms[current]
        let started = Scheduler.ring(for: ringing, occurrence: occurrence, next: ringing.nextOccurrence?.date)
        ring = started
        await updateActivity(of: ringing, phase: .ringing(since: occurrence.date), staleDate: nil)
        guard ring == started else { return }
        emit(.ringing(occurrence: occurrence.index), for: alarm.id)
    }

    /// Whether the in-process fire of `occurrence` of alarm `id` still holds its record (`firing`): no stop, cancel,
    /// replacement or removal ended it meanwhile.
    private func isFiring(_ occurrence: Occurrence, of id: AlarmID) -> Bool {
        firing[id]?.isSame(as: occurrence) == true
    }

    /// Silences the ringer and clears the ring; `source` says why, `nil` for a chime that simply finished. The ring's
    /// one `.stopped(source)` goes out first, while the alarm is still registered, and only then is the ringer
    /// awaited: a call that interleaves at that suspension (the `.removed` update of the same Stop tap, another stop, a
    /// cancel) finds no ring to end, so the alarm gets its one `.stopped` before any `.cancelled` or `.completed`.
    func endRing(source: StopSource?) async {
        guard let current = ring else { return }
        ring = nil
        if let source, index(of: current.id) != nil { emit(.stopped(source), for: current.id) }
        await services.ringer.stop()
    }

    /// After a ring ended on its own (timeout, sound length, next occurrence) or a fire that rang nothing (late, a
    /// background chime, a failed ringer), at the current time: a one-shot completes and its activity shows `finished`
    /// for 15 min (§8.6); a recurring alarm shows its next occurrence. An alarm cancelled meanwhile needs nothing. Only
    /// the fire loop calls it (after a fire, at a ring's end, and for the step a report owes, `settleReported`), so its
    /// top-up is the loop's own (`topUp(everyRung:)`). It is the alarm's one step for every report made before it: the
    /// alarm's owed entries go (`owedAfterSteps`).
    func afterRing(id: AlarmID, fireDate: Date) async {
        owedAfterSteps.removeAll { $0.id == id }
        guard let position = index(of: id) else { return }
        let alarm = registry.alarms[position]
        if Reconciler.isComplete(alarm, at: services.time.now) {
            await remove(at: position, event: .completed, finished: .finished(at: fireDate),
                         dismissAfter: fireDate.addingTimeInterval(Self.dismissalGrace.seconds), clearing: false)
            await topUp(everyRung: true)
        } else {
            await showNextOccurrence(of: alarm)
        }
    }
}
