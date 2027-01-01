import Foundation

// Ontology re-training: every agent reads the Company Ontology again every month (spec section 79).
// The rules are here, without views: when a session is, who owes it, where an agent stands, and the task.

/// The workflow's settings (`ontologyTraining` in the team file): on, day 1, unless the CEO chose.
struct WFTrainingPlan: Equatable, Sendable {
    var on = true
    /// The day of the month, 1 to 28.
    var day = 1
    /// From when sessions count. The desktop app writes it; until then no session has taken place.
    var since: Date?

    init() {}

    init(json: JSONValue) {
        on = json["on"].boolValue != false
        day = min(max(json["day"].intValue ?? 1, 1), 28)
        since = WFTime.date(json["since"].stringValue)
    }

    var json: JSONValue {
        var object: [String: JSONValue] = ["on": .bool(on), "day": .number(Double(day))]
        if let since { object["since"] = .string(WFTime.string(since)) }
        return .object(object)
    }
}

enum WFTraining {
    static let origin = "retraining", key = "ontologyTraining"
    static let name = "Ontology re-training"
    static let hour = 9, tries = 3
    /// How long after a session an agent that has not learned yet is only due, not missed. Also the time between two tries.
    static let grace: TimeInterval = 24 * 3_600
    /// How long after a session an agent that never learned is still given the re-training in place of its onboarding.
    static let newcomers: TimeInterval = 72 * 3_600

    static let lead = "Every agent goes through the Company Ontology again every month, so that it works from what is true today. One that missed it is flagged on its page."
    static let every = "Every month", dayOfMonth = "Day of the month", trainAll = "Re-train all now", trainNow = "Re-train now"

    enum State: String, Equatable, Sendable { case none, running, due, missed, trained }

    // MARK: When

