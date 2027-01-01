import Foundation

// Rules for the memory, and an agent's allow list of tools and skills (spec section 56).

/// How long the company remembers, and the CEO's own words about it: for the whole company, or for one agent's own memory.
struct WFMemoryRules: Hashable, Sendable {
    /// How long an entry is kept when nobody chose, and the longest time there is.
    static let standard = 6, most = 120
    static let textLimit = 1_000
    /// Kept notes in one memory. With the 40 instructions there is always room for new notes.
    static let keptLimit = 40
    /// Within this many days of its end an entry says when it goes.
    static let soonDays = 30
    /// What the screens offer; 0 is never. Another number in the file is offered too.
    static let choices = [0, 1, 3, 6, 12, 24]

    static let keptFull = "There is room for \(keptLimit) kept entries, and it is full."
    /// What an agent is told when it tries to change a kept entry.
    static let keptByCEO = "The CEO keeps that entry. Say in your answer what should change."
    /// What the CEO is told about deleting one that is still kept.
    static let stillKept = "This entry is kept. Switch Keep off first."

    /// Nil when nobody chose. 0 is never.
    var months: Int?
    var text = ""
    /// The daily tidy of the memories (spec section 67). Only `false` is written; only the company's counts.
    var tidy = true
    var extra: [String: JSONValue] = [:]

    init(months: Int? = nil, text: String = "") { (self.months, self.text) = (months, WFMemoryRules.clean(text)) }

    init(json: JSONValue) {
        var reader = JSONReader(json)
        months = reader.take("months").doubleValue.flatMap { $0 == $0.rounded() && (0...Double(WFMemoryRules.most)).contains($0) ? Int($0) : nil }
        text = WFMemoryRules.clean(reader.string("text"))
        if case .bool(false) = reader.take("tidy") { tidy = false }
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        if let months { object["months"] = .number(Double(months)) }
        let text = WFMemoryRules.clean(text)
        if !text.isEmpty { object["text"] = .string(text) }
        if !tidy { object["tidy"] = .bool(false) }
        return .object(object)
    }

    /// Rules that say nothing are left out of the file.
    var isEmpty: Bool { months == nil && WFMemoryRules.clean(text).isEmpty && tidy && extra.isEmpty }

