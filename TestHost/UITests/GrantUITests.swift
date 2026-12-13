import XCTest

/// Grants the test host its permissions (SPEC §13.2 P4, P6): `simctl privacy` has no notification or alarm service, so
/// the system alerts are answered here, once per simulator, before the hosted unit tests run (scheme order). On 18.2
/// one alert appears (notifications); on 26.4 a second one follows (AlarmKit, `NSAlarmKitUsageDescription` declared).
/// A simulator that already granted both shows no alert and the log alone is checked.
@MainActor
final class GrantUITests: XCTestCase {
    func testPermissionsAreGranted() {
        let app = XCUIApplication()
        app.launchArguments = ["--request-authorization"]
        app.launch()
        let answered = allowSystemAlerts(firstTimeout: 10, nextTimeout: 6)
        let granted = NSPredicate(format: "label CONTAINS %@", "authorization: authorized")
        let log = app.staticTexts["log"]
        wait(for: [expectation(for: granted, evaluatedWith: log)], timeout: 15)
        let label = log.label
        if #available(iOS 26.0, *) {
            XCTAssertTrue(label.contains("alarms: authorized"), "AlarmKit granted after \(answered) alert(s): \(label)")
        } else {
            XCTAssertTrue(label.contains("alarms: unavailable"), "no AlarmKit below iOS 26 (\(answered) alert(s)): \(label)")
        }
    }
}

/// The usage description the test host declares (`TestHost/project.yml`); the AlarmKit alert shows it, which tells
/// the two alerts apart in any locale.
let alarmKitUsageDescription = "The test host schedules alarms through AlarmKit on iOS 26."

/// Answers every springboard alert that appears with its permissive button, whatever the simulator's locale calls it:
/// the notification alert lists "Allow" last, the AlarmKit alert (recognised by the usage description) lists it first.
/// Waits `firstTimeout` for the first alert and `nextTimeout` for each next one; stops when none appears. Returns how
/// many were answered.
@MainActor
@discardableResult
func allowSystemAlerts(firstTimeout: TimeInterval, nextTimeout: TimeInterval) -> Int {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    var answered = 0
    var timeout = firstTimeout
    while answered < 4, springboard.alerts.firstMatch.waitForExistence(timeout: timeout) {
        let alert = springboard.alerts.firstMatch
        let buttons = alert.buttons
        guard buttons.count > 0 else { break }
        let isAlarmKit = alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", alarmKitUsageDescription)).count > 0
        let allow = isAlarmKit ? buttons.element(boundBy: 0) : buttons.element(boundBy: buttons.count - 1)
        guard allow.exists else { break }
        allow.tap()
        answered += 1
        timeout = nextTimeout
    }
    return answered
}
