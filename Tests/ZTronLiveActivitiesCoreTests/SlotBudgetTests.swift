import Foundation
import Testing
@testable import ZTronLiveActivitiesCore

/// T-BUD-1 (shares) and T-BUD-2 (ordering) for `SlotBudget` (SPEC D-7, R-17).
@Suite struct SlotBudgetTests {
    typealias Request = SlotBudget.Request
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let d = Span.seconds(29.5)

    static func fires(_ count: Int, from start: Date, every seconds: TimeInterval, firstIndex: Int = 1) -> [SlotBudget.Fire] {
        (0 ..< count).map { SlotBudget.Fire(index: firstIndex + $0, date: start.addingTimeInterval(Double($0) * seconds)) }
    }

    static func oneShot(_ id: AlarmID, at date: Date, ringing: Ringing = .once, duration: Span = d) -> Request {
        Request(id: id, shape: .oneShot(ringing: ringing, notificationDuration: duration), fires: [.init(index: 1, date: date)])
    }

    static func alarmGrade(_ id: AlarmID, at date: Date, timeout: Span = .minutes(2)) -> Request {
        oneShot(id, at: date, ringing: .untilStopped(timeout: timeout))
    }

    static func periodic(_ id: AlarmID, from start: Date, count: Int = 30, every: TimeInterval = 60) -> Request {
        Request(id: id, shape: .lookAhead, fires: fires(count, from: start, every: every))
    }

    // MARK: T-BUD-1 shares

    @Test(arguments: [(Span.minutes(2), Span.seconds(29.5), 5), (.minutes(2), .seconds(30), 4), (.minutes(10), .seconds(29.5), 8),
                      (.seconds(10), .seconds(29.5), 1), (.seconds(10), .zero, 8), (.zero, .seconds(2), 1), (.minutes(4), .seconds(30), 8),
                      (.seconds(236), .seconds(29.5), 8), (.seconds(235), .seconds(29.5), 8), (.seconds(206.5), .seconds(29.5), 7)])
    func burstIsCeilingOfTimeoutOverDurationCappedAtEight(timeout: Span, duration: Span, expected: Int) {
        #expect(SlotBudget.burst(timeout: timeout, notificationDuration: duration) == expected)
        #expect(SlotBudget.share(for: .untilStopped(timeout: timeout), notificationDuration: duration) == expected)
    }

    @Test func chimeShareIsOne() {
        #expect(SlotBudget.share(for: .once, notificationDuration: .zero) == 1)
        #expect(SlotBudget.share(for: .once, notificationDuration: Self.d) == 1)
    }

    @Test(arguments: [(nil, 24), (5, 5), (30, 24), (24, 24), (0, 0), (-3, 0)] as [(Int?, Int)])
    func lookAheadIsRemainingCappedAtTwentyFour(remaining: Int?, expected: Int) {
        #expect(SlotBudget.lookAhead(remaining: remaining) == expected)
    }

    @Test func constantsAndIdentifiers() {
        #expect(SlotBudget.reserved == 56 && SlotBudget.maximumBurst == 8 && SlotBudget.maximumLookAhead == 24 && SlotBudget.maximumWeekly == 7)
        #expect(SlotBudget.identifier(for: "pasta", occurrence: 3, burst: 2) == "ztron.pasta.3.2")
        #expect(SlotBudget().remaining == 56)
        #expect(SlotBudget().allocations.isEmpty && SlotBudget().exhausted.isEmpty)
        #expect(SlotBudget.plan([]).remaining == 56)
    }

    @Test func alarmGradeOneShotTakesItsBurst() throws {
        let plan = SlotBudget.plan([Self.alarmGrade("pasta", at: Self.t0)])
        let allocation = try plan.admit("pasta")
        #expect(allocation.identifiers == (0 ..< 5).map { "ztron.pasta.1.\($0)" })
        #expect(allocation.slots.map(\.date) == (0 ..< 5).map { Self.t0.addingTimeInterval(Double($0) * 29.5) })
        #expect(allocation.requested == 5 && allocation.count == 5 && allocation.burstCount == 5)
        #expect(allocation.identifiers(forOccurrence: 1).count == 5 && allocation.identifiers(forOccurrence: 2).isEmpty)
        #expect(plan.remaining == 51 && plan.exhausted.isEmpty)
    }

    @Test func chimeOneShotTakesOne() throws {
        let plan = SlotBudget.plan([Self.oneShot("tea", at: Self.t0)])
        #expect(try plan.admit("tea").identifiers == ["ztron.tea.1.0"])
        #expect(plan.remaining == 55)
    }