    static func clean(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(textLimit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "Never", "1 month", "6 months".
    static func words(_ months: Int) -> String { months == 0 ? "Never" : months == 1 ? "1 month" : "\(months) months" }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()

    /// When an entry goes, or nil when it does not go by age: calendar months later in UTC, on the month's last day
    /// when it has no such day.
    static func end(of note: WFMemoryNote, months: Int) -> Date? {
        guard months > 0, note.kind == .note, !note.keep, !note.isUndated else { return nil }
        return utc.date(byAdding: .month, value: months, to: note.at)
    }

    /// When an entry goes, only when that is within 30 days.
    static func goesSoon(_ note: WFMemoryNote, months: Int, now: Date = Date()) -> Date? {
        end(of: note, months: months).flatMap { $0.timeIntervalSince(now) <= Double(soonDays) * 86_400 ? $0 : nil }
    }
}

extension WorkforceDoc {
    /// The time that holds for the handbook, every project and every team. 0 is never.
    var memoryMonths: Int { memoryRules.months ?? WFMemoryRules.standard }

    /// The time that holds for a keeper's entries: an agent may have its own.
    func memoryMonths(of keeper: String) -> Int { member(keeper).map(memoryMonths(of:)) ?? memoryMonths }
    func memoryMonths(of member: WFMember) -> Int { (member.isAgent ? member.memoryRules.months : nil) ?? memoryMonths }

    /// Deletes every entry whose time has ended, and says how many.
    @discardableResult
    mutating func pruneMemory(now: Date = Date()) -> Int {
        var gone = 0
        func left(_ memory: [WFMemoryNote], _ months: Int) -> [WFMemoryNote] {
            let kept = memory.filter { WFMemoryRules.end(of: $0, months: months).map { $0 > now } ?? true }
            gone += memory.count - kept.count
            return kept
        }
        for index in members.indices where !members[index].memory.isEmpty {
            members[index].memory = left(members[index].memory, memoryMonths(of: members[index]))
        }
        for index in projects.indices where !projects[index].memory.isEmpty { projects[index].memory = left(projects[index].memory, memoryMonths) }
        for (id, memory) in teamMemory {
            let kept = left(memory, memoryMonths)
            teamMemory[id] = kept.isEmpty ? nil : kept
        }
        return gone
    }

    /// How many entries go in the next 30 days, over all levels.
    func memoryGoingSoon(now: Date = Date()) -> Int {
        var later = self
        return later.pruneMemory(now: now.addingTimeInterval(Double(WFMemoryRules.soonDays) * 86_400))
    }

    /// How many entries another time would delete at once. `memberId` nil is the company's; `months` nil takes the agent's own away.
    func memoryGone(withMonths months: Int?, for memberId: String? = nil, now: Date = Date()) -> Int {
        var changed = self
        changed.changeMemoryRules(for: memberId, at: now) { $0.months = months }
        return changed.pruneMemory(now: now)
    }

    /// Changes the company's rules (`memberId` nil) or an agent's own.
    mutating func changeMemoryRules(for memberId: String?, at date: Date = Date(), _ change: (inout WFMemoryRules) -> Void) {
        guard let memberId else { change(&memoryRules); return }
        guard let index = members.firstIndex(where: { $0.id == memberId && $0.isAgent }) else { return }
        change(&members[index].memoryRules)
        members[index].updatedAt = date
    }

    /// What an agent reads about the rules, at the end of "Using your memory".
    func memoryRulesText(for member: WFMember) -> String {
        let company = memoryMonths, own = memoryMonths(of: member)
        let again = "Save one again when it is still true.", never = "are not deleted because of their age."
        func after(_ months: Int) -> String { months == 0 ? never : "are deleted \(WFMemoryRules.words(months)) after they were saved, unless the CEO keeps them." }
        var first: String
        if own != company {
            first = "- Your own facts, preferences and commitments \(after(own)) Those of a project, a team and the company "
                + (company == 0 ? never : "are deleted after \(WFMemoryRules.words(company)).") + " \(again)"
        } else {
            first = own == 0 ? "- Nothing is deleted because of its age." : "- Facts, preferences and commitments \(after(own)) \(again)"
        }
        first += "\n- An entry marked kept stays as it is. Do not replace or forget it."
        var parts = [first]
        let all = WFMemoryRules.clean(memoryRules.text), mine = member.isAgent ? WFMemoryRules.clean(member.memoryRules.text) : ""
        if !all.isEmpty { parts.append("### The CEO's rules for the memory\n\(all)") }
        if !mine.isEmpty { parts.append("### The CEO's rules for your own memory\n\(all.isEmpty ? "" : "These win over the rules above.\n")\(mine)") }
        return parts.joined(separator: "\n\n")
    }
}

// MARK: The allow list

/// The three lists of what an agent may have. What is on stays in the member's own `connectorIds`, `builtinTools` and
/// `skillIds`, so everything that runs an agent reads only what it may use.
enum WFAllowList: Sendable {
    case connectors, builtin, skills

    /// On the list and switched on, on the list and switched off, or not on the list.
    enum Place: Sendable { case on, off, gone }

    fileprivate var on: WritableKeyPath<WFMember, [String]> {
        switch self {
        case .connectors: \.connectorIds
        case .builtin: \.builtinTools
        case .skills: \.skillIds
        }
    }

    fileprivate var off: WritableKeyPath<WFMember, [String]> {
        switch self {
        case .connectors: \.switchedOff.connectorIds
        case .builtin: \.switchedOff.builtinTools
        case .skills: \.switchedOff.skillIds
        }
    }
}

/// What is on an agent's allow list and switched off: the same three names. Left out of the file when empty.
struct WFSwitchedOff: Hashable, Sendable {
    var connectorIds: [String] = []
    var builtinTools: [String] = []
    var skillIds: [String] = []
    var extra: [String: JSONValue] = [:]

    init() {}

    init(json: JSONValue) {
        var reader = JSONReader(json)
        connectorIds = reader.strings("connectorIds")
        builtinTools = reader.strings("builtinTools")
        skillIds = reader.strings("skillIds")
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        if !connectorIds.isEmpty { object["connectorIds"] = .strings(connectorIds) }
        if !builtinTools.isEmpty { object["builtinTools"] = .strings(builtinTools) }
        if !skillIds.isEmpty { object["skillIds"] = .strings(skillIds) }
        return .object(object)
    }

    var isEmpty: Bool { connectorIds.isEmpty && builtinTools.isEmpty && skillIds.isEmpty && extra.isEmpty }

    /// Each entry once, and none that is on. Nothing for a person.
    func tidied(for member: WFMember) -> WFSwitchedOff {
        guard member.isAgent else { return WFSwitchedOff() }
        func left(_ ids: [String], _ on: [String]) -> [String] {
            var seen = Set(on)
            return ids.filter { !$0.isEmpty && seen.insert($0).inserted }
        }
        var tidy = self
        tidy.connectorIds = left(connectorIds, member.connectorIds)
        tidy.builtinTools = left(builtinTools.filter(WFMember.builtinToolNames.contains), member.builtinTools)
        tidy.skillIds = left(skillIds, member.skillIds)
        return tidy
    }
}

extension WFMember {
    /// Everything on one list, switched on or not.
    func allowed(_ list: WFAllowList) -> [String] { self[keyPath: list.on] + self[keyPath: list.off].filter { !self[keyPath: list.on].contains($0) } }

    func place(of id: String, in list: WFAllowList) -> WFAllowList.Place {
        self[keyPath: list.on].contains(id) ? .on : self[keyPath: list.off].contains(id) ? .off : .gone
    }

    /// Puts one entry on the list, switches it, or takes it off. An agent's own account for a connector goes only when the connector is taken off.
    mutating func put(_ id: String, in list: WFAllowList, _ place: WFAllowList.Place) {
        guard self.place(of: id, in: list) != place else { return }
        self[keyPath: list.on].removeAll { $0 == id }
        self[keyPath: list.off].removeAll { $0 == id }
        if place == .on { self[keyPath: list.on].append(id) }
        if place == .off { self[keyPath: list.off].append(id) }
        if place == .gone, list == .connectors { accounts[id] = nil }
    }
}

extension WorkforceDoc {
    /// Everything this agent worked out itself, also what the CEO switched off for it.
    func allLearnedSkills(of member: WFMember) -> [WFSkill] {
        member.allowed(.skills).compactMap { id in skills.first { $0.id == id && $0.isLearned } }
    }

    /// Takes a connector or a skill that is deleted off every agent's allow list.
    mutating func takeOffLists(_ id: String, in list: WFAllowList, now: Date = Date()) {
        for index in members.indices where members[index].place(of: id, in: list) != .gone {
            members[index].put(id, in: list, .gone)
            members[index].updatedAt = now
        }
    }
}
