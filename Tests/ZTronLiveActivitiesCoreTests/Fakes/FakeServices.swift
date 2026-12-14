import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// The composition of the fakes over a temporary container (SPEC §5.7, §12.1).
struct FakeServices: AlarmServices {
    let clock: FakeClockBackend
    let notifications: FakeNotifications
    let activities: FakeActivities
    let ringer: FakeRinger
    let probe: FakeProbe
    let time: FakeTimeSource
    let storageURL: URL
    let appGroupURL: URL?
    let manifest: HostManifest
    let log: CallLog

    init(storageURL: URL, manifest: HostManifest, now: Date) {
        let log = CallLog()
        self.log = log
        clock = FakeClockBackend(log: log)
        notifications = FakeNotifications(log: log)
        activities = FakeActivities(log: log)
        ringer = FakeRinger(log: log)
        probe = FakeProbe(log: log, now: now)
        time = FakeTimeSource(now: now)
        self.storageURL = storageURL
        appGroupURL = nil
        self.manifest = manifest
    }
}

/// One engine over fresh fakes and a fresh temporary container. `t0` is a Friday morning in Rome.
struct Harness {
    static let t0 = Fixtures.date(2026, 3, 27, 9, 0, in: Fixtures.rome)
    static let full = HostManifest(supportsLiveActivities: true, hasAlarmKitUsageDescription: true, hasFocusUsageDescription: true,
                                   hasAudioBackgroundMode: true, urlScheme: "ztrondemo", appGroup: nil)

    let root: URL
    let services: FakeServices
    let engine: Engine<FakeServices>

    init(manifest: HostManifest = Harness.full, now: Date = Harness.t0, calendar: Calendar = Fixtures.rome) {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ztron-engine-\(UUID().uuidString)", isDirectory: true)
        services = FakeServices(storageURL: root, manifest: manifest, now: now)
        engine = Engine(services: services, calendar: calendar)
    }

    var time: FakeTimeSource { services.time }
    var notifications: FakeNotifications { services.notifications }
    var clock: FakeClockBackend { services.clock }
    var activities: FakeActivities { services.activities }
    var ringer: FakeRinger { services.ringer }
    var probe: FakeProbe { services.probe }
    var log: CallLog { services.log }
    var store: RegistryStore { RegistryStore(storageURL: root) }

    /// A second engine over the same container and fakes: a relaunch.
    func relaunched() -> Engine<FakeServices> { Engine(services: services, calendar: Fixtures.rome) }

    /// Moves the clock to `date` with the fire loop parked at the top-up of its first fire (`pendingIdentifiers`): the
    /// occurrences due by then are in its due list and not fired yet, as when they rang on the system unseen.
    func parkTheLoop(at date: Date) async {
        notifications.pendingGate.close(parking: 1)
        time.advance(to: date)
        await notifications.pendingGate.awaitParked()
    }

    /// A one-shot an hour ahead for `send(_:thenRemoving:)`; on rung A it holds no notification slot.
    static func marker(_ id: AlarmID) -> Alarm { .countdown(id, .hours(1)).ringsUntilStopped() }

    /// Sends `update` and returns once the engine has handled it. The engine handles clock updates one at a time, in
    /// order, so `marker`, an alarm the test scheduled for this and removes from the clock right after, completes only
    /// once `update` was handled: the wait ends on that terminal event whatever `update` did, so a regression in its
    /// handling fails the test instead of hanging it, also while the fire loop is parked.
    func send(_ update: ClockBackendUpdate, thenRemoving marker: AlarmID) async {
        var events = await engine.events(of: marker).makeAsyncIterator()
        clock.send(update)
        clock.send(.removed(marker))
        while let event = await events.next(), event != .completed {}
    }

    func remove() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.appendingPathComponent("Library/Sounds").path)
        try? FileManager.default.removeItem(at: root)
    }

    /// A short PCM sound: 0.1 s at 8 kHz, distinct per `seed`.
    static func pcm(_ seed: Float = 0.25) -> AlarmSound {
        .pcm(PCMTrack.mono(sampleRate: 8_000).appending([Float](repeating: seed, count: 800)))
    }
}

