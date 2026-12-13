import XCTest

/// T-UI-1 … T-UI-4 end to end (SPEC §9, Appendix C-25) on the `--ui` screen: the toggle bound through
/// `.alarm(_:isActive:)` schedules an 8 s chime, `AlarmCountdown` counts it down, `onAlarmEvent` reports it, the chime
/// fires once and completes ("Done", toggle off); the second life is cancelled from the engine (toggle off,
/// "cancelled"); `onAudibilityChange` reports the simulator's `.unknown`; and each background → foreground cycle is
/// exactly one reconciliation (T-UI-3: `reconcileCount` counts the emissions of `audibility`, one per probe, §7.5).
/// Runs after `GrantUITests` (alphabetical order, serial scheme), so rung D is granted; rung E does the ringing.
@MainActor
final class ModifiersUITests: XCTestCase {
    func testModifiersRoundTripAndOneReconciliationPerActivation() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui"]
        app.launch()
        let toggle = app.switches["alarmToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        let countdown = app.staticTexts["countdown"]
        let lastEvent = app.staticTexts["lastEvent"]
        let audibility = app.staticTexts["audibility"]
        let reconcileCount = app.staticTexts["reconcileCount"]

        expect(audibility, "label CONTAINS 'unknown/notAuthorized'", timeout: 15)
        XCTAssertEqual(countdown.label, "--:--")

        // Life one: on → scheduled, digits; the chime fires once → Done, the toggle turns off.
        flip(toggle, to: "1")
        expect(lastEvent, "label CONTAINS 'scheduled'", timeout: 15)
        expect(countdown, "label MATCHES '.*[0-9].*'", timeout: 5)
        XCTAssertEqual(toggle.value as? String, "1")
        expect(lastEvent, "label CONTAINS 'fired 1'", timeout: 20)
        expect(lastEvent, "label CONTAINS 'completed'", timeout: 10)
        expect(countdown, "label == 'Done'", timeout: 5)
        expect(toggle, "value == '0'", timeout: 5)
        XCTAssertEqual(lastEvent.label.components(separatedBy: "fired 1").count - 1, 1, "the chime fires once: \(lastEvent.label)")
        XCTAssertEqual(lastEvent.label.components(separatedBy: "ringing 1").count - 1, 1, "one ring: \(lastEvent.label)")

        // Life two: on again → scheduled; cancelled from the engine → toggle off, "cancelled", no countdown.
        flip(toggle, to: "1")
        expect(lastEvent, "label MATCHES '.*scheduled.*scheduled.*'", timeout: 15)
        expect(countdown, "label MATCHES '.*[0-9].*'", timeout: 5)
        app.buttons["cancelButton"].tap()
        expect(lastEvent, "label CONTAINS 'cancelled'", timeout: 10)
        expect(toggle, "value == '0'", timeout: 5)
        expect(countdown, "label == '--:--'", timeout: 5)
        let count = Int(app.staticTexts["eventCount"].label.replacingOccurrences(of: "events: ", with: "")) ?? 0
        XCTAssertGreaterThanOrEqual(count, 5, "every event of every alarm was counted")

        // T-UI-3: each activation is exactly one reconciliation, whatever the number of modifiers on screen.
        for cycle in 1 ... 2 {
            let before = reconciliations(reconcileCount)
            XCUIDevice.shared.press(.home)
            _ = XCTWaiter.wait(for: [expectation(description: "the scene reaches .background")], timeout: 2)
            app.activate()
            expect(reconcileCount, "label == 'reconcile: \(before + 1)'", timeout: 15)
            _ = XCTWaiter.wait(for: [expectation(description: "a second reconciliation would show by now")], timeout: 3)
            XCTAssertEqual(reconciliations(reconcileCount), before + 1, "cycle \(cycle): exactly one reconciliation per activation")
        }
    }

    private func reconciliations(_ element: XCUIElement) -> Int {
        Int(element.label.replacingOccurrences(of: "reconcile: ", with: "")) ?? -1
    }

    private func expect(_ element: XCUIElement, _ predicate: String, timeout: TimeInterval) {
        wait(for: [expectation(for: NSPredicate(format: predicate), evaluatedWith: element)], timeout: timeout)
    }

    /// SwiftUI's `Toggle` is a switch that may wrap a second switch (iOS 17+); the innermost one takes the tap. The
    /// banner of life one's notification (rung D, presented in the foreground, §6.4) can cover the switch on a small
    /// screen (iPhone SE (3rd generation)) and swallow a tap while it leaves, so the tap is repeated until the switch
    /// reports `value` (a tap that took effect is never repeated: the switch already reports it).
    private func flip(_ toggle: XCUIElement, to value: String) {
        for _ in 0 ..< 3 {
            let inner = toggle.switches.firstMatch
            if inner.exists { inner.tap() } else { toggle.tap() }
            let flipped = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: toggle)
            if XCTWaiter.wait(for: [flipped], timeout: 5) == .completed { return }
        }
        XCTFail("the switch never reported \(value)")
    }
}
