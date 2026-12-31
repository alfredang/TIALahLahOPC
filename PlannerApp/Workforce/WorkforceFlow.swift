import Foundation

// A workflow's own steps in a run, and the workflow as a flowchart (spec section 40). No views here, so
// scripts/test-workforce.swift covers it. The same rules as shared/workforce/workflow.ts of LahLah OPC.

// MARK: What the agent reports

extension WFWorkflow {
    static let toolName = "workflow_step"
    static let stopped = "Stopped."

    /// A run's steps before anything happened.
    static func start(_ instructions: String, agent: String) -> [WFFlowState] { boxes(instructions, agent: agent).map { WFFlowState(title: $0.title) } }

    static func tool(steps count: Int) -> WFToolSpec {
        WFToolSpec(
            name: toolName,
            description: "Say which step of this job you are at, so that the CEO can follow it. The steps are listed in your instructions.",
            schema: WFToolSpec.object(["step": WFToolSpec.integer("The step's number, from 1 to \(count)."),
                                       "status": ["type": "string", "enum": ["started", "done", "skipped", "failed"],
                                                  "description": "started: you begin it now (default); the step before it is then done. done: you did it, also when it needed no tool or went together with another step. skipped: it is not needed. failed: it could not be done."],
                                       "note": WFToolSpec.string("What came out of it, or why it was skipped or failed, in one sentence.")], required: ["step"]))
    }

    static func prompt(_ flow: [WFFlowState]) -> String {
        """
        ## The steps of this job
        The CEO follows this job as a workflow with these steps:
        \(flow.enumerated().map { "\($0.offset + 1). \($0.element.title)" }.joined(separator: "\n"))
        Call workflow_step with the number of a step when you begin it, together with your first tool call of that step when you can. That marks the step before it as done. Report every step of the list. A step that needs no tool, such as reading what you were given here, or that you do together with another one, gets the status done. Call it with the status skipped when a step is not needed, and with the status failed and a short note when a step could not be done; then go on as the instructions say. Before your final answer, report every step that has no report yet, all in one turn. Never report as done what you did not do. Use the numbers of this list. Say nothing about it in your answer.
        """
    }

    /// Takes one report. Returns the line for the log, or nil when there is no such step.
    static func report(step: Int, status: String, note: String, to flow: inout [WFFlowState], at: Date) -> String? {
        guard flow.indices.contains(step - 1) else { return nil }
        let index = step - 1, note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let state: WFFlowState.State = ["done": .done, "skipped": .skipped, "failed": .failed][status] ?? .running
        if state == .running {
            for other in flow.indices where other != index && flow[other].state == .running { (flow[other].state, flow[other].endedAt) = (.done, at) }
            if flow[index].startedAt == nil { flow[index].startedAt = at }
            flow[index].endedAt = nil
        } else {
            flow[index].endedAt = at
        }
        flow[index].state = state
        if !note.isEmpty { flow[index].note = String(note.prefix(300)) }
        return "Step \(step) \(state == .running ? "started" : state.rawValue): \(flow[index].title)"
    }
}

// MARK: How a workflow is doing (spec section 47)

/// The status of a workflow in the list: that of its newest execution, with its last ones as marks.
struct WFWorkflowStatus: Equatable {
    enum State: String, CaseIterable {
        case running, completed, failed, stopped, never, earlier
        var label: String {
            switch self {
            case .running: "Running"
            case .completed: "Completed"
            case .failed: "Failed"
            case .stopped: "Stopped"
            case .never: "Not run yet"
            case .earlier: "Ran earlier"
            }
        }
    }
    struct Mark: Equatable, Identifiable {
        var id: String
        var at: Date
        var ended: Date?
        var state: State
        var error = ""
    }

    static let limit = 7
    /// The last executions, the newest first.
    var marks: [Mark]
    /// When it last ran, for a workflow whose executions are no longer kept.
    var lastRun: Date?

    var state: State { marks.first?.state ?? (lastRun == nil ? .never : .earlier) }
    var error: String { state == .failed ? marks.first?.error ?? "" : "" }

