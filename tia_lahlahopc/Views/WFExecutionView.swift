import SwiftUI

/// Execution, a view of the Tasks page: the log of all work on this Mac, one line for everything that
/// happened, the newest first. It follows running work. The same as src/workforce/Execution.tsx of LahLah OPC.
struct WFExecutionView: View {
    @Environment(Workforce.self) private var workforce
    @State private var filter: WFLogFilter
    @State private var open: Set<String> = []
    @State private var count = WFExecutionView.page
    @State private var copied = false
    @State private var show = Show.all
    @State private var query = ""
    @State private var width: CGFloat = 1_000

    private enum Show: String, CaseIterable { case all, running, completed, failed, stopped }
    /// Set on a workflow's Execution tab (spec section 27): only that job's runs show.
    var scope: WFRunScope?
    @State private var refreshed = false
    @State private var rows = 40

    private static let page = 200

    init(work: String? = nil, scope: WFRunScope? = nil) {
        self.scope = scope
        var work = work
        #if DEBUG
        // `-debugExecOpen YES`: the newest task open, for a picture of its steps.
        if work == nil, UserDefaults.standard.bool(forKey: "debugExecOpen") { work = Workforce.shared.store.topLevelRuns.first { scope?.holds($0) ?? true }?.id }
        #endif
        _filter = State(initialValue: WFLogFilter(work: work))
    }

