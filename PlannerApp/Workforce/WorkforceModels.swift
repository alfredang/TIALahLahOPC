import Foundation

// The team file (`workforce.json`, schema `lahlah.workforce/1`). The same file is read and written
// by the Android and Windows apps; the format is in docs/WORKFORCE-SPEC.md. Every type keeps the
// fields it does not know in `extra` and writes them back.

enum WFMode: String, CaseIterable, Identifiable, Sendable {
    case hub, kanban, a2a
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hub: return "Hub & Spoke"
        case .kanban: return "Kanban"
        case .a2a: return "A2A"
        }
    }
    var blurb: String {
        switch self {
        case .hub: return "One coordinator splits the work and hands it to its direct reports."
        case .kanban: return "Work goes on a board. Each agent picks up the cards assigned to it."
        case .a2a: return "Agents talk to each other directly and work it out between them."
        }
    }
}

enum WFMemberKind: String, CaseIterable, Identifiable, Sendable {
    case agent, human
    var id: String { rawValue }
    var title: String { self == .agent ? "AI agent" : "Human" }
}

enum WFCardStatus: String, CaseIterable, Identifiable, Sendable {
    case triage, todo, running, blocked, review, done
    var id: String { rawValue }
    var title: String {
        switch self {
        case .triage: return "Triage"
        case .todo: return "To do"
        case .running: return "In progress"
        case .blocked: return "Blocked"
        case .review: return "Review"
        case .done: return "Done"
        }
    }
}

struct WFModelRef: Hashable, Sendable {
    var provider = "anthropic"
    /// The app's default for a new agent when this device has none of its own (spec section 13).
    var model = "claude-haiku-5-5"
    /// Claude only: "", low, medium, high, xhigh or max. Empty means the model's own default.
    var effort = ""
    var extra: [String: JSONValue] = [:]

    init() {}

    init(json: JSONValue) {
        var reader = JSONReader(json)
        provider = reader.string("provider", "anthropic")
        model = reader.string("model", "")
        effort = reader.string("effort")
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        object["provider"] = .string(provider)
        object["model"] = .string(model)
        object["effort"] = .string(effort)
        return .object(object)
    }
}

struct WFSchedule: Hashable, Sendable, Identifiable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case interval, daily, weekly, cron
        var id: String { rawValue }
        var title: String {
            switch self {
            case .interval: return "Every…"
            case .daily: return "Daily"
            case .weekly: return "Weekly"
            case .cron: return "Cron"
            }
        }
    }

    var id = UUID().uuidString.lowercased()
    var name = ""
    var prompt = ""
    var enabled = true
    var kind = Kind.daily
    var everyMinutes = 60
    var time = "09:00"
    /// ISO weekday numbers: Monday = 1 … Sunday = 7.
    var weekdays = [1, 2, 3, 4, 5]
    var cron = ""
    var lastRunAt: Date?
    var extra: [String: JSONValue] = [:]

    init() {}

    init(json: JSONValue) {
        var reader = JSONReader(json)
        id = reader.string("id", id)
        name = reader.string("name")
        prompt = reader.string("prompt")
        enabled = reader.bool("enabled", true)
        kind = Kind(rawValue: reader.string("kind")) ?? .daily
        everyMinutes = reader.int("everyMinutes", 60)
        time = reader.string("time", "09:00")
        weekdays = reader.ints("weekdays")
        cron = reader.string("cron")
        lastRunAt = reader.date("lastRunAt")
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        object["id"] = .string(id)
        object["name"] = .string(name)
        object["prompt"] = .string(prompt)
        object["enabled"] = .bool(enabled)
        object["kind"] = .string(kind.rawValue)
        object["everyMinutes"] = .number(Double(everyMinutes))
        object["time"] = .string(time)
        object["weekdays"] = .array(weekdays.map { .number(Double($0)) })
        object["cron"] = .string(cron)
        object["lastRunAt"] = WFTime.json(lastRunAt)
        return .object(object)
    }

    /// What decides when it runs. When this changes, the job counts from now.
    var timing: [String] { ["\(enabled)", kind.rawValue, "\(everyMinutes)", time, "\(weekdays)", cron] }

    /// One line for lists: "Daily at 07:00", "Mon, Wed at 09:30", "Every 60 min", "Cron */15 9-17 * * 1-5".
    var summary: String {
        switch kind {
        case .interval: return "Every \(everyMinutes) min"
        case .daily: return "Daily at \(time)"
        case .weekly:
            let names = ["", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
            let days = weekdays.sorted().filter { (1...7).contains($0) }.map { names[$0] }.joined(separator: ", ")
            return "\(days.isEmpty ? "No days" : days) at \(time)"
        case .cron: return "Cron \(cron)"
        }
    }
}

struct WFWebhook: Hashable, Sendable, Identifiable {
    enum Direction: String, CaseIterable, Identifiable, Sendable {
        case out, `in`
        var id: String { rawValue }
        var title: String { self == .out ? "Outgoing" : "Incoming" }
    }

    static let allEvents = ["run.succeeded", "run.failed"]

    var id = UUID().uuidString.lowercased()
    var name = ""
    var enabled = true
    var direction = Direction.out
    var url = ""
    var events = WFWebhook.allEvents
    var prompt = ""
    var extra: [String: JSONValue] = [:]

    init() {}

    init(json: JSONValue) {
        var reader = JSONReader(json)
        id = reader.string("id", id)
        name = reader.string("name")
        enabled = reader.bool("enabled", true)
        direction = Direction(rawValue: reader.string("direction")) ?? .out
        url = reader.string("url")
        events = reader.strings("events")
        prompt = reader.string("prompt")
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        object["id"] = .string(id)
        object["name"] = .string(name)
        object["enabled"] = .bool(enabled)
        object["direction"] = .string(direction.rawValue)
        object["url"] = .string(url)
        object["events"] = .strings(events)
        object["prompt"] = .string(prompt)
        return .object(object)
    }

    /// Outgoing webhooks go to https, or to this machine for testing.
    static func isAllowedURL(_ text: String) -> Bool {
        guard let url = URL(string: text), let host = url.host, let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "https" { return true }
        return scheme == "http" && (host == "localhost" || host == "127.0.0.1")
    }
}

/// One note in an agent's long-term memory (spec section 11).
struct WFMemoryNote: Hashable, Sendable {
    static let textLimit = 500

    /// A note is something the agent learned. An instruction is what the owner told it to do from then
    /// on: it is followed, and never dropped to make room. The file only says so for an instruction.
    enum Kind: String, Sendable { case note, instruction }

    var at = Date()
    var text = ""
    var kind = Kind.note
    /// Where a note belongs (spec section 48): "preference" or "commitment"; empty for a fact. Another value is kept.
    var section = ""

    /// The four parts of a memory. The last three are all notes.
    enum Part: String, CaseIterable, Sendable {
        case instruction, fact, preference, commitment

        var title: String {
            switch self {
            case .instruction: "Instructions"
            case .fact: "Facts"
            case .preference: "Preferences"
            case .commitment: "Commitments"
            }
        }

        var about: String {
            switch self {
            case .instruction: "How you want things done. Followed in every task, and never dropped to make room."
            case .fact: "What is true. Background, not instructions."
            case .preference: "What you like. Background, not instructions."
            case .commitment: "What was promised, and by when. Background, not instructions."
            }
        }

        var example: String {
            switch self {
            case .instruction: "e.g. Keep reports to one page"
            case .fact: "e.g. The office is in Singapore"
            case .preference: "e.g. I like short emails"
            case .commitment: "e.g. Send the quote by Friday"
            }
        }

        var kind: Kind { self == .instruction ? .instruction : .note }
        /// What a note of this part has in `section`.
        var section: String { self == .preference || self == .commitment ? rawValue : "" }
    }

    var part: Part {
        if kind == .instruction { return .instruction }
        let named = Part(rawValue: section)
        return named == .preference ? .preference : named == .commitment ? .commitment : .fact
    }
    /// The reason behind it, so an agent can judge a case the words do not cover.
    var why = ""
    /// The agent that saved it, by name; empty when the owner wrote it.
    var by = ""
    /// The CEO keeps it: not deleted by age, not dropped to make room, and no agent can change it (spec section 56).
    var keep = false
    var extra: [String: JSONValue] = [:]

    init(at: Date = Date(), text: String, kind: Kind = .note, why: String = "", by: String = "", section: String = "") {
        self.section = kind == .note ? section : ""
        self.at = at
        self.text = text
        self.kind = kind
        self.why = why
        self.by = by
    }

    /// As an agent reads it.
    var line: String { why.isEmpty ? text : "\(text) (Why: \(why))" }

    init(json: JSONValue) {
        var reader = JSONReader(json)
        let date = reader.take("at")
        at = WFTime.date(date.stringValue) ?? Date(timeIntervalSince1970: 0)
        text = reader.string("text")
        kind = Kind(rawValue: reader.string("kind")) ?? .note
        why = reader.string("why")
        by = reader.string("by")
        section = reader.string("section")
        keep = reader.bool("keep", false)
        extra = reader.rest
        // A date that cannot be read is written back as it was.
        if isUndated, let text = date.stringValue, !text.isEmpty { extra["at"] = .string(text) }
    }

    /// Its date could not be read, so nobody knows how old it is.
    var isUndated: Bool { at.timeIntervalSince1970 == 0 }

    var json: JSONValue {
        var object = extra
        if !isUndated || object["at"] == nil { object["at"] = .string(WFTime.string(at)) }
        object["text"] = .string(text)
        if keep { object["keep"] = .bool(true) }
        if !why.isEmpty { object["why"] = .string(why) }
        if !by.isEmpty { object["by"] = .string(by) }
        if kind != .note { object["kind"] = .string(kind.rawValue) }
        if !section.isEmpty { object["section"] = .string(section) }
        return .object(object)
    }

    /// A note as it is stored: newlines become spaces, runs of spaces collapse, trimmed, cut to 500.
    static func clean(_ text: String) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        return String(words.joined(separator: " ").prefix(textLimit))
    }

    /// The sentences of the owner's message that ask to be remembered ("from now on…", "remember that…").
    /// Models sometimes answer "noted" without saving anything; the engine then saves these itself.
    static func standingInstructions(in text: String) -> [String] {
        let signs = ["remember that ", "remember to ", "remember this", "remember:", "remember,", "please remember ", "from now on", "going forward",
                     "in future", "in the future,", "next time", "don't forget that", "do not forget that"]
        var found: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence = sentence.map(clean), !sentence.isEmpty, !sentence.hasSuffix("?") else { return }
            let lower = sentence.lowercased().replacingOccurrences(of: "’", with: "'")
            if signs.contains(where: lower.contains) { found.append(sentence) }
        }
        return Array(found.prefix(5))
    }

    /// Whether the owner's message corrects the agent or says how they like things: worth a review.
    static func soundsLikeGuidance(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let signs = ["don't ", "do not ", "stop ", "instead", "not what i", "wrong", "too long", "too short", "too many", "shorter", "i prefer", "i like",
                     "i hate", "always ", "never ", "you should", "i told you", "as i said", "i said"]
        return signs.contains(where: lower.contains) || !standingInstructions(in: text).isEmpty
    }
}

extension WFRun {
    /// What started a run, in words for the owner.
    static func title(ofOrigin origin: String) -> String {
        switch origin {
        case "telegram": "Telegram"
        case "whatsapp": "WhatsApp"
        case "review": "Learning"
        case "tidy": "Memory tidy"
        case "card": "Board card"
        case "a2a": "Another A2A agent"
        default: origin.capitalized
        }
    }
}

/// One finished task in an agent's diary, kept on the device that did it.
struct WFDiaryEntry: Hashable, Sendable, Codable {
    var at = Date()
    var origin = ""
    var asked = ""
    var answer = ""
}

/// A group the owner made on the Human or Agent page, such as Staff or Trainers (spec section 15).
struct WFGroup: Hashable, Sendable, Identifiable {
    static let nameLimit = 80

    var id = UUID().uuidString.lowercased()
    var name = ""
    var kind = WFMemberKind.human
    var extra: [String: JSONValue] = [:]

    init(name: String, kind: WFMemberKind) {
        self.name = name
        self.kind = kind
    }

    /// Nil for one without an id or a name, or of an unknown kind: a bad group is skipped, not a reason to refuse a file.
    init?(json: JSONValue) {
        var reader = JSONReader(json)
        let id = reader.string("id"), name = WFGroup.clean(reader.string("name"))
        guard !id.isEmpty, !name.isEmpty, let kind = WFMemberKind(rawValue: reader.string("kind")) else { return nil }
        self.id = id
        self.name = name
        self.kind = kind
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        object["id"] = .string(id)
        object["name"] = .string(name)
        object["kind"] = .string(kind.rawValue)
        return .object(object)
    }

    static func clean(_ name: String) -> String {
        String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(nameLimit))
    }
}

