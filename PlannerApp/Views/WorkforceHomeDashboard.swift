import SwiftUI
import SwiftData

/// One line of the Reminders section of CEO Update.
struct KeyReminder: Identifiable {
    enum Tone { case today, priority, upcoming }
    let id: Int
    var tone: Tone
    var text: String
    /// The tab that shows what the line is about.
    var target: AppNavigator.Tab
}

/// Builds the reminders on the device from the planner's own items. No model is asked.
/// Only what is ahead (spec section 49): a date that has passed is not a reminder any more, so nothing here counts what is overdue.
enum KeyReminders {
    static func build(from items: [PlannerItem], owner: String, now: Date = Date(),
                      calendar: Calendar = .current, limit: Int = 5) -> [KeyReminder] {
        // The owner's own open work: delegated items belong to someone else's queue.
        let mine = items.filter {
            $0.isWork && !$0.isDone && !$0.isArchived && !$0.isCancelled && $0.isMine(ownerName: owner)
        }
        var lines: [KeyReminder] = []
        var used = Set<UUID>()
        func add(_ tone: KeyReminder.Tone, _ text: String, _ target: AppNavigator.Tab) {
            guard lines.count < limit else { return }
            lines.append(KeyReminder(id: lines.count, tone: tone, text: text, target: target))
        }
        func byDate(_ a: PlannerItem, _ b: PlannerItem) -> Bool { (a.date ?? .distantFuture) < (b.date ?? .distantFuture) }

        let today = mine.filter { item in
            guard !used.contains(item.id), let date = item.date else { return false }
            return calendar.isDate(date, inSameDayAs: now)
        }.sorted(by: byDate)
        // One that is over is no reminder any more.
        let appointments = today.filter { $0.isAppointment && !$0.isMissed }
        if let next = appointments.first {
            add(.today, "Today\(time(next.date, calendar: calendar)): \(next.title)", .schedule)
            if appointments.count > 1 {
                add(.today, "\(appointments.count - 1) more today: \(names(appointments.dropFirst().map(\.title)))", .schedule)
            }
        }
        let dueToday = today.filter { $0.kind == .task }
        if !dueToday.isEmpty { add(.today, "Due today: \(names(dueToday.map(\.title)))", .tasks) }
        used.formUnion(today.map(\.id))

        let urgent = mine.filter { !used.contains($0.id) && $0.kind == .task && $0.priority >= .high }
        let top = urgent.sorted { (a: PlannerItem, b: PlannerItem) -> Bool in
            if a.priority != b.priority { return a.priority > b.priority }
            return byDate(a, b)
        }
        if !top.isEmpty {
            // Critical first, then high; a due date that is still ahead is said in the line.
            let titles: [String] = top.map { item in
                guard let date = item.date, date > now else { return item.title }
                return "\(item.title) (due \(day(date, now: now, calendar: calendar).lowercasedFirst))"
            }
            add(.priority, "Top priority: \(names(titles))", .tasks)
            used.formUnion(top.map(\.id))
        }

        // The appointments of the next seven days. A to-do of ordinary priority waits on the Tasks page until its day.
        let horizon = calendar.date(byAdding: .day, value: 8, to: calendar.startOfDay(for: now)) ?? now
        let upcoming = mine.filter { item in
            guard item.isAppointment, !used.contains(item.id), let date = item.date else { return false }
            return date > now && date < horizon
        }.sorted(by: byDate)
        // The evenings of one course are one line, with the first of them.
        var series: [String] = []
        for item in upcoming where !series.contains(item.title.lowercased()) {
            guard let date = item.date else { continue }
            series.append(item.title.lowercased())
            let more = upcoming.filter { $0.title.lowercased() == item.title.lowercased() }.count - 1
            add(.upcoming, "\(day(date, now: now, calendar: calendar))\(time(date, calendar: calendar)): \(item.title)\(more > 0 ? " (+\(more) more)" : "")", .schedule)
        }
        return lines
    }

    private static func isDateOnly(_ date: Date, calendar: Calendar) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return parts.hour == 0 && parts.minute == 0
    }

    /// " 1:00 PM", or nothing for a date with no time.
    private static func time(_ date: Date?, calendar: Calendar) -> String {
        guard let date, !isDateOnly(date, calendar: calendar) else { return "" }
        return " " + date.formatted(date: .omitted, time: .shortened)
    }

    private static func day(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// "A", "A, B" or "A, B and 2 more".
    private static func names(_ titles: [String]) -> String {
        let shown = titles.prefix(2).joined(separator: ", ")
        return titles.count > 2 ? "\(shown) and \(titles.count - 2) more" : shown
    }
}

