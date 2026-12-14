import Foundation

/// The one place state lives (SPEC §6.1): registry, budget, ladder, scheduler, events, audibility.
///
/// `AlarmCenter` (app module) fronts `Engine<SystemServices>`; Core tests build `Engine<FakeServices>`. The actor is
/// split into extensions (Appendix C-10): scheduling (`Engine+Scheduling`), slot materialisation
/// (`Engine+Materialization`), the fire loop (`Engine+Firing`), Live Activities and keep-alive (`Engine+Activities`),
/// reconciliation (`Engine+Reconciliation`), events and observers (`Engine+Observation`), permissions
/// (`Engine+Authorization`).
package actor Engine<Services: AlarmServices> {
    package let services: Services
    /// The calendar of `.clock` maths; the system calendar unless a test injects a fixed one.
    package let calendar: Calendar
    package private(set) var isActivated = false

    let store: RegistryStore
    let sounds: SoundStore
    var registry = Registry()
    var budget = SlotBudget()
    var bus = EventBus()
    /// What the engine believes about the scene (D-9): `reconcile()` and `setForeground(true)` assert the foreground,
    /// `setForeground(false)` the background. A process starts foreground; a background launch's activity requests
    /// fail with `.visibility` and are deferred like any other failure.
    var foreground = true
    var keepAliveOn = false
    var lastAudibility: Audibility?
    /// Digests of sounds prepared by placements still awaiting the system (§4.4 rule 6 spares them: the registry does
    /// not hold their alarms yet), counted per digest.
    var placing: [String: Int] = [:]
    var ring: Scheduler.Ring?
    /// Every occurrence fired since the fire loop read its current due list (I-6), which that list's entries are
    /// checked against; the loop starts it anew right before it reads each list (`handleWake`).
    var firedLog = Scheduler.FiredLog()
    /// Per alarm, the occurrence an on-time in-process fire marked fired and is about to ring on rung E (never a chime
    /// that the scene's background leaves to its notification on C/D, §6.4), until the fire sets the ring or finds it
    /// cannot ring (late by now, a failed ringer). A stop or a removal from the clock ends it like an alert (one
    /// `.stopped`, then it is forgotten), a cancel or any removal forgets it, and the fire, finding it forgotten, rings
    /// it no further: its ringer never starts, or is silenced at once if it was starting.
    var firing: [AlarmID: Occurrence] = [:]
    /// Per alarm, the occurrence whose fire AlarmKit's `.alerting` reported, rung E not ringing it: the system rings it
    /// until a stop or a removal from the clock ends it with `.stopped`, or the alarm's next in-process fire; until
    /// then reconciliation's step (1) leaves the alarm alone.
    var alerted: [AlarmID: Occurrence] = [:]
    /// The alarms a refresh reported missed occurrences of (`refreshAll`), each with its generation (`scheduledAt`), in
    /// report order: a report is half of a fire, and each owes the other half, the after-fire step (`afterRing`:
    /// complete, or show the next occurrence). The fire loop pays them at the end of a wake (`settleReported`) and
    /// wakes at once for one recorded outside a wake; `afterRing`, a stop and a removal from the clock run the step
    /// themselves and forget the alarm's entries, and a cancel that ends the alarm's ring forgets them (it needs none).
    var owedAfterSteps: [(id: AlarmID, generation: Date)] = []
    var schedulerTask: Task<Void, Never>?
    /// Whether the fire loop runs: activation's reconciliation is done (it ends before the loop starts) and no shutdown
    /// came since, so a missed occurrence a refresh finds came due while the process was alive, and the loop would have
    /// fired it late. A stop's or a cancel's top-up then reports it on every rung, as the loop's own do (`refreshAll`).
    var loopRuns: Bool { schedulerTask != nil }
    var sleeper: Task<Void, Error>?
    var observers: [Task<Void, Never>] = []
    /// The reconciliation a scene activation started and has not finished (§9.2, T-UI-3): later activations join it.
    var activation: Task<Void, Never>?

    package init(services: Services, calendar: Calendar = .autoupdatingCurrent) {
        self.services = services
        self.calendar = calendar
        store = RegistryStore(storageURL: services.storageURL)
        sounds = SoundStore(storageURL: services.storageURL)
    }

    // MARK: Lifecycle

    /// Idempotent; loads the registry, starts the scheduler and the observers, reconciles. Never prompts.
    /// An incompatible or unreadable registry file is reported as `.failed` under `RegistryStore.sentinelID`.
    package func activate() async {
        guard !isActivated else { return }
        let loaded = store.load()
        registry = loaded.registry
        if let failure = loaded.failure { emit(.failed(failure), for: RegistryStore.sentinelID) }
        isActivated = true
        services.notifications.registerCategories()
        startObservers()
        // §4.6 runs to the end before the fire loop starts: a due occurrence restored from the registry is then
        // discovered (`.fired` at its delivery date) and completed by reconciliation alone, never raced by the loop.
        await runReconciliation()
        startScheduler()
    }

    /// Stops the scheduler and the observers and finishes every event stream; `schedule` throws `.notActivated` again.
    /// Tests call it so an engine can be released; the process-wide engine never does.
    package func shutdown() {
        isActivated = false
        sleeper?.cancel()
        schedulerTask?.cancel()
        for observer in observers { observer.cancel() }
        observers = []
        schedulerTask = nil
        bus.finishAll()
    }

    /// §4.6 reconciliation on demand: the host asserts the app is foreground now, then the steps run.
    package func reconcile() async {
        foreground = true
        await runReconciliation()
    }

    /// The scene became active (§9.2): the host asserts the foreground and one §4.6 reconciliation runs per distinct
    /// activation. Every §9 modifier calls this when `scenePhase` turns `.active`, so the calls of one activation arrive
    /// together: a call that finds a reconciliation started here still in flight joins it (awaits the same task)
    /// instead of starting another; a call after it finished starts a new one. `reconcile()` always runs (Appendix C-21).
    package func sceneDidActivate() async {
        foreground = true
        if let activation {
            await activation.value
            return
        }
        let task = Task {
            await runReconciliation()
            activation = nil
        }
        activation = task
        await task.value
    }

    /// The scene's foreground state as the host observes it (P7 modifiers, §6.4 keep-alive). Leaving the foreground
    /// starts the keep-alive loop when a `keepAlive` alarm fires within 2 h; returning stops it.
    package func setForeground(_ active: Bool) async {
        foreground = active
        await updateKeepAlive()
    }

    // MARK: Tickets

    package func ticket(_ id: AlarmID) -> AlarmTicket? { index(of: id).map { Self.ticket(for: registry.alarms[$0]) } }

    package var tickets: [AlarmTicket] { registry.alarms.map(Self.ticket(for:)) }

    static func ticket(for alarm: ScheduledAlarm) -> AlarmTicket {
        let upcoming = alarm.occurrences.filter { !$0.fired }.map(\.date)
        return AlarmTicket(id: alarm.id, alarm: alarm.alarm, delivery: alarm.delivery, scheduledAt: alarm.scheduledAt,
                           nextFireDate: upcoming.first, occurrences: upcoming, liveActivityID: alarm.liveActivityID)
    }

    // MARK: Registry access

    func index(of id: AlarmID) -> Int? { registry.alarms.firstIndex { $0.id == id } }

    /// The position of `alarm`'s own generation: its id, scheduled at the same instant. After a suspension a call acts
    /// only on the alarm it found before it: a replacement placed meanwhile under the same id is another alarm (R-24).
    func index(of alarm: ScheduledAlarm) -> Int? {
        index(of: alarm.id).flatMap { registry.alarms[$0].scheduledAt == alarm.scheduledAt ? $0 : nil }
    }

    /// Writes the registry atomically and re-arms the scheduler: the end of every mutation.
    func commit() {
        do {
            try store.save(registry)
        } catch {
            emit(.failed(AlarmError.wrapping(error)), for: RegistryStore.sentinelID)
        }
        rearm()
    }

    /// Ends the alarm: its requests leave the system (`clearing`: every request, pending and delivered, after a stop or
    /// cancel by the host or the user; otherwise only the burst siblings `k > 0`, so a fired occurrence's `.0` stays as
    /// the record of the fire), its activity ends, `event` is emitted and, unless the id is being replaced (R-24: the
    /// same id lives on), its streams finish. An alert it remembered goes with it, and so does a fire of it in flight,
    /// which then rings no further (its ringer never starts, or is silenced at once if it was starting).
    func remove(at position: Int, event: AlarmEvent, finished: ActivityPhaseSnapshot?, dismissAfter: Date?, clearing: Bool,
                finishing: Bool = true) async {
        let alarm = registry.alarms[position]
        let identifiers = clearing ? alarm.requestIdentifiers : alarm.occurrences.flatMap(Reconciler.siblings(of:))
        if !identifiers.isEmpty { services.notifications.remove(identifiers: identifiers) }
        registry.alarms.remove(at: position)
        alerted[alarm.id] = nil
        firing[alarm.id] = nil
        await endActivity(of: alarm, phase: finished, dismissAfter: dismissAfter)
        emit(event, for: alarm.id)
        if finishing { bus.finish(alarm.id) }
    }

    // MARK: Background time

    /// Work started while the scene is not active runs inside `ProcessInfo.performExpiringActivity` (§6.1), which only
    /// exists on iOS and only takes a synchronous block: the block parks on a semaphore until the asynchronous work is
    /// done; the expiry call returns at once because the registry is already persisted after every mutation
    /// (Appendix C-8). On macOS the work simply runs.
    func withBackgroundTime(_ reason: String, _ work: () async -> Void) async {
        #if os(iOS)
        let background = !foreground
        let gate = DispatchSemaphore(value: 0)
        if background {
            ProcessInfo.processInfo.performExpiringActivity(withReason: reason) { expired in
                if !expired { gate.wait() }
            }
        }
        defer { if background { gate.signal() } }
        #endif
        await work()
    }
}

extension AlarmError {
    /// `error` as an `AlarmError`, or `.backend` carrying its description.
    package static func wrapping(_ error: Error) -> AlarmError {
        error as? AlarmError ?? .backend(String(describing: error))
    }
}