    private static func at(_ month: DateComponents, _ plan: WFTrainingPlan, _ calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: month.year, month: month.month, day: plan.day, hour: hour))
    }

    /// The last session: not after now, and not before the time from which sessions count.
    static func session(_ plan: WFTrainingPlan, now: Date, calendar: Calendar = .current) -> Date? {
        guard plan.on, let since = plan.since else { return nil }
        for back in 0...1 {
            guard let month = calendar.date(byAdding: .month, value: -back, to: now), let day = at(calendar.dateComponents([.year, .month], from: month), plan, calendar) else { continue }
            if day <= now { return day >= since ? day : nil }
        }
        return nil
    }

    /// The next session after now.
    static func next(_ plan: WFTrainingPlan, now: Date, calendar: Calendar = .current) -> Date? {
        let from = max(now, plan.since ?? now)
        for ahead in 0...1 {
            guard let month = calendar.date(byAdding: .month, value: ahead, to: from), let day = at(calendar.dateComponents([.year, .month], from: month), plan, calendar) else { continue }
            if day > now, day >= from { return day }
        }
        return nil
    }

    /// `1 February 2027`.
    static func words(_ date: Date, _ calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        (formatter.locale, formatter.calendar, formatter.timeZone, formatter.dateFormat) = (Locale(identifier: "en_GB"), calendar, calendar.timeZone, "d MMMM yyyy")
        return formatter.string(from: date)
    }

    // MARK: Who

    /// The agents that take part: not an agent on another server, and no person.
    static func takesPart(_ member: WFMember) -> Bool { member.isAgent && !member.isOutside }

    /// When an agent last learned the ontology: its onboarding or a re-training, whichever is later.
    static func learned(_ member: WFMember) -> Date? { [member.onboardedAt, member.trainedAt].compactMap { $0 }.max() }

    static func state(_ member: WFMember, doc: WorkforceDoc, running: Bool = false, now: Date, calendar: Calendar = .current) -> State {
        guard takesPart(member) else { return .none }
        if running { return .running }
        // One that never learned says so already: Not onboarded.
        guard let session = session(doc.ontologyTraining, now: now, calendar: calendar), let learned = learned(member) else { return .none }
        return learned >= session ? .trained : now.timeIntervalSince(session) >= grace ? .missed : .due
    }

    static func label(_ state: State) -> String {
        switch state {
        case .none: ""
        case .running: "Re-training…"
        case .due: "Re-training due"
        case .missed: "Re-training missed"
        case .trained: "Re-trained"
        }
    }

    /// The agent the timer starts now, or nil: one at a time, at most three tries in a session, a day between two.
    static func owed(_ doc: WorkforceDoc, runs: [WFRun], now: Date, calendar: Calendar = .current) -> WFMember? {
        guard let session = session(doc.ontologyTraining, now: now, calendar: calendar) else { return nil }
        let trainings = runs.filter { $0.origin == origin && $0.parentRunId == nil }
        guard !trainings.contains(where: { $0.status == .running }) else { return nil }
        return doc.members.first { member in
            guard takesPart(member), member.enabled else { return false }
            guard learned(member).map({ $0 < session }) ?? (now.timeIntervalSince(session) < newcomers) else { return false }
            let own = trainings.filter { $0.memberId == member.id }
            return own.filter { $0.startedAt >= session }.count < tries && !own.contains { now.timeIntervalSince($0.startedAt) < grace }
        }
    }

    // MARK: Words on screen

    /// `3 of 4 active agents re-trained, 1 missed it`.
    static func line(_ doc: WorkforceDoc, now: Date, calendar: Calendar = .current) -> String {
        let all = doc.members.filter(takesPart), active = all.filter(\.enabled), plan = doc.ontologyTraining
        guard !active.isEmpty else { return "No active agent yet" }
        guard plan.on else { return "Off" }
        guard session(plan, now: now, calendar: calendar) != nil else { return next(plan, now: now, calendar: calendar).map { "The first is on \(words($0, calendar))" } ?? "Off" }
        func count(_ list: [WFMember], _ wanted: State) -> Int { list.filter { state($0, doc: doc, now: now, calendar: calendar) == wanted }.count }
        let missed = count(all, .missed)
        return "\(count(active, .trained)) of \(active.count) active agent\(active.count == 1 ? "" : "s") re-trained\(missed == 0 ? "" : ", \(missed) missed it")"
    }

    /// The red banner on the agent's page: what it missed, and what that means. Nil when it missed nothing.
    static func banner(_ member: WFMember, doc: WorkforceDoc, now: Date, calendar: Calendar = .current) -> (title: String, detail: String)? {
        guard state(member, doc: doc, now: now, calendar: calendar) == .missed, let session = session(doc.ontologyTraining, now: now, calendar: calendar), let learned = learned(member) else { return nil }
        return ("\(member.displayName) missed the re-training on the Company Ontology of \(words(session, calendar)).",
                member.enabled ? "It last learned on \(words(learned, calendar)), so it may work from old facts." : "It is stopped: set it to Active and save first.")
    }

    /// `Last learned 2 January 2027. Next re-training 1 February 2027.`
    static func dates(_ member: WFMember, doc: WorkforceDoc, now: Date, calendar: Calendar = .current) -> String {
        let plan = doc.ontologyTraining
        let after = plan.on ? next(plan, now: now, calendar: calendar).map { "Next re-training \(words($0, calendar))." } ?? "" : "Re-training is off."
        return [learned(member).map { "Last learned \(words($0, calendar))." } ?? "", after].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The boxes of the workflow.
    static func steps(_ doc: WorkforceDoc) -> [WFWorkflowStep] {
        let pages = doc.ontology.count
        return [
            WFWorkflowStep(title: "Every month", points: ["Day \(doc.ontologyTraining.day) at \(hour):00", "Every active agent, one after the other"]),
            WFWorkflowStep(title: "Pages that changed", points: ["What is new since it last learned"]),
            WFWorkflowStep(title: "The whole Company Ontology", points: ["\(pages) page\(pages == 1 ? "" : "s")"]),
            WFWorkflowStep(title: "Confirmation", points: ["The agent answers \(WFOnboarding.word) and says what it will do differently", "One that missed it is flagged on its page"]),
        ]
    }

    // MARK: The task

    static func input(for member: WFMember, doc: WorkforceDoc, calendar: Calendar = .current) -> String {
        let learned = learned(member)
        let changed = learned.map { at in doc.ontology.filter { $0.updatedAt > at } } ?? []
        let first = learned == nil ? "Every page is new to you." : changed.isEmpty ? "No page changed since then."
            : "Read the pages that changed since then first: \(changed.map(\.title).joined(separator: ", "))."
        let company = doc.companyName.isEmpty ? "the company" : doc.companyName
        let task = """
            This is your monthly re-training on the Company Ontology of \(company). \(learned.map { "You last learned it on \(WFOntologyScan.day($0, calendar))." } ?? "You have not learned it before.") Read all of it before you answer.
            1. \(first)
            2. Read every other page below again.
            3. Read the company profile and the goals, and what \(doc.ceoName) told all agents, above.
            Then answer with the word \(WFOnboarding.word) alone on the first line, followed by at most five short points: what is new for your work, and what you will do differently because of it. When nothing changed for your work, say so in one point and name the rule that matters most to it. If something you need is missing or two pages disagree, end with one line that starts with "Question:". Use no tools.
            """
        let new = Set(changed.map(\.id))
        return WFOnboarding.withPages(task, doc.ontology.filter { new.contains($0.id) } + doc.ontology.filter { !new.contains($0.id) })
    }
}

extension WorkforceDoc {
    var ontologyTraining: WFTrainingPlan {
        get { WFTrainingPlan(json: extra[WFTraining.key] ?? .null) }
        set { extra[WFTraining.key] = newValue.json }
    }
}

extension WorkforceStore {
    /// The CEO turns the workflow on or off, or picks another day. Turned on or moved, sessions count from now.
    func setTraining(on: Bool? = nil, day: Int? = nil, now: Date = Date()) {
        let before = doc.ontologyTraining
        var plan = before
        if let on { plan.on = on }
        if let day { plan.day = min(max(day, 1), 28) }
        guard plan != before else { return }
        if plan.on && !before.on || plan.day != before.day { plan.since = now }
        update(meta: true) { $0.ontologyTraining = plan }
    }
}

extension WorkforceEngine {
    /// The timer of the desktop app: starts the re-training of one agent that owes it. Agents run here, and the CEO agreed to the data notice.
    func trainDue() {
        guard store.settings.runsAgentsHere, store.settings.consented, store.doc.ontologyTraining.on else { return }
        if store.doc.ontologyTraining.since == nil { store.update(meta: true) { [now] in $0.ontologyTraining.since = now() } }
        if retraining.isEmpty, let member = WFTraining.owed(store.doc, runs: store.runs, now: now(), calendar: calendar) { retrain(member) }
    }
}
