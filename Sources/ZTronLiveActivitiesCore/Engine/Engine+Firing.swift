import Foundation

/// The in-process fire loop (SPEC §6.1): one task that sleeps on `TimeSource` until the soonest fire or ring deadline
/// and is re-armed by every registry mutation. Rung E is layered on every rung whenever the app is alive at fire time.
extension Engine {
    func startScheduler() {
        schedulerTask = Task { await self.run() }
    }

    /// `while true { sleep(until: next); fire }`. The sleep is its own task so that `rearm()` cancels only the sleep:
    /// a cancelled sleep makes the loop compute the next wake again; cancelling the loop task ends it.
    private func run() async {
        while !Task.isCancelled {
            let wake = Scheduler.nextWake(registry.alarms, ring: ring) ?? .distantFuture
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

    /// Ends a ring whose deadline passed, fires every due occurrence, persists.
    func handleWake() async {
        let now = services.time.now
        if let ring, ring.deadline <= now {
            await endRing(source: ring.source)
            await afterRing(id: ring.id, fireDate: ring.fireDate, now: now)
        }
        for due in Scheduler.due(registry.alarms, at: now) { await fire(due.alarm, occurrence: due.occurrence, now: now) }
        commit()
    }

    /// An in-process fire: the look-ahead is topped up (D-6: an unbounded periodic alarm on C/D switches to its
    /// repeating trigger at its first on-time fire), then `.fired`; on time → rung E rings, the activity shows
    /// `.ringing`, `.ringing`; late beyond the lateness window → the system already rang, `.fired` only. The alarm may
    /// be cancelled while the ringer starts (a concurrent call into the actor): the ringer is then silenced again.
    func fire(_ snapshot: ScheduledAlarm, occurrence: Occurrence, now: Date) async {
        guard let position = index(of: snapshot.id) else { return }
        var alarm = registry.alarms[position].marking(fired: occurrence.index)
        let onTime = Scheduler.isOnTime(fire: occurrence.date, now: now, ringing: alarm.ringing)
        if onTime, Materializer.canRepeat(alarm.schedule), Ladder.usesNotifications(alarm.delivery.rung), !Materializer.isRepeating(alarm) {
            alarm = alarm.enteringRepeatingMode()
        }
        registry.alarms[position] = alarm
        // `.fired` goes out before the first suspension: a reconciliation interleaving with the top-up below sees the
        // occurrence fired and may complete the alarm, and its `.completed` must follow the `.fired` (§4.6, R-08).
        emit(.fired(occurrence: occurrence.index, at: occurrence.date), for: alarm.id)
        await topUp(at: now)
        await updateKeepAlive()
        guard onTime else {
            await afterRing(id: alarm.id, fireDate: occurrence.date, now: now)
            return
        }
        if !foreground, Ladder.usesNotifications(alarm.delivery.rung), !alarm.ringing.isUntilStopped {
            // §6.4: background-alive on C/D, the system's notification sound is the one sound of a chime; an alarm-grade
            // alarm rings (the Clock app's loop) and the extra notification sound is accepted.
            await afterRing(id: alarm.id, fireDate: occurrence.date, now: now)
            return
        }
        if let current = ring {
            // One voice: a later fire takes the ringer from the ring in progress.
            await endRing(source: .nextOccurrence)
            await afterRing(id: current.id, fireDate: current.fireDate, now: now)
        }
        let loops = alarm.ringing.isUntilStopped
        do {
            try await services.ringer.ring(alarm.asset, loop: loops, ducking: loops)
        } catch {
            emit(.failed(AlarmError.wrapping(error)), for: alarm.id)
            await afterRing(id: alarm.id, fireDate: occurrence.date, now: now)
            return
        }
        guard let current = index(of: alarm.id) else {
            await services.ringer.stop()
            return
        }
        let ringing = registry.alarms[current]
        ring = Scheduler.ring(for: ringing, occurrence: occurrence, next: ringing.nextOccurrence?.date)
        await updateActivity(of: ringing, phase: .ringing(since: occurrence.date), staleDate: nil)
        emit(.ringing(occurrence: occurrence.index), for: alarm.id)
    }

    /// Silences the ringer and clears the ring; `source` says why, `nil` for a chime that simply finished. A second
    /// caller arriving while the ringer stops finds no ring and does nothing; an alarm cancelled meanwhile gets no
    /// `.stopped` after its `.cancelled`.
    func endRing(source: StopSource?) async {
        guard let current = ring else { return }
        ring = nil
        await services.ringer.stop()
        if let source, index(of: current.id) != nil { emit(.stopped(source), for: current.id) }
    }

    /// After a ring ended on its own (timeout, sound length, next occurrence, or a late fire): a one-shot completes
    /// and its activity shows `finished` for 15 min (§8.6); a recurring alarm shows its next occurrence. An alarm
    /// cancelled meanwhile needs nothing.
    func afterRing(id: AlarmID, fireDate: Date, now: Date) async {
        guard let position = index(of: id) else { return }
        let alarm = registry.alarms[position]
        if Reconciler.isComplete(alarm, at: now) {
            await remove(at: position, event: .completed, finished: .finished(at: fireDate),
                         dismissAfter: fireDate.addingTimeInterval(Self.dismissalGrace.seconds), clearing: false)
            await topUp(at: now)
        } else {
            await showNextOccurrence(of: alarm)
        }
    }
}
