import Foundation

/// A goal that runs as a loop (spec section 36): the CEO sets the goal, an agent evaluates it and recommends a
/// plan, the CEO approves, the agent acts and reports, the CEO reviews and comments, and so on until the goal is
/// reached or the CEO stops it. Everything here is pure: the engine starts the runs, the pages only draw.

/// One thing that happened in a goal's loop.
struct WFGoalStep: Hashable, Sendable, Identifiable {
    enum Kind: String, Sendable { case plan, approval, report, comment, problem, reached, stopped }
    static let textLimit = 8_000

    var id = UUID().uuidString.lowercased()
    var kind: Kind
    var at = Date()
    var text = ""
    /// The run that wrote a plan, a report or a problem.
    var run: String?
    var extra: [String: JSONValue] = [:]

    init(_ kind: Kind, _ text: String = "", at: Date = Date(), run: String? = nil) {
        (self.kind, self.at, self.run) = (kind, at, run)
        self.text = String(text.prefix(WFGoalStep.textLimit))
    }

    init?(json: JSONValue) {
        var reader = JSONReader(json)
        id = reader.string("id")
        guard let kind = Kind(rawValue: reader.string("kind")), !id.isEmpty else { return nil }
        self.kind = kind
        at = reader.date("at") ?? Date(timeIntervalSince1970: 0)
        text = String(reader.string("text").prefix(WFGoalStep.textLimit))
        run = reader.optionalString("run")
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        object["id"] = .string(id)
        object["kind"] = .string(kind.rawValue)
        object["at"] = .string(WFTime.string(at))
        object["text"] = .string(text)
        if let run, !run.isEmpty { object["run"] = .string(run) }
        return .object(object)
    }

    /// The kind in the words the page shows.
    var title: String {
        switch kind {
        case .plan: "Evaluation and plan"
        case .approval: "You approved the plan"
        case .report: "Report"
        case .comment: "Your comment"
        case .problem: "Problem"
        case .reached: "Goal reached"
        case .stopped: "Goal stopped"
        }
    }
}

/// What the CEO, or the end of a run, does to a loop.
enum WFGoalEvent: Sendable {
    /// The CEO starts the loop, or starts it again, with this agent.
    case start(agent: String)
    case answer(String, run: String)
    case failure(String, run: String)
    case approve(String)
    /// In `plan`: change the plan. In `review`: go on acting, with these words.
    case comment(String)
    /// In `review`: go back to a new plan, with these words.
    case replan(String)
    case retry
    case reached
    case stop
    /// The app closed while the agent worked.
    case lost
}

struct WFGoalLoop: Hashable, Sendable, Identifiable {
    enum State: String, Sendable { case evaluating, plan, acting, review, problem, reached, stopped }
    enum Phase: String, Sendable { case evaluate, act }
    static let commentLimit = 4_000, stepLimit = 200
    static let origin = "goal"
    static let lostText = "The app closed before the agent finished."
    static let noAgent = "Choose an active agent for this goal."

    /// The goal's id.
    var goal: String
    /// The goal's name when the loop last started a run.
    var name = ""
    var agent = ""
    var state = State.evaluating
    var phase: Phase?
    var steps: [WFGoalStep] = []
    var extra: [String: JSONValue] = [:]

    var id: String { goal }

    init(goal: String, name: String, agent: String) { (self.goal, self.name, self.agent) = (goal, name, agent) }

    init?(json: JSONValue) {
        var reader = JSONReader(json)
        goal = reader.string("goal")
        name = reader.string("name")
        agent = reader.string("agent")
        guard !goal.isEmpty, let state = State(rawValue: reader.string("state")) else { return nil }
        self.state = state
        phase = Phase(rawValue: reader.string("phase"))
        var seen = Set<String>()
        steps = Array(reader.array("steps").compactMap(WFGoalStep.init(json:)).filter { seen.insert($0.id).inserted }.suffix(WFGoalLoop.stepLimit))
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        object["goal"] = .string(goal)
        object["name"] = .string(name)
        object["agent"] = .string(agent)
        object["state"] = .string(state.rawValue)
        if let phase { object["phase"] = .string(phase.rawValue) }
        object["steps"] = .array(steps.map(\.json))
        return .object(object)
    }

    /// A run is going, or should be.
    var isWorking: Bool { state == .evaluating || state == .acting }
    /// The loop waits for the CEO.
    var waitsForCEO: Bool { state == .plan || state == .review || state == .problem }
    var isEnded: Bool { state == .reached || state == .stopped }