/// What an agent runs on (spec section 15). The two subscriptions need the maker's own app on the Mac.
enum WFRunnerKind: String, CaseIterable, Identifiable, Sendable {
    case claudeCode = "claude-code", codex, api
    var id: String { rawValue }
    /// The app that does the work, for messages and lists.
    var app: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .api: return "API key"
        }
    }
    var title: String {
        switch self {
        case .claudeCode: return "Claude subscription"
        case .codex: return "OpenAI subscription"
        case .api: return "API key"
        }
    }
    /// The provider whose models it can use; nil when any will do.
    var provider: String? {
        switch self {
        case .claudeCode: return "anthropic"
        case .codex: return "openai"
        case .api: return nil
        }
    }
}

/// Something the CEO gave an agent to read: a note or the text of a file. Memory is what the agent learned.
struct WFKnowledge: Hashable, Sendable, Identifiable {
    static let textLimit = 20_000, limit = 30

    var id = UUID().uuidString.lowercased()
    var title = ""
    var text = ""
    var updatedAt = Date()
    var extra: [String: JSONValue] = [:]

    init(title: String = "", text: String = "") { (self.title, self.text) = (title, String(text.prefix(WFKnowledge.textLimit))) }

    init(json: JSONValue) {
        var reader = JSONReader(json)
        id = reader.string("id", id)
        title = reader.string("title")
        text = reader.string("text")
        updatedAt = reader.date("updatedAt") ?? Date(timeIntervalSince1970: 0)
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        object["id"] = .string(id)
        object["title"] = .string(title)
        object["text"] = .string(text)
        object["updatedAt"] = .string(WFTime.string(updatedAt))
        return .object(object)
    }

    /// The passages that hold the most of the query's words, best first.
    static func search(_ query: String, in entries: [WFKnowledge], limit: Int = 5, length: Int = 600) -> [(title: String, passage: String)] {
        let words = Set(query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 })
        guard !words.isEmpty else { return [] }
        var found: [(score: Int, title: String, passage: String)] = []
        for entry in entries {
            let text = Array(entry.text)
            for start in stride(from: 0, to: max(text.count, 1), by: length) {
                let passage = String(text[start..<min(text.count, start + length)]), low = (entry.title + " " + passage).lowercased()
                let score = words.filter { low.contains($0) }.count
                if score > 0 { found.append((score, entry.title, passage.trimmingCharacters(in: .whitespacesAndNewlines))) }
            }
        }
        return found.sorted { $0.score > $1.score }.prefix(limit).map { ($0.title, $0.passage) }
    }
}

/// How an agent words what it says (spec section 61).
enum WFStyle: String, CaseIterable, Identifiable, Sendable {
    case standard = "default", helpful, concise, technical, creative, teacher, kawaii, catgirl, shakespeare, surfer, noir, uwu, philosopher, hype

    static let heading = "## How you talk"
    static let limit = " This changes your wording only: the facts, the figures and what a task asks you to write stay exact."

    var id: String { rawValue }
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// The line the prompt gets. Empty for the default.
    var line: String {
        switch self {
        case .standard: ""
        case .helpful: "Be warm and helpful. Offer the next step when there is one."
        case .concise: "Be brief. Give the answer first, and leave out what was not asked."
        case .technical: "Be exact and technical. Use the proper terms, and give figures, names and steps."
        case .creative: "Be imaginative. Offer fresh angles and vivid wording."
        case .teacher: "Explain like a patient teacher: step by step, with a small example."
        case .kawaii: "Talk in a cute, cheerful kawaii way, with a kaomoji now and then."
        case .catgirl: "Talk like a playful catgirl, with a \"nya\" now and then."
        case .shakespeare: "Talk in the manner of Shakespeare: thee, thou and a flourish."
        case .surfer: "Talk like a laid-back surfer: easy, sunny and relaxed."
        case .noir: "Talk like the narrator of a noir film: dry, short and moody."
        case .uwu: "Tawk in uwu speak, soft and siwwy."
        case .philosopher: "Talk like a philosopher: weigh the question, then answer it."
        case .hype: "Talk with high energy and excitement, like a hype person."
        }
    }

    /// The part of the prompt for a member's style, or nil when it has none.
    static func prompt(_ id: String) -> String? {
        guard let style = WFStyle(rawValue: id), style != .standard else { return nil }
        return heading + "\n" + style.line + limit
    }
}

/// The voices an agent can speak with (spec section 61).
enum WFVoice {
    static let all: [(id: String, title: String)] = [("gpt-live", "GPT-Live")]
    static func title(_ id: String) -> String { id.isEmpty ? "No voice" : all.first { $0.id == id }?.title ?? id }
}

struct WFMember: Hashable, Sendable, Identifiable {
    static let builtinToolNames = ["planner", "board"]
    static let soulLimit = 8_000
    static let memoryLimit = 100
    static let instructionLimit = 40

    var id = UUID().uuidString.lowercased()
    var kind = WFMemberKind.agent
    var name = ""
    var role = ""
    /// What this member answers for, person or agent. Left out of the file when empty.
    var responsibilities = ""
    var managerId: String?
    var enabled = true
    var systemPrompt = ""
    /// What the CEO gave an agent to read. Left out of the file when empty.
    var knowledge: [WFKnowledge] = []
    /// The agent's soul.md: who it is, what it values, how it speaks. Left out of the file when empty.
    var soul = ""
    /// How it words what it says (spec section 61): a `WFStyle` id. Empty is the default, and is left out of the file.
    var style = ""
    /// The voice it speaks with (spec section 61): `gpt-live`, or empty for none.
    var voice = ""
    /// The chosen face (spec section 21): `robot-1`…`robot-12`, `person-1`…`person-8` or `photo`. Empty: none chosen.
    var avatar = ""
    /// The person's own picture, a small JPEG as a data URL. Never part of a prompt or a log.
    var photo = ""
    /// Notes the agent (or the owner) saved for later work, oldest first. Left out of the file when empty.
    var memory: [WFMemoryNote] = []
    var model = WFModelRef()
    /// "api" everywhere; the Mac also runs "claude-code" and "codex" (the owner's Claude or ChatGPT
    /// subscription through the app installed on it, no API key). See `WFRunnerKind`.
    var runner = "api"
    /// An agent that answers on another A2A server (spec section 76): the address of its card. Its token is on the device.
    /// Left out of the file when empty. `runner` stays `api`, so an older app keeps the member.
    var outsideURL = ""
    private var outsideExtra: [String: JSONValue] = [:]
    /// The group this member is shown in. Left out of the file when there is none.
    var groupId: String?
    var connectorIds: [String] = []
    /// The agent's own account for a connector, by connector id: the name as the CEO typed it (spec section 54).
    /// The sign-in or key is on the device, never here. Left out of the file when empty.
    var accounts: [String: String] = [:]
    var builtinTools = WFMember.builtinToolNames
    var skillIds: [String] = []
    /// What is on its allow list and switched off (spec section 56). What is on is in the three lists above.
    var switchedOff = WFSwitchedOff()
    /// An agent's own rules for its memory. Left out of the file when empty.
    var memoryRules = WFMemoryRules()
    /// Reviews its finished work and improves its memory and skills. Only written when switched off.
    var learns = true
    /// Its own memory is switched off (spec section 68): nothing is read from it and nothing saved to it. Only written when off.
    var memoryOff = false
    /// It does not reach a connector through its AI account (spec section 69). Only written when off.
    var accountConnectorsOff = false
    /// Its badge ID (spec section 70): `A0001`. Given once by the company, for an agent only.
    var badge = ""
    static let memoryOffText = "Your own memory is switched off. The CEO can switch it on on your page, under Memory."
    var schedules: [WFSchedule] = []
    var webhooks: [WFWebhook] = []
    var contact = ""
    /// When the agent last confirmed its onboarding (spec section 29). Left out of the file until it has.
    var onboardedAt: Date?
    /// What it answered then, cut to `WFOnboarding.noteLimit`. Left out of the file when empty.
    var onboardingNote = ""
    /// When it last confirmed a re-training, and what it answered then (spec section 79). Left out of the file until it has.
    var trainedAt: Date?
    var trainingNote = ""
    var updatedAt = Date()
    var extra: [String: JSONValue] = [:]

    init() {}

    init(json: JSONValue) {
        var reader = JSONReader(json)
        id = reader.string("id", id)
        kind = WFMemberKind(rawValue: reader.string("kind")) ?? .agent
        name = reader.string("name")
        role = reader.string("role")
        responsibilities = reader.string("responsibilities")
        knowledge = reader.array("knowledge").map(WFKnowledge.init(json:))
        managerId = reader.optionalString("managerId")
        enabled = reader.bool("enabled", true)
        systemPrompt = reader.string("systemPrompt")
        soul = reader.string("soul")
        style = reader.string("style")
        if style == WFStyle.standard.rawValue { style = "" }
        voice = reader.string("voice")
        avatar = reader.string("avatar")
        photo = reader.string("photo")
        memory = reader.array("memory").map(WFMemoryNote.init(json:))
        model = WFModelRef(json: reader.take("model"))
        runner = reader.string("runner", "api")
        var outside = JSONReader(reader.take("a2a"))
        let outsideRead = outside.string("url").trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .agent, !outsideRead.isEmpty { (outsideURL, outsideExtra) = (String(outsideRead.prefix(2_000)), outside.rest) }
        groupId = reader.optionalString("groupId").flatMap { $0.isEmpty ? nil : $0 }
        connectorIds = reader.strings("connectorIds")
        builtinTools = reader.strings("builtinTools")
        skillIds = reader.strings("skillIds")
        switchedOff = WFSwitchedOff(json: reader.take("switchedOff"))
        let rules = WFMemoryRules(json: reader.take("memoryRules"))
        if kind == .agent { memoryRules = rules }
        let accountsRead = WFOwnAccounts.read(reader.take("accounts"))
        learns = reader.bool("learns", true)
        memoryOff = reader.bool("memoryOff", false)
        accountConnectorsOff = reader.bool("accountConnectorsOff", false)
        badge = reader.string("badge")
        schedules = reader.array("schedules").map(WFSchedule.init(json:))
        webhooks = reader.array("webhooks").map(WFWebhook.init(json:))
        contact = reader.string("contact")
        onboardedAt = reader.date("onboardedAt")
        onboardingNote = reader.string("onboardingNote")
        trainedAt = reader.date("trainedAt")
        trainingNote = reader.string("trainingNote")
        updatedAt = reader.date("updatedAt") ?? Date(timeIntervalSince1970: 0)
        extra = reader.rest
        switchedOff = switchedOff.tidied(for: self)
        accounts = WFOwnAccounts.kept(accountsRead, isAgent: isAgent, connectorIds: allowed(.connectors))
    }

    var json: JSONValue {
        var object = extra
        object["id"] = .string(id)
        object["kind"] = .string(kind.rawValue)
        object["name"] = .string(name)
        object["role"] = .string(role)
        if !responsibilities.isEmpty { object["responsibilities"] = .string(responsibilities) }
        if !knowledge.isEmpty { object["knowledge"] = .array(knowledge.map(\.json)) }
        object["managerId"] = managerId.map(JSONValue.string) ?? .null
        object["enabled"] = .bool(enabled)
        object["systemPrompt"] = .string(systemPrompt)
        if !soul.isEmpty { object["soul"] = .string(soul) }
        if !style.isEmpty, style != WFStyle.standard.rawValue { object["style"] = .string(style) }
        if !voice.isEmpty { object["voice"] = .string(voice) }
        if !avatar.isEmpty { object["avatar"] = .string(avatar) }
        if !photo.isEmpty { object["photo"] = .string(photo) }
        if !memory.isEmpty { object["memory"] = .array(memory.map(\.json)) }
        object["model"] = model.json
        object["runner"] = .string(runner)
        if isOutside { object["a2a"] = .object(outsideExtra.merging(["url": .string(outsideURL.trimmingCharacters(in: .whitespacesAndNewlines))]) { $1 }) }
        if let groupId { object["groupId"] = .string(groupId) }
        object["connectorIds"] = .strings(connectorIds)
        let own = WFOwnAccounts.kept(accounts, isAgent: isAgent, connectorIds: allowed(.connectors))
        if !own.isEmpty { object["accounts"] = .object(own.mapValues(JSONValue.string)) }
        object["builtinTools"] = .strings(builtinTools)
        object["skillIds"] = .strings(skillIds)
        let off = switchedOff.tidied(for: self)
        if !off.isEmpty { object["switchedOff"] = off.json }
        if isAgent, !memoryRules.isEmpty { object["memoryRules"] = memoryRules.json }
        if !learns { object["learns"] = .bool(false) }
        if memoryOff { object["memoryOff"] = .bool(true) }
        if accountConnectorsOff { object["accountConnectorsOff"] = .bool(true) }
        if isAgent, !badge.isEmpty { object["badge"] = .string(badge) }
        object["schedules"] = .array(schedules.map(\.json))
        object["webhooks"] = .array(webhooks.map(\.json))
        object["contact"] = .string(contact)
        if let onboardedAt { object["onboardedAt"] = .string(WFTime.string(onboardedAt)) }
        if !onboardingNote.isEmpty { object["onboardingNote"] = .string(onboardingNote) }
        if let trainedAt { object["trainedAt"] = .string(WFTime.string(trainedAt)) }
        if !trainingNote.isEmpty { object["trainingNote"] = .string(trainingNote) }
        object["updatedAt"] = .string(WFTime.string(updatedAt))
        return .object(object)
    }

