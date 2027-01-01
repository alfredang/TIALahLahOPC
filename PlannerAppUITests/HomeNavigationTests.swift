import XCTest

/// The bottom tabs and the CEO Update page: KPIs, opportunities, reminders and alerts.
/// Runs on the seeded sample data and the in-memory demo team, so nothing is saved, synced or sent.
final class HomeNavigationTests: XCTestCase {
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seedSampleData"] + extra
        app.launch()
        return app
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func text(_ app: XCUIApplication, containing part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", part, part)).firstMatch
    }

    /// A tab button in the app's own bar at the bottom.
    private func tab(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.buttons["tab.\(name.lowercased())"].firstMatch
    }

    /// Opens a page: its tab, then its name in the bar at the top of that tab.
    private func go(_ app: XCUIApplication, _ section: String, _ page: String? = nil) {
        let inBar = app.buttons["tab.\(section.lowercased())"].firstMatch
        XCTAssertTrue(inBar.waitForExistence(timeout: 10), "\(section) tab")
        inBar.tap()
        guard let page else { return }
        let button = app.segmentedControls.matching(identifier: "section.areas").buttons[page].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(page) in \(section)")
        button.tap()
    }

    /// Scrolls the page until the element can be tapped.
    private func reveal(_ app: XCUIApplication, _ target: XCUIElement) {
        for _ in 0..<5 where !(target.exists && target.isHittable) { app.swipeUp() }
    }

    /// Scrolls the page a little at a time until the element is on it. A full swipe can carry a
    /// short section past the top of a tall screen, where a lazy form drops it again.
    private func scroll(_ app: XCUIApplication, until target: XCUIElement) {
        let window = app.windows.firstMatch
        for _ in 0..<10 where !target.exists {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        }
    }

    /// Keeps a picture with the test result, and in `SHOT_DIR` when the run sets one.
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

    func testSixTabsOpenOnCEOUpdate() {
        let app = launch(["-workforceDemo"])
        XCTAssertTrue(tab(app, "Company").waitForExistence(timeout: 10))
        // The Routines tab keeps its first identifier, tab.schedules: only the name on screen changed.
        for name in ["Workforce", "Project", "Schedules", "Workflows", "Settings"] { XCTAssertTrue(tab(app, name).exists, "\(name) tab") }
        // The bar is the app's own, so six tabs show and the system adds no More tab.
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab.'")).count, 6)
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssertTrue(tab(app, "Company").isSelected)
        let areas = app.segmentedControls.matching(identifier: "section.areas").firstMatch
        XCTAssertTrue(areas.buttons["CEO Update"].isSelected)
        for page in ["Company Profile", "CEO Calendar", "CEO Notes"] { XCTAssertTrue(areas.buttons[page].exists, page) }

        go(app, "Workforce")
        for page in ["All", "Human", "Agents", "Teams", "Org chart"] {
            XCTAssertTrue(app.segmentedControls.matching(identifier: "section.areas").buttons[page].firstMatch.waitForExistence(timeout: 5), page)
        }
        go(app, "Project", "Tasks")
        XCTAssertTrue(app.navigationBars["Tasks"].waitForExistence(timeout: 5))
        XCTAssertTrue(text(app, containing: "All Tasks").exists)
        XCTAssertTrue(text(app, containing: "Submit tender proposal").exists)
        shoot("tasks")
        go(app, "Workflows", "Workflows")
        XCTAssertTrue(element(app, "workflows.onboarding").waitForExistence(timeout: 5))
        go(app, "Company", "CEO Calendar")
        XCTAssertTrue(app.navigationBars["CEO Calendar"].waitForExistence(timeout: 5))
        shoot("schedule")
        // Routines has one page since the Calendar moved to Company, so it shows no bar of pages.
        go(app, "Schedules")
        XCTAssertTrue(app.navigationBars["Scheduled Jobs"].waitForExistence(timeout: 5))
        go(app, "Project", "Projects")
        XCTAssertTrue(app.navigationBars["Projects"].waitForExistence(timeout: 5))
    }

    /// The agents page says who is Active, and the onboarding page lists the five steps (spec section 29).
    func testAgentsShowStatusAndOnboarding() {
        let app = launch(["-workforceDemo"])
        XCTAssertTrue(tab(app, "Company").waitForExistence(timeout: 10))
        go(app, "Workforce", "Agents")
        let status = element(app, "workforce.member.status.Atlas")
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(text(app, containing: "Active").exists)
        XCTAssertTrue(text(app, containing: "Not onboarded").exists)
        XCTAssertFalse(element(app, "workforce.member.You").exists, "a person is not on the Agents page")
        shoot("agents")
        go(app, "Workflows", "Workflows")
        let onboarding = element(app, "workflows.onboarding")
        XCTAssertTrue(onboarding.waitForExistence(timeout: 5))
        onboarding.tap()
        XCTAssertTrue(text(app, containing: "Company Ontology").waitForExistence(timeout: 5))
        XCTAssertTrue(text(app, containing: "Confirmation").exists)
        XCTAssertTrue(element(app, "onboarding.start.Atlas").exists)
        shoot("onboarding")
    }