    /// The loop after the event, or nil when the event changes nothing in this state. `loop` nil: the goal has none yet.
    /// A result in `evaluating` or `acting` means one run of the agent must start now.
    static func apply(_ event: WFGoalEvent, to loop: WFGoalLoop?, goal: String, name: String, now: Date = Date()) -> WFGoalLoop? {
        func clean(_ text: String) -> String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(commentLimit)) }
        if case .start(let agent) = event {
            guard loop == nil || loop!.isEnded else { return nil }
            var next = loop ?? WFGoalLoop(goal: goal, name: name, agent: agent)
            (next.name, next.agent, next.state, next.phase) = (name, agent, .evaluating, .evaluate)
            return next
        }
        guard var next = loop else { return nil }
        func add(_ kind: WFGoalStep.Kind, _ text: String = "", run: String? = nil) {
            next.steps.append(WFGoalStep(kind, text, at: now, run: run))
            next.steps = Array(next.steps.suffix(stepLimit))
        }
        func work(_ phase: Phase) { (next.state, next.phase, next.name) = (phase == .evaluate ? .evaluating : .acting, phase, name) }
        switch (event, next.state) {
        case (.answer(let text, let run), .evaluating): add(.plan, text, run: run); next.state = .plan
        case (.answer(let text, let run), .acting): add(.report, text, run: run); next.state = .review
        case (.failure(let text, let run), .evaluating), (.failure(let text, let run), .acting):
            add(.problem, text.isEmpty ? "It did not finish." : text, run: run); next.state = .problem
        case (.lost, .evaluating), (.lost, .acting): add(.problem, lostText); next.state = .problem
        case (.approve(let text), .plan): add(.approval, clean(text)); work(.act)
        case (.comment(let text), .plan):
            guard !clean(text).isEmpty else { return nil }
            add(.comment, clean(text)); work(.evaluate)
        case (.comment(let text), .review):
            guard !clean(text).isEmpty else { return nil }
            add(.comment, clean(text)); work(.act)
        case (.replan(let text), .review):
            guard !clean(text).isEmpty else { return nil }
            add(.comment, clean(text)); work(.evaluate)
        case (.retry, .problem): work(next.phase ?? .evaluate)
        case (.reached, .plan), (.reached, .review), (.reached, .problem): add(.reached); next.state = .reached
        case (.stop, _) where !next.isEnded: add(.stopped); next.state = .stopped
        default: return nil
        }
        return next
    }

    // MARK: The task the agent gets

    static let evaluateHead = "GOAL LOOP — EVALUATE AND PLAN"
    static let evaluateAsk = "Evaluate this company goal and recommend a plan. Do not act on it yet: the CEO must approve the plan first. Answer with these headings: Evaluation (is the goal clear, measurable and reachable, and what is missing), Where we stand, Recommended plan (numbered steps, each with who does it and by when), What I need from the CEO, How we will know the goal is reached."
    static let actHead = "GOAL LOOP — ACT AND REPORT"
    static let actAsk = "The CEO approved the plan for this company goal. Do the next part of it now with your tools and your team, as far as you can in one run. Answer with these headings: What I did, Results, What is left, Is the goal reached (yes or no, and why), What I need from the CEO."
    static let historySteps = 12, historyText = 2_000

    /// The task for the run of the loop's present phase.
    var task: String {
        let act = phase == .act
        var blocks = [act ? WFGoalLoop.actHead : WFGoalLoop.evaluateHead, act ? WFGoalLoop.actAsk : WFGoalLoop.evaluateAsk, "Goal: \(name)"]
        if !steps.isEmpty {
            let sent = steps.suffix(WFGoalLoop.historySteps), left = steps.count - sent.count
            var history = ["History of this goal, oldest first:"]
            if left > 0 { history.append("(\(left) earlier steps left out)") }
            history += sent.map { step in
                let text = String(step.text.prefix(WFGoalLoop.historyText))
                return text.isEmpty ? "[\(step.kind.rawValue)]" : "[\(step.kind.rawValue)] \(text)"
            }
            blocks.append(history.joined(separator: "\n\n"))
        }
        if let last = steps.last, last.kind == .comment {
            blocks.append("The CEO's newest comment, which you must follow: \(last.text)")
        }
        return blocks.joined(separator: "\n\n")
    }

    /// The goal's name out of a task made by `task`: the title of its CEO Update.
    static func name(inTask task: String) -> String? {
        guard task.hasPrefix(evaluateHead) || task.hasPrefix(actHead) else { return nil }
        return task.split(whereSeparator: \.isNewline).first { $0.hasPrefix("Goal: ") }.map { String($0.dropFirst(6)) }
    }

    // MARK: What the page draws

    enum Box: Sendable { case idle, now, done, failed }
    static let boxTitles = ["Goal", "Evaluate and plan", "Approve", "Act", "Review"]

    /// The five boxes: Goal → Evaluate and plan → Approve → Act → Review.
    static func boxes(_ loop: WFGoalLoop?) -> [Box] {
        guard let loop else { return Array(repeating: .idle, count: 5) }
        func at(_ index: Int, _ mark: Box) -> [Box] { (0..<5).map { $0 < index ? .done : $0 == index ? mark : .idle } }
        switch loop.state {
        case .evaluating: return at(1, .now)
        case .plan: return at(2, .now)
        case .acting: return at(3, .now)
        case .review: return at(4, .now)
        case .problem: return at(loop.phase == .act ? 3 : 1, .failed)
        case .reached: return Array(repeating: .done, count: 5)
        case .stopped: return Array(repeating: .idle, count: 5)
        }
    }

    /// The loop's state in words.
    static func words(_ loop: WFGoalLoop?) -> String {
        switch loop?.state {
        case nil: "Not started"
        case .evaluating: "Agent is evaluating"
        case .plan: "Plan waits for your approval"
        case .acting: "Agent is working"
        case .review: "Report waits for your review"
        case .problem: "Problem"
        case .reached: "Reached"
        case .stopped: "Stopped"
        }
    }
}

extension WorkforceDoc {
    func goalLoop(_ goal: String) -> WFGoalLoop? { goalLoops.first { $0.goal == goal } }

    /// How many goals wait for the CEO: the number beside CEO Goal in the sidebar.
    var goalsWaiting: Int { goalLoops.filter(\.waitsForCEO).count }

    /// The agent may work on a goal: it is there, an agent, and active.
    func canWorkOnGoal(_ agent: String) -> Bool { member(agent).map { $0.isAgent && $0.enabled } ?? false }
}
