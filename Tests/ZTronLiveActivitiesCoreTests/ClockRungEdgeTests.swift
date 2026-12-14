import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// I-6 and D-5 at the edges of the clock rungs (T-AK, T-LAD-3), found by the P10 reviews (Appendix C-30 for the
/// first): a weekly AlarmKit alarm whose in-process fire came first, an alert that arrives before its occurrence is
/// due, clock-rung fires the app never saw (reported by clock discovery and by the refresh, also when a top-up runs
/// before reconciliation, and on the private clock rung), and a revoked rung while a clock rung became eligible.
@Suite struct ClockRungEdgeTests {
    static let t0 = Harness.t0

    /// I-6 on rung A for a weekly alarm: the in-process fire marks the due occurrence first (the usual order, C-18(d));
    /// AlarmKit's `.alerting` that follows is the same ring and must not fire the next weekday's occurrence.
    @Test func weeklyAlertingAfterTheInProcessFireIsTheSameRing() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let w: AlarmID = "w"
            var events = await h.engine.events(of: w).makeAsyncIterator()
            // t0 is Friday 2026-03-27 09:00 in Europe/Rome; the alarm rings at 09:05 on Fridays and Mondays.
            let ticket = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday, .monday).ringsUntilStopped(),
                                                     keepAlive: false, criticalAlerts: false)
            #expect(ticket.delivery.rung == .alarmKit)
            #expect(await next(&events) == .scheduled(ticket.delivery))
            h.time.advance(by: 300)
            var fired: [AlarmEvent] = []
            while let event = await events.next() {
                if case .fired = event { fired.append(event) }
                if case .ringing = event { break }
            }
            #expect(fired.count == 1)
            if case .fired(_, let date)? = fired.first { #expect(date == Harness.t0.addingTimeInterval(300)) }
            h.clock.send(.alerting(w))
            h.clock.send(.removed(w))
            var after: [AlarmEvent] = []
            while let event = await events.next() { after.append(event) }
            #expect(after == [.stopped(.user), .completed], "AlarmKit's ring of the same occurrence fires nothing new")
        }
    }

    /// An alert earlier than `deliverySlack` before the occurrence's date is not its fire: nothing fires, the
    /// occurrence stays the next fire, and the in-process fire at the date emits the one `.fired` (then rung E rings);
    /// the system's own ring of it that follows fires nothing new.
    @Test func anAlertBeforeTheOccurrenceIsDueFiresNothing() async throws {
        try await withHarness { h in
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            let k: AlarmID = "k", marker: AlarmID = "marker"
            var events = await h.engine.events(of: k).makeAsyncIterator()
            var markerEvents = await h.engine.events(of: marker).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.countdown(k, .seconds(30)).ringsUntilStopped(), keepAlive: false,
                                                     criticalAlerts: false)
            _ = try await h.engine.schedule(.countdown(marker, .hours(1)).ringsUntilStopped(), keepAlive: false,
                                            criticalAlerts: false)
            let fire = Self.t0.addingTimeInterval(30)
            h.time.advance(to: fire.addingTimeInterval(-Reconciler.deliverySlack.seconds - 0.5))
            h.clock.send(.alerting(k))
            // Updates are handled in order: once the marker's removal completes it, the early alert was handled.
            h.clock.send(.removed(marker))
            await collect(&markerEvents, until: .completed)
            #expect(await h.engine.ticket(k)?.nextFireDate == fire, "the early alert fired nothing")
            h.time.advance(to: fire)
            #expect(await collect(&events, until: .ringing(occurrence: 1))
                == [.scheduled(ticket.delivery), .fired(occurrence: 1, at: fire)])
            h.clock.send(.alerting(k))
            h.clock.send(.removed(k))
            #expect(await collect(&events, until: .completed) == [.stopped(.user)])
            #expect(h.ringer.rings.count == 1 && h.ringer.stops == 1)
        }
    }

    /// §4.6 clock discovery: AlarmKit rang a one-shot and two weekly alarms while the app was dead, and the app
    /// returns beyond their lateness window, where the refresh drops a missed occurrence and step (1) completes a
    /// missed one-shot. Each gets its one `.fired` at its date (the one-shot from clock discovery, the weekly alarms
    /// from the refresh that drops theirs); the weekly alarm the user deleted meanwhile then gets step (4)'s
    /// `.completed`, with no second `.fired` and no `.stopped(.user)`, since nothing the engine reported was ringing;
    /// an occurrence still inside its window is left to the fire loop, which rings it. A second reconciliation reports
    /// nothing (T-ENG-6).
    @Test func clockFiresTheAppNeverSawAreReportedOnceAtReconciliation() async throws {
        let h = Harness()
        defer { h.remove() }
        h.clock.set(rung: .alarmKit, authorization: .authorized)
        await h.engine.activate()
        let k: AlarmID = "k", w: AlarmID = "w", gone: AlarmID = "gone", inside: AlarmID = "inside"
        for alarm in [Alarm.countdown(k, .minutes(1)), .at(w, hour: 9, minute: 5).weekly(.friday),
                      .at(gone, hour: 9, minute: 5).weekly(.friday), .countdown(inside, .minutes(29))] {
            let ticket = try await h.engine.schedule(alarm.ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            #expect(ticket.delivery.rung == .alarmKit)
        }
        await h.engine.shutdown()
        h.clock.forget(gone)
        h.time.advance(to: Self.t0.addingTimeInterval(1_800))
        let relaunched = h.relaunched()
        var global = await relaunched.events().makeAsyncIterator()
        await relaunched.activate()
        let seen = await collect(&global, until: .ringing(occurrence: 1), of: inside)
        let friday = Self.t0.addingTimeInterval(300)
        #expect(seen.map(\.id) == [k, w, gone, k, gone, inside])
        #expect(seen.map(\.event) == [.fired(occurrence: 1, at: Self.t0.addingTimeInterval(60)),
                                      .fired(occurrence: 6, at: friday), .fired(occurrence: 6, at: friday),
                                      .completed, .completed,
                                      .fired(occurrence: 1, at: Self.t0.addingTimeInterval(1_740))])
        #expect(await relaunched.ticket(w)?.nextFireDate == Fixtures.date(2026, 4, 3, 9, 5, in: Fixtures.rome))
        await relaunched.reconcile()
        _ = try await relaunched.schedule(.countdown("marker", .minutes(1)), keepAlive: false, criticalAlerts: false)
        #expect(await global.next()?.id == "marker")
        #expect(await relaunched.tickets.map(\.id) == [w, inside, "marker"])
        await relaunched.shutdown()
    }

    /// S4: a top-up that runs before reconciliation's discovery (here the Stop action of a notification that launched
    /// the app, interleaving at reconciliation's first suspension) refreshes a weekly AlarmKit alarm whose occurrence
    /// AlarmKit rang beyond its lateness window: the refresh reports it, `.fired` at its date, before dropping it, so
    /// the ring is reported once whichever path refreshes first. Reconciliation adds nothing then, or again (T-ENG-6).
    @Test func aTopUpBeforeReconciliationReportsAMissedClockRing() async throws {
        let h = Harness()
        defer { h.remove() }
        h.clock.set(rung: .alarmKit, authorization: .authorized)
        await h.engine.activate()
        let w: AlarmID = "w", k: AlarmID = "k"
        let weekly = try await h.engine.schedule(.at(w, hour: 9, minute: 5).weekly(.friday).ringsUntilStopped(),
                                                 keepAlive: false, criticalAlerts: false)
        let chime = try await h.engine.schedule(.countdown(k, .minutes(40)), keepAlive: false, criticalAlerts: false)
        #expect(weekly.delivery.rung == .alarmKit && chime.delivery.rung == .notification)
        await h.engine.shutdown()
        let now = Self.t0.addingTimeInterval(2_400)
        h.time.advance(to: now)
        let relaunched = h.relaunched()
        var global = await relaunched.events().makeAsyncIterator()
        h.notifications.deliveredGate.close(parking: 1)
        let activating = Task { await relaunched.activate() }
        await h.notifications.deliveredGate.awaitParked()
        await relaunched.stop(k, by: .user)
        h.notifications.deliveredGate.open()
        await activating.value
        await relaunched.reconcile()
        _ = try await relaunched.schedule(.countdown("marker", .minutes(1)), keepAlive: false, criticalAlerts: false)
        let seen = await collect(&global, untilEventOf: "marker")
        #expect(seen.map(\.id) == [k, k, k, w])
        #expect(seen.map(\.event) == [.fired(occurrence: 1, at: now), .stopped(.user), .completed,
                                      .fired(occurrence: 6, at: Self.t0.addingTimeInterval(300))])
        #expect(await relaunched.ticket(w)?.nextFireDate == Fixtures.date(2026, 4, 3, 9, 5, in: Fixtures.rome))
        await relaunched.shutdown()
    }

    /// T2: clock discovery on the private clock rung B, which `Ladder.usesClock` names with A. A one-shot and a weekly
    /// alarm that rang beyond their window while the app was dead each get one `.fired` at their date at relaunch: the
    /// one-shot from clock discovery, then `.completed`; the weekly alarm from the refresh. A second reconciliation
    /// reports nothing (T-ENG-6).
    @Test func clockDiscoveryOnThePrivateClockRung() async throws {
        let h = Harness()
        defer { h.remove() }
        h.clock.set(rung: .privateClock, authorization: .unavailable)
        await h.engine.activate()
        let k: AlarmID = "k", w: AlarmID = "w"
        for alarm in [Alarm.countdown(k, .minutes(1)), .at(w, hour: 9, minute: 5).weekly(.friday)] {
            let ticket = try await h.engine.schedule(alarm.ringsUntilStopped(), keepAlive: false, criticalAlerts: false)
            #expect(ticket.delivery.rung == .privateClock)
        }
        await h.engine.shutdown()
        h.time.advance(to: Self.t0.addingTimeInterval(1_800))
        let relaunched = h.relaunched()
        var global = await relaunched.events().makeAsyncIterator()
        await relaunched.activate()
        await relaunched.reconcile()
        _ = try await relaunched.schedule(.countdown("marker", .minutes(1)), keepAlive: false, criticalAlerts: false)
        let seen = await collect(&global, untilEventOf: "marker")
        #expect(seen.map(\.id) == [k, w, k])
        #expect(seen.map(\.event) == [.fired(occurrence: 1, at: Self.t0.addingTimeInterval(60)),
                                      .fired(occurrence: 6, at: Self.t0.addingTimeInterval(300)), .completed])
        #expect(await relaunched.tickets.map(\.id) == [w, "marker"])
        await relaunched.shutdown()
    }

    /// D-5: an alarm whose rung is no longer eligible moves to the highest rung reconciliation can materialise. A clock
    /// rung that became eligible meanwhile is not one: reconciliation schedules no clock alarm, so the alarm would sit on
    /// rung A with no system alarm behind it, and step (4) would complete it as deleted by the user.
    @Test func revokedNotificationsNeverDegradeOntoAClockRung() async throws {
        try await withHarness { h in
            let d: AlarmID = "d"
            var events = await h.engine.events(of: d).makeAsyncIterator()
            let ticket = try await h.engine.schedule(.countdown(d, .minutes(10)).ringsUntilStopped(), keepAlive: false,
                                                     criticalAlerts: false)
            #expect(ticket.delivery.rung == .notification)
            #expect(await next(&events) == .scheduled(ticket.delivery))
            h.clock.set(rung: .alarmKit, authorization: .authorized)
            h.notifications.set(.nothing)
            await h.engine.reconcile()
            #expect(await next(&events) == .degraded(from: .notification, to: .inProcessOnly, reason: "the rung is no longer eligible"))
            #expect(await h.engine.ticket(d)?.delivery.rung == .inProcessOnly)
            #expect(h.clock.held.isEmpty && h.notifications.pending.isEmpty)
        }
    }
}