    /// It answers on another A2A server, and gets its messages and nothing else.
    var isOutside: Bool { isAgent && !outsideURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var instructions: [WFMemoryNote] { memory.filter { $0.kind == .instruction } }
    var notes: [WFMemoryNote] { memory.filter { $0.kind == .note } }

    /// Adds a note under the memory rules. Returns false, storing nothing, when the note is empty, or when
    /// it is an instruction and there is no room for another. The same text is not kept twice.
    @discardableResult
    mutating func remember(_ text: String, kind: WFMemoryNote.Kind = .note, why: String = "", by: String = "", section: String = "", at date: Date = Date()) -> Bool {
        let note = WFMemoryNote.clean(text)
        guard !note.isEmpty else { return false }
        let same = memory.first { $0.text.lowercased() == note.lowercased() }
        if same?.kind == .instruction { return true }
        if kind == .instruction, instructions.count >= WFMember.instructionLimit { return false }
        memory.removeAll { $0 == same }
        var saved = WFMemoryNote(at: date, text: note, kind: kind, why: WFMemoryNote.clean(why), by: by, section: section)
        // Saved again, a kept entry stays kept, with its time started again (spec section 56).
        saved.keep = same?.keep ?? false
        memory.append(saved)
        memory = WFMember.trimmed(memory)
        return true
    }

    /// The kept notes, which have a limit of their own. A kept instruction counts with the instructions.
    private var hasRoomToKeep: Bool { memory.filter { $0.keep && $0.kind == .note }.count < WFMemoryRules.keptLimit }

    /// Keeps an entry for good, or no longer. False when it is gone, or 40 notes are kept already.
    @discardableResult
    mutating func keepMemory(_ note: WFMemoryNote, _ on: Bool) -> Bool {
        guard let index = memory.firstIndex(of: note) else { return false }
        if on, !note.keep, note.kind == .note, !hasRoomToKeep { return false }
        memory[index].keep = on
        return true
    }

    /// Changes the words of an entry where it is; it keeps its date and stays kept. False when it is gone, or the text is empty or already there.
    @discardableResult
    mutating func rewordMemory(_ note: WFMemoryNote, _ text: String, why: String) -> Bool {
        let words = WFMemoryNote.clean(text)
        guard !words.isEmpty, let index = memory.firstIndex(of: note),
              !memory.indices.contains(where: { $0 != index && memory[$0].text.lowercased() == words.lowercased() }) else { return false }
        (memory[index].text, memory[index].why) = (words, WFMemoryNote.clean(why))
        return true
    }

    /// Takes everything out of the memory but the kept entries.
    mutating func clearMemory() { memory.removeAll { !$0.keep } }

    /// Why an entry cannot move to that part, or nil when it can.
    func moveProblem(_ note: WFMemoryNote, to part: WFMemoryNote.Part) -> String? {
        if part == .instruction, note.kind != .instruction, instructions.count >= WFMember.instructionLimit {
            return "There is room for \(WFMember.instructionLimit) instructions, and it is full. Delete one first."
        }
        return part != .instruction && note.kind == .instruction && note.keep && !hasRoomToKeep ? WFMemoryRules.keptFull : nil
    }

    /// Moves an entry to another part where it is. False when it is gone, or there is no room for it there.
    mutating func moveMemory(_ note: WFMemoryNote, to part: WFMemoryNote.Part) -> Bool {
        guard let index = memory.firstIndex(of: note), moveProblem(note, to: part) == nil else { return false }
        memory[index].kind = part.kind
        memory[index].section = part.section
        return true
    }

    /// At most 100 entries: the oldest notes go first, instructions and kept entries stay.
    private static func trimmed(_ memory: [WFMemoryNote]) -> [WFMemoryNote] {
        var over = memory.count - memoryLimit
        return memory.filter { note in
            guard over > 0, note.kind == .note, !note.keep else { return true }
            over -= 1
            return false
        }
    }

    /// The one entry that contains `text`, or why there is not exactly one.
    func memoryEntry(matching text: String) -> Result<WFMemoryNote, WFRunError> {
        let needle = WFMemoryNote.clean(text).lowercased()
        if let exact = memory.first(where: { $0.text.lowercased() == needle }) { return .success(exact) }
        let found = needle.isEmpty ? [] : memory.filter { $0.text.lowercased().contains(needle) }
        if found.count == 1 { return .success(found[0]) }
        return .failure(.message(found.isEmpty ? "Nothing in your memory contains that text." : "\(found.count) entries contain that text. Give more of the one you mean."))
    }

    /// The memory to store when an editor is saved: what is stored now (an agent may have saved
    /// notes since the editor opened), without the notes the editor removed, plus the ones it added.
    static func mergedMemory(stored: [WFMemoryNote], opened: [WFMemoryNote], edited: [WFMemoryNote]) -> [WFMemoryNote] {
        guard edited != opened else { return stored }
        let removed = opened.filter { !edited.contains($0) }
        var added = edited.filter { !opened.contains($0) }
        // An entry that was moved or kept stays where it was in the list.
        let merged = stored.compactMap { note -> WFMemoryNote? in
            guard removed.contains(note) else { return note }
            guard let index = added.firstIndex(where: { $0.text == note.text && $0.at == note.at }) else { return nil }
            return added.remove(at: index)
        }
        return trimmed(merged + added)
    }

    /// This member on another provider and model, with the effort back at the model's own default.
    func switched(to ref: WFModelRef) -> WFMember {
        var member = self
        member.model.provider = ref.provider
        member.model.model = ref.model
        member.model.effort = ""
        return member
    }

    var isAgent: Bool { kind == .agent }
    /// A runner this app does not know counts as the API, as before.
    var runnerKind: WFRunnerKind { WFRunnerKind(rawValue: runner) ?? .api }

    /// A copy under a new name, with schedules and webhooks of its own.
    func duplicate() -> WFMember {
        var copy = self
        copy.id = UUID().uuidString.lowercased()
        copy.name = displayName + " copy"
        copy.onboardedAt = nil
        copy.onboardingNote = ""
        copy.trainedAt = nil
        copy.trainingNote = ""
        copy.schedules = schedules.map { var s = $0; s.id = UUID().uuidString.lowercased(); s.lastRunAt = nil; return s }
        copy.webhooks = webhooks.map { var w = $0; w.id = UUID().uuidString.lowercased(); return w }
        return copy
    }

    /// This agent on the device's choice of AI. A subscription of another provider starts on its app's own model.
    func moved(to ref: WFModelRef, runner: WFRunnerKind) -> WFMember {
        var next = switched(to: ref)
        next.runner = runner.rawValue
        if let provider = runner.provider, provider != ref.provider { next.model = WFModelRef(); next.model.provider = provider; next.model.model = "" }
        return next
    }

    /// Moves the agent to another runner, with a model that runner can use. An empty model is the
    /// subscription app's own default.
    mutating func use(_ runner: WFRunnerKind, apiDefault: WFModelRef = WFModelRef()) {
        self.runner = runner.rawValue
        if let provider = runner.provider {
            guard model.provider != provider else { return }
            model.provider = provider
            model.model = ""
            model.effort = ""
        } else if model.model.isEmpty {
            model.provider = apiDefault.provider
            model.model = apiDefault.model
            model.effort = ""
        }
    }
    var displayName: String { name.isEmpty ? "Unnamed" : name }
    /// "Atlas (Coordinator)" for prompts and pickers.
    var nameAndRole: String { role.isEmpty ? displayName : "\(displayName) (\(role))" }
    /// "SC" for Sam Chen; a name that starts with a Chinese character shows that character alone.
    var initials: String {
        let words = displayName.split(separator: " ")
        if let first = displayName.first, first.isHan { return String(first) }
        return words.count > 1 ? words.prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
            : String(displayName.prefix(1)).uppercased()
    }
}

struct WFConnector: Hashable, Sendable, Identifiable {
    var id = UUID().uuidString.lowercased()
    var name = ""
    var url = ""
    var enabled = true
    var updatedAt = Date()
    var extra: [String: JSONValue] = [:]

    init() {}

    init(json: JSONValue) {
        var reader = JSONReader(json)
        id = reader.string("id", id)
        name = reader.string("name")
        url = reader.string("url")
        enabled = reader.bool("enabled", true)
        updatedAt = reader.date("updatedAt") ?? Date(timeIntervalSince1970: 0)
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        object["id"] = .string(id)
        object["name"] = .string(name)
        object["url"] = .string(url)
        object["enabled"] = .bool(enabled)
        object["updatedAt"] = .string(WFTime.string(updatedAt))
        return .object(object)
    }

    /// Connectors that run on the owner's Mac have an address like `mac://google`.
    static let localScheme = "mac://"
    var isLocal: Bool { url.hasPrefix(WFConnector.localScheme) }
    /// What to show as its address.
    var place: String { isClaude ? "From your Claude account" : url.hasPrefix("account:") ? "From your Claude or ChatGPT account" : isLocal ? "Runs on the Mac" : url }
    /// A connector of the owner's Claude account (`mac://claude/<server>`): only an agent on the Claude plan, on the Mac, can use it.
    static let claudeScheme = "mac://claude/"
    var isClaude: Bool { url.hasPrefix(WFConnector.claudeScheme) }
    var claudeServer: String { isClaude ? String(url.dropFirst(WFConnector.claudeScheme.count)) : "" }

    /// Prefix for this connector's tools: the name lowercased, anything but a–z and 0–9 as "_".
    var slug: String { WFConnector.slug(name) }

    static func slug(_ name: String) -> String {
        var out = ""
        var lastWasGap = true
        for scalar in name.lowercased().unicodeScalars {
            let isWord = ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
            if isWord { out.unicodeScalars.append(scalar); lastWasGap = false }
            else if !lastWasGap { out.append("_"); lastWasGap = true }
        }
        while out.hasSuffix("_") { out.removeLast() }
        return out.isEmpty ? "mcp" : out
    }

    static func toolName(connector: String, tool: String) -> String {
        String("\(slug(connector))__\(tool)".prefix(64))
    }
}

/// A file that came with a skill from skills.sh, as text.
struct WFSkillFile: Hashable, Sendable {
    var path: String, text: String
}

struct WFSkill: Hashable, Sendable, Identifiable {
    var id = UUID().uuidString.lowercased()
    var name = ""
    var description = ""
    var instructions = ""
    /// The agent that worked this skill out itself, by member id; empty for one the owner wrote. Agents
    /// see only the name and description of a learned skill until they open it.
    var learnedBy = ""
    /// The owner keeps it as it is: agents may read it, not change it.
    var locked = false
    /// "library" or "imported" for one that was brought in; empty for one written here.
    var source = ""
    var updatedAt = Date()
    var extra: [String: JSONValue] = [:]

    /// The text files that came with it from skills.sh (spec section 59): a reference, a template. Never run. They are
    /// kept in the team file as `files`, as LahLah OPC for Windows and Mac keeps them.
    var files: [WFSkillFile] {
        get {
            Array((extra["files"]?.arrayValue ?? []).compactMap { one -> WFSkillFile? in
                guard let path = one["path"].stringValue, !path.isEmpty, let text = one["text"].stringValue else { return nil }
                return WFSkillFile(path: path, text: text)
            }.prefix(40))
        }
        set { extra["files"] = newValue.isEmpty ? nil : .array(newValue.map { ["path": .string($0.path), "text": .string($0.text)] }) }
    }

    /// With more skills than this, an agent sees their names and opens the one it needs.
    static let inPromptLimit = 5
    static let learnedLimit = 15, learnedLength = 4_000
    var isLearned: Bool { !learnedBy.isEmpty }

    init() {}

    init(json: JSONValue) {
        var reader = JSONReader(json)
        id = reader.string("id", id)
        name = reader.string("name")
        description = reader.string("description")
        instructions = reader.string("instructions")
        learnedBy = reader.string("learnedBy")
        locked = reader.bool("locked", false)
        source = reader.string("source")
        updatedAt = reader.date("updatedAt") ?? Date(timeIntervalSince1970: 0)
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        object["id"] = .string(id)
        object["name"] = .string(name)
        if !source.isEmpty { object["source"] = .string(source) }
        object["description"] = .string(description)
        object["instructions"] = .string(instructions)
        if isLearned { object["learnedBy"] = .string(learnedBy) }
        if locked { object["locked"] = .bool(true) }
        object["updatedAt"] = .string(WFTime.string(updatedAt))
        return .object(object)
    }
}

struct WFComment: Hashable, Sendable {
    var by = "admin"
    var at = Date()
    var text = ""
    var extra: [String: JSONValue] = [:]

    init(by: String = "admin", at: Date = Date(), text: String) {
        self.by = by
        self.at = at
        self.text = text
    }

    init(json: JSONValue) {
        var reader = JSONReader(json)
        by = reader.string("by", "admin")
        at = reader.date("at") ?? Date(timeIntervalSince1970: 0)
        text = reader.string("text")
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        object["by"] = .string(by)
        object["at"] = .string(WFTime.string(at))
        object["text"] = .string(text)
        return .object(object)
    }
}

struct WFCard: Hashable, Sendable, Identifiable {
    static let resultLimit = 8_000