    /// `runs` and `programs` are those of this workflow, in any order. `since`: it is running now, and started then.
    init(runs: [WFRun], programs: [WFProgramRun] = [], since: Date? = nil, lastRun: Date? = nil) {
        var all = runs.filter { $0.parentRunId == nil }.map { run in
            Mark(id: run.id, at: run.startedAt, ended: run.endedAt,
                 state: run.status == .running ? .running : run.status == .succeeded ? .completed : WFLive.isStopped(run) ? .stopped : .failed, error: run.error)
        } + programs.map { Mark(id: $0.id, at: $0.at, ended: $0.ended, state: $0.failed ? .failed : .completed, error: $0.failed ? $0.text : "") }
        all.sort { $0.at > $1.at }
        if let since, !all.contains(where: { $0.state == .running }) { all.insert(Mark(id: "now", at: since, state: .running), at: 0) }
        (marks, self.lastRun) = (Array(all.prefix(Self.limit)), lastRun)
    }

    /// The status of a workflow with parts: what matters most among theirs.
    static func whole(_ parts: [State]) -> State {
        [State.running, .failed, .stopped, .completed, .earlier].first(where: parts.contains) ?? .never
    }

    /// `10 workflows: 1 running, 8 completed, 1 failed`; nil when there is none.
    static func summary(_ states: [State]) -> String? {
        guard !states.isEmpty else { return nil }
        let parts = State.allCases.compactMap { state in
            let count = states.filter { $0 == state }.count
            return count == 0 ? nil : "\(count) \(state.label.lowercased())"
        }
        return "\(states.count) \(states.count == 1 ? "workflow" : "workflows"): \(parts.joined(separator: ", "))"
    }
}

// MARK: An execution of a job

extension WFLive {
    static func isStopped(_ run: WFRun) -> Bool { run.status == .failed && run.error == WFWorkflow.stopped }

    /// What a run of a job said to the CEO; empty when it had nothing to tell.
    static func said(_ run: WFRun) -> String {
        let (points, text) = WFTopic.read(run.output, at: run.startedAt)
        return points?.isEmpty == true || text.hasPrefix("[SILENT]") || text.hasSuffix("[SILENT]") ? "" : text
    }

