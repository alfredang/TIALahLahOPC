import Foundation

/// The AI assistant panel's chat with one of the company's own agents, or with a team (spec sections 38 and 44).
/// Pure: the view only draws, sends and keeps the turns on the device.
enum WFAssistant {
    static let origin = "chat"
    /// The turns kept on the device, and how many of them go with a new message.
    static let kept = 50, sent = 24

    struct Turn: Codable, Equatable, Sendable {
        var owner: Bool
        var text: String
        /// A run that failed or was stopped: shown in red and left out of the next input.
        var failed = false
        /// The names of what was newly attached with a message, and of the files saved for an answer (spec section 57).
        var files: [String]?
        /// Who answered, when several agents did (spec section 60): the agent's id and its name then.
        var memberId: String?
        var name: String?
        /// The answer of an agent that was handed a part. It is shown, and not sent again with the next message.
        var part: Bool?
    }

    static let title = "What should the team work on?"
    static func intro(_ name: String) -> String {
        "Ask for advice on the business, or about your plan. \(name) answers with its tools and can ask its team."
    }
    static let noAgent = "Add an AI agent first (Workforce ▸ Agent)."

    static let starters: [(group: String, lines: [String])] = [
        ("RUN THE COMPANY", ["Propose this quarter's strategy", "Research my market and competitors", "Plan a new product", "Draft replies to customer questions"]),
        ("MANAGE THE TEAM", ["Which AI agent should I add for marketing, and what should its role be?",
                             "Suggest the roles a one person company needs, and who reports to whom",
                             "Summarise what got done this week from my tasks"]),
        ("PLAN MY DAY", ["What needs me today?", "What is overdue, and what should I chase first?"]),
    ]

    static func keep(_ turns: [Turn]) -> [Turn] { Array(turns.suffix(kept)) }

    /// The message, then what was said before in the form a chat app's messages have.
    static func input(_ text: String, earlier: [Turn]) -> String {
        let lines = earlier.filter { !$0.failed && $0.part != true }.suffix(sent).map { "\($0.owner ? "Owner" : "You"): \($0.text)" }
        return lines.isEmpty ? text : text + WorkforceEngine.earlierMark + lines.joined(separator: "\n\n")
    }
}

// MARK: The model menu of the chat box (spec section 44)

extension WFAssistant {
    struct ModelChoice: Equatable, Sendable {
        var id: String
        var label: String
    }

    /// What the menu lists for the agent that answers. An empty id is the subscription app's own default.
    static func modelChoices(_ member: WFMember) -> [ModelChoice] {
        let provider = WFProvider(rawValue: member.model.provider)
        var list = (provider?.builtInModels ?? []).map { ModelChoice(id: $0, label: provider?.modelLabel($0) ?? $0) }
        let current = member.model.model
        if member.runnerKind != .api { list.insert(ModelChoice(id: "", label: "\(member.runnerKind.app)'s default"), at: 0) }
        else if current.isEmpty { list.insert(ModelChoice(id: "", label: "Choose a model"), at: 0) }
        if !current.isEmpty, !list.contains(where: { $0.id == current }) { list.append(ModelChoice(id: current, label: current)) }
        return list
    }

    /// The agent with this model, or nil when nothing changes. The effort goes back to the model's default.
    static func picking(_ model: String, for member: WFMember) -> WFMember? {
        guard model != member.model.model else { return nil }
        var ref = member.model
        ref.model = model
        return member.switched(to: ref)
    }
}

// MARK: One agent or a team (spec section 44)

extension WFAssistant {
    /// Who the panel is with: one agent, or a team whose lead answers.
    enum Who: Equatable, Sendable {
        case agent(WFMember)
        case team(WFTeam, lead: WFMember)

        /// The agent whose run a message starts.
        var member: WFMember {
            switch self {
            case .agent(let member): member
            case .team(_, let lead): lead
            }
        }

        /// What the device remembers: the agent's id, or `team:<team id>`.
        var choice: String {
            switch self {
            case .agent(let member): member.id
            case .team(let team, _): WFAssistant.choice(of: team)
            }
        }
    }

