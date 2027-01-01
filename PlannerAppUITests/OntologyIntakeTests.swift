import XCTest

/// Spec section 26: the intake address of the Company Ontology, `lahlahopc://ontology/add`. A run on sample data
/// keeps nothing in the Keychain, so the token is given with `-ontologyIntakeKey`. What the Keychain group does
/// between two signed apps needs a real phone.
final class OntologyIntakeTests: XCTestCase {
    /// 32 made-up bytes in base64url.
    private let key = "AwoRGB8mLTQ7QklQV15lbHN6gYiPlp2kq7K5wMfO1dw"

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

    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// Sends an address to the app that runs, as another app does. (`XCUIApplication.open` starts the app again, and a
    /// run on sample data then has an empty team.) The system may ask "Open in LahLah OPC?" first.
    private func send(_ app: XCUIApplication, _ url: URL) {
        XCUIDevice.shared.system.open(url)
        let open = springboard.buttons["Open"]
        if open.waitForExistence(timeout: 3) { open.tap() }
    }

    private func address(_ title: String, _ text: String, key: String? = nil, path: String = "ontology/add") -> URL {
        var parts = URLComponents()
        (parts.scheme, parts.host, parts.path) = ("lahlahopc", String(path.split(separator: "/")[0]), "/" + path.split(separator: "/").dropFirst().joined(separator: "/"))
        parts.queryItems = [URLQueryItem(name: "title", value: title), URLQueryItem(name: "text", value: text), URLQueryItem(name: "from", value: "LahLah Transcript")]
            + (key.map { [URLQueryItem(name: "key", value: $0)] } ?? [])
        return parts.url!
    }

    func testAPageWithTheKeyIsSavedAtOnceAndOneWithoutIsAskedAbout() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedSampleData", "-ontologyIntakeKey", key]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "the app is up")
        sleep(3)

        // With the key: no question.
        send(app, address("Meeting Minutes 2027 01", "# Test\nHello", key: key))
        XCTAssertTrue(app.alerts["Added to Company Ontology: Meeting Minutes 2027 01"].waitForExistence(timeout: 10), "a new page is added at once")
        XCTAssertTrue(app.alerts.staticTexts["From LahLah Transcript."].exists, "and the sender is named")
        shoot("intake-1-added")
        app.alerts.buttons["OK"].tap()

        // The same title again replaces the page.
        send(app, address("meeting minutes 2027 01", "# Test\nSecond", key: key))
        XCTAssertTrue(app.alerts["Updated in Company Ontology: Meeting Minutes 2027 01"].waitForExistence(timeout: 10), "the second one replaces the first")
        shoot("intake-2-updated")
        app.alerts.buttons["OK"].tap()

        // Without the key the CEO is asked, and a no saves nothing.
        send(app, address("Board notes", "Prices go up in March."))
        XCTAssertTrue(app.staticTexts["Add this page to the Company Ontology?"].waitForExistence(timeout: 10), "a page without the key is asked about")
        XCTAssertTrue(app.staticTexts["Board notes"].exists && app.staticTexts["Prices go up in March."].exists, "with its title and text")
        XCTAssertTrue(app.staticTexts["From LahLah Transcript (not verified)"].exists, "and the sender as not verified")
        shoot("intake-3-question")
        app.buttons["ontologyIntake.no"].tap()
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 3), "a no says nothing more")

        // A wrong key is asked about too; a yes saves. "Added" shows that the no before saved nothing.
        send(app, address("Board notes", "Prices go up in March.", key: "B" + key.dropFirst()))
        XCTAssertTrue(app.staticTexts["Add this page to the Company Ontology?"].waitForExistence(timeout: 10), "a wrong key is asked about")
        app.buttons["ontologyIntake.add"].tap()
        XCTAssertTrue(app.alerts["Added to Company Ontology: Board notes"].waitForExistence(timeout: 10), "a yes adds it")
        XCTAssertFalse(app.alerts.staticTexts["From LahLah Transcript."].exists, "the sender that was not verified is not named as the source")
        app.alerts.buttons["OK"].tap()

        // A page that is there: the question says its text is replaced.
        send(app, address("Board Notes", "New text."))
        XCTAssertTrue(app.staticTexts["A page with this title is there. Its text is replaced."].waitForExistence(timeout: 10), "the question says what is replaced")
        shoot("intake-4-replaces")
        app.buttons["ontologyIntake.no"].tap()

        // Anything else on the scheme does nothing.
        send(app, address("Other", "x", key: key, path: "memory/add"))
        send(app, address("Other", "x", key: key, path: "ontology/delete"))
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 3), "another host or path is ignored")
        XCTAssertFalse(app.staticTexts["Add this page to the Company Ontology?"].exists, "and asks nothing")
    }
}