    /// The start of what a run said, on one line of a box, without the marks of Markdown.
    static func brief(_ text: String) -> String {
        WFUpdate.short(text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: ""), 90)
    }

    /// "RUN-4F2A9C": a run's name in the table.
    static func name(ofRun id: String) -> String { "RUN-" + id.filter { $0.isLetter || $0.isNumber }.prefix(6).uppercased() }

    /// 23:34:07. Always 24 hours, so that a time without am or pm cannot be taken for another.
    static func clock(_ date: Date, seconds: Bool = true, zone: TimeZone = .current) -> String {
        date.formatted(Date.VerbatimFormatStyle(format: seconds ? "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)" : "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)", timeZone: zone, calendar: Calendar(identifier: .gregorian)))
    }

    static func startedBy(_ hand: Bool) -> String { "Started by: \(hand ? "Run now" : "Schedule")" }

    /// The steps of a run of a job: Trigger, Collect, the workflow's own steps, Report to the CEO.
    static func execution(_ run: WFRun, in runs: [WFRun]) -> [WFExecStep] {
        let flow = run.flow ?? [WFFlowState(title: "\(run.memberName) does the work")]
        let going = run.status == .running, ok = run.status == .succeeded, stopped = isStopped(run)
        let said = said(run), ended = run.endedAt
        // Where the run is: the step that is running, else the first one after the last report, else the report to the CEO.
        let last = flow.lastIndex { $0.state != .waiting }
        let open = flow.firstIndex { $0.state == .running } ?? last.map { $0 + 1 } ?? 0
        let here: WFExecStep.State = going ? .running : stopped ? .stopped : .failed
        var steps = [WFExecStep(id: "\(run.id):trigger", title: "Trigger", at: run.startedAt, detail: startedBy(run.origin == "jobnow"))]
        if run.collected == true { steps.append(WFExecStep(id: "\(run.id):collect", title: "Collect", detail: "A program gathered the facts")) }

        for (index, step) in flow.enumerated() {
            var state: WFExecStep.State
            switch step.state {
            case .done: state = .completed
            case .skipped: state = .skipped
            case .failed: state = .failed
            case .running: state = ok ? .completed : here
            case .waiting:
                if ok { state = flow.count == 1 ? .completed : .notReported }
                else { state = index == open ? here : index < open ? .notReported : .notReached }
            }
            let single = flow.count == 1
            let from = single ? run.startedAt : step.startedAt, to = step.endedAt ?? ended ?? .distantFuture
            var lines = step.note.isEmpty ? [] : [step.note]
            var work = ""
            if let from, state != .notReached {
                let within = run.steps.filter { $0.at >= from && $0.at <= to }
                let asked = children(of: run.id, in: runs).filter { $0.startedAt >= from && $0.startedAt <= to }
                var names: [String] = []
                for child in asked where !names.contains(child.memberName) { names.append(child.memberName) }
                if !names.isEmpty { lines.append("Asked \(names.joined(separator: ", "))") }
                var part = run
                part.steps = within
                let used = tools(part)
                if !used.isEmpty { lines.append(used) }
                work = (asked.map { "\($0.memberName): \($0.status == .failed ? $0.error : $0.status == .running ? "is working on it" : $0.output)" }
                    + within.filter { $0.kind == .tool }.map { "\($0.title)  \($0.detail.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")" }).joined(separator: "\n")
            }
            if index == open, state == .failed || state == .stopped, !run.error.isEmpty, !stopped { lines.append(run.error) }
            let at: Date? = switch state {
            case .completed, .failed, .stopped, .skipped: step.endedAt ?? (single || step.state == .running || index == open ? ended : step.startedAt)
            case .running: from
            case .notReported, .notReached: nil
            }
            steps.append(WFExecStep(id: "\(run.id):\(index)", title: step.title, memberId: run.memberId, state: state, at: at,
                                    detail: lines.joined(separator: "\n"), answered: work))
        }

        var report = WFExecStep(id: "\(run.id):report", title: "Report to the CEO", state: .notReached)
        if ok {
            (report.state, report.at) = said.isEmpty ? (.skipped, nil) : (.completed, ended)
            (report.detail, report.answered) = (said.isEmpty ? "Nothing to tell" : brief(said), said)
        } else if open >= flow.count {
            (report.state, report.at, report.detail) = (here, ended, going || stopped ? "" : run.error)
        }
        return steps + [report]
    }

    /// The steps of a run that a program did alone. `run` nil: it is running now, since `since`.
    static func execution(_ run: WFProgramRun?, since: Date = Date()) -> [WFExecStep] {
        let id = run?.id ?? "now", failed = run?.failed == true, text = run?.text ?? ""
        return [WFExecStep(id: "\(id):trigger", title: "Trigger", at: run?.at ?? since, detail: startedBy(run?.byHand == true)),
                WFExecStep(id: "\(id):program", title: "Run the program", state: run == nil ? .running : failed ? .failed : .completed, at: run?.ended ?? since,
                           detail: failed ? text : "", answered: failed ? "" : text),
                WFExecStep(id: "\(id):report", title: "Report to the CEO", state: run == nil || failed ? .notReached : text.isEmpty ? .skipped : .completed, at: run.flatMap { failed || text.isEmpty ? nil : $0.ended },
                           detail: run == nil || failed ? "" : text.isEmpty ? "Nothing to tell" : brief(text), answered: failed ? "" : text)]
    }
}

// MARK: The flowchart

enum WFFlowMark { case none, done, failed, now }

/// One box or diamond of the flowchart.
struct WFFlowNode: Identifiable, Equatable {
    enum Kind { case trigger, step, decision, report }
    /// The other way out of a decision, along a line to the right.
    struct Branch: Equatable {
        var label: String
        var title: String
        var lines: [String] = []
        /// Something went wrong and someone hears of it: red, with a number.
        var isAlert = false
        /// The last run went this way.
        var taken = false
    }
    var id = 0
    var kind = Kind.step
    var title: String
    var tag = ""
    /// The agent that does it.
    var memberId: String?
    var points: [String] = []
    var branch: Branch?
    var mark = WFFlowMark.none

    /// The answer that goes on down.
    var onward: String? { branch.map { $0.label == "No" ? "Yes" : "No" } }
}

