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
    @State private var pickedStep: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Show: String { case all, running, completed, failed, stopped }
    /// Set on a workflow's Execution tab (spec section 27): only that job's runs show.
    var scope: WFRunScope?
    @State private var refreshed = false
    private static let rows = 40

    private static let page = 200

    init(work: String? = nil, scope: WFRunScope? = nil) {
        self.scope = scope
        var work = work
        #if DEBUG
        // `-debugExecOpen YES`: the newest task open, for a picture of its steps.
        if work == nil, scope == nil, UserDefaults.standard.bool(forKey: "debugExecOpen") { work = Workforce.shared.store.topLevelRuns.first?.id }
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
                if !workforce.store.topLevelRuns.contains(where: scope.holds) { Text(scope.empty).font(.ll(.callout)).foregroundStyle(LL.muted).padding(.vertical, 8) }
                else if filter.work != nil { list(Array(lines.prefix(count))) }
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

    private static func stopped(_ run: WFRun) -> Bool { run.status == .failed && run.error.lowercased().contains("stopped") }
    private func state(_ run: WFRun) -> Show { run.status == .running ? .running : Self.stopped(run) ? .stopped : run.status == .failed ? .failed : .completed }

    /// Every task as a row of a table: its state, who took it, its times and its steps. A row opens to the steps as boxes.
    @ViewBuilder private var tasks: some View {
        let doc = workforce.store.doc, runs = workforce.store.runs
        let all = workforce.store.topLevelRuns.filter { $0.origin != WorkforceEngine.reviewOrigin && (scope?.holds($0) ?? true) }
        let word = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = all.filter { run in
            (show == .all || state(run) == show) && (word.isEmpty || run.input.lowercased().contains(word) || run.memberName.lowercased().contains(word)
                || run.startedAt.formatted(.dateTime.weekday().day().month().year().hour().minute()).lowercased().contains(word))
        }
        if !all.isEmpty {
            HStack(spacing: 8) {
                LLSegmented(options: [(Show.all, "All \(all.count)"), (.completed, "Completed \(all.filter { state($0) == .completed }.count)"),
                                      (.running, "\(scope == nil ? "Running" : "Processing") \(all.filter { state($0) == .running }.count)"),
                                      (.failed, "Failed \(all.filter { state($0) == .failed }.count)"), (.stopped, "Stopped \(all.filter { state($0) == .stopped }.count)")],
                            selection: $show)
                HStack(spacing: 6) {
                    LLIcon("search", size: 13).foregroundStyle(LL.muted)
                    TextField(scope == nil ? "Search tasks" : "Search by date, agent or task", text: $query).textFieldStyle(.plain).font(.ll(size: 13))
                }
                .padding(.horizontal, 10).frame(width: 240, height: 30)
                .background(LL.panel, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(LL.hairline))
                Spacer(minLength: 0)
                if scope != nil {
                    // The table follows the runs by itself; this is for the owner who wants to be sure.
                    Button(refreshed ? "Up to date" : "Refresh") { MacJobs.shared.fireDue(); refreshed = true }.llButton()
                        .task(id: refreshed) { if refreshed { try? await Task.sleep(for: .seconds(2)); refreshed = false } }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Text("Status").frame(width: scope == nil ? 92 : 150, alignment: .leading)
                    Text(scope == nil ? "Task" : "Execution").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Started").frame(width: 86, alignment: .leading)
                    Text("Ended").frame(width: 60, alignment: .leading)
                    Text("Duration").frame(width: 84, alignment: .leading)
                    Text("Steps").frame(width: 210, alignment: .leading)
                }
                .font(.ll(.caption, .semibold)).foregroundStyle(LL.muted).padding(.horizontal, 14).frame(height: 30)
                if shown.isEmpty { Text("Nothing matches.").font(.ll(.callout)).foregroundStyle(LL.muted).padding(14) }
                ForEach(Array(shown.prefix(Self.rows))) { run in
                    let steps = WFLive.steps(run, in: runs), open = filter.work == run.id
                    Divider().overlay(LL.hairline)
                    Button { (filter.work, pickedStep) = (open ? nil : run.id, nil) } label: { row(run, steps, doc).background(open ? LL.select : .clear).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .help(open ? "Close the steps" : "Show this task's steps and its log")
                        .overlay(alignment: .leading) {
                            if let scope, run.status == .running {
                                Button("Stop") { scope.stop?() ?? workforce.engine.stop(run.id) }.llButton().controlSize(.small).padding(.leading, 104)
                                    .accessibilityLabel("Stop this run")
                            }
                        }
                    if open { boxes(steps, doc) }
                }
            }
            .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
            .accessibilityIdentifier("workforce.execution.tasks")
        }
    }

    private static func tint(_ state: WFExecStep.State) -> Color {
        switch state {
        case .completed: LL.ok
        case .failed: LL.danger
        case .running: Color(red: 0.16, green: 0.4, blue: 0.85)
        case .notReached: LL.muted
        }
    }

    private func row(_ run: WFRun, _ steps: [WFExecStep], _ doc: WorkforceDoc) -> some View {
        let clock = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        let today = Calendar.current.isDateInToday(run.startedAt)
        let kind: WFExecStep.State = run.status == .running ? .running : run.status == .failed ? .failed : .completed
        let stopped = Self.stopped(run)
        let name = scope == nil ? WFLiveTeamView.short(run.input, 90) : run.startedAt.formatted(.dateTime.weekday().day().month().year().hour().minute())
        let by = scope == nil ? Self.given(run, in: doc) : "\(run.memberName) · Started by: \(run.origin == MacJobs.handOrigin ? "Run now" : "Schedule")"
        return HStack(spacing: 12) {
            Text(stopped ? "Stopped" : kind == .running ? (scope == nil ? "Running" : "Processing") : kind == .failed ? "Failed" : "Completed")
                .font(.ll(.caption, .bold)).foregroundStyle(stopped ? LL.muted : Self.tint(kind))
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background((stopped ? LL.muted : Self.tint(kind)).opacity(0.13), in: Capsule())
                .frame(width: scope == nil ? 92 : 150, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.ll(size: 13, weight: .medium)).foregroundStyle(LL.ink).lineLimit(1)
                HStack(spacing: 5) {
                    if let member = doc.member(run.memberId) { WFAvatar(member: member, size: 16) }
                    Text(by).font(.ll(.caption)).foregroundStyle(LL.muted).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text((today ? "" : run.startedAt.formatted(.dateTime.day().month()) + " ") + run.startedAt.formatted(clock)).frame(width: 86, alignment: .leading)
            Text(run.endedAt.map { $0.formatted(clock) } ?? "…").frame(width: 60, alignment: .leading)
            Text(WFLive.duration((run.endedAt ?? Date()).timeIntervalSince(run.startedAt))).frame(width: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    ForEach(steps.prefix(18)) { step in
                        RoundedRectangle(cornerRadius: 2).fill(step.state == .notReached ? Color.clear : Self.tint(step.state))
                            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Self.tint(step.state).opacity(step.state == .notReached ? 0.6 : 0), style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
                            .frame(width: 9, height: 9)
                    }
                }
                Text(WFLive.standing(steps)).font(.ll(.caption)).foregroundStyle(steps.contains { $0.state == .failed } ? LL.danger : LL.muted).lineLimit(1)
            }
            .frame(width: 210, alignment: .leading)
        }
        .font(.ll(size: 12.5)).monospacedDigit().foregroundStyle(LL.muted).padding(.horizontal, 14).padding(.vertical, 8)
    }

    /// The steps as numbered boxes joined by arrows; a box opens what was asked and answered there.
    private func boxes(_ steps: [WFExecStep], _ doc: WorkforceDoc) -> some View {
        let clock = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
        let picked = steps.first { $0.id == pickedStep }
        return VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                        if index > 0 { Image(systemName: "arrow.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(LL.muted).padding(.top, 34) }
                        Button { pickedStep = pickedStep == step.id ? nil : step.id } label: { box(index + 1, step, doc, clock, picked: pickedStep == step.id) }
                            .buttonStyle(.plain)
                            .help("Show what was asked and answered at this step")
                    }
                }
                .padding(.horizontal, 14).padding(.bottom, 10)
            }
            if let picked {
                VStack(alignment: .leading, spacing: 8) {
                    if !picked.asked.isEmpty { said("Asked", picked.asked) }
                    if !picked.answered.isEmpty { said("Answered", picked.answered) }
                    if picked.state == .failed, !picked.detail.isEmpty { said("Problem", picked.detail) }
                }
                .padding(.horizontal, 14)
            }
        }
        .padding(.top, 10).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LL.select.opacity(0.45))
    }

    private func said(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.ll(.caption, .bold)).foregroundStyle(title == "Problem" ? LL.danger : LL.muted)
            Text(String(text.prefix(4_000))).font(.ll(size: 13)).foregroundStyle(title == "Problem" ? LL.danger : LL.ink).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func box(_ number: Int, _ step: WFExecStep, _ doc: WorkforceDoc, _ clock: Date.FormatStyle, picked: Bool) -> some View {
        let tint = Self.tint(step.state), member = doc.member(step.memberId)
        let label = switch step.state {
        case .completed: "Completed"
        case .failed: "Failed"
        case .running: "Running"
        case .notReached: "Not reached"
        }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("\(number)").font(.ll(.caption, .bold)).foregroundStyle(LL.muted)
                Spacer(minLength: 0)
                Group {
                    switch step.state {
                    case .completed: Image(systemName: "checkmark.circle.fill")
                    case .failed: Image(systemName: "xmark.circle.fill")
                    case .running: WFPulse(still: reduceMotion) { Image(systemName: "ellipsis.circle.fill") }
                    case .notReached: Image(systemName: "circle.dashed")
                    }
                }
                .font(.system(size: 14)).foregroundStyle(tint)
                Text(label).font(.ll(.caption, .bold)).foregroundStyle(tint)
            }
            Text(step.title).font(.ll(size: 13, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(2).multilineTextAlignment(.leading)
            HStack(spacing: 5) {
                if let member { WFAvatar(member: member, size: 18) }
                Text(member?.displayName ?? "").font(.ll(.caption)).foregroundStyle(LL.muted).lineLimit(1)
            }
            Text(step.at.map { $0.formatted(clock) } ?? " ").font(.ll(.caption)).monospacedDigit().foregroundStyle(LL.muted)
            if !step.detail.isEmpty {
                Text(step.detail).font(.ll(.caption)).foregroundStyle(step.state == .failed ? LL.danger : LL.muted).lineLimit(2).multilineTextAlignment(.leading)
            }
        }
        .padding(10).frame(width: 178, alignment: .topLeading).frame(minHeight: 118, alignment: .topLeading)
        .background(step.state == .notReached ? Color.clear : tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(step.state == .notReached ? 0.55 : picked ? 1 : 0.5),
                                                                 style: StrokeStyle(lineWidth: picked ? 2 : 1, dash: step.state == .notReached ? [4, 3] : [])))
        .contentShape(Rectangle())
    }

    /// "Marketing · Muse": the team it was for and the agent that took it.
    static func given(_ run: WFRun, in doc: WorkforceDoc) -> String {
        let name = doc.member(run.memberId)?.displayName ?? run.memberName
        return run.origin.hasPrefix("job") ? "Job · \(name)" : "\(doc.team(run.teamId ?? WFTeam.everyoneID).name) · \(name)"
    }

    /// "Started 09:02 · Ended 09:07 · 4 min 38 s".
    static func times(_ run: WFRun, now: Date = Date()) -> String {
        let clock = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        let day = Calendar.current.isDateInToday(run.startedAt) ? "" : run.startedAt.formatted(.dateTime.day().month()) + " "
        return "Started \(day)\(run.startedAt.formatted(clock)) · \(run.endedAt.map { "Ended \($0.formatted(clock))" } ?? "Running") · \(WFLive.duration((run.endedAt ?? now).timeIntervalSince(run.startedAt)))"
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
                    Text(line.at.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)))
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
}