    /// A team mirrored from a Mac: its people and Claude Code agents on the chart, and each agent's
    /// role, model, tools, skills and instructions on its page. The roster here is made up.
    func testMirroredTeamShowsOnTheChartWithEachAgentsConfiguration() {
        let app = launch(["-workforceRosterDemo"])
        let agents = element(app, "home.kpi.agents")
        XCTAssertTrue(agents.waitForExistence(timeout: 10))
        XCTAssertEqual(agents.label, "AI agents: 5")
        // The chart is a page of its own under Workforce; a phone turns on its side for it.
        XCTAssertFalse(element(app, "workforce.chart.Atlas").exists, "no chart on CEO Update")
        go(app, "Workforce", "Org chart")
        XCTAssertTrue(element(app, "workforce.chart.Mei Tan").waitForExistence(timeout: 10))
        for name in ["Mei Tan", "Atlas", "Nova", "Arun Pillai", "Grace Wong"] {
            XCTAssertTrue(element(app, "workforce.chart.\(name)").exists, "\(name) is on the chart")
        }
        shoot("home-roster")

        // Ten people report to Arun: the column shows five until it is opened.
        XCTAssertFalse(element(app, "workforce.chart.Omar Farid").exists)
        let more = element(app, "workforce.chart.showAll.Arun Pillai")
        reveal(app, more)
        XCTAssertEqual(more.label, "Show all 10")
        more.tap()
        XCTAssertTrue(element(app, "workforce.chart.Omar Farid").waitForExistence(timeout: 5))

        // An agent's page: role, model, instructions, tools and skills from its agent file.
        // Opened from the list, where the phone is upright again and the page has its full height.
        go(app, "Workforce", "All")
        let atlas = element(app, "workforce.member.Atlas")
        XCTAssertTrue(atlas.waitForExistence(timeout: 10))
        atlas.tap()
        let role = element(app, "workforce.member.role")
        XCTAssertTrue(role.waitForExistence(timeout: 5))
        XCTAssertEqual(role.value as? String, "Chief of Staff")
        // The tabs take a row at the top, so on the iPad's shorter sheet the summary can start below the fold.
        let summary = text(app, containing: "Owns the schedule and the morning brief.")
        scroll(app, until: summary)
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        shoot("agent-config-top")
        // The iPad shows the page as a shorter sheet, so the instructions start below the fold.
        let instructions = text(app, containing: "Keep the owner's week clear.")
        scroll(app, until: instructions)
        XCTAssertTrue(instructions.waitForExistence(timeout: 5), "the agent file's instructions")
        // The model is in the group AI Model, the tools and skills in Tools & Skills (spec section 66).
        element(app, "workforce.member.group.think").tap()
        let runsOn = text(app, containing: "runs on Claude Code on the Mac")
        scroll(app, until: runsOn)
        XCTAssertTrue(runsOn.exists, "where the agent runs")
        let model = text(app, containing: "claude-opus-5-5")
        scroll(app, until: model)
        XCTAssertTrue(model.exists, "the model")
        element(app, "workforce.member.group.capabilities").tap()
        let tools = element(app, "workforce.member.claudeTools")
        reveal(app, tools)
        XCTAssertTrue(tools.label.contains("All tools"))
        let worksWith = element(app, "workforce.member.claudeConnectors")
        reveal(app, worksWith)
        XCTAssertTrue(worksWith.label.contains("Planner, Google Calendar, Gmail"), "what it works with")
        shoot("agent-config-tools")
        let skills = element(app, "workforce.member.claudeSkills")
        reveal(app, skills)
        XCTAssertTrue(skills.label.contains("calendar-sync, morning-brief"))
        shoot("agent-config-skills")
        app.buttons["Cancel"].firstMatch.tap()

        // A person's page shows the person's title.
        go(app, "Workforce", "All")
        let grace = element(app, "workforce.member.Grace Wong")
        reveal(app, grace)
        grace.tap()
        // The page no longer says where the record comes from; the title is what it shows.
        XCTAssertTrue(text(app, containing: "Sales Executive").waitForExistence(timeout: 5))
        shoot("person")
    }

