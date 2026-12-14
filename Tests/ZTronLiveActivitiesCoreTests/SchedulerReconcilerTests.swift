import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// The pure parts of the fire loop (SPEC §6.1), of reconciliation (§4.6) and the event bus.
@Suite struct SchedulerReconcilerTests {
    static let t0 = Harness.t0

    @Test func latenessAndRingDeadlines() {
        #expect(Scheduler.latenessLimit(for: .once) == .seconds(30))
        #expect(Scheduler.latenessLimit(for: .untilStopped(timeout: .minutes(2))) == .minutes(2))
        #expect(Scheduler.isOnTime(fire: Self.t0, now: Self.t0.addingTimeInterval(30), ringing: .once))
        #expect(!Scheduler.isOnTime(fire: Self.t0, now: Self.t0.addingTimeInterval(30.5), ringing: .once))
        #expect(Scheduler.isOnTime(fire: Self.t0, now: Self.t0.addingTimeInterval(119), ringing: .untilStopped(timeout: .minutes(2))))
        let alarmGrade = Build.scheduled(.countdown("a", .minutes(1)).ringsUntilStopped(timeout: .seconds(40)), asset: Build.asset)
        let fire = Build.occurrence(Self.t0.addingTimeInterval(60), 1)
        let ring = Scheduler.ring(for: alarmGrade, occurrence: fire, next: nil)
        #expect(ring == Scheduler.Ring(id: "a", occurrence: 1, fireDate: fire.date, deadline: fire.date.addingTimeInterval(40), source: .timeout))
        let chime = Scheduler.ring(for: Build.scheduled(.countdown("c", .minutes(1)), asset: Build.asset), occurrence: fire, next: nil)
        #expect(chime.deadline == fire.date.addingTimeInterval(45) && chime.source == nil)
        let capped = Scheduler.ring(for: alarmGrade, occurrence: fire, next: fire.date.addingTimeInterval(30))
        #expect(capped.deadline == fire.date.addingTimeInterval(29) && capped.source == .nextOccurrence)
        let tight = Scheduler.ring(for: alarmGrade, occurrence: fire, next: fire.date.addingTimeInterval(0.5))
        #expect(tight.deadline == fire.date && tight.source == .nextOccurrence)
        let far = Scheduler.ring(for: alarmGrade, occurrence: fire, next: fire.date.addingTimeInterval(300))
        #expect(far.deadline == fire.date.addingTimeInterval(40) && far.source == .timeout)
    }

    @Test func dueAndNextWake() {
        let a = Build.scheduled(.every("a", .minutes(1)).occurrences(3))
        let b = Build.scheduled(.countdown("b", .seconds(60)))
        let due = Scheduler.due([b, a], at: Self.t0.addingTimeInterval(120))
        #expect(due.map { "\($0.alarm.id).\($0.occurrence.index)" } == ["a.1", "b.1", "a.2"])
        let firedA = a.marking(fired: a.occurrences[0]), firedB = b.marking(fired: b.occurrences[0])
        #expect(Scheduler.due([firedA, b], at: Self.t0.addingTimeInterval(60)).map { $0.alarm.id } == ["b"])
        #expect(Scheduler.due([a], at: Self.t0).isEmpty)
        #expect(Scheduler.nextWake([a, b], ring: nil) == Self.t0.addingTimeInterval(60))
        #expect(Scheduler.nextWake([firedA, firedB], ring: nil) == Self.t0.addingTimeInterval(120))
        let ring = Scheduler.Ring(id: "b", occurrence: 1, fireDate: Self.t0, deadline: Self.t0.addingTimeInterval(5), source: nil)
        #expect(Scheduler.nextWake([a], ring: ring) == Self.t0.addingTimeInterval(5))
        #expect(Scheduler.nextWake([], ring: nil) == nil)
        #expect(Scheduler.nextWake([firedB], ring: nil) == nil)
    }

    @Test func identifierParsing() {
        #expect(Reconciler.parse("ztron.pasta.3.2") == Reconciler.Identifier(id: "pasta", occurrence: 3, burst: 2))
        #expect(Reconciler.parse("ztron.a.b.c.12.0") == Reconciler.Identifier(id: "a.b.c", occurrence: 12, burst: 0))
        #expect(Reconciler.parse("ztron.pasta.0.0") == Reconciler.Identifier(id: "pasta", occurrence: 0, burst: 0))
        #expect(Reconciler.parse("host.pasta.1.0") == nil && Reconciler.parse("ztron.pasta.1") == nil)
        #expect(Reconciler.parse("ztron.pasta.x.0") == nil && Reconciler.parse("ztron.pasta.1.y") == nil)
        #expect(Reconciler.parse("ztron..1.0") == nil && Reconciler.parse("") == nil)
    }