    static let teamPrefix = "team:", teamsHeading = "Teams"
    static func choice(of team: WFTeam) -> String { teamPrefix + team.id }
    static func teamLabel(_ name: String) -> String { "Team: \(name)" }
    static func teamIntro(_ team: String, lead: String) -> String { "Ask the \(team) team. \(lead) answers and can hand parts to the team." }
    static func teamHint(_ team: String) -> String { "Ask the \(team) team." }

    /// The structure a chat with this team runs in. A Kanban team is asked as hub and spoke: a chat has no card.
    static func mode(of team: WFTeam) -> WFMode { team.mode == .kanban ? .hub : team.mode }

    /// A press on Chat: who the panel is with afterwards, and whether that is a new chat. While an answer is
    /// being made the press changes nothing.
    static func opened(_ wanted: String, from current: String, busy: Bool) -> (choice: String, fresh: Bool) {
        busy || wanted == current ? (current, false) : (wanted, true)
    }
}

extension WorkforceDoc {
    /// Who can answer in the panel: the active agents, the coordinator first.
    var assistants: [WFMember] {
        let lead = coordinator?.id
        return members.filter { $0.isAgent && $0.enabled }.sorted { ($0.id == lead ? 0 : 1) < ($1.id == lead ? 0 : 1) }
    }

    /// The active agent that leads this team, if it has one. A team of people only has none.
    func chatLead(of team: WFTeam) -> WFMember? {
        member(team.leadId).flatMap { $0.isAgent && $0.enabled ? $0 : nil }
    }

    /// The teams the panel's menu lists after the agents: every team with a lead.
    var assistantTeams: [WFTeam] { allTeams.filter { chatLead(of: $0) != nil } }

    /// The panel's menu: the agents, then the teams.
    var assistantMenu: (agents: [String], teams: [String]) {
        (assistants.map(\.name), assistantTeams.map { WFAssistant.teamLabel($0.name) })
    }

    /// A remembered choice read back. One that is gone is the coordinator; nil only without an active agent.
    func assistant(_ choice: String) -> WFAssistant.Who? {
        if choice.hasPrefix(WFAssistant.teamPrefix) {
            let id = String(choice.dropFirst(WFAssistant.teamPrefix.count))
            if let team = allTeams.first(where: { $0.id == id }), let lead = chatLead(of: team) { return .team(team, lead: lead) }
        } else if let agent = assistants.first(where: { $0.id == choice }) {
            return .agent(agent)
        }
        return assistants.first.map(WFAssistant.Who.agent)
    }
}

extension WorkforceEngine {
    /// A message to a team: one run of the team's lead, with the team and its structure, as a task given to
    /// the team starts. Nil when the team has no lead.
    @discardableResult
    func chat(_ input: String, with team: WFTeam, files: WFFileSpace? = nil, shell: Bool = false) -> String? {
        guard let lead = store.doc.chatLead(of: team) else { return nil }
        return start(lead, input: input, origin: WFAssistant.origin, team: team.storedID, mode: WFAssistant.mode(of: team), files: files, shell: shell)
    }

    /// A skill pasted into the chat box (spec section 71): when what the CEO typed is the command, the app adds the skill
    /// itself, for the agent of the chat or the lead of its team, and this is the run's id. Nil: an ordinary message, for
    /// the agent. It is decided on the typed line alone, before the earlier turns of the chat are put under it.
    func chatSkill(_ typed: String, with member: WFMember, team: WFTeam? = nil) -> String? {
        guard let line = WFSkillShop.chatSkillLine(typed) else { return nil }
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let team else { return addSkillFromChat(member, input: text, source: line.source) }
        guard let lead = store.doc.chatLead(of: team) else { return nil }
        return addSkillFromChat(lead, input: text, source: line.source, team: team.storedID)
    }
}

// MARK: A group chat (spec section 60)

extension WFAssistant {
    static let groupChat = "Group chat", groupNew = "New group chat…", groupTitle = "New group chat", groupStart = "Start chat"
    static let groupTwo = "Choose at least two agents.", groupName = "Give the group chat a name."

