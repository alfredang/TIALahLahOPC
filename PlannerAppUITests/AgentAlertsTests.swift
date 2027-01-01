import XCTest

/// Spec section 73: alerts and reminders from the agents as notifications of the app, and the number on its icon.
/// A sample run has no iCloud, so the app shows two made-up records itself (`-agentAlertsDemo YES`). Nothing is
/// saved, synced or sent. What Apple sends while the app is closed needs a real phone.
final class AgentAlertsTests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    private func shoot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    private func onScreen(_ part: String) -> XCUIElement {
        springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    func testAnAlertShowsAsABannerAndCountsOnTheIconUntilCEOUpdateIsOpened() {
        let app = XCUIApplication()
        // Not on CEO Update: what the CEO is looking at is seen, and is not shown as a notification.
        app.launchArguments = ["-seedSampleData", "-workforceDemo", "-agentAlertsDemo", "YES", "-openPage", "tasks"]
        app.launch()
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 8) { allow.tap() }

        XCTAssertTrue(onScreen("The hall is not confirmed").waitForExistence(timeout: 10), "the alert's sentence is on a banner")
        shoot("alerts-1-banner")

        XCUIDevice.shared.press(.home)
        let icon = springboard.icons["LahLah OPC"].firstMatch   // an iPad shows the icon twice: on the page and in the Dock
        XCTAssertTrue(icon.waitForExistence(timeout: 10), "the app's icon")
        sleep(2)
        shoot("alerts-2-badge")
        XCTAssertTrue((icon.value as? String ?? "").hasPrefix("2 "), "two on the icon: one alert and one reminder")

        // Both are in Notification Centre, each with its title, the workflow and the sentence.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.01))
            .press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.8)))
        sleep(2)
        shoot("alerts-3-list")
        XCUIDevice.shared.press(.home)

        // Opening CEO Update clears the number.
        app.activate()
        let company = app.buttons["tab.company"].firstMatch
        XCTAssertTrue(company.waitForExistence(timeout: 10), "Company tab")
        company.tap()
        sleep(2)
        shoot("alerts-4-ceo-update")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(icon.waitForExistence(timeout: 10), "the app's icon again")
        sleep(2)
        shoot("alerts-5-cleared")
        XCTAssertFalse((icon.value as? String ?? "").hasPrefix("2 "), "CEO Update was opened: the number is gone")

        // The switch in Settings.
        app.activate()
        let settings = app.buttons["tab.settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "Settings tab")
        settings.tap()
        let toggle = app.descendants(matching: .any).matching(identifier: "settings.agentAlerts").firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "the switch Alerts and reminders from your agents")
        shoot("alerts-6-settings")
    }
}