    @Test func deliveredDiscoveryDecisions() {
        let periodic = Build.scheduled(.every("p", .minutes(1)).occurrences(3))
        let second = periodic.occurrences[1]
        let delivered = Reconciler.Identifier(id: "p", occurrence: 2, burst: 0)
        #expect(Reconciler.firedOccurrence(for: delivered, at: second.date.addingTimeInterval(1), in: periodic, calendar: Fixtures.rome) == second)
        // A calendar trigger fires on the whole second, so a delivery up to `deliverySlack` early is this occurrence.
        #expect(Reconciler.firedOccurrence(for: delivered, at: second.date.addingTimeInterval(-0.6), in: periodic, calendar: Fixtures.rome) == second)
        #expect(Reconciler.firedOccurrence(for: delivered, at: second.date.addingTimeInterval(-1.5), in: periodic, calendar: Fixtures.rome) == nil)
        let firedSecond = periodic.marking(fired: second)
        #expect(Reconciler.firedOccurrence(for: delivered, at: second.date, in: firedSecond, calendar: Fixtures.rome)
            == nil)
        let sibling = Reconciler.Identifier(id: "p", occurrence: 2, burst: 1)
        #expect(Reconciler.firedOccurrence(for: sibling, at: second.date, in: periodic, calendar: Fixtures.rome) == nil)
        let repeating = Reconciler.Identifier(id: "p", occurrence: 0, burst: 0)
        #expect(Reconciler.firedOccurrence(for: repeating, at: second.date.addingTimeInterval(2), in: periodic, calendar: Fixtures.rome) == second)
        let burst = Build.occurrence(Self.t0, 1, ["ztron.c.1.0", "ztron.c.1.1", "ztron.c.1.2", "junk"])
        #expect(Reconciler.siblings(of: burst) == ["ztron.c.1.1", "ztron.c.1.2"])
    }

    @Test func completionAndOrphans() {
        let chime = Build.scheduled(.countdown("c", .minutes(1)))
        let fire = Self.t0.addingTimeInterval(60)
        #expect(!Reconciler.isComplete(chime, at: fire.addingTimeInterval(30)) && Reconciler.isComplete(chime, at: fire.addingTimeInterval(31)))
        #expect(Reconciler.isComplete(chime.marking(fired: chime.occurrences[0]), at: Self.t0))
        let alarmGrade = Build.scheduled(.countdown("a", .minutes(1)).ringsUntilStopped(timeout: .seconds(30)))
        #expect(!Reconciler.isComplete(alarmGrade, at: fire.addingTimeInterval(30)) && Reconciler.isComplete(alarmGrade, at: fire.addingTimeInterval(31)))
        let periodic = Build.scheduled(.every("p", .minutes(1)).occurrences(2))
        let firstFired = periodic.marking(fired: periodic.occurrences[0])
        #expect(!Reconciler.isComplete(firstFired, at: .distantFuture))
        #expect(Reconciler.isComplete(firstFired.marking(fired: periodic.occurrences[1]), at: Self.t0))
        #expect(Reconciler.isComplete(periodic.with(occurrences: []), at: Self.t0))
        #expect(Reconciler.finishDate(of: periodic, now: Self.t0) == Self.t0.addingTimeInterval(120))
        #expect(Reconciler.finishDate(of: periodic.with(occurrences: []), now: Self.t0) == Self.t0)
        let owned = Build.scheduled(.countdown("o", .minutes(1)), liveActivityID: "activity-1")
        #expect(Reconciler.orphanActivities(active: ["activity-1", "ghost"], alarms: [owned, chime]) == ["ghost"])
        let clock = Build.scheduled(.countdown("k", .minutes(1)).ringsUntilStopped(), rung: .alarmKit)
        #expect(Reconciler.missingFromClock([clock, chime], held: []).map(\.id) == ["k"])
        #expect(Reconciler.missingFromClock([clock, chime], held: ["k"]).isEmpty)
    }

    @Test func eventBusFanOut() async {
        var bus = EventBus()
        let (token, stream) = bus.subscribe(to: "a")
        let (second, other) = bus.subscribe(to: "a")
        let (globalToken, global) = bus.subscribeGlobal()
        let (audibilityToken, audibility) = bus.subscribeAudibility()
        #expect(bus.subscribers(of: "a") == 2 && bus.subscribers(of: "b") == 0 && bus.globalSubscribers == 1 && bus.audibilitySubscribers == 1)
        bus.emit(.cancelled, for: "a")
        bus.emit(.completed, for: "b")
        let value = Audibility(silentMode: .on, focus: .inactive, probedAt: Self.t0)
        bus.emit(value)
        var events = stream.makeAsyncIterator()
        var globals = global.makeAsyncIterator()
        var values = audibility.makeAsyncIterator()
        #expect(await events.next() == .cancelled)
        let first = await globals.next()
        let next = await globals.next()
        #expect(first?.id == "a" && first?.event == .cancelled && next?.id == "b" && next?.event == .completed)
        #expect(await values.next() == value)
        bus.unsubscribe(second, from: "a")
        #expect(bus.subscribers(of: "a") == 1)
        bus.unsubscribe(token, from: "zzz")
        bus.finish("a")
        #expect(bus.subscribers(of: "a") == 0)
        #expect(await events.next() == nil)
        var others = other.makeAsyncIterator()
        #expect(await others.next() == .cancelled)
        bus.unsubscribe(token, from: "a")
        bus.unsubscribeGlobal(globalToken)
        bus.unsubscribeAudibility(audibilityToken)
        #expect(bus.globalSubscribers == 0 && bus.audibilitySubscribers == 0)
        let (_, late) = bus.subscribe(to: "c")
        let (_, lateGlobal) = bus.subscribeGlobal()
        let (_, lateAudibility) = bus.subscribeAudibility()
        bus.finishAll()
        var lates = late.makeAsyncIterator()
        var lateGlobals = lateGlobal.makeAsyncIterator()
        var lateValues = lateAudibility.makeAsyncIterator()
        #expect(await lates.next() == nil && bus.subscribers(of: "c") == 0)
        let endedGlobal = await lateGlobals.next()
        #expect(endedGlobal == nil && bus.globalSubscribers == 0)
        #expect(await lateValues.next() == nil && bus.audibilitySubscribers == 0)
    }
}
