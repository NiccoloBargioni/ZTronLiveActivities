import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-ENG-6 (SPEC R-08, §4.6): relaunch discovery, idempotence, the clock comparison, degradation of revoked rungs,
/// registry and sound-store failures, the intent mailbox.
@Suite struct ReconciliationTests {
    static let t0 = Harness.t0

    @Test func relaunchDiscoversDeliveredNotificationsExactlyOnce() async throws {
        let h = Harness()
        defer { h.remove() }
        await h.engine.activate()
        let chime: AlarmID = "chime", alarm: AlarmID = "alarm", periodic: AlarmID = "periodic"
        _ = try await h.engine.schedule(.countdown(chime, .minutes(10)), keepAlive: false, criticalAlerts: false)
        _ = try await h.engine.schedule(.countdown(alarm, .minutes(10)).ringsUntilStopped(timeout: .seconds(10)), keepAlive: false, criticalAlerts: false)
        _ = try await h.engine.schedule(.every(periodic, .seconds(30)).occurrences(10), keepAlive: false, criticalAlerts: false)
        await h.engine.shutdown()
        let fire = Self.t0.addingTimeInterval(600)
        h.notifications.deliver("ztron.chime.1.0", at: fire)
        h.notifications.deliver("ztron.alarm.1.0", at: fire)
        h.notifications.deliver("ztron.alarm.1.1", at: fire.addingTimeInterval(2))
        h.notifications.deliver("ztron.periodic.1.0", at: Self.t0.addingTimeInterval(30))
        h.notifications.deliver("ztron.periodic.2.0", at: Self.t0.addingTimeInterval(60))
        h.time.advance(to: Self.t0.addingTimeInterval(900))
        let relaunched = h.relaunched()
        var global = await relaunched.events().makeAsyncIterator()
        await relaunched.activate()
        var seen: [(id: AlarmID, event: AlarmEvent)] = []
        for _ in 0 ..< 7 { if let pair = await global.next() { seen.append(pair) } }
        #expect(seen.map(\.id) == [chime, alarm, periodic, periodic, chime, alarm, periodic])
        #expect(seen.map(\.event) == [.fired(occurrence: 1, at: fire), .fired(occurrence: 1, at: fire),
                                       .fired(occurrence: 1, at: Self.t0.addingTimeInterval(30)), .fired(occurrence: 2, at: Self.t0.addingTimeInterval(60)),
                                       .completed, .completed, .completed])
        #expect(h.notifications.removals.contains((1 ... 4).map { "ztron.alarm.1.\($0)" }))
        #expect(h.notifications.delivered.contains("ztron.chime.1.0"))
        #expect(await relaunched.tickets.isEmpty && h.store.load().registry.alarms.isEmpty)
        await relaunched.reconcile()
        _ = try await relaunched.schedule(.countdown("marker", .minutes(1)), keepAlive: false, criticalAlerts: false)
        let marker = await global.next()
        #expect(marker?.id == "marker")
        await relaunched.shutdown()
    }

    @Test func reconciliationIsIdempotentAndRestoresMissingRequests() async throws {
        try await withHarness { h in
            let c: AlarmID = "c", p: AlarmID = "p"
            _ = try await h.engine.schedule(.countdown(c, .minutes(10)).ringsUntilStopped(timeout: .seconds(10)), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.every(p, .seconds(30)).occurrences(10), keepAlive: false, criticalAlerts: false)
            var global = await h.engine.events().makeAsyncIterator()
            let bytes = try Data(contentsOf: h.store.url)
            let added = h.notifications.added.count
            await h.engine.reconcile()
            await h.engine.reconcile()
            #expect(try Data(contentsOf: h.store.url) == bytes && h.notifications.added.count == added)
            h.notifications.drop(["ztron.p.3.0", "ztron.c.1.2"])
            await h.engine.reconcile()
            #expect(h.notifications.added.count == added + 2 && h.notifications.pending.count == 15)
            #expect(h.notifications.spec("ztron.c.1.2")?.trigger == .at(Self.t0.addingTimeInterval(604)))
            #expect(try Data(contentsOf: h.store.url) == bytes)
            _ = try await h.engine.schedule(.countdown("marker", .minutes(1)), keepAlive: false, criticalAlerts: false)
            let marker = await global.next()
            #expect(marker?.id == "marker")
        }
    }

    @Test func missedOneShotsCompleteAndRingingOnesWait() async throws {
        let h = Harness()
        defer { h.remove() }
        await h.engine.activate()
        _ = try await h.engine.schedule(.countdown("missed", .minutes(1)), keepAlive: false, criticalAlerts: false)
        await h.engine.shutdown()
        h.time.advance(to: Self.t0.addingTimeInterval(91))
        let relaunched = h.relaunched()
        var events = await relaunched.events(of: "missed").makeAsyncIterator()
        await relaunched.activate()
        #expect(await next(&events) == .completed)
        #expect(h.activities.ends.isEmpty)
        let ringing: AlarmID = "ringing"
        var ringingEvents = await relaunched.events(of: ringing).makeAsyncIterator()
        _ = try await relaunched.schedule(.countdown(ringing, .minutes(1)).ringsUntilStopped(timeout: .minutes(1)), keepAlive: false, criticalAlerts: false)
        h.time.advance(by: 60)
        await collect(&ringingEvents, until: .ringing(occurrence: 1))
        await relaunched.reconcile()
        #expect(await relaunched.ticket(ringing) != nil && h.ringer.stops == 0)
        await relaunched.shutdown()
    }

    @Test func clockComparisonAndUpdates() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let a: AlarmID = "a", c: AlarmID = "c", d: AlarmID = "d"
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            var cEvents = await h.engine.events(of: c).makeAsyncIterator()
            var dEvents = await h.engine.events(of: d).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(a, .seconds(30)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(c, .hours(1)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(d, .minutes(1)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            h.clock.send(.scheduled(a))
            h.clock.send(.alerting("unknown"))
            h.clock.send(.removed("unknown"))
            h.time.advance(by: 29.5)
            h.clock.send(.alerting(a))
            await collect(&aEvents, until: .fired(occurrence: 1, at: Self.t0.addingTimeInterval(30)))
            #expect(await next(&aEvents) == .ringing(occurrence: 1))
            h.clock.send(.alerting(a))
            h.clock.send(.removed(a))
            #expect(await next(&aEvents) == .stopped(.user))
            #expect(await next(&aEvents) == .completed)
            #expect(await aEvents.next() == nil && h.ringer.rings.isEmpty)
            h.clock.forget(c)
            h.clock.state.modify { $0.listsIDs = false }
            await h.engine.reconcile()
            #expect(await h.engine.ticket(c) != nil)
            h.clock.state.modify { $0.listsIDs = true }
            await h.engine.reconcile()
            await collect(&cEvents, until: .completed)
            #expect(await cEvents.next() == nil && h.activities.ends.isEmpty)
            h.time.advance(by: 60)
            await collect(&dEvents, until: .ringing(occurrence: 1))
            h.clock.send(.alerting(d))
            h.clock.send(.removed(d))
            #expect(await next(&dEvents) == .stopped(.user))
            #expect(await next(&dEvents) == .completed)
            #expect(h.ringer.stops == 1 && h.ringer.rings.count == 1)
            #expect(await h.engine.tickets.isEmpty)
        }
    }

    @Test func revokedRungsDegradeAtReconciliation() async throws {
        try await withHarness { h in
            let d: AlarmID = "d", a: AlarmID = "a"
            var dEvents = await h.engine.events(of: d).makeAsyncIterator()
            var aEvents = await h.engine.events(of: a).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(d, .minutes(2)), keepAlive: false, criticalAlerts: false)
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            _ = try await h.engine.schedule(.countdown(a, .minutes(5)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            await collect(&dEvents, until: .scheduled(Ladder.delivery(rung: .notification, authorization: .notificationsOnly, asset: .system, burstCount: 1, materialized: 1)))
            await collect(&aEvents, until: .scheduled(Ladder.delivery(rung: .alarmKit, authorization: .notificationsOnly, asset: .system, burstCount: 0, materialized: 1)))
            h.notifications.set(.nothing)
            h.clock.set(rung: .alarmKit, authorization: .denied)
            h.clock.state.modify { $0.cancelFailure = PlainFailure(text: "gone") }
            await h.engine.reconcile()
            #expect(await next(&dEvents) == .degraded(from: .notification, to: .inProcessOnly, reason: "the rung is no longer eligible"))
            #expect(await next(&aEvents) == .degraded(from: .alarmKit, to: .inProcessOnly, reason: "the rung is no longer eligible"))
            #expect(h.notifications.pending.isEmpty && h.clock.cancelled == [a])
            let dRung = await h.engine.ticket(d)?.delivery.rung
            let aRung = await h.engine.ticket(a)?.delivery.rung
            #expect(dRung == .inProcessOnly && aRung == .inProcessOnly)
            #expect(h.store.load().registry.alarms.map(\.alarmKitID) == [nil, nil])
            h.time.advance(by: 120)
            #expect(await next(&dEvents) == .fired(occurrence: 1, at: Self.t0.addingTimeInterval(120)))
            h.notifications.set(.notificationsOnly)
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let b: AlarmID = "b"
            var bEvents = await h.engine.events(of: b).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(b, .minutes(5)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            await collect(&bEvents, until: .scheduled(Ladder.delivery(rung: .alarmKit, authorization: .notificationsOnly, asset: .system, burstCount: 0, materialized: 1)))
            h.clock.set(rung: .alarmKit, authorization: .denied)
            await h.engine.reconcile()
            #expect(await next(&bEvents) == .degraded(from: .alarmKit, to: .notification, reason: "the rung is no longer eligible"))
            #expect(h.notifications.pending.count == 8 && h.clock.cancelled == [a, b])
            #expect(await h.engine.ticket(b)?.delivery.burstCount == 8)
        }
    }

    @Test func rematerialisationFailuresAndExhaustionAreReported() async throws {
        try await withHarness { h in
            let id: AlarmID = "p"
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.engine.schedule(.every(id, .seconds(30)).occurrences(5), keepAlive: false, criticalAlerts: false)
            await collect(&events, until: .scheduled(Ladder.delivery(rung: .notification, authorization: .notificationsOnly, asset: .system, burstCount: 1, materialized: 5)))
            h.notifications.drop(["ztron.p.2.0"])
            h.notifications.failAdds(with: PlainFailure(text: "boom"))
            await h.engine.reconcile()
            #expect(await next(&events) == .failed(.backend("PlainFailure(text: \"boom\")")))
            #expect(h.notifications.pending.count == 4)
            h.notifications.failAdds(with: nil)
            await h.engine.reconcile()
            #expect(h.notifications.pending.count == 5)
        }
        try await withHarness { h in
            for n in 1 ... 55 {
                _ = try await h.engine.schedule(.countdown(AlarmID("c\(n)"), .minutes(Double(n))), keepAlive: false, criticalAlerts: false)
            }
            let far: AlarmID = "far"
            var farEvents = await h.engine.events(of: far).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(far, .hours(2)), keepAlive: false, criticalAlerts: false)
            await collect(&farEvents, until: .scheduled(Ladder.delivery(rung: .notification, authorization: .notificationsOnly, asset: .system, burstCount: 1, materialized: 1)))
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            _ = try await h.engine.schedule(.countdown("a", .minutes(1)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            h.clock.set(rung: .alarmKit, authorization: .denied)
            await h.engine.reconcile()
            #expect(await next(&farEvents) == .failed(.budgetExhausted(remaining: 0)))
            #expect(h.notifications.pending.count == 56 && !h.notifications.pending.contains("ztron.far.1.0"))
            #expect(await h.engine.ticket(far)?.delivery.materializedOccurrences == 0)
        }
    }

    @Test func registryFailuresReachTheGlobalStream() async throws {
        try await withHarness(activate: false) { h in
            try FileManager.default.createDirectory(at: h.store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(#"{"version": 2, "alarms": []}"#.utf8).write(to: h.store.url)
            var global = await h.engine.events().makeAsyncIterator()
            await h.engine.activate()
            let failure = await global.next()
            #expect(failure?.id == RegistryStore.sentinelID && failure?.event == .failed(.registryIncompatible(version: 2)))
            _ = try await h.engine.schedule(.countdown("after", .minutes(1)), keepAlive: false, criticalAlerts: false)
            #expect(h.store.load().registry.alarms.map(\.id) == ["after"])
        }
        try await withHarness(activate: false) { h in
            let parent = h.store.url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("file".utf8).write(to: parent)
            var global = await h.engine.events().makeAsyncIterator()
            await h.engine.activate()
            let write = await global.next()
            #expect(write?.id == RegistryStore.sentinelID)
            guard case .failed(.backend(let text))? = write?.event else { Issue.record("expected a backend failure, got \(String(describing: write))"); return }
            #expect(text.hasPrefix("writing the registry: "))
            let ticket = try await h.engine.schedule(.countdown("volatile", .minutes(1)), keepAlive: false, criticalAlerts: false)
            #expect(ticket.delivery.rung == .notification)
            let error = await #expect(throws: AlarmError.self) {
                try await h.engine.schedule(.countdown("pcm", .minutes(1)).sound(Harness.pcm()), keepAlive: false, criticalAlerts: false)
            }
            guard case .backend? = error else { Issue.record("expected backend, got \(String(describing: error))"); return }
        }
    }

    /// A reconciliation interleaving with a placement (the app comes to the foreground, or `activate()` is still
    /// reconciling, while `schedule` awaits the system) must spare the sound the placement just prepared: the
    /// registry does not hold the alarm yet, so the engine keeps the digests of placements in flight (P6, the E-2
    /// probe found `Library/Sounds` emptied under a rung-A alarm scheduled right after `activate()`).
    @Test func soundGarbageCollectionSparesPlacementsInFlight() async throws {
        try await withHarness { h in
            h.notifications.addGate.close(parking: 1)
            let placing = Task { try await h.engine.schedule(.countdown("pcm", .minutes(1)).sound(Harness.pcm()), keepAlive: false, criticalAlerts: false) }
            await h.notifications.addGate.awaitParked()
            await h.engine.reconcile()
            h.notifications.addGate.open()
            let ticket = try await placing.value
            guard case .prepared(let asset) = ticket.alarm.sound else { Issue.record("expected a prepared asset"); return }
            let store = SoundStore(storageURL: h.root)
            #expect(store.exists(store.notificationURL(for: asset.digest)) && store.exists(store.playbackURL(for: asset.digest)))
            // Once placed, the alarm itself keeps the files; a cancelled alarm's files go at the next reconciliation.
            await h.engine.reconcile()
            #expect(store.exists(store.notificationURL(for: asset.digest)) && store.exists(store.playbackURL(for: asset.digest)))
            await h.engine.cancel("pcm")
            await h.engine.reconcile()
            #expect(!store.exists(store.notificationURL(for: asset.digest)) && !store.exists(store.playbackURL(for: asset.digest)))
        }
    }

    @Test func soundGarbageCollectionRunsAtReconciliation() async throws {
        try await withHarness { h in
            let ticket = try await h.engine.schedule(.countdown("pcm", .minutes(1)).sound(Harness.pcm()), keepAlive: false, criticalAlerts: false)
            guard case .prepared(let asset) = ticket.alarm.sound else { Issue.record("expected a prepared asset"); return }
            let store = SoundStore(storageURL: h.root)
            let junkNotification = store.notificationURL(for: "ffffffffffffffff")
            let junkPlayback = store.playbackURL(for: "eeeeeeeeeeeeeeee")
            try Data([1, 2, 3]).write(to: junkNotification)
            try Data([1, 2, 3]).write(to: junkPlayback)
            await h.engine.reconcile()
            #expect(!store.exists(junkNotification) && !store.exists(junkPlayback))
            #expect(store.exists(store.notificationURL(for: asset.digest)) && store.exists(store.playbackURL(for: asset.digest)))
            try Data([1, 2, 3]).write(to: junkNotification)
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: store.notificationDirectory.path)
            var global = await h.engine.events().makeAsyncIterator()
            await h.engine.reconcile()
            let failure = await global.next()
            #expect(failure?.id == RegistryStore.sentinelID)
            guard case .failed(.backend(let text))? = failure?.event else { Issue.record("expected a backend failure, got \(String(describing: failure))"); return }
            #expect(text.hasPrefix("removing ztron-ffffffffffffffff.caf"))
        }
    }

    @Test func intentMailboxStopsTheAlarmAsTheUser() async throws {
        try await withHarness { h in
            let id = AlarmID("intent-\(UUID().uuidString)")
            var events = await h.engine.events(of: id).makeAsyncIterator()
            _ = try await h.engine.schedule(.countdown(id, .minutes(1)).ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            h.time.advance(by: 60)
            await collect(&events, until: .ringing(occurrence: 1))
            let handled = NotificationCenter.default.notifications(named: IntentMailbox.stopHandled)
            let replies = handled.makeAsyncIterator()
            NotificationCenter.default.post(name: IntentMailbox.stopRequest, object: nil)
            NotificationCenter.default.post(name: IntentMailbox.stopRequest, object: nil, userInfo: [IntentMailbox.idKey: id.rawValue])
            while let reply = await replies.next() {
                if reply.userInfo?[IntentMailbox.idKey] as? String == id.rawValue { break }
            }
            #expect(await next(&events) == .stopped(.user))
            #expect(await next(&events) == .completed)
            #expect(h.ringer.stops == 1 && h.notifications.pending.isEmpty)
        }
    }
}