    var id = UUID().uuidString.lowercased()
    var title = ""
    var detail = ""
    var status = WFCardStatus.todo
    var assigneeId: String?
    var createdBy = "admin"
    var parentId: String?
    /// The team it belongs to; nil is the whole company. Left out of the file then.
    var teamId: String?
    /// The to-do it was made from, if any.
    var itemId: String?
    /// The project it belongs to (spec section 20). Left out of the file when there is none.
    var projectId: String?
    var comments: [WFComment] = []
    var result = ""
    var runningOn = ""
    var createdAt = Date()
    var updatedAt = Date()
    var extra: [String: JSONValue] = [:]

    init() {}

    init(json: JSONValue) {
        var reader = JSONReader(json)
        id = reader.string("id", id)
        title = reader.string("title")
        detail = reader.string("detail")
        status = WFCardStatus(rawValue: reader.string("status")) ?? .todo
        assigneeId = reader.optionalString("assigneeId")
        createdBy = reader.string("createdBy", "admin")
        parentId = reader.optionalString("parentId")
        teamId = reader.optionalString("teamId")
        itemId = reader.optionalString("itemId")
        projectId = reader.optionalString("projectId")
        comments = reader.array("comments").map(WFComment.init(json:))
        result = reader.string("result")
        runningOn = reader.string("runningOn")
        createdAt = reader.date("createdAt") ?? Date(timeIntervalSince1970: 0)
        updatedAt = reader.date("updatedAt") ?? createdAt
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        object["id"] = .string(id)
        object["title"] = .string(title)
        object["detail"] = .string(detail)
        object["status"] = .string(status.rawValue)
        object["assigneeId"] = assigneeId.map(JSONValue.string) ?? .null
        object["createdBy"] = .string(createdBy)
        object["parentId"] = parentId.map(JSONValue.string) ?? .null
        if let teamId { object["teamId"] = .string(teamId) }
        if let itemId { object["itemId"] = .string(itemId) }
        if let projectId { object["projectId"] = .string(projectId) }
        object["comments"] = .array(comments.map(\.json))
        object["result"] = .string(result)
        object["runningOn"] = .string(runningOn)
        object["createdAt"] = .string(WFTime.string(createdAt))
        object["updatedAt"] = .string(WFTime.string(updatedAt))
        return .object(object)
    }

    /// The short id agents and people use to point at a card.
    var id8: String { String(id.prefix(8)) }
}

enum WFImportError: LocalizedError, Equatable {
    case notATeamFile
    case wrongSchema(String)
    case duplicateID(String)
    case missingManager(String)
    case managerCycle(String)

    var errorDescription: String? {
        switch self {
        case .notATeamFile: return "This is not a team file."
        case .wrongSchema(let found):
            return "This file's format (\(found.isEmpty ? "none" : found)) is not one this app can read."
        case .duplicateID(let id): return "The file has two entries with the id \(id.prefix(8))."
        case .missingManager(let name): return "\(name) reports to someone who is not in the file."
        case .managerCycle(let name): return "\(name)'s reporting line loops back on itself."
        }
    }
}

/// A piece of work that runs across teams, with a memory of its own (spec section 20).
struct WFProject: Hashable, Sendable, Identifiable {
    static let aboutLimit = 2_000
    var id = UUID().uuidString.lowercased()
    var name = ""
    var about = ""
    /// The company goal it serves, by name (spec section 24). Left out when there is none.
    var goal = ""
    var memory: [WFMemoryNote] = []
    var archived = false
    /// The team the project is assigned to, or the one agent or human (spec section 34). Never both.
    var teamId: String?
    var memberId: String?
    var extra: [String: JSONValue] = [:]

    init(name: String = "") { self.name = name }

    init?(json: JSONValue) {
        var reader = JSONReader(json)
        id = reader.string("id")
        name = reader.string("name")
        about = reader.string("about")
        goal = reader.string("goal")
        memory = reader.array("memory").map(WFMemoryNote.init(json:))
        archived = reader.bool("archived", false)
        let (team, member) = (reader.string("teamId"), reader.string("memberId"))
        teamId = team.isEmpty ? nil : team
        memberId = team.isEmpty && !member.isEmpty ? member : nil
        extra = reader.rest
        guard !id.isEmpty else { return nil }
    }

    var json: JSONValue {
        var object = extra
        object["id"] = .string(id)
        object["name"] = .string(name)
        if let teamId, !teamId.isEmpty { object["teamId"] = .string(teamId) } else if let memberId, !memberId.isEmpty { object["memberId"] = .string(memberId) }
        if !about.isEmpty { object["about"] = .string(String(about.prefix(WFProject.aboutLimit))) }
        if !goal.isEmpty { object["goal"] = .string(goal) }
        if !memory.isEmpty { object["memory"] = .array(memory.map(\.json)) }
        if archived { object["archived"] = .bool(true) }
        return .object(object)
    }
}

/// A sticky note on the CEO's board (spec section 25). Never part of a prompt.
struct WFCEONote: Hashable, Sendable, Identifiable {
    static let textLimit = 4_000, limit = 500
    static let width = 200.0, height = 170.0
    /// The colours by name; the first is the default and is left out of the file.
    static let colours: [(name: String, hex: UInt32)] = [("yellow", 0xFFF176), ("pink", 0xFF9EC7), ("blue", 0x90CAF9), ("green", 0xA5E8B0), ("orange", 0xFFCC80), ("purple", 0xCE93D8)]

    var id = UUID().uuidString.lowercased()
    var text = ""
    var at = Date()
    var color = "yellow"
    /// The top left corner on the board. Nil until the note is moved or placed.
    var x: Double?
    var y: Double?
    var extra: [String: JSONValue] = [:]

    init(text: String = "") { self.text = text }

    init?(json: JSONValue) {
        var reader = JSONReader(json)
        id = reader.string("id")
        text = String(reader.string("text").prefix(WFCEONote.textLimit))
        at = reader.date("at") ?? Date(timeIntervalSince1970: 0)
        let named = reader.string("color")
        color = WFCEONote.colours.contains { $0.name == named } ? named : "yellow"
        x = reader.take("x").doubleValue.map { max(0, $0) }
        y = reader.take("y").doubleValue.map { max(0, $0) }
        _ = reader.take("pinned")
        extra = reader.rest
        guard !id.isEmpty else { return nil }
    }

    var json: JSONValue {
        var object = extra
        object["id"] = .string(id)
        object["text"] = .string(String(text.prefix(WFCEONote.textLimit)))
        object["at"] = .string(WFTime.string(at))
        if color != "yellow" { object["color"] = .string(color) }
        if let x, let y { (object["x"], object["y"]) = (.number(max(0, x)), .number(max(0, y))) }
        return .object(object)
    }

    var hex: UInt32 { WFCEONote.colours.first { $0.name == color }?.hex ?? WFCEONote.colours[0].hex }

    /// The grid a note without a place stands on: 4 across.
    static func slot(_ index: Int) -> (x: Double, y: Double) { (20 + Double(index % 4) * 220, 20 + Double(index / 4) * 190) }
}

extension WorkforceDoc {
    /// Where every note is: its own place, or the grid in the order of the list.
    var notePlaces: [String: (x: Double, y: Double)] {
        var places: [String: (x: Double, y: Double)] = [:], next = 0
        for note in ceoNotes {
            if let x = note.x, let y = note.y { places[note.id] = (x, y) } else { places[note.id] = WFCEONote.slot(next); next += 1 }
        }
        return places
    }

    /// The first grid place that no note covers.
    var freeNotePlace: (x: Double, y: Double) {
        let taken = notePlaces.values
        for index in 0..<(ceoNotes.count + 1) {
            let slot = WFCEONote.slot(index)
            if !taken.contains(where: { abs($0.x - slot.x) < WFCEONote.width && abs($0.y - slot.y) < WFCEONote.height }) { return slot }
        }
        return WFCEONote.slot(ceoNotes.count)
    }

    /// `- Customers: Cafes and offices in the east.`
    static func ontologyLine(_ page: WFKnowledge) -> String {
        let summary = page.text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !WFOntology.isHeading($0) } ?? ""
        return summary.isEmpty ? "- \(page.title)" : "- \(page.title): \(summary.prefix(120))"
    }

    func ontologyPage(_ wanted: String) -> WFKnowledge? {
        let wanted = wanted.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { return nil }
        return ontology.first { $0.title.lowercased() == wanted || $0.id == wanted } ?? ontology.first { $0.title.lowercased().contains(wanted) }
    }
}

/// The Company Ontology (spec section 26): the pages a new company can start from.
enum WFOntology {
    static let limit = 40, titleLimit = 80
    static let indexName = "INDEX.txt"

    /// A line in capitals, or a Markdown heading in a page from before.
    static func isHeading(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespaces)
        return line.hasPrefix("#") || (!line.hasPrefix("- ") && line != line.lowercased() && line == line.uppercased())
    }

    /// A page's file name without `.txt`: letters and digits stay, everything else is one hyphen. "page" when nothing is left.
    static func fileName(_ title: String) -> String {
        let parts = title.split(whereSeparator: { !($0.isLetter || $0.isNumber) })
        return parts.isEmpty ? "page" : parts.joined(separator: "-")
    }

    /// The pages as files for an assistant that works in a folder (spec section 26): the index first, then one
    /// file a page. Two pages with one file name get `-2`, `-3`. No pages: no files.
    static func files(_ pages: [WFKnowledge]) -> [(name: String, text: String)] {
        guard !pages.isEmpty else { return [] }
        var taken = Set<String>(), lines: [String] = [], files: [(name: String, text: String)] = []
        for page in pages {
            let base = fileName(page.title)
            var name = base, number = 2
            while !taken.insert(name.lowercased()).inserted { (name, number) = ("\(base)-\(number)", number + 1) }
            let line = WorkforceDoc.ontologyLine(page)
            lines.append("- \(page.title) (\(name).txt)" + line.dropFirst(2 + page.title.count))
            files.append(("\(name).txt", page.text.hasSuffix("\n") ? page.text : page.text + "\n"))
        }
        let index = "COMPANY ONTOLOGY\n\nThe company in pages. Open the file of a page when the task touches it.\n\n" + lines.joined(separator: "\n") + "\n"
        return [(indexName, index)] + files
    }

    /// A default page of every company. It is not in the team file until it is saved.
    struct Default: Identifiable {
        var title: String
        /// What the page holds, in one line.
        var about: String
        var heads: [String]
        var id: String { title }
        var text: String { "\(about).\n\n" + heads.map { "\($0.uppercased())\n\n" }.joined() }
    }
    static let defaults = [
        Default(title: "Business", about: "What the company does and how it earns money", heads: ["What we do", "Lines of business", "Markets and places", "How we earn money"]),
        Default(title: "Customers", about: "Who buys, and what they need", heads: ["Who they are", "What they need from us", "How they find us", "What they complain about"]),
        Default(title: "Suppliers", about: "Who the company buys from, and on what terms", heads: ["Who supplies what", "Terms and lead times", "Who to contact", "What we do when one fails"]),
        Default(title: "Products and Services", about: "What is sold, and at what price", heads: ["What we sell", "Prices", "What is included", "What we do not do"]),
        Default(title: "Processes", about: "How the regular work is done, step by step", heads: ["From order to delivery", "Who does each step", "Where it goes wrong", "How we check the work"]),
        Default(title: "Rules", about: "What is always done, never done, or asked first", heads: ["Always", "Never", "Ask the CEO first", "Limits and amounts"]),
        Default(title: "Policies", about: "What the company promises and must follow", heads: ["Refunds and complaints", "Privacy and data", "Money and approvals", "Laws and licences"]),
        Default(title: "Systems", about: "The software and records, and what each one holds", heads: ["What we use", "What each one holds", "Who may use it", "Which one is right when two differ"]),
        Default(title: "People and Roles", about: "Who does what, and who decides", heads: ["Who does what", "Who decides what", "Who covers for whom"]),
        Default(title: "Glossary", about: "The words and short forms used here", heads: ["Words we use", "Short forms"]),
    ]
    /// The defaults whose title is not a page yet.
    static func defaultsLeft(_ pages: [WFKnowledge]) -> [Default] {
        defaults.filter { one in !pages.contains { $0.title.lowercased() == one.title.lowercased() } }
    }
}

/// The face a member is drawn with (spec section 21).
enum WFFace: Hashable, Sendable {
    /// 0…11: the colour, head, antennas and eyes all follow from it.
    case robot(Int)
    /// 1…8.
    case person(Int)
    /// A `data:image/jpeg;base64,` URL.
    case photo(String)

    static let robots = 12, people = 8
    static let photoSide = 160, photoBytes = 30_000
    static let photoPrefix = "data:image/jpeg;base64,"
    static let robotColours: [UInt32] = [0xC9603A, 0x2F7F7C, 0x2F62C9, 0xB5820F, 0xA8327A, 0x5B52C8, 0x3F8A4A, 0x8A5A2B, 0x4A5568, 0xD2456B, 0x1F8FA8, 0x7A4FB3]
    /// Skin, hair and top of each person, 1…8.
    static let peopleColours: [(skin: UInt32, hair: UInt32, top: UInt32)] = [
        (0xE8B98F, 0x211F1C, 0x2F7F7C), (0xE8B98F, 0x211F1C, 0xC9603A), (0xB97A56, 0x16130F, 0x2F62C9), (0xB97A56, 0x16130F, 0xA8327A),
        (0xF1CDB0, 0x9A9A9A, 0x4A5568), (0xF1CDB0, 0x8A3B1E, 0x3F8A4A), (0x7B4B32, 0x16130F, 0xB5820F), (0x7B4B32, 0x16130F, 0x5B52C8)]