    @Test func weeklyTakesOnePerDayUpToSeven() throws {
        let three = Request(id: "wake", shape: .weekly, fires: Self.fires(3, from: Self.t0, every: 86_400, firstIndex: 2))
        let plan = SlotBudget.plan([three])
        #expect(try plan.admit("wake").identifiers == ["ztron.wake.2.0", "ztron.wake.3.0", "ztron.wake.4.0"])
        #expect(try plan.admit("wake").burstCount == 1)
        let nine = Request(id: "wake", shape: .weekly, fires: Self.fires(9, from: Self.t0, every: 86_400))
        #expect(SlotBudget.plan([nine]).allocation(for: "wake")?.count == 7)
        #expect(SlotBudget.plan([nine]).allocation(for: "wake")?.requested == 7)
    }

    @Test func periodicLookAheadIsCappedAtTwentyFour() {
        let plan = SlotBudget.plan([Self.periodic("p", from: Self.t0, count: 30)])
        let allocation = plan.allocation(for: "p")
        #expect(allocation?.count == 24 && allocation?.requested == 24)
        #expect(allocation?.identifiers.first == "ztron.p.1.0" && allocation?.identifiers.last == "ztron.p.24.0")
        #expect(SlotBudget.plan([Self.periodic("p", from: Self.t0, count: 5)]).allocation(for: "p")?.count == 5)
        #expect(plan.remaining == 32)
    }

    // MARK: T-BUD-2 ordering

    @Test func soonestFireDatesWinWithinLookAheads() {
        let plan = SlotBudget.plan([Self.periodic("c", from: Self.t0.addingTimeInterval(3_600)), Self.periodic("a", from: Self.t0),
                                    Self.periodic("b", from: Self.t0.addingTimeInterval(1_800))])
        #expect(plan.allocation(for: "a")?.count == 24)
        #expect(plan.allocation(for: "b")?.count == 24)
        #expect(plan.allocation(for: "c")?.count == 8)
        #expect(plan.allocations.map(\.id) == ["c", "a", "b"])
        #expect(plan.remaining == 0 && plan.exhausted.isEmpty)
        #expect(plan.allocation(for: "c")?.identifiers == (1 ... 8).map { "ztron.c.\($0).0" })
    }

    @Test func burstsShrinkBeforeLookAheadsAndNeverBelowOne() throws {
        // Three periodic alarms whose 24 look-aheads do not interleave (one-second steps, ten minutes apart).
        let periodic = (0 ..< 3).map { Self.periodic(AlarmID("p\($0)"), from: Self.t0.addingTimeInterval(Double($0 + 1) * 600), every: 1) }
        let plan = SlotBudget.plan([Self.alarmGrade("ring", at: Self.t0, timeout: .minutes(10))] + periodic)
        #expect(try plan.admit("ring").identifiers == ["ztron.ring.1.0"])
        #expect(plan.allocations.dropFirst().map(\.count) == [24, 24, 7])
        #expect(plan.remaining == 0 && plan.exhausted.isEmpty)
        let roomy = SlotBudget.plan([Self.alarmGrade("ring", at: Self.t0, timeout: .minutes(10))] + periodic.prefix(2))
        #expect(try roomy.admit("ring").count == 8)
        #expect(roomy.remaining == 0)
    }

    @Test func weeklyDaysOutrankLookAheadsAndBursts() {
        let weekly = Request(id: "w", shape: .weekly, fires: Self.fires(7, from: Self.t0.addingTimeInterval(86_400 * 30), every: 86_400))
        let plan = SlotBudget.plan([Self.periodic("p", from: Self.t0, count: 24), Self.periodic("q", from: Self.t0, count: 24),
                                    Self.alarmGrade("r", at: Self.t0), weekly])
        #expect(plan.allocation(for: "w")?.count == 7)
        #expect(plan.allocation(for: "r")?.count == 1)
        #expect((plan.allocation(for: "p")?.count ?? 0) + (plan.allocation(for: "q")?.count ?? 0) == 48)
        #expect(plan.remaining == 0)
    }

    @Test func burstElementsAreTakenSoonestFirstAcrossAlarms() {
        let fill = (0 ..< 47).map { Self.oneShot(AlarmID("c\($0)"), at: Self.t0.addingTimeInterval(Double($0))) }
        let plan = SlotBudget.plan([Self.alarmGrade("late", at: Self.t0.addingTimeInterval(120)), Self.alarmGrade("soon", at: Self.t0.addingTimeInterval(100))] + fill)
        // 49 floors leave 7 burst slots. By date: soon 129.5, late 149.5, soon 159, late 179, soon 188.5, late 208.5,
        // soon 218 — then late's 238 is out.
        #expect(plan.allocation(for: "soon")?.identifiers == (0 ..< 5).map { "ztron.soon.1.\($0)" })
        #expect(plan.allocation(for: "late")?.identifiers == (0 ..< 4).map { "ztron.late.1.\($0)" })
        #expect(plan.remaining == 0)
    }