    func testHomeShowsOpportunitiesThenRemindersThenAlerts() {
        let app = launch(["-workforceDemo"])
        let agents = element(app, "home.kpi.agents")
        XCTAssertTrue(agents.waitForExistence(timeout: 10))
        XCTAssertEqual(agents.label, "AI agents: 5")
        XCTAssertEqual(element(app, "home.kpi.projects").label, "Projects: 1")
        XCTAssertEqual(element(app, "home.kpi.tasks").label, "Pending tasks: 5")
        shoot("home-top")

        // Opportunities first: what the agents on the Mac told, then the demo team's last answer to the scan.
        let lead = text(app, containing: "weekly delivery for 40")
        XCTAssertTrue(lead.exists)
        lead.tap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5), "the line opens to its report")
        app.buttons["Done"].firstMatch.tap()
        let scan = element(app, "home.scan")
        reveal(app, scan)
        XCTAssertTrue(text(app, containing: "loyalty cards").exists)
        XCTAssertEqual(scan.label, "Scan again")

        // Then Reminders, with nothing about yesterday's unticked appointment, and Alerts at the end.
        let alert = text(app, containing: "The hall is not confirmed")
        reveal(app, alert)
        XCTAssertTrue(alert.exists)
        XCTAssertTrue(text(app, containing: "Top priority: Submit tender proposal (due tomorrow)").exists)
        XCTAssertTrue(text(app, containing: "The tasting is on Saturday").exists)
        XCTAssertFalse(text(app, containing: "overdue").exists)
        XCTAssertFalse(text(app, containing: "Partner check-in").exists)
        let y = ["home.opportunities", "home.reminders", "home.alerts"].map { element(app, $0).frame.minY }
        XCTAssertEqual(y, y.sorted(), "Opportunities, Reminders, Alerts")
        shoot("home-bottom")
    }

    /// Spec section 79: a missed re-training is flagged on the agent's row and page, and the workflow shows who stands where.
    func testMissedRetrainingIsFlaggedOnTheAgent() {
        let app = launch(["-workforceDemo", "-debugTraining", "YES", "-openPage", "workflows"])
        let workflow = element(app, "workflows.retraining")
        XCTAssertTrue(workflow.waitForExistence(timeout: 10))
        shoot("retraining-workflows")
        workflow.tap()
        XCTAssertTrue(app.navigationBars["Ontology re-training"].waitForExistence(timeout: 5))
        shoot("retraining-top")
        let start = element(app, "retraining.start.Atlas")
        reveal(app, start)
        XCTAssertTrue(start.exists)
        XCTAssertTrue(text(app, containing: "Re-training missed").exists)
        shoot("retraining-agents")

        go(app, "Workforce", "Agents")
        let atlas = element(app, "workforce.member.Atlas")
        XCTAssertTrue(atlas.waitForExistence(timeout: 5))
        XCTAssertTrue(text(app, containing: "Re-training missed").exists, "the row carries the flag")
        shoot("retraining-row")
        atlas.tap()
        XCTAssertTrue(app.buttons["Re-train now"].firstMatch.waitForExistence(timeout: 5), "the page carries the flag and its button")
        shoot("retraining-agent")
    }

    func testKpiTilesOpenTeamProjectsAndTasks() {
        let app = launch(["-workforceDemo"])
        let tasks = element(app, "home.kpi.tasks")
        XCTAssertTrue(tasks.waitForExistence(timeout: 10))
        tasks.tap()
        XCTAssertTrue(app.navigationBars["Tasks"].waitForExistence(timeout: 5))
        go(app, "Company")
        element(app, "home.kpi.projects").tap()
        XCTAssertTrue(app.navigationBars["Projects"].waitForExistence(timeout: 5))
        go(app, "Company")
        element(app, "home.kpi.agents").tap()
        XCTAssertTrue(element(app, "workforce.member.Atlas").waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls.matching(identifier: "section.areas").buttons["Agents"].firstMatch.isSelected)
    }

    func testOpportunityScanAsksForAgreementThenNeedsAKey() {
        let app = launch()
        let starter = element(app, "workforce.starter")
        XCTAssertTrue(starter.waitForExistence(timeout: 10))
        XCTAssertEqual(element(app, "home.kpi.agents").label, "AI agents: 0")
        starter.tap()
        let scan = element(app, "home.scan")
        reveal(app, scan)
        XCTAssertTrue(text(app, containing: "No opportunities yet").exists)
        XCTAssertEqual(scan.label, "Ask Atlas to scan")
        scan.tap()

        // The same notice as any other task: nothing is sent before it is agreed.
        let agree = element(app, "workforce.consent.agree")
        XCTAssertTrue(agree.waitForExistence(timeout: 5))
        agree.tap()
        // No key has been added, so the run opens and says what to do next.
        XCTAssertTrue(text(app, containing: "API key in Settings").waitForExistence(timeout: 10))
    }

    func testProjectsTabListsAndAddsAProject() {
        let app = launch(["-workforceDemo", "-openProjects"])
        XCTAssertTrue(element(app, "projects.row.AI-MMS").waitForExistence(timeout: 10))
        shoot("projects")
        element(app, "projects.add").tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Website relaunch")
        app.alerts.buttons["Add"].tap()
        let row = element(app, "projects.row.Website relaunch")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.navigationBars["Website relaunch"].waitForExistence(timeout: 5))

        go(app, "Company")
        XCTAssertEqual(element(app, "home.kpi.projects").label, "Projects: 2")
    }

    func testMoreMenuOpensArchiveFeedbackAndAbout() {
        // Settings is a tab of its own now.
        let app = launch(["-openProjects"])
        let more = element(app, "app.more")
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        for page in ["Archive", "Feedback", "About"] {
            more.tap()
            let item = app.buttons[page].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "\(page) in the More menu")
            item.tap()
            XCTAssertTrue(app.navigationBars[page].waitForExistence(timeout: 5), "\(page) opens")
            app.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars[page].waitForNonExistence(timeout: 5), "\(page) closes")
        }
    }
}
