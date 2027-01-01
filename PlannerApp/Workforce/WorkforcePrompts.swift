import Foundation

// The Prompt Library (spec section 75): the CEO's prompt templates with {{blanks}}. Pure rules only, so the
// engine tests can compile this file: reading blanks, filling them, the starter templates, and the list in the team file.

/// One template of the Prompt Library.
struct WFPrompt: Hashable, Sendable, Identifiable {
    static let titleLimit = 80, aboutLimit = 200, groupLimit = 40, textLimit = 8_000, limit = 300
    /// The group that templates from scheduled jobs go in, and the start of their ids.
    static let jobsGroup = "Scheduled Jobs", jobPrefix = "job-"

    var id = UUID().uuidString.lowercased()
    var title = ""
    var text = ""
    /// One line on what it is for. Left out of the file when empty.
    var about = ""
    /// The label it is grouped under. Left out when empty.
    var group = ""
    /// Who it is usually sent to: an agent's id, or `team:<team id>` as the chat remembers a team (spec section 44). Left out when empty.
    var to = ""
    var updatedAt = Date()
    var extra: [String: JSONValue] = [:]

    init() {}

    init?(json: JSONValue) {
        var reader = JSONReader(json)
        id = reader.string("id")
        title = WFPrompt.line(reader.string("title"), WFPrompt.titleLimit)
        text = String(reader.string("text").prefix(WFPrompt.textLimit))
        about = WFPrompt.line(reader.string("about"), WFPrompt.aboutLimit)
        group = WFPrompt.line(reader.string("group"), WFPrompt.groupLimit)
        to = reader.string("to")
        updatedAt = reader.date("updatedAt") ?? Date(timeIntervalSince1970: 0)
        extra = reader.rest
        guard !id.isEmpty else { return nil }
    }

    var json: JSONValue {
        var object = extra
        object["id"] = .string(id)
        object["title"] = .string(title)
        object["text"] = .string(text)
        if !about.isEmpty { object["about"] = .string(about) }
        if !group.isEmpty { object["group"] = .string(group) }
        if !to.isEmpty { object["to"] = .string(to) }
        object["updatedAt"] = .string(WFTime.string(updatedAt))
        return .object(object)
    }

    /// One line, without spaces at the ends or two in a row, cut to the limit.
    static func line(_ text: String, _ limit: Int) -> String {
        String(text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ").prefix(limit))
    }

    /// The blanks the CEO fills in, in the order they first appear.
    var blanks: [WFPrompts.Blank] { WFPrompts.blanks(text) }

    /// The template as it is saved, or what is wrong with it.
    func tidied(now: Date = Date()) -> Result<WFPrompt, WFPromptProblem> {
        var tidy = self
        tidy.title = WFPrompt.line(title, WFPrompt.titleLimit)
        tidy.about = WFPrompt.line(about, WFPrompt.aboutLimit)
        tidy.group = WFPrompt.line(group, WFPrompt.groupLimit)
        tidy.text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(WFPrompt.textLimit))
        tidy.updatedAt = now
        if tidy.title.isEmpty { return .failure(.noTitle) }
        if tidy.text.isEmpty { return .failure(.noText) }
        return .success(tidy)
    }
}

enum WFPromptProblem: Error, Equatable {
    case noTitle, noText, full

    var line: String {
        switch self {
        case .noTitle: "Give the template a title."
        case .noText: "Write the prompt."
        case .full: "The library is full. It holds \(WFPrompt.limit) templates."
        }
    }
}

enum WFPrompts {
    static let pageTitle = "Prompt Library"
    static let intro = "Prompts you use again and again. Write a blank as {{name}} and fill it in when you use the template."
    static let blanksHint = "A blank is {{name}}. A blank with a ready answer is {{name|answer}}. The app fills in {{today}}, {{weekday}}, {{company}}, {{ceo}} and {{agent}} by itself."
    static let noGroup = "No Group"
    static let empty = "No templates yet. Add one, or add the starter templates."
    static let nothingFound = "No template matches your search."
    static let nameLimit = 40
    /// The names the app fills in by itself, in small letters.
    static let builtins = ["today", "weekday", "company", "ceo", "agent"]