private extension String {
    /// "Tomorrow" inside a sentence reads "tomorrow"; "Sat, 26 Dec" stays as it is.
    var lowercasedFirst: String { self == "Tomorrow" ? "tomorrow" : self }
}

/// CEO Update on the iPhone and iPad (spec section 49): the company in numbers, then Opportunities, Reminders and Alerts.
struct WFHomeView: View {
    var showTeam: () -> Void

    @Environment(Workforce.self) private var workforce
    @Environment(AppNavigator.self) private var navigator: AppNavigator?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query(filter: #Predicate<PlannerItem> { !$0.isArchived }) private var items: [PlannerItem]
    @Query(sort: \PlannerList.createdAt) private var lists: [PlannerList]
    @Query(WFHomeView.opportunityReports) private var reports: [AgentReport]
    @Query(WFHomeView.ceoPage) private var ceoPages: [AgentReport]
    @AppStorage("ownerName") private var ownerName = "Alfred"
    @State private var showingConsent = false
    @State private var openRun: WFRunLink?
    @State private var openLine: WFCEOPage.Line?

    /// What the agents on the Mac told the CEO.
    private static var ceoPage: FetchDescriptor<AgentReport> {
        let file = WFCEOPage.file
        var descriptor = FetchDescriptor<AgentReport>(predicate: #Predicate { $0.file == file },
                                                      sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        return descriptor
    }

    /// The newest report page whose title names opportunities (the Mac's agents publish one).
    private static var opportunityReports: FetchDescriptor<AgentReport> {
        var descriptor = FetchDescriptor<AgentReport>(
            predicate: #Predicate { $0.title.localizedStandardContains("opportunit") },
            sortBy: [SortDescriptor(\.dateKey, order: .reverse), SortDescriptor(\.modifiedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        return descriptor
    }

    private var doc: WorkforceDoc { workforce.store.doc }
    private var agentCount: Int { doc.members.filter { $0.isAgent && $0.enabled }.count }
    private var projectCount: Int { ProjectCatalog.projects(in: lists).count }
    private var pendingCount: Int { items.filter { $0.kind == .task && !$0.isDone }.count }
    private var reminders: [KeyReminder] { KeyReminders.build(from: items, owner: ownerName) }

    /// The team's latest answer to the opportunity scan, whatever its state.
    private var latestScan: WFRun? {
        workforce.store.topLevelRuns
            .filter { $0.input.hasPrefix(WFOpportunityScan.marker) }
            .max { $0.startedAt < $1.startedAt }
    }

    /// The Mac's lines and those of this device's own runs.
    private var lines: [WFCEOPage.Line] {
        (ceoPages.first.map { WFCEOPage.read($0.html) } ?? []) + WFCEOPage.lines(WFUpdate.all(workforce.store.runs))
    }

    /// A report older than three days is no longer news.
    private var opportunityReport: AgentReport? {
        guard let report = reports.first,
              let cutoff = Calendar.current.date(byAdding: .day, value: -3, to: Date()),
              report.dateKey >= ReportPresentation.dayKey(cutoff) else { return nil }
        return report
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                kpis
                if doc.members.isEmpty { chart }
                let lines = lines
                opportunitiesCard(WFCEOPage.section(.opportunity, of: lines))
                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 18) {
                        remindersCard(WFCEOPage.section(.schedule, of: lines))
                        alertsCard(WFCEOPage.section(.risk, of: lines))
                    }
                } else {
                    remindersCard(WFCEOPage.section(.schedule, of: lines))
                    alertsCard(WFCEOPage.section(.risk, of: lines))
                }
                taskAnswers
            }
            .padding(18)
        }
        .sheet(isPresented: $showingConsent) { WFConsentSheet(onAgree: scan) }
        .navigationDestination(item: $openRun) { WFRunDetailView(runID: $0.id) }
        .sheet(item: $openLine) { WFCEOLineView(line: $0) }
    }

    // MARK: Answers to tasks (spec section 23)

    /// The latest answers to tasks given on this device. They have no topic, so they are in none of the sections; without one there is nothing here.
    @ViewBuilder private var taskAnswers: some View {
        let updates = Array(WFUpdate.all(workforce.store.runs).filter { $0.topics.isEmpty }.prefix(3))
        if !updates.isEmpty { answers(updates) }
    }

    private func answers(_ updates: [WFUpdate]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            WFHeader("Answers to your tasks")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(updates) { update in
                    Button { openRun = WFRunLink(id: update.runId) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(update.name).font(.ll(.caption, .semibold)).foregroundStyle(update.failed ? Color.red : Theme.accent)
                                Spacer()
                                Text(update.at.formatted(date: .abbreviated, time: .shortened)).font(.ll(.caption2)).foregroundStyle(Theme.faintText)
                            }
                            Text(update.title).font(.ll(.callout, .semibold)).foregroundStyle(.primary).lineLimit(update.source.isEmpty ? 1 : 3).multilineTextAlignment(.leading)
                            Text(update.source.isEmpty ? update.summary : update.source).font(.ll(.caption)).foregroundStyle(Theme.secondaryText).lineLimit(3).multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if update.id != updates.last?.id { Divider() }
                }
            }
            .cardSurface()
        }
        .accessibilityIdentifier("home.updates")
    }

    // MARK: KPIs

    private var kpis: some View {
        HStack(spacing: 10) {
            kpi("AI agents", agentCount, symbol: "sparkles", id: "home.kpi.agents", action: showTeam)
            kpi("Projects", projectCount, symbol: "folder.fill", id: "home.kpi.projects") { navigator?.tab = .projects }
            kpi("Pending tasks", pendingCount, symbol: "checklist", id: "home.kpi.tasks") { navigator?.tab = .tasks }
        }
    }

    private func kpi(_ title: String, _ value: Int, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text("\(value)")
                    .font(.ll(.title, .bold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(title)
                    .font(.ll(.caption))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.card, in: Theme.cardShape)
            .contentShape(Theme.cardShape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(id)
    }

    // MARK: Org chart

    /// Shown until there is a team: how to start one. The chart itself is Workforce ▸ Org chart.
    private var chart: some View {
        VStack(alignment: .leading, spacing: 8) {
            WFHeader("Your team")
            WFEmptyTeam()
        }
    }

    // MARK: Reminders and alerts

    /// What the agents say about the schedule, then the planner's own reminders.
    private func remindersCard(_ told: [WFCEOPage.Line]) -> some View {
        section("Reminders", id: "home.reminders") {
            let own = Array(reminders.prefix(WFCEOPage.most))
            if own.isEmpty, told.isEmpty { emptyText("Nothing coming up that needs you.") }
            ForEach(told) { line in
                lineRow(line, symbol: "calendar.badge.exclamationmark", tint: Theme.accent)
                if line.id != told.last?.id || !own.isEmpty { Divider() }
            }
            ForEach(own) { line in
                Button { navigator?.tab = line.target } label: { reminderRow(line) }
                    .buttonStyle(.plain)
                if line.id != own.last?.id { Divider() }
            }
        }
    }

    private func alertsCard(_ told: [WFCEOPage.Line]) -> some View {
        section("Alerts", id: "home.alerts") {
            if told.isEmpty { emptyText("No alerts.") }
            ForEach(told) { line in
                lineRow(line, symbol: "exclamationmark.triangle.fill", tint: Theme.calendarMissed)
                if line.id != told.last?.id { Divider() }
            }
        }
    }

    private func section<Content: View>(_ title: String, id: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            WFHeader(title).accessibilityIdentifier(id)
            VStack(alignment: .leading, spacing: 0, content: content)
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .background(Theme.card, in: Theme.cardShape)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func emptyText(_ text: String) -> some View {
        Text(text)
            .font(.ll(.callout))
            .foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
    }

    /// One thing an agent told the CEO. It opens to the whole report.
    private func lineRow(_ line: WFCEOPage.Line, symbol: String, tint: Color) -> some View {
        Button { if line.runId.isEmpty { openLine = line } else { openRun = WFRunLink(id: line.runId) } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(line.title).font(.ll(.callout)).multilineTextAlignment(.leading).lineLimit(4)
                    Text("\(line.source) · \(line.at.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))")
                        .font(.ll(.caption)).foregroundStyle(Theme.faintText).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.faintText)
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func reminderRow(_ line: KeyReminder) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol(line.tone))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint(line.tone))
                .frame(width: 22)
            Text(line.text)
                .font(.ll(.callout))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.faintText)
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private func symbol(_ tone: KeyReminder.Tone) -> String {
        switch tone {
        case .today: return "clock.fill"
        case .priority: return "flag.fill"
        case .upcoming: return "calendar"
        }
    }

    private func tint(_ tone: KeyReminder.Tone) -> Color {
        switch tone {
        case .today: return Theme.accent
        case .priority: return .orange
        case .upcoming: return Theme.secondaryText
        }
    }

    // MARK: Opportunities

    private func opportunitiesCard(_ told: [WFCEOPage.Line]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            WFHeader("Opportunities").accessibilityIdentifier("home.opportunities")
            VStack(alignment: .leading, spacing: 14) {
                if !told.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(told) { line in
                            lineRow(line, symbol: "lightbulb.fill", tint: .orange)
                            Divider()
                        }
                    }
                }
                let scan = latestScan
                let report = opportunityReport
                if let report {
                    NavigationLink { ReportPageView(report: report) } label: { reportBlock(report) }
                        .buttonStyle(.plain)
                }
                if report != nil, scan != nil { Divider() }
                if let scan { scanBlock(scan) }
                if told.isEmpty, scan == nil, report == nil {
                    Text("No opportunities yet. Ask your team to scan for them.")
                        .font(.ll(.callout))
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                scanButton(scan)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func reportBlock(_ report: AgentReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(report.displayTitle).font(.ll(.callout, .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faintText)
            }
            if !report.summary.isEmpty {
                Text(report.summary)
                    .font(.ll(.callout))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
            }
            Text(report.agent.isEmpty ? report.dateKey : "\(report.agent) · \(report.dateKey)")
                .font(.ll(.caption))
                .foregroundStyle(Theme.faintText)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func scanBlock(_ scan: WFRun) -> some View {
        switch scan.status {
        case .running:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("\(scan.memberName) is scanning…").font(.ll(.callout)).foregroundStyle(Theme.secondaryText)
            }
            runLink(scan, "Watch the run")
        case .succeeded:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(lines(of: scan.output).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.ll(.callout))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("\(scan.memberName) · \((scan.endedAt ?? scan.startedAt).formatted(date: .abbreviated, time: .shortened))")
                .font(.ll(.caption))
                .foregroundStyle(Theme.faintText)
            runLink(scan, "Open the full answer")
        case .failed:
            Label(scan.error.split(separator: "\n").first.map(String.init) ?? "The scan did not finish.",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.ll(.callout))
                .foregroundStyle(Theme.calendarMissed)
                .fixedSize(horizontal: false, vertical: true)
            runLink(scan, "See what went wrong")
        }
    }

    private func runLink(_ scan: WFRun, _ title: String) -> some View {
        NavigationLink(value: WFRunLink(id: scan.id)) {
            Text(title).font(.ll(.footnote, .semibold)).foregroundStyle(Theme.accent)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.scan.open")
    }

    @ViewBuilder
    private func scanButton(_ scan: WFRun?) -> some View {
        if let coordinator = doc.coordinator {
            Button(action: self.scan) {
                Label(scan == nil ? "Ask \(coordinator.displayName) to scan" : "Scan again", systemImage: "sparkle.magnifyingglass")
            }
            .llButton(prominent: scan == nil)
            .disabled(scan?.status == .running)
            .accessibilityIdentifier("home.scan")
        } else {
            Text("Add an AI agent and it can scan your work for opportunities.")
                .font(.ll(.footnote))
                .foregroundStyle(Theme.faintText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The first lines of an answer, with simple Markdown (bold, links) shown as written.
    private func lines(of output: String) -> [AttributedString] {
        output.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(6)
            .map { line in
                (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                    ?? AttributedString(line)
            }
    }

    /// Sends the scan the way the Work screen sends any task: the notice first, then a run.
    private func scan() {
        guard let coordinator = doc.coordinator else { return }
        if !workforce.store.settings.consented {
            showingConsent = true
            return
        }
        openRun = WFRunLink(id: workforce.engine.start(coordinator, input: WFOpportunityScan.task, origin: "task"))
    }
}

/// The whole report behind one line of CEO Update that came from the Mac.
struct WFCEOLineView: View {
    var line: WFCEOPage.Line
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(line.title).font(.ll(.title3, .semibold))
                    Text(line.at.formatted(date: .abbreviated, time: .shortened)).font(.ll(.caption)).foregroundStyle(Theme.faintText)
                    if line.text != line.title {
                        // Line by line, so that the lists of the report stay lists.
                        ForEach(Array(line.text.components(separatedBy: .newlines).enumerated()), id: \.offset) { _, row in
                            if !row.trimmingCharacters(in: .whitespaces).isEmpty {
                                Text((try? AttributedString(markdown: row, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(row))
                                    .font(.ll(.callout))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            .background(Theme.bg)
            .navigationTitle(line.source)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