/// What the flowchart of a job is drawn from.
struct WFFlowFacts {
    var agent: (id: String, name: String)?
    /// Its times in words, and its next run.
    var trigger: [String]
    var instructions = ""
    var collects = false
    var device = "this Mac"
    /// The longest a run may take.
    var minutes: Int?
    /// The points of Report to the CEO.
    var report: [String]
    /// What happens when a run failed, after where the failed step is seen.
    var failure: [String] = []
}

extension WFWorkflow {
    /// The flow of a job from top to bottom. `last` is the last run as steps (`WFLive.execution`), empty when it never ran.
    static func chart(_ facts: WFFlowFacts, last: [WFExecStep] = []) -> [WFFlowNode] {
        func mark(_ step: WFExecStep?) -> WFFlowMark {
            switch step?.state {
            case .completed, .skipped, .notReported: .done
            case .failed, .stopped: .failed
            case .running: .now
            case .notReached, nil: .none
            }
        }
        let report = last.last
        var work = Array(last.dropFirst().dropLast())
        var nodes = [WFFlowNode(kind: .trigger, title: "Trigger", tag: "Schedule", points: facts.trigger, mark: mark(last.first))]
        if let agent = facts.agent {
            nodes.append(WFFlowNode(kind: .decision, title: "Ready to start?",
                                    branch: .init(label: "No", title: "It does not start", lines: ["\(agent.name) is stopped, or agents are switched off on \(facts.device)", "Set \(agent.name) to Active, or turn agents on in \(WFPlace.settings)"], isAlert: true),
                                    mark: mark(last.first)))
            let collected = work.first?.title == "Collect" ? work.removeFirst() : nil
            if facts.collects { nodes.append(WFFlowNode(title: "Collect", tag: "Program", points: ["A program gathers the facts before the agent starts"], mark: last.isEmpty ? .none : mark(collected ?? last.first))) }
            let steps = boxes(facts.instructions, agent: agent.name)
            // The instructions changed since the last run: its steps are not these, so the marks are those of the run as a whole.
            let same = work.map(\.title) == steps.map(\.title)
            let whole: WFFlowMark = work.contains { $0.state == .running } || report?.state == .running ? .now : work.contains { $0.state == .failed || $0.state == .stopped } ? .failed : last.isEmpty ? .none : .done
            for (index, step) in steps.enumerated() {
                let mark = same ? mark(work[index]) : whole == .failed && index > 0 ? .none : whole
                nodes.append(WFFlowNode(title: step.title, tag: agent.name, memberId: agent.id, points: step.points, mark: mark))
                for decision in step.decisions {
                    nodes.append(WFFlowNode(kind: .decision, title: decision.question, branch: .init(label: "Yes", title: decision.action), mark: mark == .done ? .done : .none))
                }
            }
        } else {
            nodes.append(WFFlowNode(title: "Run the program", tag: "Program", points: ["A program does the work; no agent takes part"], mark: mark(work.first)))
        }
        // How the last run ended: it finished when its report was made or not needed.
        let finished = report?.state == .completed || report?.state == .skipped
        let broke = last.contains { $0.state == .stopped } || (!finished && last.contains { $0.state == .failed })
        nodes.append(WFFlowNode(kind: .decision, title: "Finished?",
                                branch: .init(label: "No", title: "The run failed", lines: ["The step where it stopped is red here and on the Execution tab"] + facts.failure + (facts.minutes.map { ["A run may take \($0) minutes"] } ?? []), isAlert: true, taken: broke),
                                mark: finished ? .done : broke ? .failed : .none))
        nodes.append(WFFlowNode(kind: .decision, title: "Anything to tell?",
                                branch: .init(label: "No", title: "It ends quietly", lines: ["The run is on the Execution tab, and nothing is reported"], taken: report?.state == .skipped),
                                mark: finished ? .done : .none))
        nodes.append(WFFlowNode(kind: .report, title: "Report to the CEO", tag: "CEO Update", points: facts.report, mark: report?.state == .completed ? .done : report?.state == .running ? .now : report?.state == .failed ? .failed : .none))
        for index in nodes.indices { nodes[index].id = index }
        return nodes
    }
}