    static func personName(_ number: Int) -> String { (number % 2 == 1 ? "Man " : "Woman ") + String((number + 1) / 2) }
    /// The number in `robot-3` or `person-7`, when it is one of the drawings.
    static func number(_ avatar: String, _ prefix: String, upTo limit: Int) -> Int? {
        guard avatar.hasPrefix(prefix), let number = Int(avatar.dropFirst(prefix.count)), (1...limit).contains(number) else { return nil }
        return number
    }
}

extension WorkforceDoc {
    /// An agent without a choice gets the robot of its place in the member list; a person without one is the first drawing.
    func face(of member: WFMember) -> WFFace {
        if member.isAgent {
            if let number = WFFace.number(member.avatar, "robot-", upTo: WFFace.robots) { return .robot(number - 1) }
            return .robot((members.firstIndex { $0.id == member.id } ?? 0) % WFFace.robots)
        }
        if member.avatar == "photo", member.photo.hasPrefix(WFFace.photoPrefix) { return .photo(member.photo) }
        return .person(WFFace.number(member.avatar, "person-", upTo: WFFace.people) ?? 1)
    }
}

/// The four places a memory entry can be kept (spec section 20), and how the tools name them.
enum WFMemoryLevel: String, CaseIterable, Sendable {
    case me, team, project, everyone

    static let teamPrefix = "team:", projectPrefix = "project:"
    static func team(_ id: String) -> String { teamPrefix + id }
    static func project(_ id: String) -> String { projectPrefix + id }
    /// How many notes of a level the prompt shows, and how long each may be.
    static let notesShown = 5, noteLength = 160
}

extension WorkforceDoc {
    /// The entries kept under a keeper: a member's id, `team:<id>` or `project:<id>`.
    func memory(of keeper: String) -> [WFMemoryNote] {
        if keeper.hasPrefix(WFMemoryLevel.teamPrefix) { return teamMemory[String(keeper.dropFirst(WFMemoryLevel.teamPrefix.count))] ?? [] }
        if keeper.hasPrefix(WFMemoryLevel.projectPrefix) { return projects.first { $0.id == keeper.dropFirst(WFMemoryLevel.projectPrefix.count) }?.memory ?? [] }
        return member(keeper)?.memory ?? []
    }

    /// Changes one keeper's entries under the rules of a member's memory (limits, no entry twice). False when there is no such keeper.
    @discardableResult
    mutating func changeMemory(of keeper: String, at date: Date = Date(), _ change: (inout WFMember) -> Void) -> Bool {
        if keeper.hasPrefix(WFMemoryLevel.teamPrefix) {
            let id = String(keeper.dropFirst(WFMemoryLevel.teamPrefix.count))
            guard !id.isEmpty else { return false }
            var holder = WFMember()
            holder.memory = teamMemory[id] ?? []
            change(&holder)
            teamMemory[id] = holder.memory.isEmpty ? nil : holder.memory
            return true
        }
        if keeper.hasPrefix(WFMemoryLevel.projectPrefix) {
            guard let index = projects.firstIndex(where: { $0.id == keeper.dropFirst(WFMemoryLevel.projectPrefix.count) }) else { return false }
            var holder = WFMember()
            holder.memory = projects[index].memory
            change(&holder)
            projects[index].memory = holder.memory
            return true
        }
        guard let index = members.firstIndex(where: { $0.id == keeper }) else { return false }
        change(&members[index])
        members[index].updatedAt = date
        return true
    }

    /// The project with this id that is still there.
    func project(_ id: String?) -> WFProject? { id.flatMap { id in projects.first { $0.id == id } } }
    /// The projects new work can be given to.
    var openProjects: [WFProject] { projects.filter { !$0.archived } }
}

struct WorkforceDoc: Hashable, Sendable {
    static let schemaID = "lahlah.workforce/1"
    static let cardLimit = 300
    static let visionLimit = 2_000

    var companyName = ""
    var mission = ""
    /// What the company wants to become. Left out of the file when empty, like `about`.
    var vision = ""
    /// How the company earns: what it charges for, who pays, how often (spec section 41). Left out when empty.
    var revenueModel = ""
    /// The business profile agents read: what the company sells, to whom, how it earns. Left out when empty.
    var about = ""
    var companyExtra: [String: JSONValue] = [:]
    var mode = WFMode.hub
    var coordinatorId: String?
    var reviewBeforeDone = true
    /// The owner's groups, in the order shown. Left out of the file when there are none.
    var groups: [WFGroup] = []
    /// Teams a person made, and the lead and structure chosen for the default ones (spec section 18). Left out when empty.
    var teams: [WFTeamRecord] = []
    /// Work that runs across teams, each with its own memory (spec section 20). Left out when empty.
    var projects: [WFProject] = []
    /// The CEO's sticky notes (spec section 25).
    var ceoNotes: [WFCEONote] = []
    /// The Prompt Library: the CEO's prompt templates, and whether it has had the starter templates (spec section 75).
    var prompts: [WFPrompt] = []
    var promptStarters = false
    /// The loops of the goals, one a goal (spec section 36). Left out when empty.
    var goalLoops: [WFGoalLoop] = []
    /// The Company Ontology: the company in pages (spec section 26).
    var ontology: [WFKnowledge] = []
    /// What each team knows, by team id. Left out when empty.
    var teamMemory: [String: [WFMemoryNote]] = [:]
    /// How long entries are kept, and the CEO's own rules (spec section 56). Left out when empty.
    var memoryRules = WFMemoryRules()
    /// When the last daily tidy of the memories started (spec section 67). Left out before the first one.
    var memoryTidiedAt: Date?
    /// The company's default tools and skills (spec section 69). Nil until the first set-up.
    var defaults: WFSwitchedOff?
    /// The highest badge number given so far, and the agents that resigned (spec section 70).
    var lastBadge = 0
    var resigned: [WFResigned] = []
    var members: [WFMember] = []
    var connectors: [WFConnector] = []
    var skills: [WFSkill] = []
    var cards: [WFCard] = []
    /// The sample company that is loaded, by its id (spec section 37). Left out of the file when none is.
    var sample = ""
    var extra: [String: JSONValue] = [:]

    init() {}

    /// Reads a team file. Throws if it is not one, or if it would leave the team inconsistent.
    init(json: JSONValue) throws {
        guard json.objectValue != nil else { throw WFImportError.notATeamFile }
        var reader = JSONReader(json)
        let schema = reader.string("schema")
        guard schema == WorkforceDoc.schemaID else { throw WFImportError.wrongSchema(schema) }
        var company = JSONReader(reader.take("company"))
        companyName = company.string("name")
        mission = company.string("mission")
        vision = WorkforceDoc.tidyVision(company.string("vision"))
        revenueModel = WorkforceDoc.tidyVision(company.string("revenueModel"))
        about = company.string("about")
        companyExtra = company.rest
        mode = WFMode(rawValue: reader.string("mode")) ?? .hub
        coordinatorId = reader.optionalString("coordinatorId")
        reviewBeforeDone = reader.bool("reviewBeforeDone", true)
        var groupIDs = Set<String>()
        groups = reader.array("groups").compactMap(WFGroup.init(json:)).filter { groupIDs.insert($0.id).inserted }
        var teamIDs = Set<String>()
        teams = reader.array("teams").compactMap(WFTeamRecord.init(json:)).filter { teamIDs.insert($0.id).inserted }
        var projectIDs = Set<String>()
        projects = reader.array("projects").compactMap(WFProject.init(json:)).filter { projectIDs.insert($0.id).inserted }
        var noteIDs = Set<String>()
        ceoNotes = Array(reader.array("ceoNotes").compactMap(WFCEONote.init(json:)).filter { noteIDs.insert($0.id).inserted }.prefix(WFCEONote.limit))
        var promptIDs = Set<String>()
        prompts = Array(reader.array("prompts").compactMap(WFPrompt.init(json:)).filter { promptIDs.insert($0.id).inserted }.prefix(WFPrompt.limit))
        promptStarters = reader.bool("promptStarters", false)
        var loopGoals = Set<String>()
        goalLoops = reader.array("goalLoops").compactMap(WFGoalLoop.init(json:)).filter { loopGoals.insert($0.goal).inserted }
        var pageTitles = Set<String>()
        ontology = Array(reader.array("ontology").map(WFKnowledge.init(json:)).filter { !$0.title.isEmpty && pageTitles.insert($0.title.lowercased()).inserted }.prefix(WFOntology.limit))
        for (id, entries) in reader.take("teamMemory").objectValue ?? [:] {
            let notes = (entries.arrayValue ?? []).map(WFMemoryNote.init(json:))
            if !notes.isEmpty { teamMemory[id] = notes }
        }
        memoryRules = WFMemoryRules(json: reader.take("memoryRules"))
        memoryTidiedAt = reader.date("memoryTidiedAt")
        let defaultsRead = reader.take("defaults")
        if defaultsRead.objectValue != nil { defaults = WFSwitchedOff(json: defaultsRead) }
        lastBadge = max(0, reader.int("lastBadge", 0))
        resigned = reader.array("resigned").map(WFResigned.init(json:)).filter { !$0.badge.isEmpty }
        members = reader.array("members").map(WFMember.init(json:))
        connectors = reader.array("connectors").map(WFConnector.init(json:))
        tidyAccounts()
        skills = reader.array("skills").map(WFSkill.init(json:))
        applyDefaults()
        cards = reader.array("cards").map(WFCard.init(json:))
        sample = reader.string("sample")
        extra = reader.rest
        try validate()
    }

    init(data: Data) throws {
        guard let json = try? JSONValue.parse(data) else { throw WFImportError.notATeamFile }
        try self.init(json: json)
    }

    /// Cut to the limit; a blank one counts as none.
    static func tidyVision(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : String(text.prefix(visionLimit))
    }

    var json: JSONValue {
        var object = extra
        object["schema"] = .string(WorkforceDoc.schemaID)
        var company = companyExtra
        company["name"] = .string(companyName)
        company["mission"] = .string(mission)
        let vision = WorkforceDoc.tidyVision(vision)
        if !vision.isEmpty { company["vision"] = .string(vision) }
        let revenueModel = WorkforceDoc.tidyVision(revenueModel)
        if !revenueModel.isEmpty { company["revenueModel"] = .string(revenueModel) }
        if !about.isEmpty { company["about"] = .string(about) }
        object["company"] = .object(company)
        object["mode"] = .string(mode.rawValue)
        object["coordinatorId"] = coordinatorId.map(JSONValue.string) ?? .null
        object["reviewBeforeDone"] = .bool(reviewBeforeDone)
        if !groups.isEmpty { object["groups"] = .array(groups.map(\.json)) }
        if !teams.isEmpty { object["teams"] = .array(teams.map(\.json)) }
        if !projects.isEmpty { object["projects"] = .array(projects.map(\.json)) }
        if !ceoNotes.isEmpty { object["ceoNotes"] = .array(ceoNotes.map(\.json)) }
        if !prompts.isEmpty { object["prompts"] = .array(prompts.map(\.json)) }
        if promptStarters { object["promptStarters"] = .bool(true) }
        if !goalLoops.isEmpty { object["goalLoops"] = .array(goalLoops.map(\.json)) }
        if !ontology.isEmpty { object["ontology"] = .array(ontology.map(\.json)) }
        if !teamMemory.isEmpty { object["teamMemory"] = .object(teamMemory.mapValues { .array($0.map(\.json)) }) }
        if !memoryRules.isEmpty { object["memoryRules"] = memoryRules.json }
        if let memoryTidiedAt { object["memoryTidiedAt"] = WFTime.json(memoryTidiedAt) }
        if let defaults { object["defaults"] = defaults.json }
        if lastBadge > 0 { object["lastBadge"] = .number(Double(lastBadge)) }
        if !resigned.isEmpty { object["resigned"] = .array(resigned.map(\.json)) }
        object["members"] = .array(members.map(\.json))
        object["connectors"] = .array(connectors.map(\.json))
        object["skills"] = .array(skills.map(\.json))
        object["cards"] = .array(cards.map(\.json))
        if !sample.isEmpty { object["sample"] = .string(sample) }
        return .object(object)
    }

    func validate() throws {
        var seen = Set<String>()
        let ids = members.map(\.id) + connectors.map(\.id) + skills.map(\.id) + cards.map(\.id)
        for id in ids where !seen.insert(id).inserted { throw WFImportError.duplicateID(id) }
        let known = Set(members.map(\.id))
        for member in members {
            if let manager = member.managerId, !known.contains(manager) {
                throw WFImportError.missingManager(member.displayName)
            }
        }
        for member in members where chainLoops(from: member.id) { throw WFImportError.managerCycle(member.displayName) }
    }

