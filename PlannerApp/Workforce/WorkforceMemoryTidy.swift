import Foundation

// The daily tidy of the memories (spec section 67): once a day an agent reads each memory and takes out what is out of
// date, repeated or too small to matter. Everything here is pure; `WorkforceEngine.tidyMemories` runs it.

enum WFMemoryTidy {
    static let origin = "tidy"
    /// A memory is read only when this many of its entries may go.
    static let least = 8
    /// The tidy's day starts at this hour, local time.
    static let startHour = 4
    static let whyLimit = 200
    /// What went is kept this long on the device, and no more tidies than this.
    static let logDays = 30, logLimit = 200
    static let full = "This memory is full."

    /// One memory to read: whose it is, what the message calls it, what the log calls it, and the agent that reads it.
    struct Target: Hashable, Sendable {
        var keeper: String
        var what: String
        var name: String
        var reader: String
    }

    /// An instruction and a kept entry never go, and are never changed.
    static func mayGo(_ note: WFMemoryNote) -> Bool { note.kind == .note && !note.keep }

    /// Due when there was no tidy yet, or the last one started before the last 04:00.
    static func isDue(last: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard let last else { return true }
        var start = calendar.date(bySettingHour: startHour, minute: 0, second: 0, of: now) ?? now
        if start > now { start = calendar.date(byAdding: .day, value: -1, to: start) ?? start }
        return last < start
    }

    /// Read when 8 entries or more may go and one of its entries was saved after the tidy before.
    static func isRead(_ memory: [WFMemoryNote], since last: Date?) -> Bool {
        guard memory.filter(mayGo).count >= least else { return false }
        guard let last else { return true }
        return memory.contains { $0.at > last }
    }

    /// The memories to read, in order: the company's, each open project's, each team's, each active agent's own.
    /// The coordinator reads the shared ones; without one they are left.
    static func targets(_ doc: WorkforceDoc, since last: Date?) -> [Target] {
        var found: [Target] = []
        if let lead = doc.coordinator, !lead.isOutside {
            let reader = lead.id
            if let ceo = doc.ceo { found.append(Target(keeper: ceo.id, what: "the company's memory, shared by every agent", name: "Company", reader: reader)) }
            for project in doc.projects where !project.archived {
                found.append(Target(keeper: WFMemoryLevel.project(project.id), what: "the memory of the project \(project.name)", name: "Project \(project.name)", reader: reader))
            }
            for team in doc.allTeams where !team.isEveryone && doc.teamMemory[team.id] != nil {
                found.append(Target(keeper: WFMemoryLevel.team(team.id), what: "the memory of the team \(team.name)", name: "Team \(team.name)", reader: reader))
            }
        }
        for agent in doc.members where agent.isAgent && agent.enabled && !agent.isOutside && !agent.memoryOff {
            found.append(Target(keeper: agent.id, what: "your own memory", name: agent.displayName, reader: agent.id))
        }
        return found.filter { isRead(doc.memory(of: $0.keeper), since: last) }
    }

    /// The entries the message numbers: the ones that may go, oldest first, and in the file's order when the dates are the same.
    static func numbered(_ memory: [WFMemoryNote]) -> [WFMemoryNote] {
        memory.filter(mayGo).enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
    }

    /// An entry as `memory_read` writes it, without the dash.
    static func line(_ note: WFMemoryNote) -> String {
        "\(WFTime.string(note.at).prefix(10)), \(note.part.rawValue)\(note.keep ? ", kept" : ""): \(note.line)"
    }