    @Test func exhaustionOnlyAtZeroAndSoonestFloorsFirst() throws {
        let chimes = (0 ..< 56).map { Self.oneShot(AlarmID("c\($0)"), at: Self.t0.addingTimeInterval(Double($0))) }
        let full = SlotBudget.plan(chimes)
        #expect(full.remaining == 0 && full.exhausted.isEmpty)
        let soon = SlotBudget.plan(chimes + [Self.alarmGrade("ring", at: Self.t0.addingTimeInterval(-1))])
        #expect(try soon.admit("ring").identifiers == ["ztron.ring.1.0"])
        #expect(soon.exhausted == ["c55"])
        #expect(soon.allocation(for: "c55")?.isExhausted == true)
        #expect(soon.allocation(for: "c55")?.requested == 1)
        let late = SlotBudget.plan(chimes + [Self.alarmGrade("ring", at: Self.t0.addingTimeInterval(100))])
        #expect(late.exhausted == ["ring"])
        #expect(throws: AlarmError.budgetExhausted(remaining: 0)) { try late.admit("ring") }
        #expect(throws: AlarmError.budgetExhausted(remaining: 0)) { try late.admit("unknown") }
        #expect(throws: AlarmError.budgetExhausted(remaining: 56)) { try SlotBudget().admit("ring") }
    }

    @Test func tiesBreakOnIdThenOccurrence() {
        let chimes = (0 ..< 56).map { Self.oneShot(AlarmID("c\($0)"), at: Self.t0) }
        let plan = SlotBudget.plan(chimes + [Self.oneShot("b", at: Self.t0), Self.oneShot("d", at: Self.t0)])
        #expect(plan.allocation(for: "b")?.count == 1)
        #expect(plan.exhausted == ["c9", "d"])
    }

    @Test func emptyAndUnsortedRequests() {
        let none = Request(id: "done", shape: .oneShot(ringing: .once, notificationDuration: Self.d), fires: [])
        let shuffled = Request(id: "p", shape: .lookAhead, fires: Array(Self.fires(3, from: Self.t0, every: 60).reversed()))
        let plan = SlotBudget.plan([none, shuffled, Request(id: "w", shape: .weekly, fires: [])])
        #expect(plan.allocation(for: "done")?.requested == 0)
        #expect(plan.allocation(for: "done")?.isExhausted == false)
        #expect(plan.allocation(for: "done")?.burstCount == 0)
        #expect(plan.allocation(for: "w")?.count == 0 && plan.exhausted.isEmpty)
        #expect(plan.allocation(for: "p")?.identifiers == ["ztron.p.1.0", "ztron.p.2.0", "ztron.p.3.0"])
        #expect(plan.allocation(for: "p")?.slots.map(\.date) == Self.fires(3, from: Self.t0, every: 60).map(\.date))
    }

    @Test func slotsAreStrictlyIncreasingPerAlarm() {
        var rng = SplitMix64()
        for _ in 0 ..< 100 {
            var requests: [Request] = []
            for n in 0 ..< Int.random(in: 1 ... 12, using: &rng) {
                let start = Self.t0.addingTimeInterval(Double(Int.random(in: 0 ... 7_200, using: &rng)))
                switch Int.random(in: 0 ..< 3, using: &rng) {
                case 0: requests.append(Self.alarmGrade(AlarmID("a\(n)"), at: start, timeout: .seconds(Double(Int.random(in: 10 ... 600, using: &rng)))))
                case 1: requests.append(Request(id: AlarmID("w\(n)"), shape: .weekly, fires: Self.fires(Int.random(in: 1 ... 7, using: &rng), from: start, every: 86_400)))
                default: requests.append(Self.periodic(AlarmID("p\(n)"), from: start, count: Int.random(in: 1 ... 30, using: &rng)))
                }
            }
            let plan = SlotBudget.plan(requests)
            #expect(plan.remaining >= 0)
            #expect(plan.exhausted.isEmpty || plan.remaining == 0)
            for allocation in plan.allocations {
                #expect(zip(allocation.slots, allocation.slots.dropFirst()).allSatisfy { $0.date <= $1.date })
                #expect(allocation.slots.map(\.identifier).count == Set(allocation.identifiers).count)
                #expect(allocation.count <= allocation.requested)
                #expect(allocation.requested == 0 || allocation.count >= 1 || plan.remaining == 0)
            }
        }
    }
}