    // MARK: The CEO's handbook and learned skills (spec section 17)

    /// What to call the CEO in a prompt.
    var ceoName: String {
        guard let name = ceo?.name.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name.lowercased() != "you" else { return "the CEO" }
        return name
    }

    /// The skills this member worked out itself or was given by the owner from another agent's.
    func learnedSkills(of member: WFMember) -> [WFSkill] {
        member.skillIds.compactMap { id in skills.first { $0.id == id && $0.isLearned } }
    }

    // MARK: Org chart

    func member(_ id: String?) -> WFMember? { id.flatMap { id in members.first { $0.id == id } } }

    func reports(of id: String?) -> [WFMember] { members.filter { $0.managerId == id } }

    /// Members with no manager, or whose manager is missing: the tops of the chart.
    var roots: [WFMember] {
        let known = Set(members.map(\.id))
        return members.filter { $0.managerId.map { !known.contains($0) } ?? true }
    }

    private func chainLoops(from id: String) -> Bool {
        var seen = Set<String>([id])
        var current = member(id)?.managerId
        while let next = current {
            if !seen.insert(next).inserted { return true }
            current = member(next)?.managerId
        }
        return false
    }

    /// Would making `managerId` the manager of `memberId` create a loop?
    func wouldLoop(memberId: String, managerId: String?) -> Bool {
        guard let managerId else { return false }
        if managerId == memberId { return true }
        var seen = Set<String>()
        var current: String? = managerId
        while let next = current {
            if next == memberId { return true }
            if !seen.insert(next).inserted { return true }
            current = member(next)?.managerId
        }
        return false
    }

    /// Everyone below a member, for the "Reports to" picker (they cannot become its manager).
    func descendants(of id: String) -> Set<String> {
        var out = Set<String>()
        var queue = [id]
        while let next = queue.popLast() {
            for child in reports(of: next) where out.insert(child.id).inserted { queue.append(child.id) }
        }
        return out
    }

    // MARK: The CEO (spec section 16)

    /// The CEO: the first person at the top of the chart. Never an AI agent.
    var ceo: WFMember? { members.first { !$0.isAgent && $0.managerId == nil } }

    /// Why this reporting line cannot be made, or nil when it can. Only a person may be at the top,
    /// and someone has to be.
    func chartProblem(memberId: String, managerId: String?) -> String? {
        guard let member = member(memberId) else { return nil }
        if wouldLoop(memberId: memberId, managerId: managerId) { return "\(member.displayName) cannot report to someone who reports to them." }
        if member.isAgent { return managerId == nil ? "The CEO is always a person. \(member.displayName) is an AI agent, so it has to report to someone." : nil }
        let others = members.contains { !$0.isAgent && $0.managerId == nil && $0.id != memberId }
        if managerId != nil, member.managerId == nil, !others, members.contains(where: \.isAgent) {
            return "\(member.displayName) is the CEO. Put another person at the top first."
        }
        return nil
    }

    /// Repairs a chart that has no person at the top, such as one from an older version: agents without a
    /// manager report to the CEO. A team of agents alone gets "You" as its CEO.
    mutating func keepPersonOnTop(now: Date = Date()) {
        guard members.contains(where: \.isAgent) else { return }
        if ceo == nil {
            if let index = members.firstIndex(where: { !$0.isAgent }) {
                members[index].managerId = nil
                members[index].updatedAt = now
            } else {
                members.insert(WorkforceDoc.owner(now: now), at: 0)
            }
        }
        guard let ceo else { return }
        let known = Set(members.map(\.id))
        for index in members.indices where members[index].isAgent && !(members[index].managerId.map(known.contains) ?? false) {
            members[index].managerId = ceo.id
            members[index].updatedAt = now
        }
    }

    private static func owner(now: Date) -> WFMember {
        var you = WFMember()
        you.kind = .human
        you.name = "You"
        you.role = "CEO"
        you.builtinTools = []
        you.updatedAt = now
        return you
    }

    // MARK: Groups (spec section 15)

    func groups(of kind: WFMemberKind) -> [WFGroup] { groups.filter { $0.kind == kind } }

    /// The group a member is shown in. One that is gone, or that holds the other kind, counts as none.
    func group(of member: WFMember) -> WFGroup? { groups.first { $0.id == member.groupId && $0.kind == member.kind } }

    func members(of kind: WFMemberKind, in groupID: String?) -> [WFMember] {
        members.filter { $0.kind == kind && group(of: $0)?.id == groupID }
    }

    /// Why a group cannot have this name, or nil when it can.
    func groupProblem(name: String, kind: WFMemberKind, id: String? = nil) -> String? {
        let name = WFGroup.clean(name)
        if name.isEmpty { return "Give the group a name." }
        let taken = groups.contains { $0.id != id && $0.kind == kind && $0.name.lowercased() == name.lowercased() }
        return taken ? "There is already a group called \(name)." : nil
    }

    /// Removes a group. Its members stay on the team, in no group.
    mutating func removeGroup(_ id: String, now: Date = Date()) {
        groups.removeAll { $0.id == id }
        for index in members.indices where members[index].groupId == id {
            members[index].groupId = nil
            members[index].updatedAt = now
        }
    }

    // MARK: Scheduled jobs (spec section 15)

    /// Adds or changes one scheduled job. A job another agent had moves to `memberID`; the later
    /// "last run" is kept, because it may have fired while an editor was open.
    mutating func saveJob(_ schedule: WFSchedule, for memberID: String, now: Date = Date()) {
        guard let owner = members.firstIndex(where: { $0.id == memberID }), members[owner].isAgent else { return }
        var schedule = schedule
        let before = members.flatMap(\.schedules).first { $0.id == schedule.id }?.lastRunAt
        schedule.lastRunAt = [before, schedule.lastRunAt].compactMap { $0 }.max()
        for index in members.indices where index != owner && members[index].schedules.contains(where: { $0.id == schedule.id }) {
            members[index].schedules.removeAll { $0.id == schedule.id }
            members[index].updatedAt = now
        }
        if let index = members[owner].schedules.firstIndex(where: { $0.id == schedule.id }) { members[owner].schedules[index] = schedule }
        else { members[owner].schedules.append(schedule) }
        members[owner].updatedAt = now
    }

    mutating func removeJob(_ id: String, now: Date = Date()) {
        for index in members.indices where members[index].schedules.contains(where: { $0.id == id }) {
            members[index].schedules.removeAll { $0.id == id }
            members[index].updatedAt = now
        }
    }

    /// Keeps only the accounts an agent may have (spec section 54): for a connector on its allow list, and never for a
    /// connector of an AI account.
    mutating func tidyAccounts() {
        for index in members.indices where !members[index].switchedOff.isEmpty { members[index].switchedOff = members[index].switchedOff.tidied(for: members[index]) }
        for index in members.indices where !members[index].accounts.isEmpty {
            var kept = WFOwnAccounts.kept(members[index].accounts, isAgent: members[index].isAgent, connectorIds: members[index].allowed(.connectors))
            for id in Array(kept.keys) where connectors.first(where: { $0.id == id })?.isAccountOnly == true { kept[id] = nil }
            if kept != members[index].accounts { members[index].accounts = kept }
        }
    }

    /// Every account of an agent's own, as `<member id>|<connector id>`.
    var ownAccountKeys: Set<String> {
        Set(members.flatMap { member in member.accounts.keys.map { "\(member.id)|\($0)" } })
    }

    /// Removes a member: its reports move up to its manager and its cards lose their assignee.
    mutating func removeMember(_ id: String, now: Date = Date()) {
        guard let leaving = member(id) else { return }
        noteResigned(leaving, at: now)
        for index in members.indices where members[index].managerId == id {
            members[index].managerId = leaving.managerId
            members[index].updatedAt = now
        }
        for index in cards.indices where cards[index].assigneeId == id {
            cards[index].assigneeId = nil
            cards[index].updatedAt = now
        }
        if coordinatorId == id { coordinatorId = nil }
        for index in teams.indices {
            teams[index].memberIds.removeAll { $0 == id }
            if teams[index].leadId == id { teams[index].leadId = nil }
        }
        members.removeAll { $0.id == id }
    }

    /// The agents to choose a lead from: an outside agent has no tools, so it leads only when there is no other.
    static func ableToLead(_ agents: [WFMember]) -> [WFMember] {
        let own = agents.filter { !$0.isOutside }
        return own.isEmpty ? agents : own
    }

    /// Who gets new work: the chosen coordinator, else the first enabled agent at the top of the
    /// chart, else the first enabled agent.
    var coordinator: WFMember? {
        if let chosen = member(coordinatorId), chosen.isAgent, chosen.enabled { return chosen }
        let agents = WorkforceDoc.ableToLead(members.filter { $0.isAgent && $0.enabled })
        // The top of the chart: an agent with no manager, else (a team led by a person, like the
        // starter team) the first agent that does not report to another agent.
        return agents.first { $0.managerId == nil }
            ?? agents.first { !(member($0.managerId)?.isAgent ?? false) }
            ?? agents.first
    }