    /// What the agent is sent. The entries that may go are numbered from 1, oldest first.
    static func message(what: String, memory: [WFMemoryNote], today: Date) -> String {
        let stays = memory.filter { !mayGo($0) }.map { "- \(line($0))" }
        let goes = numbered(memory).enumerated().map { "\($0.offset + 1). \(line($0.element))" }
        return """
            This is the daily tidy of a memory, not a task. Do no work and use no tools.

            The memory: \(what)
            Today is \(WFTime.string(today).prefix(10)).

            ## Stays as it is
            \(stays.isEmpty ? "Nothing." : stays.joined(separator: "\n"))

            ## May go
            \(goes.joined(separator: "\n"))

            ## What to do
            A memory holds only what will matter in a later task. Decide for each numbered entry:
            - Remove it when it is out of date, was about one task only, says what another entry already says, or is too small to matter.
            - Merge entries that say the same thing, or parts of one thing, into one entry in plain words.
            - Leave everything else. When you are not sure, leave it.

            Answer with one JSON object and nothing else:
            {"remove": [{"n": 1, "why": "out of date"}], "merge": [{"n": [2, 5], "note": "The one entry that replaces them"}]}
            Both lists may be empty.
            """
    }

    /// What an answer asks for, by the numbers of the message.
    struct Plan: Equatable, Sendable {
        struct Removal: Equatable, Sendable { var n: Int; var why: String }
        struct Merge: Equatable, Sendable { var n: [Int]; var note: String }
        var removed: [Removal] = []
        var merged: [Merge] = []
        /// The entries that go: the removed ones and, of each merge, all but one.
        var gone: Int { removed.count + merged.reduce(0) { $0 + $1.n.count - 1 } }
        var isEmpty: Bool { removed.isEmpty && merged.isEmpty }
    }

    /// Reads the answer. Nil when it cannot be read or asks for more than half of the `count` numbered entries to go:
    /// then nothing changes.
    static func plan(_ answer: String, count: Int) -> Plan? {
        guard let open = answer.firstIndex(of: "{"), let close = answer.lastIndex(of: "}"), open < close,
              let json = try? JSONValue.parse(String(answer[open...close])), let object = json.objectValue else { return nil }
        var used = Set<Int>(), plan = Plan()
        func number(_ value: JSONValue?) -> Int? {
            guard case .number(let double)? = value, double == double.rounded(), double >= 1, double <= Double(count) else { return nil }
            return Int(double)
        }
        for item in object["remove"]?.arrayValue ?? [] {
            guard let n = number(item.objectValue?["n"] ?? (item.objectValue == nil ? item : nil)), used.insert(n).inserted else { continue }
            plan.removed.append(.init(n: n, why: String(WFMemoryNote.clean(item.objectValue?["why"]?.stringValue ?? "").prefix(whyLimit))))
        }
        for item in object["merge"]?.arrayValue ?? [] {
            guard let fields = item.objectValue else { continue }
            let note = WFMemoryNote.clean(fields["note"]?.stringValue ?? "")
            var seen = Set<Int>()
            let numbers = (fields["n"]?.arrayValue ?? []).compactMap(number).filter { !used.contains($0) && seen.insert($0).inserted }
            guard !note.isEmpty, numbers.count >= 2 else { continue }
            used.formUnion(numbers)
            plan.merged.append(.init(n: numbers.sorted(), note: note))
        }
        return plan.gone > count / 2 ? nil : plan
    }

    /// An entry that went, as it was, with the reason or the note it was merged into.
    struct Gone: Equatable, Sendable {
        var note: WFMemoryNote
        var why = ""
        var into = ""
    }

    /// Does what the plan asks. `listed` is what the message numbered; an entry that changed or went since then is left.
    /// Returns what went, and how many merges were made.
    @discardableResult
    static func apply(_ plan: Plan, to memory: inout [WFMemoryNote], listed: [WFMemoryNote]) -> (gone: [Gone], merges: Int) {
        func find(_ n: Int) -> Int? {
            guard listed.indices.contains(n - 1) else { return nil }
            let wanted = listed[n - 1]
            return memory.firstIndex { mayGo($0) && $0.text == wanted.text && $0.at == wanted.at }
        }
        var gone: [Gone] = [], merges = 0
        for removal in plan.removed {
            guard let index = find(removal.n) else { continue }
            gone.append(Gone(note: memory.remove(at: index), why: removal.why))
        }
        for merge in plan.merged {
            // Only when every one of its entries is still there, each a different one.
            let places = merge.n.compactMap(find)
            guard places.count == merge.n.count, places.count >= 2, Set(places).count == places.count, let first = places.first else { continue }
            let parts = places.map { memory[$0] }
            gone.append(contentsOf: parts.map { Gone(note: $0, into: merge.note) })
            memory[first].text = merge.note
            memory[first].why = ""
            memory[first].at = parts.map(\.at).max() ?? memory[first].at
            for index in places.dropFirst().sorted(by: >) { memory.remove(at: index) }
            merges += 1
        }
        return (gone, merges)
    }

