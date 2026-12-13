import XCTest

/// T-SYS-5 (R-08): a notification delivered while the app is dead is discovered at the next launch as exactly one
/// `.fired`, the one-shot completes, and no pending request of it is left. Runs after the grant target (scheme order):
/// `schedule` never prompts, and a countdown on rung D needs the permission.
@MainActor
final class TerminationUITests: XCTestCase {
    func testDeliveredNotificationIsDiscoveredAfterRelaunch() throws {
        // The app must be dead at the fire date. XCUITest spends ~3 s attaching after launch and the checks below about
        // 2 s more, so the countdown is 10 s: terminated at about +5 s, delivered at about +10 s, relaunched after +17 s.
        let app = XCUIApplication()
        app.launchArguments = ["--schedule", "10"]
        app.launch()
        let log = app.staticTexts["log"]
        // `.scheduled` is emitted before the registry is written; the `ticket:` line comes after `schedule` returned,
        // so the alarm is on disk once it shows. The notification request is in the system by then too.
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "termination: scheduled notification"), evaluatedWith: log)], timeout: 15)
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "ticket: termination fires at"), evaluatedWith: log)], timeout: 10)
        _ = XCTWaiter.wait(for: [expectation(description: "the registry write settles")], timeout: 1)
        app.terminate()
        // The system delivers the notification with the app dead; relaunch well after the fire date.
        _ = XCTWaiter.wait(for: [expectation(description: "the fire date passes")], timeout: 12)

        app.launchArguments = ["--pending-count", "--dump"]
        app.launch()
        let relaunched = app.staticTexts["log"]
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "dump:"), evaluatedWith: relaunched)], timeout: 20)
        let label = relaunched.label
        XCTAssertEqual(label.components(separatedBy: "termination: fired 1").count - 1, 1, "exactly one .fired, got: \(label)")
        XCTAssertTrue(label.contains("termination: completed"), "the one-shot completes: \(label)")
        // `.fired` precedes `.completed` (§4.6): the first reconciliation runs to its end before the fire loop starts.
        if let fired = label.range(of: "termination: fired 1"), let completed = label.range(of: "termination: completed") {
            XCTAssertLessThan(fired.lowerBound, completed.lowerBound, ".fired must precede .completed: \(label)")
        }
        XCTAssertFalse(label.contains("ringing"), "a discovered fire does not ring: \(label)")
        XCTAssertTrue(label.contains("dump: tickets [] delivered [\"ztron.termination.1.0\"] pending []"),
                      "no ticket, one delivered record, nothing pending: \(label)")
        wait(for: [expectation(for: NSPredicate(format: "label == %@", "pending: 0"), evaluatedWith: app.staticTexts["pending"])], timeout: 10)
    }
}