/// Runs `body` on a fresh, activated harness; shuts the engine down and removes the container afterwards.
func withHarness(manifest: HostManifest = Harness.full, now: Date = Harness.t0, activate: Bool = true,
                 _ body: (Harness) async throws -> Void) async throws {
    let harness = Harness(manifest: manifest, now: now)
    defer { harness.remove() }
    if activate { await harness.engine.activate() }
    do {
        try await body(harness)
    } catch {
        await harness.engine.shutdown()
        throw error
    }
    await harness.engine.shutdown()
}

/// Reads the next event of an iterator; records an issue when the stream ended.
@discardableResult
func next(_ events: inout AsyncStream<AlarmEvent>.Iterator, sourceLocation: SourceLocation = #_sourceLocation) async -> AlarmEvent? {
    let event = await events.next()
    if event == nil { Issue.record("the event stream ended early", sourceLocation: sourceLocation) }
    return event
}

/// Reads events until `expected` arrives or the stream ends; returns everything read before it.
@discardableResult
func collect(_ events: inout AsyncStream<AlarmEvent>.Iterator, until expected: AlarmEvent,
             sourceLocation: SourceLocation = #_sourceLocation) async -> [AlarmEvent] {
    var seen: [AlarmEvent] = []
    while let event = await events.next() {
        if event == expected { return seen }
        seen.append(event)
    }
    Issue.record("the stream ended before \(expected); saw \(seen)", sourceLocation: sourceLocation)
    return seen
}

/// Reads global events until one for `id` equals `expected`.
@discardableResult
func collect(_ events: inout AsyncStream<(id: AlarmID, event: AlarmEvent)>.Iterator, until expected: AlarmEvent, of id: AlarmID,
             sourceLocation: SourceLocation = #_sourceLocation) async -> [(id: AlarmID, event: AlarmEvent)] {
    var seen: [(id: AlarmID, event: AlarmEvent)] = []
    while let pair = await events.next() {
        if pair.id == id, pair.event == expected { return seen }
        seen.append(pair)
    }
    Issue.record("the global stream ended before \(expected) of \(id)", sourceLocation: sourceLocation)
    return seen
}

/// Reads global events until the first one of `id`, whatever it is; returns everything read before it.
@discardableResult
func collect(_ events: inout AsyncStream<(id: AlarmID, event: AlarmEvent)>.Iterator, untilEventOf id: AlarmID,
             sourceLocation: SourceLocation = #_sourceLocation) async -> [(id: AlarmID, event: AlarmEvent)] {
    var seen: [(id: AlarmID, event: AlarmEvent)] = []
    while let pair = await events.next() {
        if pair.id == id { return seen }
        seen.append(pair)
    }
    Issue.record("the global stream ended before an event of \(id); saw \(seen)", sourceLocation: sourceLocation)
    return seen
}

extension Engine {
    /// Every subscriber of `id`, of the global stream and of the audibility stream, summed.
    func subscriberCount(of id: AlarmID) -> Int { bus.subscribers(of: id) + bus.globalSubscribers + bus.audibilitySubscribers }
}

extension Authorization {
    /// Every notification field authorized, the rest unavailable.
    static let notificationsOnly = Authorization(notifications: .authorized, timeSensitive: .authorized, criticalAlerts: .unavailable,
                                             alarms: .unavailable, liveActivities: .unavailable, focusStatus: .unavailable)
    static let criticalOnly = Authorization(notifications: .authorized, timeSensitive: .authorized, criticalAlerts: .authorized,
                                        alarms: .unavailable, liveActivities: .unavailable, focusStatus: .unavailable)
    static let nothing = Authorization(notifications: .denied, timeSensitive: .unavailable, criticalAlerts: .unavailable,
                                      alarms: .unavailable, liveActivities: .unavailable, focusStatus: .unavailable)
}