    /// Adds an entry that went again, as it was, at the place its date gives. Nil when it is back (or was there);
    /// else what is wrong.
    static func putBack(_ note: WFMemoryNote, into memory: inout [WFMemoryNote]) -> String? {
        let text = note.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if memory.contains(where: { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == text }) { return nil }
        guard memory.count < WFMember.memoryLimit else { return full }
        memory.insert(note, at: memory.firstIndex { $0.at > note.at } ?? memory.count)
        return nil
    }

    /// "3 removed, 1 merged", where merged counts the merges.
    static func summary(removed: Int, merged: Int) -> String {
        let parts = [removed > 0 ? "\(removed) removed" : nil, merged > 0 ? "\(merged) merged" : nil].compactMap { $0 }
        return parts.isEmpty ? "nothing to take out" : parts.joined(separator: ", ")
    }
}

/// One tidy of one memory, kept on the device so that what went can be put back.
struct WFTidyRecord: Codable, Identifiable, Equatable, Sendable {
    struct Entry: Codable, Identifiable, Equatable, Sendable {
        var id = UUID().uuidString
        /// The entry as it stood in the team file.
        var json: String
        var why = ""
        var into = ""

        var note: WFMemoryNote? { (try? JSONValue.parse(json)).map(WFMemoryNote.init(json:)) }
    }

    var id = UUID().uuidString
    /// When this memory was tidied, and when the tidy it was part of started.
    var at: Date
    var pass: Date
    var keeper: String
    var name: String
    var removed = 0
    var merged = 0
    var gone: [Entry] = []

    init(at: Date, pass: Date, target: WFMemoryTidy.Target, gone: [WFMemoryTidy.Gone], merges: Int) {
        (self.at, self.pass, keeper, name) = (at, pass, target.keeper, target.name)
        removed = gone.filter { $0.into.isEmpty }.count
        merged = merges
        self.gone = gone.map { Entry(json: $0.note.json.text(), why: $0.why, into: $0.into) }
    }

    /// The newest 200 tidies of the last 30 days, oldest first.
    static func kept(_ records: [WFTidyRecord], now: Date) -> [WFTidyRecord] {
        Array(records.filter { now.timeIntervalSince($0.at) < Double(WFMemoryTidy.logDays) * 86_400 }.suffix(WFMemoryTidy.logLimit))
    }

    /// "Last tidied 1 Jan 2027, 04:12: 3 removed, 1 merged."
    static func lastLine(_ records: [WFTidyRecord], tidiedAt: Date?) -> String {
        guard let tidiedAt else { return "Not tidied yet." }
        let pass = records.filter { abs($0.pass.timeIntervalSince(tidiedAt)) < 1 }
        let when = "\(tidiedAt.formatted(.dateTime.day().month(.abbreviated).year())), \(tidiedAt.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))"
        return "Last tidied \(when): \(WFMemoryTidy.summary(removed: pass.reduce(0) { $0 + $1.removed }, merged: pass.reduce(0) { $0 + $1.merged }))."
    }
}

extension WorkforceDoc {
    /// What an agent learnt by itself (spec section 66): the entries of its own memory that it saved, and the skills it wrote.
    func learntLine(of member: WFMember) -> String {
        let entries = member.memory.filter { !$0.by.isEmpty }.count, skills = skills.filter { $0.learnedBy == member.id }.count
        guard entries + skills > 0 else { return "Nothing learnt by itself yet." }
        return "Learnt by itself: \(entries) \(entries == 1 ? "entry" : "entries") and \(skills) \(skills == 1 ? "skill" : "skills")."
    }
}