    /// "Group chat", then "Group chat 2": the first that no team has, without case.
    static func groupChatName(taken: [String]) -> String {
        let used = Set(taken.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var n = 1
        while true {
            let name = n == 1 ? groupChat : "\(groupChat) \(n)"
            if !used.contains(name.lowercased()) { return name }
            n += 1
        }
    }

    /// The lead is the first one ticked until another is chosen; a lead that is unticked gives way to the next.
    static func groupLead(ticked: [String], chosen: String) -> String { ticked.contains(chosen) ? chosen : ticked.first ?? "" }

    /// The group chat that is there already (spec section 71): a team of the CEO's own with that name, without case, the
    /// same agents in any order and the same lead. Start chat opens it and makes no second team. Nil when there is none:
    /// a team of that name with other agents is refused as before.
    static func sameGroupChat(_ teams: [WFTeamRecord], name: String, ticked: [String], chosen: String) -> String? {
        let want = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), lead = groupLead(ticked: ticked, chosen: chosen), set = Set(ticked)
        return teams.first { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == want && $0.memberIds.count == set.count && $0.memberIds.allSatisfy(set.contains) && ($0.leadId ?? $0.memberIds.first) == lead }?.id
    }

    /// What stops Start chat; nil when nothing does.
    static func groupChatCheck(name: String, ticked: [String]) -> String? {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? groupName : ticked.count < 2 ? groupTwo : nil
    }

    /// The team a group chat is: those members, that lead, hub and spoke.
    static func groupChat(name: String, ticked: [String], chosen: String) -> WFTeamRecord {
        WFTeamRecord(name: name.trimmingCharacters(in: .whitespacesAndNewlines), memberIds: ticked, leadId: groupLead(ticked: ticked, chosen: chosen), mode: .hub)
    }

    /// The most of a hand-off answer that is shown before Show more.
    static let bubbleMax = 600, showMore = "Show more", showLess = "Show less"
    static func bubbleText(_ text: String, whole: Bool) -> (text: String, more: Bool) {
        text.count > bubbleMax ? (whole ? text : String(text.prefix(bubbleMax)) + "…", true) : (text, false)
    }

    /// The runs under one run, at any depth, in the order they started; a run before the runs it started. Looking back is left out.
    static func runsUnder(_ runs: [WFRun], _ top: WFRun) -> [WFRun] {
        let by = Dictionary(runs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func depth(_ run: WFRun) -> Int {
            var at: WFRun? = run, n = 0
            while let now = at, n <= 20 {
                if now.id == top.id { return n }
                at = now.parentRunId.flatMap { by[$0] }
                n += 1
            }
            return -1
        }
        return runs.map { (run: $0, depth: depth($0)) }.filter { $0.depth > 0 && !WorkforceEngine.isQuiet($0.run.origin) }
            .sorted { ($0.run.startedAt, $0.depth) < ($1.run.startedAt, $1.depth) }.map(\.run)
    }

    /// What the chat gains when a run ends: the answer of every agent that was handed a part and finished, then the answer
    /// of the agent the CEO wrote to, with its name when someone else answered too. `name` gives an agent's name now.
    static func answerTurns(_ runs: [WFRun], _ top: WFRun, name: (String) -> String?) -> [Turn] {
        let files = top.saved.flatMap { $0.isEmpty ? nil : $0 }
        guard top.status == .succeeded else { return [Turn(owner: false, text: top.error.isEmpty ? "The task did not finish." : top.error, failed: true, files: files)] }
        func said(_ run: WFRun) -> String { run.output.trimmingCharacters(in: .whitespacesAndNewlines) }
        let parts = runsUnder(runs, top).filter { $0.status == .succeeded && !said($0).isEmpty && name($0.memberId) != nil }
            .map { Turn(owner: false, text: said($0), memberId: $0.memberId, name: name($0.memberId), part: true) }
        let lead = parts.isEmpty ? nil : name(top.memberId)
        return parts + [Turn(owner: false, text: said(top).isEmpty ? "(No answer.)" : said(top), files: files, memberId: lead == nil ? nil : top.memberId, name: lead)]
    }

    /// The line under the chat while the answer is made: who works now, or the last step of the agent the CEO wrote to.
    static func workingLine(_ runs: [WFRun], _ top: WFRun?, lead: String, name: (String) -> String?) -> String {
        if let top, let busy = runsUnder(runs, top).last(where: { $0.status == .running && name($0.memberId) != nil }), let who = name(busy.memberId) { return "\(who) is working…" }
        if let title = top?.steps.last?.title, !title.isEmpty { return title }
        return "\(lead) is working…"
    }
}