    /// A blank of a template: `{{name}}` or `{{name|default}}`.
    struct Blank: Hashable, Sendable, Identifiable {
        /// The name as it was first written.
        var name: String
        /// The name in small letters: two spellings of one name are one blank.
        var key: String
        /// The ready answer, or "" when there is none.
        var fallback = ""
        var id: String { key }
        var isBuiltin: Bool { WFPrompts.builtins.contains(key) }
    }

    private enum Piece { case text(Substring), blank(Blank, written: Substring) }

    /// A letter or a digit of any language (Unicode categories L and N), a space, `_` or `-`.
    private static func isNameScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == " " || scalar == "_" || scalar == "-" { return true }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber: return true
        default: return false
        }
    }

    private static func trimmed(_ text: Substring) -> String { text.trimmingCharacters(in: CharacterSet(charactersIn: " \t")) }

    /// What stands between `{{` and `}}`, as a blank; nil when it is not one and stays as plain text.
    static func blank(inside: Substring) -> Blank? {
        let parts = inside.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        let name = trimmed(parts[0]).split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard !name.isEmpty, name.count <= nameLimit, name.unicodeScalars.allSatisfy(isNameScalar) else { return nil }
        return Blank(name: name, key: name.lowercased(), fallback: parts.count > 1 ? trimmed(parts[1]) : "")
    }

    /// The text in pieces: plain text and blanks. A blank is `{{`, then text without `{`, `}` or a line break, then `}}`.
    private static func pieces(_ text: String) -> [Piece] {
        var found: [Piece] = [], plain = text.startIndex, at = text.startIndex
        while let open = text.range(of: "{{", range: at..<text.endIndex) {
            var end = open.upperBound
            while end < text.endIndex, !"{}\n\r".contains(text[end]), !text[end].isNewline { end = text.index(after: end) }
            if text[end...].hasPrefix("}}"), let blank = blank(inside: text[open.upperBound..<end]) {
                let close = text.index(end, offsetBy: 2)
                if plain < open.lowerBound { found.append(.text(text[plain..<open.lowerBound])) }
                found.append(.blank(blank, written: text[open.lowerBound..<close]))
                (plain, at) = (close, close)
            } else {
                // Not a blank: it stays as it is, and the next `{` may start one.
                at = text.index(after: open.lowerBound)
            }
        }
        if plain < text.endIndex { found.append(.text(text[plain...])) }
        return found
    }

    /// Every blank once, in the order of first appearance. Its ready answer is the first one written for it.
    static func allBlanks(_ text: String) -> [Blank] {
        var found: [Blank] = []
        for case .blank(let blank, _) in pieces(text) {
            if let index = found.firstIndex(where: { $0.key == blank.key }) {
                if found[index].fallback.isEmpty { found[index].fallback = blank.fallback }
            } else {
                found.append(blank)
            }
        }
        return found
    }

    /// The blanks the CEO is asked for: without the ones the app fills in.
    static func blanks(_ text: String) -> [Blank] { allBlanks(text).filter { !$0.isBuiltin } }

    /// What the app fills in by itself. `agent` is the agent's name, or "the <team> team".
    static func builtinValues(doc: WorkforceDoc, to: String = "", now: Date = Date(), calendar: Calendar = .current) -> [String: String] {
        func format(_ pattern: String) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_GB")
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = pattern
            return formatter.string(from: now)
        }
        let company = doc.companyName.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["today": format("d MMMM yyyy"), "weekday": format("EEEE"), "company": company.isEmpty ? "the company" : company,
                "ceo": doc.ceoName, "agent": receiverName(to, in: doc) ?? "the agent"]
    }

    static let teamPrefix = "team:"

    /// Who a `to` names, as the prompt says it: an agent's name, or "the Marketing team". Nil when nobody, or someone who is gone.
    static func receiverName(_ to: String, in doc: WorkforceDoc) -> String? {
        switch receiver(to, in: doc) {
        case .agent(let member): member.displayName
        case .team(let team): "the \(team.name) team"
        case nil: nil
        }
    }

    enum Receiver: Equatable { case agent(WFMember), team(WFTeam) }

    /// The agent or the team a `to` names. Nil when it is empty, or names someone who is gone or switched off.
    static func receiver(_ to: String, in doc: WorkforceDoc) -> Receiver? {
        if to.hasPrefix(teamPrefix) {
            let id = String(to.dropFirst(teamPrefix.count))
            return doc.allTeams.first { $0.id == id }.map(Receiver.team)
        }
        return doc.member(to).flatMap { $0.isAgent && $0.enabled ? .agent($0) : nil }
    }

    /// The choices of the picker **Send to**: the teams, then the agents that are switched on.
    static func receivers(_ doc: WorkforceDoc) -> (teams: [WFTeam], agents: [WFMember]) {
        (doc.allTeams, doc.members.filter { $0.isAgent && $0.enabled })
    }

    struct Filled: Equatable {
        /// The finished prompt. A blank that is still missing stands in it as it was written.
        var text: String
        /// The names of the blanks that have no answer and no ready answer, in order.
        var missing: [String]
        var isReady: Bool { missing.isEmpty && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Fills the blanks. `values` are the CEO's answers by the blank's key; `builtins` what the app knows.
    /// An answer is put in as it is: braces in an answer are never read as a blank.
    static func fill(_ text: String, values: [String: String], builtins: [String: String]) -> Filled {
        let known = Dictionary(uniqueKeysWithValues: allBlanks(text).map { ($0.key, $0) })
        var out = "", missing: [String] = []
        for piece in pieces(text) {
            switch piece {
            case .text(let plain): out += plain
            case .blank(let blank, let written):
                let typed = (values[blank.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let answer = blank.isBuiltin ? (builtins[blank.key] ?? "") : typed.isEmpty ? (known[blank.key]?.fallback ?? "") : typed
                if answer.isEmpty {
                    out += written
                    let name = known[blank.key]?.name ?? blank.name
                    if !missing.contains(name) { missing.append(name) }
                } else {
                    out += answer
                }
            }
        }
        return Filled(text: out.trimmingCharacters(in: .whitespacesAndNewlines), missing: missing)
    }

    /// What the form says when blanks are left empty.
    static func missingLine(_ names: [String]) -> String { names.isEmpty ? "" : "Fill in: \(names.joined(separator: ", "))." }

    /// What the editor says about the blanks it found.
    static func blanksLine(_ text: String) -> String {
        let all = allBlanks(text), asked = all.filter { !$0.isBuiltin }.map(\.name), own = all.filter(\.isBuiltin).map(\.name)
        if all.isEmpty { return "No blanks yet." }
        var parts: [String] = []
        if !asked.isEmpty { parts.append("Blanks you fill in: \(asked.joined(separator: ", ")).") }
        if !own.isEmpty { parts.append("Filled in by the app: \(own.joined(separator: ", ")).") }
        return parts.joined(separator: " ")
    }

    /// The templates in their groups: the groups by name without regard to capitals, the ones without a group last
    /// under `noGroup`; in a group by title. A search must find each of its words in the title, the line, the group or the text.
    static func grouped(_ prompts: [WFPrompt], search: String = "") -> [(group: String, prompts: [WFPrompt])] {
        let words = search.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let shown = prompts.filter { prompt in
            let hay = [prompt.title, prompt.about, prompt.group, prompt.text].joined(separator: "\n").lowercased()
            return words.allSatisfy(hay.contains)
        }
        func before(_ a: String, _ b: String) -> Bool { (a.lowercased(), a) < (b.lowercased(), b) }
        var names: [String] = []
        for prompt in shown where !prompt.group.isEmpty && !names.contains(where: { $0.lowercased() == prompt.group.lowercased() }) { names.append(prompt.group) }
        var out = names.sorted(by: before).map { name in
            (group: name, prompts: shown.filter { $0.group.lowercased() == name.lowercased() }.sorted { before($0.title, $1.title) })
        }
        let loose = shown.filter(\.group.isEmpty).sorted { before($0.title, $1.title) }
        if !loose.isEmpty { out.append((group: noGroup, prompts: loose)) }
        return out
    }

    /// The groups the library has, for the editor's suggestions.
    static func groupNames(_ prompts: [WFPrompt]) -> [String] { grouped(prompts).map(\.group).filter { $0 != noGroup } }

    /// A scheduled job as a template: its instructions are the prompt. Nil for a job without an agent or without instructions.
    static func fromJob(id: String, name: String, instructions: String, memberId: String?, now: Date = Date()) -> WFPrompt? {
        let text = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let memberId, !memberId.isEmpty, !text.isEmpty, !id.isEmpty else { return nil }
        var prompt = WFPrompt()
        prompt.id = WFPrompt.jobPrefix + id
        prompt.title = WFPrompt.line(name.isEmpty ? "Scheduled job" : name, WFPrompt.titleLimit)
        prompt.about = WFPrompt.line("From the scheduled job \(name).", WFPrompt.aboutLimit)
        prompt.group = WFPrompt.jobsGroup
        prompt.text = String(text.prefix(WFPrompt.textLimit))
        prompt.to = memberId
        prompt.updatedAt = now
        return prompt
    }

    /// What the page says after Bring In From Scheduled Jobs.
    static func broughtLine(added: Int, already: Int, cut: Int) -> String {
        if added == 0 { return already > 0 ? "Nothing new. Every scheduled job with instructions is in the library already." : "No scheduled job has an agent and instructions." }
        var line = "Added \(added) template\(added == 1 ? "" : "s") to the group \(WFPrompt.jobsGroup)."
        if cut > 0 { line += " \(cut) \(cut == 1 ? "was" : "were") cut to 8,000 characters." }
        return line
    }

    /// What the page says after Add the Starter Templates Again.
    static func startersLine(_ added: Int) -> String {
        added == 0 ? "All the starter templates are in the library." : "Added \(added) starter template\(added == 1 ? "" : "s")."
    }

    static let bringInQuestion = "Bring in the instructions of your scheduled jobs?"
    static let bringInNote = "Each scheduled job with an agent becomes one template. The jobs are not changed. The templates are kept in the team file, which your other devices share."
}

extension WorkforceDoc {
    /// Saves a template, new or changed.
    mutating func save(prompt: WFPrompt, now: Date = Date()) -> WFPromptProblem? {
        switch prompt.tidied(now: now) {
        case .failure(let problem): return problem
        case .success(let tidy):
            if let index = prompts.firstIndex(where: { $0.id == tidy.id }) { prompts[index] = tidy } else {
                guard prompts.count < WFPrompt.limit else { return .full }
                prompts.append(tidy)
            }
            return nil
        }
    }

    /// A copy of a template, after it in the list: `<title> copy`.
    @discardableResult
    mutating func duplicatePrompt(_ id: String, now: Date = Date()) -> WFPrompt? {
        guard let index = prompts.firstIndex(where: { $0.id == id }), prompts.count < WFPrompt.limit else { return nil }
        var copy = prompts[index]
        copy.id = UUID().uuidString.lowercased()
        copy.title = WFPrompt.line(String(copy.title.prefix(WFPrompt.titleLimit - 5)) + " copy", WFPrompt.titleLimit)
        copy.updatedAt = now
        prompts.insert(copy, at: index + 1)
        return copy
    }

    /// Adds the starter templates that the library does not have, by their ids. Without `again` it does so only for
    /// a library that never had them; from then on a starter that was deleted stays away. Returns how many were added.
    @discardableResult
    mutating func addPromptStarters(again: Bool = false, now: Date = Date()) -> Int {
        guard again || !promptStarters else { return 0 }
        promptStarters = true
        var added = 0
        for var starter in WFPrompts.starters where !prompts.contains(where: { $0.id == starter.id }) && prompts.count < WFPrompt.limit {
            starter.updatedAt = now
            prompts.append(starter)
            added += 1
        }
        return added
    }

    /// Adds the templates made from scheduled jobs. One that is in the library already, by its id, is left as it is.
    mutating func bringIn(jobPrompts: [WFPrompt]) -> (added: Int, already: Int) {
        var added = 0, already = 0
        // The job Ontology scan (section 74) is run by the app itself with reading tools only: its text is never a template.
        for prompt in jobPrompts where prompt.id != WFPrompt.jobPrefix + "ontology-scan" {
            if prompts.contains(where: { $0.id == prompt.id }) { already += 1 } else if prompts.count < WFPrompt.limit {
                prompts.append(prompt)
                added += 1
            }
        }
        return (added, already)
    }
}

extension WorkforceStore {
    /// Saves a template. Nil when it is saved; else what is wrong.
    @discardableResult
    func save(prompt: WFPrompt) -> WFPromptProblem? {
        var problem: WFPromptProblem?
        update(meta: true) { problem = $0.save(prompt: prompt) }
        return problem
    }

    func deletePrompt(_ id: String) { update(meta: true) { $0.prompts.removeAll { $0.id == id } } }

    @discardableResult
    func duplicatePrompt(_ id: String) -> WFPrompt? {
        var copy: WFPrompt?
        update(meta: true) { copy = $0.duplicatePrompt(id) }
        return copy
    }

    /// The starter templates, once for a library that never had them; `again` puts back the missing ones.
    @discardableResult
    func addPromptStarters(again: Bool = false) -> Int {
        guard again || !doc.promptStarters else { return 0 }
        var added = 0
        update(meta: true) { added = $0.addPromptStarters(again: again) }
        return added
    }

    func bringIn(jobPrompts: [WFPrompt]) -> (added: Int, already: Int) {
        var result = (added: 0, already: 0)
        update(meta: true) { result = $0.bringIn(jobPrompts: jobPrompts) }
        return result
    }
}

// MARK: The starter templates (spec section 75). Generic on purpose: this repository is public.

extension WFPrompts {
    private static func starter(_ id: String, _ title: String, _ group: String, _ about: String, _ text: String) -> WFPrompt {
        var prompt = WFPrompt()
        (prompt.id, prompt.title, prompt.group, prompt.about, prompt.text) = ("starter-" + id, title, group, about, text)
        prompt.updatedAt = Date(timeIntervalSince1970: 0)
        return prompt
    }

    static let starters: [WFPrompt] = [
        starter("daily-alerts", "Daily Alerts From Email and Calendar", "Daily", "What needs you today: urgent emails, meetings and deadlines.", """
            Today is {{weekday}}, {{today}}. Read my email of the last {{hours|24}} hours and my calendar for the next {{days ahead|2}} days.

            List only what needs {{ceo}} today, in this order:
            1. Alerts: something urgent, a deadline within 48 hours, two meetings at the same time, a customer who is waiting.
            2. Reminders: the meetings and deadlines that are coming, each with its time.

            Give one line for each: what it is, who it is from, and what I should do. Leave out newsletters, receipts and anything that can wait. Do not reply to, send or delete anything.
            """),
        starter("follow-up", "Follow Up What Is Waiting", "Daily", "Emails, quotations and tasks with no answer, each with a draft follow-up.", """
            Today is {{today}}. Find what has waited for an answer for more than {{days|3}} days: emails I sent that have no reply, quotations with no answer, and tasks given to the team that did not move.

            List them, the oldest first, with who each one waits for and since when. Draft a short, polite follow-up for each one. Do not send anything.
            """),
        starter("meeting-prep", "Prepare Me for a Meeting", "Daily", "One page before a meeting: who, what was said before, what to ask.", """
            I meet {{who}} on {{when|tomorrow}} about {{subject}}.

            Prepare me on one page: who they are, what we said to each other before (look in my email and the company memory), what they are likely to want, three questions I should ask, and the risks.

            What I want from the meeting: {{my goal}}
            """),
        starter("daily-opportunities", "Daily Business Opportunities", "Growth", "New ways to grow revenue, found in email and on the web.", """
            Today is {{today}}. Find business opportunities that can grow the revenue of {{company}}.

            Look in my email of the last {{hours|24}} hours, and search the web for {{market|corporate training in Singapore}}.

            Give at most {{how many|5}} opportunities, the best first. For each one: what it is, who to contact, what it could be worth, and the next step. Count only revenue growth: a new customer, a bigger order, a partnership, a tender or a grant. Leave out small things and anything that is already done. Say where you found each one.
            """),
        starter("competitor-check", "Competitor Check", "Growth", "What one competitor changed lately, and what to do about it.", """
            Check what {{competitor}} is doing now. Search the web and use only public sources.

            Look at {{what to look at|new products, prices, promotions, hiring and news}} in the last {{days|30}} days.

            Give: what changed, what it means for {{company}}, and one thing we should do about it. Give the link for each fact. Say plainly when you found nothing.
            """),
        starter("trending-ai-projects", "Weekly Trending Open-Source AI Projects", "Research", "The open-source AI projects that gained the most attention this week.", """
            Today is {{today}}. Find the {{how many|10}} open-source AI projects that gained the most attention in the last {{days|7}} days. Look at what is trending on GitHub and in the news.

            For each one give: its name and link, what it does in one sentence, why it is trending, its licence, and how {{company}} could use it for {{use|a new course or a tool for the team}}.

            End with the three that matter most to us, and why.
            """),
        starter("research-brief", "Research a Question", "Research", "A short brief with the answer first and a link for each fact.", """
            Research this for {{ceo}}: {{question}}

            Length: {{length|one page}}. Use {{sources|the web and the company memory}}.

            Give the answer first in two sentences. Then the facts, each with its link. Then what is uncertain. Then what you recommend for {{company}}.
            """),
        starter("short-video", "Short Video on a Topic", "Content", "A script and a short video, ready to post. Nothing is posted.", """
            Make a short video about {{topic}} for {{audience|business owners who are new to AI}}.

            Length: about {{seconds|60}} seconds. Format: {{format|9:16, upright}}. Tone: {{tone|clear and friendly}}.

            First write the script: a hook in the first 3 seconds, three points, and this call to action: {{call to action|Visit our website to learn more}}. Then make the video with the tools you have. Give me the file and a caption for the post. Do not post it.
            """),
        starter("social-post", "Social Post", "Content", "Two versions of a post for one platform. Nothing is posted.", """
            Write a post for {{platform|LinkedIn}} about {{topic}}.

            Audience: {{audience|managers and business owners}}. Goal: {{goal|get people to ask about our courses}}. Length: up to {{words|120}} words.

            Start with a line that makes people stop. Keep to one idea. End with: {{call to action|Message us to find out more}}. Give two versions and three hashtags. Do not post it.
            """),
        starter("blog-article", "Blog Article", "Content", "An article for the website, written from what is true about the company.", """
            Write a blog article for {{company}} about {{topic}}.

            Reader: {{reader|someone choosing a course for the first time}}. Keyword to be found for: {{keyword}}. Length: about {{words|800}} words.

            Give a title under 60 characters, a description under 155 characters, headings in a clear order, and a closing part that leads to {{call to action|our course page}}. Write from what the Company Ontology says about us. No made-up numbers and no made-up quotes.
            """),
        starter("course-outline", "Course Outline", "Courses", "Outcomes, topics, activities and assessment for a new course.", """
            Write a course outline for a course of {{days|1}} day(s) called {{course title}}.

            Learners: {{learners|working adults who are new to the topic}}. Level: {{level|beginner}}.

            Give: a description in two sentences, four to six learning outcomes that each start with a verb, the topics of each half day with the time for each, one hands-on activity for every topic, what the learner needs before the class, and how the learner is assessed. Keep it to what can be taught in the time.
            """),
        starter("reply-customer-email", "Reply to a Customer Email", "Sales", "A draft reply that answers every question. Nothing is sent.", """
            Draft a reply to this customer email. Do not send it.

            The email:
            {{the email}}

            What I want to say: {{what to say}}

            Tone: {{tone|warm and to the point}}. Sign it as {{ceo}}, {{company}}. Answer every question the customer asked. Where something is not known, say what we will check and by when. Keep it under {{words|150}} words.
            """),
        starter("corporate-proposal", "Proposal for a Corporate Client", "Sales", "A training proposal a manager can decide on in five minutes.", """
            Write a training proposal for {{client}}.

            What they asked for: {{what they need}}

            Number of learners: {{learners|20}}. Where: {{place|at the client's office}}. When: {{dates|to be agreed}}. Price: {{price|to be confirmed}}.

            Give: our understanding of the need, the course or courses we propose with their outcomes, the schedule, the kind of trainer, the price and what it includes, and the next step. Write for a manager who decides in five minutes. Use only the facts about {{company}} in the Company Ontology, and mark anything you are not sure of.
            """),
        starter("weekly-report", "Weekly Report", "Reports", "One page on the week: what was done, what is stuck, what is next.", """
            Write the weekly report of {{company}} for the week that ends on {{week ending|today}}. Today is {{today}}.

            Cover: {{areas|sales, projects, people and money}}.

            Begin with the three things {{ceo}} must know. Then for each area: what was done, the numbers against the week before, what is stuck and who it waits for, and what is planned for next week. One page. Use only what you find in the tasks, the projects, my email and the company memory, and say so where a number is missing. Sign it as {{agent}}.
            """),
        starter("ontology-pages", "Propose Company Ontology Pages", "Company", "Read only: finds what the company knows but has not written down.", """
            Read only. Do not change, send or delete anything.

            Scan my email of the last {{days|30}} days and the files in {{folder|my documents folder}}. Find what {{company}} knows but has not written down: how we do {{area|sales, delivery and support}}, our products and prices, our kinds of customers, and our rules.

            Propose pages for the Company Ontology. Give each page a title and its text in plain words, with no Markdown. Mark each fact with where you found it. List what is unclear as questions for {{ceo}}. I will add the pages myself.
            """),
    ]
}