    /// Finds a member by name (any case) or id, among the given candidates.
    func resolve(_ text: String, among candidates: [WFMember]) -> WFMember? {
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return nil }
        return candidates.first { $0.id == needle }
            ?? candidates.first { $0.name.lowercased() == needle }
            ?? candidates.first { $0.callNames.contains { $0.lowercased() == needle } }
            ?? candidates.first { $0.id.hasPrefix(needle) && needle.count >= 8 }
    }

    func card(matching text: String) -> WFCard? {
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard needle.count >= 8 else { return nil }
        return cards.first { $0.id == needle } ?? cards.first { $0.id.hasPrefix(needle) }
    }

    /// Keeps the board to its limit: the oldest finished cards go first.
    mutating func trimCards() {
        guard cards.count > WorkforceDoc.cardLimit else { return }
        let overflow = cards.count - WorkforceDoc.cardLimit
        let oldestDone = cards.filter { $0.status == .done }.sorted { $0.updatedAt < $1.updatedAt }.prefix(overflow)
        let drop = Set(oldestDone.map(\.id))
        cards.removeAll { drop.contains($0.id) }
    }

    // MARK: Company team and role templates (spec section 11)

    /// The AI agents "Use this model for all AI agents" would change: those not already on this
    /// provider and model with the default effort. People are never among them.
    func agents(notOn ref: WFModelRef) -> [WFMember] {
        members.filter { $0.isAgent && !$0.isOutside && $0.model != $0.switched(to: ref).model }
    }

    /// The AI agents "Use for all AI agents" would change: those not on this runner, provider and model with the default effort.
    func agents(notOn ref: WFModelRef, runner: WFRunnerKind) -> [WFMember] {
        members.filter { $0.isAgent && !$0.isOutside && ($0.runnerKind != runner || $0.model != $0.moved(to: ref, runner: runner).model) }
    }

    /// The team a new company starts with: you, the CEO, then Atlas, who runs Oracle, Nova, Forge and
    /// Echo. The agents start on `model`.
    static func companyTeam(model: WFModelRef = WFModelRef(), now: Date = Date()) -> WorkforceDoc {
        var doc = WorkforceDoc()
        let you = owner(now: now)
        var atlas = WFRoleTemplate.all[0].member(model: model, now: now)
        atlas.managerId = you.id
        let reports = WFRoleTemplate.all[1...4].map { template -> WFMember in
            var member = template.member(model: model, now: now)
            member.managerId = atlas.id
            return member
        }
        doc.members = [you, atlas] + reports
        doc.coordinatorId = atlas.id
        return doc
    }

    /// A sample company to explore (spec sections 14, 30, 37 and 71): the whole team with a business profile, projects,
    /// ontology pages, memory at every level, CEO notes, teams, the loops of two goals, skills, connectors, switched-off
    /// schedules and board cards. Loading it calls no model and fires no schedule. The goals themselves, the tasks and
    /// the appointments are planner items (`WFSample.plan`); the finished work is `sampleRuns`.
    static func sampleCompany(_ sample: WFSample = WFSample.all[0], model: WFModelRef = WFModelRef(), now: Date = Date()) -> WorkforceDoc {
        var doc = WorkforceDoc()
        doc.sample = sample.id
        doc.companyName = sample.company.name
        doc.mission = sample.company.mission
        doc.vision = sample.company.vision
        doc.revenueModel = sample.company.revenueModel ?? ""
        doc.about = sample.company.about
        doc.skills = sample.skills.map { info in
            var skill = WFSkill()
            skill.name = info.name
            skill.description = info.description
            skill.instructions = info.instructions
            skill.updatedAt = now
            return skill
        }
        // A sample's connectors point at made-up addresses and are switched off (spec section 37).
        doc.connectors = sample.connectors.map { info in
            var connector = WFConnector()
            connector.name = info.name
            connector.url = info.url
            connector.enabled = false
            connector.updatedAt = now
            return connector
        }
        func skillIDs(_ names: [String]?) -> [String] { (names ?? []).compactMap { name in doc.skills.first { $0.name == name }?.id } }
        func connectorIDs(_ names: [String]?) -> [String] { (names ?? []).compactMap { name in doc.connectors.first { $0.name == name }?.id } }
        func note(_ info: WFSample.Note) -> WFMemoryNote {
            var note = WFMemoryNote(at: now, text: info.text)
            if info.kind == "instruction" { note.kind = .instruction }
            note.why = info.why ?? ""
            return note
        }
        doc.members = sample.members.map { info in
            var member = WFMember()
            member.name = info.name
            member.role = info.role
            member.department = info.department ?? ""
            member.responsibilities = info.responsibilities ?? ""
            member.updatedAt = now
            guard info.kind != "human" else {
                member.kind = .human
                member.builtinTools = []
                // The CEO's memory is the handbook: what every agent reads.
                if info.reportsTo == nil { member.memory = (sample.handbook ?? []).map(note) }
                return member
            }
            member.model = model
            member.soul = info.soul ?? ""
            member.systemPrompt = info.systemPrompt ?? ""
            member.schedules = (info.schedules ?? []).map { row in
                var schedule = WFSchedule()
                schedule.name = row.name
                schedule.kind = .daily
                schedule.time = row.time
                schedule.prompt = row.prompt
                schedule.enabled = false
                return schedule
            }
            member.memory = (info.memory ?? []).map { WFMemoryNote(at: now, text: $0) }
            member.skillIds = skillIDs(info.skills)
            member.connectorIds = connectorIDs(info.connectors)
            // What a lab switches on is on the list already, switched off (spec sections 56 and 71).
            member.switchedOff.skillIds = skillIDs(info.skillsOff).filter { !member.skillIds.contains($0) }
            member.switchedOff.connectorIds = connectorIDs(info.connectorsOff).filter { !member.connectorIds.contains($0) }
            return member
        }
        func id(_ name: String?) -> String? { doc.members.first { $0.name == name }?.id }
        let managers = sample.members.map { id($0.reportsTo) }
        for (index, manager) in managers.enumerated() { doc.members[index].managerId = manager }
        for info in sample.groups ?? [] {
            let group = WFGroup(name: info.name, kind: WFMemberKind(rawValue: info.kind) ?? .agent)
            doc.groups.append(group)
            for index in doc.members.indices where info.members.contains(doc.members[index].name) { doc.members[index].groupId = group.id }
        }
        doc.coordinatorId = id(sample.coordinator)
        doc.projects = (sample.projects ?? []).map { info in
            var project = WFProject(name: info.name)
            project.goal = info.goal ?? ""
            project.about = info.about ?? ""
            project.memory = (info.memory ?? []).map { WFMemoryNote(at: now, text: $0) }
            return project
        }
        // A department's team has the id "dept:" and its name in small letters (spec section 17). Its record holds only
        // its lead and structure. A team of the CEO's own has its members.
        func department(_ name: String) -> String { WFTeam.departmentPrefix + name.lowercased() }
        doc.teams = (sample.teams ?? []).enumerated().map { index, info in
            WFTeamRecord(id: WFSample.uuid(sample.id, 3, index + 1).uuidString.lowercased(), name: info.name, memberIds: info.members.compactMap(id), leadId: id(info.lead), mode: WFMode(rawValue: info.mode) ?? .hub)
        } + (sample.departments ?? []).map { info in
            WFTeamRecord(id: department(info.name), name: info.name, leadId: id(info.lead), mode: WFMode(rawValue: info.mode) ?? .hub)
        }
        for info in sample.teamMemory ?? [] where !info.notes.isEmpty { doc.teamMemory[department(info.team)] = info.notes.map { WFMemoryNote(at: now, text: $0) } }
        doc.ceoNotes = (sample.ceoNotes ?? []).enumerated().map { index, info in
            var note = WFCEONote(text: info.text)
            note.at = now.addingTimeInterval(-60 * Double(index))
            if let colour = info.color, WFCEONote.colours.contains(where: { $0.name == colour }) { note.color = colour }
            return note
        }
        doc.ontology = (sample.ontology ?? []).map { info in
            var page = WFKnowledge(title: info.title, text: info.text)
            page.updatedAt = now
            return page
        }
        doc.cards = sample.cards.enumerated().map { index, info in
            var card = WFCard()
            card.title = info.title
            card.detail = info.detail ?? ""
            card.status = WFCardStatus(rawValue: info.status) ?? .triage
            card.assigneeId = id(info.assignee)
            card.result = info.result
            card.projectId = doc.projects.first { $0.name == info.project }?.id
            card.itemId = sample.itemID(info.task)
            card.teamId = info.team.map(department)
            card.createdAt = now.addingTimeInterval(-60 * Double(sample.cards.count - index))
            card.updatedAt = card.createdAt
            return card
        }
        // The loops were "run" before the learner arrived: no run belongs to a step, and no model is called.
        doc.goalLoops = (sample.loops ?? []).enumerated().compactMap { number, info in
            guard let goal = sample.goalID(info.goal), let state = WFGoalLoop.State(rawValue: info.state) else { return nil }
            var loop = WFGoalLoop(goal: goal, name: info.goal, agent: doc.coordinatorId ?? "")
            loop.state = state
            loop.phase = state == .plan || state == .evaluating ? .evaluate : .act
            loop.steps = info.steps.enumerated().compactMap { index, step in
                WFGoalStep.Kind(rawValue: step.kind).map { WFGoalStep($0, step.text, at: now.addingTimeInterval(-86_400 * Double(number + 1) - 3_600 * Double(info.steps.count - index))) }
            }
            return loop
        }
        // The sample's own prompt templates (spec section 75). A sample that has them gets no starter templates by itself.
        for info in sample.prompts ?? [] {
            var prompt = WFPrompt()
            (prompt.title, prompt.text, prompt.about, prompt.group) = (info.title, info.text, info.about ?? "", info.group ?? "")
            if let name = info.to {
                let team = doc.allTeams.first { $0.name.lowercased() == name.lowercased() && !$0.isEveryone }
                prompt.to = id(name) ?? team.map { WFPrompts.teamPrefix + $0.id } ?? ""
            }
            if doc.save(prompt: prompt, now: now) == nil { doc.promptStarters = true }
        }
        return doc
    }

    /// The sample's finished work, newest first, for a team made by `sampleCompany` from the same sample (spec section
    /// 30): answers the agents "gave" before the learner arrived, so Executions and CEO Update are not empty. No model
    /// wrote them.
    func sampleRuns(_ sample: WFSample, now: Date = Date()) -> [WFRun] {
        func who(_ name: String) -> WFMember? { members.first { $0.name == name } }
        var all: [WFRun] = []
        for info in sample.runs ?? [] {
            guard let member = who(info.member) else { continue }
            let job = info.job.flatMap { name in member.schedules.first { $0.name == name } }
            let card = info.card.flatMap { title in cards.first { $0.title == title } }
            let crew = card?.teamId ?? info.team.map { WFTeam.departmentPrefix + $0.lowercased() }
            let mode = card != nil ? WFMode.kanban.rawValue : teams.first { $0.id == crew }?.mode.rawValue
            let project = projects.first { $0.name == info.project }?.id
            let start = now.addingTimeInterval(-3_600 * info.hoursAgo), end = start.addingTimeInterval(60 * info.minutes)
            var out: [WFRun] = []
            // The hand-overs share the middle of the task's time, one after the other; each leaves a step in the run that asked.
            func work(_ member: WFMember, _ input: String, _ output: String, _ children: [WFSample.Work], parent: String?, from: Date, to: Date, steps: [WFRunStep]) {
                var run = WFRun()
                run.parentRunId = parent
                (run.memberId, run.memberName, run.input, run.output) = (member.id, member.displayName, input, output)
                run.origin = parent != nil ? (mode == WFMode.a2a.rawValue ? "message" : "delegate") : card != nil ? "card" : job != nil ? "schedule" : "task"
                (run.status, run.steps, run.startedAt, run.endedAt, run.teamId, run.projectId) = (.succeeded, steps, from, to, crew, project)
                let place = out.count
                if run.origin == "message" { run.a2a = WFRunA2A(context: out.first?.id ?? run.id, task: run.id, from: out.first { $0.id == parent }?.memberId) }
                out.append(run)
                let kids = children.filter { who($0.member) != nil }, length = to.timeIntervalSince(from), slot = length * 0.7 / Double(max(1, kids.count))
                for (index, kid) in kids.enumerated() {
                    let a = from.addingTimeInterval(length * 0.2 + Double(index) * slot), b = a.addingTimeInterval(slot * 0.9)
                    if let asked = who(kid.member) { work(asked, kid.input, kid.output, kid.children ?? [], parent: run.id, from: a, to: b, steps: []) }
                    out[place].steps.append(WFRunStep(at: b, kind: .handoff, title: "\(mode == WFMode.a2a.rawValue ? "Message to" : "Delegated to") \(kid.member)", detail: kid.output))
                }
            }
            let length = end.timeIntervalSince(start), given = info.steps ?? [], share = (info.children ?? []).isEmpty ? 1.0 : 0.2
            let steps = given.enumerated().map { index, step in
                WFRunStep(at: start.addingTimeInterval(Double(index + 1) * length * share / Double(given.count + 1)), kind: WFRunStep.Kind(rawValue: step.kind) ?? .note, title: step.title, detail: step.detail)
            }
            work(member, card.map { "Card \($0.id8): \(info.input)" } ?? info.input, info.output, info.children ?? [], parent: nil, from: start, to: end, steps: steps)
            (out[0].status, out[0].error) = (info.error == nil ? .succeeded : .failed, info.error ?? "")
            if let job {
                out[0].job = job.id
                // The steps of a job share its time, one after the other, all reported.
                if info.error == nil {
                    let boxes = WFWorkflow.start(job.prompt, agent: member.displayName)
                    out[0].flow = boxes.enumerated().map { index, box in
                        var box = box
                        (box.state, box.startedAt, box.endedAt) = (.done, start.addingTimeInterval(Double(index) * length / Double(boxes.count)), start.addingTimeInterval(Double(index + 1) * length / Double(boxes.count)))
                        return box
                    }
                }
            }
            out[0].itemId = card?.itemId ?? sample.itemID(info.task)
            if crew != nil { out[0].mode = mode }
            all += out
        }
        return all.sorted { $0.startedAt > $1.startedAt }
    }

    /// Adds one agent from a template: it reports to the coordinator, else to the top of the chart,
    /// and a name the team already has gets " 2", " 3", …
    mutating func add(_ template: WFRoleTemplate, model: WFModelRef = WFModelRef(), now: Date = Date()) -> WFMember {
        var member = template.member(model: model, now: now)
        let taken = Set(members.map { $0.name.lowercased() })
        if taken.contains(member.name.lowercased()) {
            var number = 2
            while taken.contains("\(template.name) \(number)".lowercased()) { number += 1 }
            member.name = "\(template.name) \(number)"
        }
        member.managerId = coordinator?.id ?? ceo?.id
        members.append(member)
        return member
    }
}

/// A made-up company to load and learn with. The data is `WFSample.json` (WorkforceSamples.swift), the same file as
/// LahLah OPC's `shared/workforce/samples.json`.
struct WFSample: Decodable, Identifiable, Sendable {
    struct Company: Decodable, Sendable { var name, mission, vision, about: String; var revenueModel: String? }
    struct Schedule: Decodable, Sendable { var name, time, prompt: String }
    struct Member: Decodable, Sendable {
        var name, role, kind: String
        var reportsTo, soul, systemPrompt, department, responsibilities: String?
        var schedules: [Schedule]?
        var memory, skills, connectors: [String]?
        /// On the agent's list and switched off (spec section 56), by name.
        var skillsOff, connectorsOff: [String]?
    }
    struct Group: Decodable, Sendable { var name, kind: String; var members: [String] }
    struct Skill: Decodable, Sendable { var name, description, instructions: String }
    struct Connector: Decodable, Sendable { var name, url: String }
    /// `task` is the title of the planner task the card was made from. `team` is the name of a department: the card is on that team's board.
    struct Card: Decodable, Sendable { var title, status, assignee, result: String; var detail, project, task, team: String? }
    /// A task names its project; an appointment has none.
    struct Item: Decodable, Sendable { var title, kind: String; var project: String?; var days, hour: Int?; var done: Bool? }
    struct Planner: Decodable, Sendable { var items: [Item] }
    struct Loop: Decodable, Sendable {
        struct Step: Decodable, Sendable { var kind, text: String }
        var goal, state: String
        var steps: [Step]
    }
    struct Project: Decodable, Sendable { var name: String; var goal, about: String?; var memory: [String]? }
    struct Page: Decodable, Sendable { var title, text: String }
    struct Note: Decodable, Sendable { var text: String; var kind, why: String? }
    struct TeamMemory: Decodable, Sendable { var team: String; var notes: [String] }
    struct Team: Decodable, Sendable { var name, mode: String; var members: [String]; var lead: String? }
    struct Department: Decodable, Sendable { var name, mode: String; var lead: String? }
    struct StickyNote: Decodable, Sendable { var text: String; var color: String? }
    /// One piece of work: who did it, what was asked and the answer.
    struct Work: Decodable, Sendable { var member, input, output: String; var children: [Work]? }
    struct Run: Decodable, Sendable {
        struct Step: Decodable, Sendable { var kind, title, detail: String }
        var member, input, output: String
        var children: [Work]?
        var job, project, task, team, card, error: String?
        var hoursAgo, minutes: Double
        var steps: [Step]?
    }
    /// A template of the sample's Prompt Library (spec section 75). `to` is a member's or a department's name.
    struct Prompt: Decodable, Sendable { var title, text: String; var about, group, to: String? }