    var body: some View {
        let runs = workforce.store.runs, extra = MacJobs.shared.logLines
        let lines = WFLive.log(runs, extra: extra, filter: filter)
        VStack(alignment: .leading, spacing: 10) {
            if scope == nil { HStack(spacing: 8) {
                LLMenu(title: "Task", options: [(nil, "All tasks")] + works(extra), selection: $filter.work, width: 260)
                LLMenu(title: "Who", options: [(nil, "Everyone")] + Set(runs.map(\.memberName) + extra.map(\.name)).sorted().map { ($0, $0) }, selection: $filter.name)
                Spacer(minLength: 0)
                Button("Open log folder") { ExecutionLog.show() }.llButton()
                    .help("The complete log, one text file for each day. It stays on this Mac.")
                Button(copied ? "Copied" : "Copy log") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(WFLive.text(lines), forType: .string)
                    copied = true
                }
                .llButton()
                .disabled(lines.isEmpty)
                .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(2)); copied = false } }
            } }
            tasks
            if let scope {
                if scope.programs == nil ? !workforce.store.topLevelRuns.contains(where: scope.holds) : scope.programs?.isEmpty == true && scope.since == nil { Text(scope.empty).font(.ll(.callout)).foregroundStyle(LL.muted).padding(.vertical, 8) }
                else if filter.work != nil, scope.programs == nil { list(Array(lines.prefix(count))) }
            } else if lines.isEmpty {
                Text(runs.isEmpty && extra.isEmpty ? "Nothing has run yet. Give the team a task above, and every step will show here." : "Nothing matches.")
                    .font(.ll(.callout)).foregroundStyle(LL.muted).padding(.vertical, 8)
            } else {
                list(Array(lines.prefix(count)))
                if lines.count > count { Button("Show more") { count += Self.page }.llButton() }
            }
        }
        .onChange(of: filter) { count = Self.page }
        .onChange(of: show) { filter.state = show == .running ? .running : show == .failed || show == .stopped ? .failed : .all }
        .accessibilityIdentifier("workforce.execution")
    }

    /// One line of the table: a run of an agent, or one of a program (spec section 40).
    private struct Row: Identifiable {
        var id: String
        var show: Show
        var title: String
        /// The first line of what it said, or why it failed.
        var line = ""
        var memberId: String?
        var by: String
        var from: Date
        var to: Date?
        /// What the search looks in.
        var words: String
        var run: WFRun?
        var program: WFProgramRun?
    }

    private static func state(_ run: WFRun) -> Show { run.status == .running ? .running : WFLive.isStopped(run) ? .stopped : run.status == .failed ? .failed : .completed }

    /// A run of a workflow has the workflow's steps; a task has its hand-overs.
    private static func ofJob(_ run: WFRun) -> Bool { run.job != nil || run.origin == "schedule" || MacJobs.isJob(run.origin) }

    private static func stamp(_ date: Date) -> String {
        date.formatted(.dateTime.day().month().year()) + "\n" + WFLive.clock(date)
    }

    private var all: [Row] {
        let doc = workforce.store.doc
        if let scope, let programs = scope.programs {
            let now = scope.since.map { [Row(id: "now", show: .running, title: "RUN-NOW", by: "Program", from: $0, words: "")] } ?? []
            return now + programs.map { run in
                Row(id: run.id, show: run.failed ? .failed : .completed, title: WFLive.name(ofRun: run.id), line: WFUpdate.short(run.text, 120),
                    by: "Program · \(WFLive.startedBy(run.byHand == true))", from: run.at, to: run.ended, words: run.text, program: run)
            }
        }
        return workforce.store.topLevelRuns.filter { $0.origin != WorkforceEngine.reviewOrigin && (scope?.holds($0) ?? true) }.map { run in
            let said = run.status == .failed ? (WFLive.isStopped(run) ? "" : run.error) : WFLive.said(run)
            return Row(id: run.id, show: Self.state(run), title: scope == nil ? WFLiveTeamView.short(run.input, 90) : WFLive.name(ofRun: run.id),
                       line: scope == nil ? "" : WFUpdate.short(said.replacingOccurrences(of: "**", with: ""), 120), memberId: run.memberId,
                       by: scope == nil || !Self.ofJob(run) ? Self.given(run, in: doc) : "\(doc.member(run.memberId)?.displayName ?? run.memberName) · \(WFLive.startedBy(run.origin == MacJobs.handOrigin))",
                       from: run.startedAt, to: run.endedAt, words: "\(run.input) \(run.memberName) \(said)", run: run)
        }
    }

    private func steps(_ row: Row) -> [WFExecStep] {
        if let run = row.run { return Self.ofJob(run) ? WFLive.execution(run, in: workforce.store.runs) : WFLive.steps(run, in: workforce.store.runs) }
        return WFLive.execution(row.program, since: row.from)
    }

    /// Every run as a row of a table: its state, who took it, its times and its steps. A row opens to the steps as boxes.
    @ViewBuilder private var tasks: some View {
        let all = all, word = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = all.filter { row in
            (show == .all || row.show == show) && (word.isEmpty || "\(row.title) \(row.words) \(Self.stamp(row.from)) \(row.from.formatted(.dateTime.weekday(.wide).month(.wide)))".lowercased().contains(word))
        }
        let narrow = width < 860, slim = width < 640
        if !all.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { pills(all); search; Spacer(minLength: 0); refresh }
                VStack(alignment: .leading, spacing: 8) { pills(all); HStack(spacing: 8) { search; Spacer(minLength: 0); refresh } }
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Text("Status").frame(width: Self.status, alignment: .leading)
                    Text(scope == nil ? "Task" : "Execution").frame(maxWidth: .infinity, alignment: .leading)
                    if !slim {
                        Text("Start time").frame(width: Self.time, alignment: .leading)
                        Text("End time").frame(width: Self.time, alignment: .leading)
                        Text("Duration").frame(width: Self.length, alignment: .leading)
                    }
                    if !narrow { Text("Steps").frame(width: Self.marks, alignment: .leading) }
                }
                .font(.ll(.caption, .semibold)).foregroundStyle(LL.muted).padding(.horizontal, 16).frame(height: 32)
                if shown.isEmpty { Text("Nothing matches.").font(.ll(.callout)).foregroundStyle(LL.muted).padding(16) }
                ForEach(shown.prefix(rows)) { row in
                    let steps = steps(row), open = filter.work == row.id
                    Divider().overlay(LL.hairline)
                    Button { filter.work = open ? nil : row.id } label: {
                        line(row, steps, open: open, narrow: narrow, slim: slim).background(open ? LL.select : .clear)
                            .overlay(alignment: .leading) { Rectangle().fill(look(row.show).tint).frame(width: 4) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(open ? "Close the steps" : "Show the steps and the log")
                    .overlay(alignment: .topLeading) {
                        if scope != nil, row.show == .running {
                            Button("Stop") { if let stop = scope?.stop { stop() } else if let run = row.run { workforce.engine.stop(run.id) } }.llButton().controlSize(.small)
                                .padding(.leading, 16).padding(.top, 38)
                                .accessibilityLabel("Stop this run")
                        }
                    }
                    if open { WFStepBoxes(steps: steps, task: row.run.map { !Self.ofJob($0) } ?? false) }
                }
            }
            .background(LL.panel)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
            .accessibilityIdentifier("workforce.execution.tasks")
            if shown.count > rows { Button("Show more") { rows += 40 }.llButton() }
        }
    }

    private static let status: CGFloat = 112, time: CGFloat = 92, length: CGFloat = 92, marks: CGFloat = 212

    private func look(_ show: Show) -> WFStepLook {
        switch show {
        case .running: .of(.running, task: scope == nil)
        case .failed: .of(.failed)
        case .stopped: .of(.stopped)
        case .completed, .all: .of(.completed)
        }
    }

    /// The filters, each with the number of runs it holds.
    private func pills(_ all: [Row]) -> some View {
        HStack(spacing: 6) {
            ForEach(Show.allCases, id: \.self) { one in
                let on = show == one, count = one == .all ? all.count : all.filter { $0.show == one }.count
                Button { show = one } label: {
                    Text("\(one == .all ? "All" : look(one).label) (\(count))").font(.ll(size: 12.5, weight: .semibold)).foregroundStyle(on ? LL.onInk : LL.ink).fixedSize()
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(on ? LL.ink : LL.panel, in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? Color.clear : LL.hairlineStrong))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private var search: some View { LLSearchField(prompt: scope == nil ? "Search tasks" : "Search executions", text: $query) }

    @ViewBuilder private var refresh: some View {
        if scope != nil {
            // The table follows the runs by itself; this is for the owner who wants to be sure.
            Button(refreshed ? "Up to date" : "Refresh") { MacJobs.shared.fireDue(); refreshed = true }.llButton()
                .task(id: refreshed) { if refreshed { try? await Task.sleep(for: .seconds(2)); refreshed = false } }
        }
    }

    private func line(_ row: Row, _ steps: [WFExecStep], open: Bool, narrow: Bool, slim: Bool) -> some View {
        let look = look(row.show), going = row.show == .running
        return HStack(alignment: .top, spacing: 12) {
            HStack(spacing: 6) {
                Circle().fill(look.tint).frame(width: 7, height: 7)
                Text(look.label).font(.ll(.caption, .bold)).foregroundStyle(look.tint)
            }
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(look.tint.opacity(0.13), in: Capsule())
            .frame(width: Self.status, alignment: .leading)
            .frame(minHeight: going && scope != nil ? 56 : 0, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(row.title).font(.ll(size: 13, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1)
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(LL.muted)
                }
                if !row.line.isEmpty { Text(row.line).font(.ll(size: 12.5)).foregroundStyle(row.show == .failed ? LL.danger : LL.ink).lineLimit(2).multilineTextAlignment(.leading) }
                HStack(spacing: 5) {
                    if let member = workforce.store.doc.member(row.memberId) { WFAvatar(member: member, size: 16) }
                    Text(row.by).font(.ll(.caption)).foregroundStyle(LL.muted).lineLimit(1)
                }
                if slim {
                    HStack(spacing: 4) {
                        Text(Self.stamp(row.from).replacingOccurrences(of: "\n", with: " ") + (row.to.map { " to " + (Self.stamp($0).split(separator: "\n").last.map(String.init) ?? "") } ?? ", in progress") + " ·")
                        length(row)
                    }
                    .font(.ll(.caption)).lineLimit(1)
                }
                if narrow { discs(steps, workflow: row.run.map(Self.ofJob) ?? true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !slim {
                Text(Self.stamp(row.from)).frame(width: Self.time, alignment: .leading)
                Text(row.to.map(Self.stamp) ?? "In progress").foregroundStyle(row.to == nil ? look.tint : LL.muted).frame(width: Self.time, alignment: .leading)
                length(row).frame(width: Self.length, alignment: .leading)
            }
            if !narrow { discs(steps, workflow: row.run.map(Self.ofJob) ?? true).frame(width: Self.marks, alignment: .leading) }
        }
        .font(.ll(size: 12.5)).monospacedDigit().foregroundStyle(LL.muted).multilineTextAlignment(.leading).padding(.horizontal, 16).padding(.vertical, 10)
    }

    @ViewBuilder private func length(_ row: Row) -> some View {
        if let to = row.to { Text(WFLive.duration(to.timeIntervalSince(row.from))) } else {
            TimelineView(.periodic(from: .now, by: 1)) { Text("\(WFLive.duration($0.date.timeIntervalSince(row.from))) so far") }
        }
    }

    /// The steps as round marks, on as many lines as they need, and where the run stands.
    private func discs(_ steps: [WFExecStep], workflow: Bool) -> some View {
        let tint = steps.contains { $0.state == .failed } ? LL.danger : steps.contains { $0.state == .stopped } ? WFStepLook.amber : steps.contains { $0.state == .running } ? WFStepLook.blue : LL.muted
        return VStack(alignment: .leading, spacing: 5) {
            WFFlow(spacing: 4) { ForEach(steps) { WFStepDisc(state: $0.state) } }.accessibilityHidden(true)
            Text(WFLive.standing(steps, workflow: workflow)).font(.ll(.caption, .semibold)).foregroundStyle(tint).lineLimit(2).multilineTextAlignment(.leading)
        }
    }

    /// "Marketing · Muse": the team it was for and the agent that took it.
    static func given(_ run: WFRun, in doc: WorkforceDoc) -> String {
        let name = doc.member(run.memberId)?.displayName ?? run.memberName
        return run.origin.hasPrefix("job") ? "Job · \(name)" : "\(doc.team(run.teamId ?? WFTeam.everyoneID).name) · \(name)"
    }

    /// "Started 09:02 · Ended 09:07 · 4 min 38 s".
    static func times(_ run: WFRun, now: Date = Date()) -> String {
        let day = Calendar.current.isDateInToday(run.startedAt) ? "" : run.startedAt.formatted(.dateTime.day().month()) + " "
        return "Started \(day)\(WFLive.clock(run.startedAt, seconds: false)) · \(run.endedAt.map { "Ended \(WFLive.clock($0, seconds: false))" } ?? "Running") · \(WFLive.duration((run.endedAt ?? now).timeIntervalSince(run.startedAt)))"
    }

    /// The tasks and jobs to pick from, the newest first.
    private func works(_ extra: [WFLogLine]) -> [(String?, String)] {
        var seen = Set<String>()
        let programs = extra.reversed().filter { $0.kind == .started && seen.insert($0.work).inserted }.map { (Optional($0.work), $0.title) }
        return workforce.store.topLevelRuns.filter { $0.origin != WorkforceEngine.reviewOrigin }.prefix(40).map { run in
            (Optional(run.id), "\(WFLiveTeamView.short(run.input, 44)) (\(run.startedAt.formatted(.dateTime.day().month().hour().minute())))")
        } + programs
    }

    private func list(_ lines: [WFLogLine]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                if index == 0 || !Calendar.current.isDate(line.at, inSameDayAs: lines[index - 1].at) {
                    Text(day(line.at)).font(.ll(size: 12, weight: .semibold)).foregroundStyle(LL.muted)
                        .padding(.horizontal, 14).padding(.top, index == 0 ? 10 : 16).padding(.bottom, 6)
                }
                row(line)
            }
        }
        .padding(.bottom, 8)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
    }

    private func row(_ line: WFLogLine) -> some View {
        let isOpen = open.contains(line.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button { if !open.insert(line.id).inserted { open.remove(line.id) } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(WFLive.clock(line.at))
                        .monospacedDigit().foregroundStyle(LL.muted).frame(width: 62, alignment: .leading)
                    Text(workforce.store.doc.member(line.memberId)?.displayName ?? line.name).fontWeight(.semibold).lineLimit(1).frame(width: 90, alignment: .leading)
                    Text(line.kind.rawValue).foregroundStyle(tint(line.kind)).frame(width: 62, alignment: .leading)
                    Text(line.line).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.ll(size: 13))
                .foregroundStyle(LL.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 28)
                .background(isOpen ? LL.select : .clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                Text(line.full.isEmpty ? "No more details." : line.full).font(.ll(size: 13)).foregroundStyle(LL.ink).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 88).padding(.trailing, 14).padding(.vertical, 8)
            }
        }
    }

    private func tint(_ kind: WFLogLine.Kind) -> Color {
        switch kind {
        case .failed: LL.danger
        case .finished: LL.ok
        case .handoff: LL.emberInk
        default: LL.muted
        }
    }

    private func day(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? "Today" : Calendar.current.isDateInYesterday(date) ? "Yesterday" : date.formatted(.dateTime.day().month().year())
    }
}

/// A pop-up button in the look of LahLah OPC's selects.
struct LLMenu<Value: Hashable>: View {
    var title: String
    var options: [(Value, String)]
    @Binding var selection: Value
    /// For a list with long names: they are cut to this width.
    var width: CGFloat?

    var body: some View {
        let picker = Picker(title, selection: $selection) {
            ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.large)
        if let width { picker.frame(width: width) } else { picker.fixedSize() }
    }
}

/// A slow pulse for something that is running. Still when motion is reduced.
struct WFPulse<Content: View>: View {
    var still: Bool
    @ViewBuilder var content: Content
    @State private var dim = false

    var body: some View {
        content.opacity(dim ? 0.35 : 1)
            .onAppear { if !still { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { dim = true } } }
    }
}

/// The runs a workflow's Execution tab shows.
struct WFRunScope {
    var holds: (WFRun) -> Bool
    var empty = "This workflow has not run yet. Run now starts it."
    /// Stops the running one, when the job has its own way to stop.
    var stop: (() -> Void)?
    /// The runs of a job that a program does alone, the newest first.
    var programs: [WFProgramRun]?
    /// When the program that runs now started.
    var since: Date?
}
