import Foundation

/// Live Activities (SPEC D-9, §8.6) and the keep-alive loop (§6.4).
extension Engine {
    /// A Live Activity is requested only when the next fire is this close (F-17).
    static var activityWindow: Span { .hours(8) }
    /// A finished activity leaves the Lock Screen this long after the fire (§8.6).
    static var dismissalGrace: Span { .minutes(15) }
    /// Keep-alive starts when a `keepAlive` alarm fires within this span (§6.4).
    static var keepAliveWindow: Span { .hours(2) }

    /// The phase an alarm shows before it rings, with its stale date (§8.6): `.counting` for one-shots and weekly alarms,
    /// `.waiting` for periodic ones.
    func phase(of alarm: ScheduledAlarm, next: Occurrence) -> (phase: ActivityPhaseSnapshot, staleDate: Date) {
        guard case .periodic(let every, _, let until) = alarm.schedule else {
            return (.counting(start: alarm.scheduledAt, fire: next.date), next.date)
        }
        var total: Int?
        if case .count(let count) = until { total = max(count, 1) }
        return (.waiting(next: next.date, interval: every, occurrence: next.index, total: total), next.date)
    }

    /// D-9: requests the activity when the alarm wants one, the presenter is `.authorized`, the app is foreground and
    /// the next fire is within 8 h; otherwise defers it. On rung A the system owns the activity: nothing is requested.
    /// `announcing` emits the deferral reasons (at `schedule`); a retry at reconciliation stays silent unless the
    /// request itself fails. An alarm cancelled while the request was in flight gets its new activity ended at once.
    func requestActivity(of id: AlarmID, announcing: Bool) async {
        guard let position = index(of: id) else { return }
        let alarm = registry.alarms[position]
        guard alarm.wantsLiveActivity, alarm.delivery.rung != .alarmKit, let next = alarm.nextOccurrence else { return }
        let enabled = await services.activities.enabled()
        let now = services.time.now
        let reason: String?
        switch enabled {
        case .unavailable:
            if announcing { emit(.liveActivity(.unavailable(reason: "live activities are unavailable on this host")), for: alarm.id) }
            return
        case .authorized:
            if !foreground {
                reason = "the app is not in the foreground"
            } else if next.date.timeIntervalSince(now) > Self.activityWindow.seconds {
                reason = "the next fire is more than 8 hours away"
            } else {
                reason = nil
            }
        case .notDetermined, .denied, .provisional, .restricted:
            reason = "live activities are not authorized"
        }
        if let reason {
            if announcing { emit(.liveActivity(.deferred(reason: reason)), for: alarm.id) }
            return
        }
        let (phase, staleDate) = phase(of: alarm, next: next)
        do {
            let activityID = try await services.activities.request(alarm, phase: phase, staleDate: staleDate)
            guard let current = index(of: id) else {
                await services.activities.end(activityID, phase: nil, dismissAfter: nil)
                return
            }
            registry.alarms[current] = registry.alarms[current].with(liveActivityID: activityID)
            emit(.liveActivity(.requested(id: activityID)), for: id)
        } catch {
            emit(.liveActivity(.deferred(reason: String(describing: AlarmError.wrapping(error)))), for: alarm.id)
        }
    }

    /// Updates the alarm's activity, when it has one, and emits `.updated`.
    func updateActivity(of alarm: ScheduledAlarm, phase: ActivityPhaseSnapshot, staleDate: Date?) async {
        guard let id = alarm.liveActivityID else { return }
        await services.activities.update(id, phase: phase, staleDate: staleDate)
        emit(.liveActivity(.updated), for: alarm.id)
    }

    /// Shows the next occurrence again after a ring (periodic: `.waiting`; weekly: `.counting`).
    func showNextOccurrence(of alarm: ScheduledAlarm) async {
        guard let next = alarm.nextOccurrence else { return }
        let (phase, staleDate) = phase(of: alarm, next: next)
        await updateActivity(of: alarm, phase: phase, staleDate: staleDate)
    }

    /// Ends the alarm's activity, when it has one: `.immediate` with no phase, else `finished` kept until `dismissAfter`.
    func endActivity(of alarm: ScheduledAlarm, phase: ActivityPhaseSnapshot?, dismissAfter: Date?) async {
        guard let id = alarm.liveActivityID else { return }
        await services.activities.end(id, phase: phase, dismissAfter: dismissAfter)
        emit(.liveActivity(.ended), for: alarm.id)
    }

    /// §6.4: the silent loop plays while the scene is not active and a `keepAlive` alarm fires within 2 h; it stops
    /// when that alarm fires or is cancelled, or when the scene returns. The ringer is a no-op without the audio
    /// background mode.
    func updateKeepAlive() async {
        let now = services.time.now
        let wanted = !foreground && registry.alarms.contains { alarm in
            alarm.keepAlive && alarm.occurrences.contains { !$0.fired && $0.date.timeIntervalSince(now) <= Self.keepAliveWindow.seconds }
        }
        guard wanted != keepAliveOn else { return }
        keepAliveOn = wanted
        await services.ringer.keepAlive(wanted)
    }
}