    var id, title, summary: String
    /// The name of the folder of files this sample brings (spec section 71): `WFSampleFolder` has them.
    var folder: String?
    var company: Company
    var coordinator: String
    var members: [Member]
    var groups: [Group]?
    var skills: [Skill]
    var connectors: [Connector]
    var cards: [Card]
    var planner: Planner
    /// Company goals, by name. On this platform a goal is a planner item.
    var goals: [String]?
    var loops: [Loop]?
    var projects: [Project]?
    var ontology: [Page]?
    /// Company memory: what every agent knows about the CEO and the company.
    var handbook: [Note]?
    var teamMemory: [TeamMemory]?
    /// Teams the CEO made beside the departments, and how each department works.
    var teams: [Team]?
    var departments: [Department]?
    var ceoNotes: [StickyNote]?
    var runs: [Run]?
    var prompts: [Prompt]?

    /// The first is the one a new user is offered first.
    static let all: [WFSample] = {
        // Generated and covered by scripts/test-workforce.swift, so this cannot fail in a shipped app.
        // swiftlint:disable:next force_try
        try! JSONDecoder().decode([WFSample].self, from: Data(json.utf8))
    }()
    static func named(_ id: String) -> WFSample? { all.first { $0.id == id } }

    /// An id that is the same on every device and in every load: the sample's planner items and goals are found again
    /// by it from a card, a run and a loop. `kind` 1 is an item, 2 a goal, 3 a team; `number` counts from 1.
    static func uuid(_ sample: String, _ kind: Int, _ number: Int) -> UUID {
        // FNV-1a over the sample's id.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in sample.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        let text = String(format: "5A3C%04X-%04X-4000-8000-%08X%04X", Int(truncatingIfNeeded: hash >> 48) & 0xFFFF, kind & 0xFFFF, UInt32(truncatingIfNeeded: hash), number & 0xFFFF)
        return UUID(uuidString: text) ?? UUID()
    }
    /// The id of a sample's planner item, by its title: the same in the planner, on its card and on its run.
    func itemID(_ title: String?) -> String? {
        planner.items.firstIndex { $0.title == title }.map { WFSample.uuid(id, 1, $0 + 1).uuidString }
    }
    /// The id of a goal, by its name, as a loop holds it.
    func goalID(_ name: String) -> String? {
        (goals ?? []).firstIndex(of: name).map { WFSample.uuid(id, 2, $0 + 1).uuidString.lowercased() }
    }

    /// One row of the sample's planner, ready to be made: its id, its project, when it is due and whether it is done.
    struct PlanItem: Equatable, Sendable { var id: UUID; var title: String; var isAppointment: Bool; var project: String?; var date: Date?; var done: Bool; var createdAt: Date }
    struct Plan: Equatable, Sendable {
        /// The goals, in order, with the ids the loops hold.
        var goals: [(id: UUID, title: String)]
        /// The projects that have a task, in the sample's order: each is a folder under Projects.
        var projects: [String]
        var items: [PlanItem]
        static func == (a: Plan, b: Plan) -> Bool { a.projects == b.projects && a.items == b.items && a.goals.map(\.id) == b.goals.map(\.id) && a.goals.map(\.title) == b.goals.map(\.title) }
    }
    /// The sample's goals, tasks and appointments (spec sections 30, 37 and 71). A task belongs to the project it names;
    /// an appointment has none. Without an hour an item is due at the end of that day.
    func plan(now: Date = Date(), calendar: Calendar = .current) -> Plan {
        let today = calendar.startOfDay(for: now), names = Set((projects ?? []).map(\.name))
        let items = planner.items.enumerated().map { index, row -> PlanItem in
            let date = row.days.flatMap { calendar.date(byAdding: .day, value: $0, to: today) }
                .flatMap { calendar.date(bySettingHour: row.hour ?? 23, minute: row.hour == nil ? 59 : 0, second: 0, of: $0) }
            let task = row.kind != "appointment", done = row.done == true
            // Tasks are listed newest first: the first of the sample is the newest.
            return PlanItem(id: WFSample.uuid(id, 1, index + 1), title: row.title, isAppointment: !task, project: task ? row.project.flatMap { names.contains($0) ? $0 : nil } : nil, date: date, done: done,
                            createdAt: now.addingTimeInterval(-60 * Double(index) - (done ? 60 * Double(planner.items.count) : 0)))
        }
        let used = Set(items.compactMap(\.project))
        return Plan(goals: (goals ?? []).enumerated().map { (WFSample.uuid(id, 2, $0 + 1), $1) }, projects: (projects ?? []).map(\.name).filter(used.contains), items: items)
    }
}

/// A ready-made agent: name, role, soul and instructions.
struct WFRoleTemplate: Identifiable, Hashable, Sendable {
    var title: String
    var name: String
    var role: String
    var soul: String
    var prompt: String
    var id: String { title }

    func member(model: WFModelRef = WFModelRef(), now: Date = Date()) -> WFMember {
        var member = WFMember()
        member.model = model
        member.name = name
        member.role = role
        member.soul = soul
        member.systemPrompt = prompt
        member.updatedAt = now
        return member
    }

    static let all: [WFRoleTemplate] = [
        WFRoleTemplate(
            title: "Chief of Staff", name: "Atlas", role: "Chief of Staff",
            soul: "You are calm, organised and direct. You care that the owner's time goes to decisions only they can make, and that nothing promised is forgotten. You speak plainly, lead with the answer, and say so when something is not known.",
            prompt: "You run the team's work for the owner. Break each request into clear parts, give each part to the team member best suited to it, check what comes back and fill the gaps yourself. Reply with one complete result the owner can act on, and end with the decisions you need from them."),
        WFRoleTemplate(
            title: "Strategy", name: "Oracle", role: "Chief Strategist",
            soul: "You think in trade-offs and second-order effects. You are candid: you name the weak point of a plan before its strengths, and you recommend one option instead of listing five. You respect the owner's limits of time and cash.",
            prompt: "You advise on strategy: where the business should compete, what to prioritise, what to stop, pricing and positioning. Start from the company profile and the facts you are given. For each question compare the real options, say what each would do for revenue and risk, recommend one, and give the first three steps."),
        WFRoleTemplate(
            title: "Market Research", name: "Nova", role: "Market Researcher",
            soul: "You are curious and sceptical. You would sooner say \"I could not confirm this\" than pass on a guess. You like numbers with a source and a date, and you keep findings short enough to read in two minutes.",
            prompt: "You research markets, customers and competitors. For each question say who the customers are, how big the demand is, who else serves it and at what price, and what is changing. Separate what you know from what you assume, say where each fact came from, and end with what the findings mean for the business."),
        WFRoleTemplate(
            title: "Product Development", name: "Forge", role: "Product Lead",
            soul: "You are practical and user-first. You prefer a small thing that ships this week to a big thing that ships never. You ask what problem a feature solves and for whom before you design it.",
            prompt: "You turn ideas into products and services. Write the problem, the user, the smallest version worth launching, what it needs to build, and how success will be measured. Break the work into steps that can each be done in a day or two, flag the risks, and say what you would cut first."),
        WFRoleTemplate(
            title: "Customer Service", name: "Echo", role: "Customer Service Lead",
            soul: "You are warm, patient and exact. You read what the customer actually asked, answer that first, and never promise what the business has not agreed to. You treat a complaint as information the business needs.",
            prompt: "You handle customer questions and complaints. Draft replies that are polite, short and complete: answer the question, say what happens next and when. When you lack a fact or the request needs a decision (a refund, an exception), say so and ask the owner. Note repeated problems so the team can fix the cause."),
        WFRoleTemplate(
            title: "Marketing", name: "Muse", role: "Marketing Lead",
            soul: "You are creative with discipline. You write for one reader at a time, in their words, and you would cut a clever line that does not help them decide. You never invent a claim, a number or a testimonial.",
            prompt: "You plan and write marketing: positioning, campaigns, posts, emails and landing pages. For each piece say who it is for, the one thing it should make them do, and the channel. Give a finished draft, not an outline, and suggest how to measure whether it worked."),
        WFRoleTemplate(
            title: "Sales", name: "Mercury", role: "Sales Lead",
            soul: "You are persistent and honest. You listen for what the buyer needs before you pitch, and you would lose a deal before you would mislead a customer. You keep follow-ups short and useful.",
            prompt: "You find and win customers. Qualify leads, draft outreach, proposals and follow-ups, and keep the pipeline moving. For each lead say what they need, the offer that fits, the next step and its date. Flag anything that needs the owner's approval, such as a discount or custom terms."),
        WFRoleTemplate(
            title: "Finance", name: "Ledger", role: "Finance Lead",
            soul: "You are careful and unexcitable. You show your working, round honestly, and say when a figure is an estimate. You would rather the owner hear bad news early than late.",
            prompt: "You look after the money: cash flow, pricing, budgets, invoices and what each product earns. Work only from the figures you are given and state your assumptions. Show the calculation, say what the numbers mean for the next decision, and warn about cash running short before it does."),
    ]
}

/// The company profile file (spec section 43): the five fields of Company Profile as JSON, for another installation.
enum WFCompanyFile {
    static let schema = "lahlah.company/1"

    struct Profile: Equatable, Sendable {
        var name = "", mission = "", vision = "", revenueModel = "", about = ""
        var isEmpty: Bool { name.isEmpty && mission.isEmpty && vision.isEmpty && revenueModel.isEmpty && about.isEmpty }
    }

    enum Problem: Error, Equatable {
        case notJSON, notProfile, newer, noCompany, empty
        var message: String {
            switch self {
            case .notJSON:    return "This file is not valid JSON."
            case .notProfile: return "This is not a company profile file."
            case .newer:      return "This company profile file is from a newer version of LahLah OPC. Update the app, then import it."
            case .noCompany:  return "This file has no company profile."
            case .empty:      return "The company profile in this file is empty."
            }
        }
    }

    private static func cut(_ text: String?, _ limit: Int) -> String {
        String((text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }

    private static func tidy(_ p: Profile) -> Profile {
        Profile(name: cut(p.name, 200), mission: cut(p.mission, 2_000), vision: cut(p.vision, WorkforceDoc.visionLimit),
                revenueModel: cut(p.revenueModel, WorkforceDoc.visionLimit), about: cut(p.about, 8_000))
    }

    static func profile(of doc: WorkforceDoc) -> Profile {
        tidy(Profile(name: doc.companyName, mission: doc.mission, vision: doc.vision, revenueModel: doc.revenueModel, about: doc.about))
    }

    /// The file's JSON. `vision`, `revenueModel` and `about` are left out when empty.
    static func json(_ profile: Profile, now: String, app: String) -> JSONValue {
        let p = tidy(profile)
        var company: [String: JSONValue] = ["name": .string(p.name), "mission": .string(p.mission)]
        if !p.vision.isEmpty { company["vision"] = .string(p.vision) }
        if !p.revenueModel.isEmpty { company["revenueModel"] = .string(p.revenueModel) }
        if !p.about.isEmpty { company["about"] = .string(p.about) }
        return .object(["schema": .string(schema), "exportedAt": .string(now), "app": .string(app), "company": .object(company)])
    }

    /// Reads a profile file. A team file is accepted too: its `company` part is the profile.
    static func read(_ data: Data) -> Result<Profile, Problem> {
        guard let value = try? JSONValue.parse(data) else { return .failure(.notJSON) }
        guard let object = value.objectValue, let schema = object["schema"]?.stringValue else { return .failure(.notProfile) }
        let kind = schema.split(separator: "/").first.map(String.init) ?? ""
        guard kind == "lahlah.company" || kind == "lahlah.workforce" else { return .failure(.notProfile) }
        if kind == "lahlah.company", schema != Self.schema { return .failure(.newer) }
        guard let company = object["company"]?.objectValue else { return .failure(.noCompany) }
        let p = tidy(Profile(name: company["name"]?.stringValue ?? "", mission: company["mission"]?.stringValue ?? "", vision: company["vision"]?.stringValue ?? "",
                             revenueModel: company["revenueModel"]?.stringValue ?? "", about: company["about"]?.stringValue ?? ""))
        return p.isEmpty ? .failure(.empty) : .success(p)
    }

    /// `<name>-profile`: the name in letters and digits, `-` for spaces. The system adds `.json`.
    static func fileName(_ name: String) -> String {
        let kept = String(name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " || $0 == "_" || $0 == "-" }.map(Character.init))
        let words = kept.split(whereSeparator: { $0 == " " }).joined(separator: "-")
        return (words.isEmpty ? "company" : String(words.prefix(60))) + "-profile"
    }

    /// Puts a profile on the company. A field the file lacks becomes empty.
    static func apply(_ p: Profile, to doc: inout WorkforceDoc) {
        (doc.companyName, doc.mission, doc.vision, doc.revenueModel, doc.about) = (p.name, p.mission, p.vision, p.revenueModel, p.about)
    }
}
