import XCTest

/// Grants notification permission to the test host (SPEC §13.2 P4): `simctl privacy` has no notification service, so the
/// system alert is answered here, once per simulator, before the hosted unit tests run (scheme order).
@MainActor
final class GrantUITests: XCTestCase {
    func testNotificationPermissionIsGranted() {
        let app = XCUIApplication()
        app.launchArguments = ["--request-authorization"]
        app.launch()
        allowNotificationsIfAsked(timeout: 10)
        let granted = NSPredicate(format: "label CONTAINS %@", "authorization: authorized")
        let logged = expectation(for: granted, evaluatedWith: app.staticTexts["log"])
        wait(for: [logged], timeout: 15)
    }
}

/// Answers the notification permission alert with its permissive (last) button, whatever the simulator's locale calls it.
@MainActor
func allowNotificationsIfAsked(timeout: TimeInterval) {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let alert = springboard.alerts.firstMatch
    guard alert.waitForExistence(timeout: timeout) else { return }
    let buttons = alert.buttons
    let allow = buttons.element(boundBy: max(buttons.count - 1, 0))
    if allow.exists { allow.tap() }
}
