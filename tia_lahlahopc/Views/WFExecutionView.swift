import SwiftUI

/// Execution, a view of the Tasks page: the log of all work on this Mac, one line for everything that
/// happened, the newest first. It follows running work. The same as src/workforce/Execution.tsx of LahLah OPC.
struct WFExecutionView: View {
    @Environment(Workforce.self) private var workforce
    @State private var filter: WFLogFilter
    @State private var open: Set<String> = []
    @State private var count = WFExecutionView.page
    @State private var copied = false

    private static let page = 200

    init(work: String? = nil) { _filter = State(initialValue: WFLogFilter(work: work)) }

    var body: some View {
        let runs = workforce.store.runs, extra = MacJobs.shared.logLines
        let lines = WFLive.log(runs, extra: extra, filter: filter)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                LLMenu(title: "Task", options: [(nil, "All tasks")] + works(extra), selection: $filter.work, width: 260)
                LLMenu(title: "Who", options: [(nil, "Everyone")] + Set(runs.map(\.memberName) + extra.map(\.name)).sorted().map { ($0, $0) }, selection: $filter.name)
                LLSegmented(options: [(.all, "All"), (.running, "Running"), (.failed, "Failed")], selection: $filter.state)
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
            }
            tasks
            if lines.isEmpty {
                Text(runs.isEmpty && extra.isEmpty ? "Nothing has run yet. Give the team a task above, and every step will show here." : "Nothing matches.")
                    .font(.ll(.callout)).foregroundStyle(LL.muted).padding(.vertical, 8)
            } else {
                list(Array(lines.prefix(count)))
                if lines.count > count { Button("Show more") { count += Self.page }.llButton() }
            }
        }
        .onChange(of: filter) { count = Self.page }
        .accessibilityIdentifier("workforce.execution")
    }

    /// Every task with who it was given to, when it started and ended, and how long it took.
    @ViewBuilder private var tasks: some View {
        let doc = workforce.store.doc
        let shown = workforce.store.topLevelRuns.filter { $0.origin != WorkforceEngine.reviewOrigin && (filter.work == nil || $0.id == filter.work) }.prefix(filter.work == nil ? 8 : 1)
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(shown)) { run in
                    Button { filter.work = filter.work == run.id ? nil : run.id } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Circle().fill(run.status == .failed ? LL.danger : run.status == .running ? LL.emberInk : LL.ok).frame(width: 7, height: 7)
                            Text(WFLiveTeamView.short(run.input, 70)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            Text(Self.given(run, in: doc)).foregroundStyle(LL.muted).lineLimit(1)
                            Text(Self.times(run)).monospacedDigit().foregroundStyle(LL.muted).lineLimit(1)
                        }
                        .font(.ll(size: 13)).foregroundStyle(LL.ink).padding(.horizontal, 14).frame(minHeight: 30)
                        .background(filter.work == run.id ? LL.select : .clear).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Show only this task's log")
                }
            }
            .padding(.vertical, 4)
            .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
            .accessibilityIdentifier("workforce.execution.tasks")
        }
    }

    /// "Marketing · Muse": the team it was for and the agent that took it.
    static func given(_ run: WFRun, in doc: WorkforceDoc) -> String {
        let name = doc.member(run.memberId)?.displayName ?? run.memberName
        return run.origin == "job" ? "Job · \(name)" : "\(doc.team(run.teamId ?? WFTeam.everyoneID).name) · \(name)"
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
