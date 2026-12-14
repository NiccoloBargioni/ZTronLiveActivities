import Foundation

/// Events, audibility and the observers the engine runs (SPEC §6.1, §7.5).
extension Engine {
    // MARK: Streams

    /// The alarm's events; finishes after `.cancelled` or `.completed`.
    package func events(of id: AlarmID) -> AsyncStream<AlarmEvent> {
        let (token, stream) = bus.subscribe(to: id)
        return terminating(stream) { await self.unsubscribe(token, from: id) }
    }

    /// Every alarm's events, with the alarm id; registry failures arrive under `RegistryStore.sentinelID`.
    package func events() -> AsyncStream<(id: AlarmID, event: AlarmEvent)> {
        let (token, stream) = bus.subscribeGlobal()
        return terminating(stream) { await self.unsubscribeGlobal(token) }
    }

    /// Audibility as probed at `activate()`, every reconciliation, every `schedule` and `probeAudibility()`.
    package func audibility() -> AsyncStream<Audibility> {
        let (token, stream) = bus.subscribeAudibility()
        return terminating(stream) { await self.unsubscribeAudibility(token) }
    }

    /// Probes now and emits the result (on demand, §7.5).
    package func probeAudibility() async -> Audibility {
        await probe(force: true)
    }

    /// Wraps `stream` so that a consumer going away removes its continuation from the bus.
    private func terminating<Element: Sendable>(_ stream: AsyncStream<Element>,
                                                 onTermination: @escaping @Sendable () async -> Void) -> AsyncStream<Element> {
        AsyncStream(bufferingPolicy: .bufferingNewest(EventBus.buffer)) { continuation in
            let forwarder = Task {
                for await element in stream { continuation.yield(element) }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                forwarder.cancel()
                Task { await onTermination() }
            }
        }
    }

    func unsubscribe(_ token: UUID, from id: AlarmID) { bus.unsubscribe(token, from: id) }
    func unsubscribeGlobal(_ token: UUID) { bus.unsubscribeGlobal(token) }
    func unsubscribeAudibility(_ token: UUID) { bus.unsubscribeAudibility(token) }

    func emit(_ event: AlarmEvent, for id: AlarmID) { bus.emit(event, for: id) }

    /// Probes through the service; emits when the value changed, or always when `force` (on demand).
    @discardableResult
    func probe(force: Bool) async -> Audibility {
        let value = await services.probe.probe()
        if force || value != lastAudibility { bus.emit(value) }
        lastAudibility = value
        return value
    }

    // MARK: Observers

    /// The intent mailbox (§8.5) and the clock backend's updates (§5.1), observed for the engine's lifetime.
    func startObservers() {
        observers.append(Task.detached { [self] in
            for await note in NotificationCenter.default.notifications(named: IntentMailbox.stopRequest) {
                guard let raw = note.userInfo?[IntentMailbox.idKey] as? String else { continue }
                await stopFromIntent(AlarmID(raw))
                NotificationCenter.default.post(name: IntentMailbox.stopHandled, object: nil, userInfo: [IntentMailbox.idKey: raw])
            }
        })
        observers.append(Task.detached { [self] in
            for await update in services.clock.updates { await handle(update) }
        })
    }

    /// A Stop intent reached the mailbox: the user stopped the alarm, from the Live Activity or the system alarm UI.
    func stopFromIntent(_ id: AlarmID) async {
        await withBackgroundTime("ztron.stop") { await stop(id, by: .user) }
    }

    /// `.alerting`: the system alarm rings, which is the fire of its due occurrence unless that one already fired (the
    /// in-process fire or a stop came first; `Reconciler.alertedOccurrence`, I-6): `.fired`, `.ringing`, and the engine
    /// remembers the ring, which the next stop ends with `.stopped` (rung E does not ring it); `.removed`: the user
    /// stopped or deleted it (§4.6 step 4); `.scheduled` carries no news.
    func handle(_ update: ClockBackendUpdate) async {
        switch update {
        case .scheduled:
            return
        case .alerting(let id):
            guard let position = index(of: id),
                  let occurrence = Reconciler.alertedOccurrence(of: registry.alarms[position], at: services.time.now)
            else { return }
            markFired(occurrence, at: position)
            emit(.ringing(occurrence: occurrence.index), for: id)
            alerted[id] = occurrence
            commit()
        case .removed(let id):
            guard let position = index(of: id) else { return }
            await userRemovedFromClock(at: position)
            commit()
        }
    }

    /// The system no longer holds the alarm: the user stopped it or deleted it. As at a stop, every unfired occurrence
    /// the registry holds dated at or before now counts as fired (I-6), and `.stopped(.user)` ends what was ringing:
    /// those occurrences, rung E's ring, the occurrence an in-process fire is about to ring or the system's ring an
    /// `.alerting` reported. Then `.completed`, unless the alarm was scheduled again under its id while the ringer
    /// stopped (that replacement is another alarm, R-24, and stays). An alarm removed with nothing ringing (deleted
    /// before it rang, or after a stop already ended its ring) gets `.completed` alone: never a second `.stopped` for
    /// one ring.
    func userRemovedFromClock(at position: Int) async {
        let alarm = registry.alarms[position]
        let counted = countPastAsFired(at: position, now: services.time.now)
        await endStoppedRing(of: alarm.id, source: .user, counted: counted)
        guard let current = index(of: alarm) else { return }
        await remove(at: current, event: .completed, finished: nil, dismissAfter: nil, clearing: true)
    }
}
