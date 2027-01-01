import SwiftUI

/// Agentic Workflows ▸ Execution (spec section 39): the runs of every workflow in one list, the newest first,
/// whether an agent or a program did it. What CEO Update leaves out is here.
struct WFAllRunsView: View {
    @Environment(Workforce.self) private var workforce

    private struct Row: Identifiable {
        var id: String
        var workflow: String
        var who: String
        var at: Date
        var ended: Date?
        var status: WFRun.Status
        var text: String
    }

    private enum Show { case said, all, running, failed }
    @State private var show = Show.said
    @State private var query = ""
    @State private var opened: String?
    @State private var count = 50

    private var rows: [Row] {
        let jobs = MacJobs.shared.jobs, doc = workforce.store.doc
        let agents = workforce.store.topLevelRuns.filter { MacJobs.isJob($0.origin) || $0.origin == "schedule" || $0.origin == WFOnboarding.origin || $0.origin == WFTraining.origin }.map { run in
            let name = run.origin == WFOnboarding.origin ? "Agent onboarding" : run.origin == WFTraining.origin ? WFTraining.name : run.origin == "schedule" ? doc.member(run.memberId)?.schedules.first { $0.id == run.job || (run.job == nil && $0.prompt == run.input) }?.name : jobs.first { MacJobs.belongs(run, to: $0) }.map(MacJobs.shared.title)
            let said = MacJobs.toSay(WFTopic.read(run.output, at: run.startedAt).text)
            return Row(id: run.id, workflow: name.flatMap { $0.isEmpty ? nil : $0 } ?? WFUpdate.short(run.input.replacingOccurrences(of: "Scheduled job: ", with: ""), 60),
                       who: doc.member(run.memberId)?.displayName ?? run.memberName, at: run.startedAt, ended: run.endedAt, status: run.status,
                       text: run.status == .failed ? (run.error.isEmpty ? "It did not finish." : run.error) : said)
        }
        let programs = MacJobs.shared.entries.map { run in
            Row(id: run.id, workflow: jobs.first { $0.id == run.job }.map(MacJobs.shared.title) ?? run.job, who: MacJobs.logName, at: run.at, ended: run.ended,
                status: run.failed ? .failed : .succeeded, text: run.text)
        }
        let now = jobs.filter { $0.memberId == nil && MacJobs.shared.running.contains($0.id) }.map { job in
            Row(id: "\(job.id):now", workflow: MacJobs.shared.title(job), who: MacJobs.logName, at: MacJobs.shared.records[job.id]?.lastRun ?? Date(), status: .running, text: "")
        }
        return (agents + programs + now).sorted { $0.at > $1.at }
    }

    private func holds(_ row: Row, _ show: Show) -> Bool {
        switch show {
        case .said: row.status != .succeeded || !row.text.isEmpty
        case .all: true
        case .running: row.status == .running
        case .failed: row.status == .failed
        }
    }

    var body: some View {
        let all = rows, word = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = all.filter { holds($0, show) && (word.isEmpty || "\($0.workflow) \($0.who) \($0.text)".lowercased().contains(word)) }
        func title(_ name: String, _ show: Show) -> (Show, String) { (show, "\(name) \(all.filter { holds($0, show) }.count)") }
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                let filters = LLSegmented(options: [title("With a result", .said), title("All", .all), title("Running", .running), title("Failed", .failed)], selection: $show)
                let search = LLSearchField(prompt: "Search executions", text: $query)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { filters; search }
                    VStack(alignment: .leading, spacing: 8) { filters; search }
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        Text("Status").frame(width: 92, alignment: .leading)
                        Text("Workflow and result").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Started").frame(width: 124, alignment: .leading)
                        Text("Duration").frame(width: 76, alignment: .leading)
                    }
                    .font(.ll(.caption, .semibold)).foregroundStyle(LL.muted).padding(.horizontal, 14).frame(height: 30)
                    if shown.isEmpty { Text(all.isEmpty ? "No workflow has run yet." : "Nothing matches.").font(.ll(.callout)).foregroundStyle(LL.muted).padding(14) }
                    ForEach(shown.prefix(count)) { row in
                        Divider().overlay(LL.hairline)
                        line(row)
                    }
                }
                .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
                if shown.count > count { Button("Show more") { count += 50 }.llButton() }
            }
            .padding(20)
        }
        .accessibilityIdentifier("workflows.execution")
    }

    private func line(_ row: Row) -> some View {
        let open = opened == row.id
        let (state, tint): (String, Color) = switch row.status {
        case .running: ("Running", LL.emberInk)
        case .failed: ("Failed", LL.danger)
        case .succeeded: ("Completed", LL.ok)
        }
        return VStack(alignment: .leading, spacing: 0) {
            Button { opened = open ? nil : row.id } label: {
                HStack(spacing: 12) {
                    Text(state).font(.ll(.caption, .bold)).foregroundStyle(tint)
                        .padding(.horizontal, 9).padding(.vertical, 3).background(tint.opacity(0.14), in: Capsule())
                        .frame(width: 92, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 7) {
                            Text(row.workflow).font(.ll(size: 13, weight: .semibold)).foregroundStyle(LL.ink)
                            LLTag(row.who)
                        }
                        // The result is under the name: a column of its own has no room beside the open chat panel.
                        Text(row.status == .running ? "Running now" : row.text.isEmpty ? "Nothing to report" : WFUpdate.short(row.text.replacingOccurrences(of: "**", with: ""), 160))
                            .foregroundStyle(row.status == .failed ? LL.danger : LL.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(row.at.formatted(.dateTime.day().month())), \(row.at.formatted(date: .omitted, time: .shortened))").frame(width: 124, alignment: .leading)
                    Text(row.ended.map { WFLive.duration($0.timeIntervalSince(row.at)) } ?? "…").frame(width: 76, alignment: .leading)
                }
                .lineLimit(1).font(.ll(size: 13)).foregroundStyle(LL.muted)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(open ? LL.select : .clear).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!row.text.isEmpty)
            if open {
                Text(MacUpdatesPane.rich(row.text)).font(.ll(size: 13)).foregroundStyle(row.status == .failed ? LL.danger : LL.ink).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
        }
    }
}
