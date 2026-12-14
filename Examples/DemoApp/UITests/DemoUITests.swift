import XCTest

/// The checklist is enough (SPEC R-25, §14): the demo, built with only the Appendix D steps, asks for its permissions,
/// runs a timer that is scheduled, fires and completes, schedules and cancels a weekly-capable clock alarm, and starts
/// and stops an interval trainer — on the min (18.2) and latest (26.x) simulator legs (CI job 5).
@MainActor
final class DemoUITests: XCTestCase {
    func testTimerClockAlarmAndIntervalTrainer() {
        let app = XCUIApplication()
        app.launch()

        // Permissions: the one prompting call, then every system alert answered with its permissive button until the
        // result shows. The prompts come one after another (§6.3: notifications, AlarmKit on 26, Focus status), and the
        // system can take several seconds to raise the next one.
        app.buttons["allowButton"].tap()
        let authorization = app.staticTexts["authorization"]
        let authorized = NSPredicate(format: "label CONTAINS 'notifications: authorized'")
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline, !authorized.evaluate(with: authorization) {
            allowSystemAlerts(firstTimeout: 2, nextTimeout: 2)
        }
        expect(authorization, "label CONTAINS 'notifications: authorized'", timeout: 5)

        // Timer: a 10 s chime bound to a toggle; it is scheduled, fires and completes, and the toggle turns off.
        open(app, "Timer")
        let timerToggle = app.switches["timerToggle"]
        XCTAssertTrue(timerToggle.waitForExistence(timeout: 10))
        flip(timerToggle, to: "1")
        let timerEvents = app.staticTexts["events-demo.timer"]
        expect(timerEvents, "label CONTAINS 'scheduled'", timeout: 15)
        expect(timerEvents, "label CONTAINS 'fired 1'", timeout: 30)
        expect(timerEvents, "label CONTAINS 'completed'", timeout: 15)
        expect(timerToggle, "value == '0'", timeout: 10)
        back(app)

        // Clock alarm: scheduled programmatically five minutes ahead, then cancelled.
        open(app, "Clock alarm")
        let schedule = app.buttons["clockSchedule"]
        XCTAssertTrue(schedule.waitForExistence(timeout: 10))
        schedule.tap()
        expect(app.staticTexts["clockTicket"], "label BEGINSWITH 'rung '", timeout: 15)
        let clockEvents = app.staticTexts["events-demo.clock"]
        expect(clockEvents, "label CONTAINS 'scheduled'", timeout: 10)
        app.buttons["clockCancel"].tap()
        expect(clockEvents, "label CONTAINS 'cancelled'", timeout: 10)
        back(app)

        // Interval trainer: on, scheduled; off, cancelled.
        open(app, "Interval trainer")
        let trainer = app.switches["intervalToggle"]
        XCTAssertTrue(trainer.waitForExistence(timeout: 10))
        flip(trainer, to: "1")
        let trainerEvents = app.staticTexts["events-demo.intervals"]
        expect(trainerEvents, "label CONTAINS 'scheduled'", timeout: 15)
        flip(trainer, to: "0")
        expect(trainerEvents, "label CONTAINS 'cancelled'", timeout: 10)
    }

    private func open(_ app: XCUIApplication, _ demo: String) {
        let link = app.buttons[demo].exists ? app.buttons[demo] : app.staticTexts[demo]
        XCTAssertTrue(link.waitForExistence(timeout: 10), "the \(demo) link")
        link.tap()
    }

    /// Pops to the home list. A banner of the demo's own alarms can cover the navigation bar for a moment, so the tap
    /// is repeated until the home list (its first row, `allowButton`) is back.
    private func back(_ app: XCUIApplication) {
        let home = app.buttons["allowButton"]
        for _ in 0 ..< 3 {
            if home.exists { return }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            if home.waitForExistence(timeout: 5) { return }
        }
        XCTFail("the home list never came back")
    }

    private func expect(_ element: XCUIElement, _ predicate: String, timeout: TimeInterval) {
        wait(for: [expectation(for: NSPredicate(format: predicate), evaluatedWith: element)], timeout: timeout)
    }

    /// SwiftUI's `Toggle` may wrap a second switch (iOS 17+); the innermost one takes the tap. A notification banner of
    /// the demo's own alarms can cover the switch for a moment, so the tap is repeated until the switch reports `value`.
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

/// Answers every springboard alert that appears with its permissive button: notifications list "Allow" last; the
/// AlarmKit alert (recognised by the demo's usage description) lists it first; any other alert (the Focus status one)
/// is answered by the button labelled "Allow" when there is one. Returns how many were answered.
@MainActor
@discardableResult
func allowSystemAlerts(firstTimeout: TimeInterval, nextTimeout: TimeInterval) -> Int {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let alarmKitUsage = "Alarms Demo rings its timers and clock alarms through the system alarm on iOS 26."
    var answered = 0
    var timeout = firstTimeout
    while answered < 5, springboard.alerts.firstMatch.waitForExistence(timeout: timeout) {
        let alert = springboard.alerts.firstMatch
        let buttons = alert.buttons
        guard buttons.count > 0 else { break }
        let isAlarmKit = alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", alarmKitUsage)).count > 0
        let labelled = buttons["Allow"]
        let allow = isAlarmKit ? buttons.element(boundBy: 0) : (labelled.exists ? labelled : buttons.element(boundBy: buttons.count - 1))
        guard allow.exists else { break }
        allow.tap()
        answered += 1
        timeout = nextTimeout
    }
    return answered
}
