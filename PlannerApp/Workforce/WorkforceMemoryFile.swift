import Foundation

// An agent's memory as a file (spec section 48, "The memory as a file"): `memory.md` with its four parts. Pure.

enum WFMemoryFile {
    static let max = 200_000
    static let exportButton = "Export memory.md…", importButton = "Import memory.md…"
    static let tooLarge = "That file is over 200 KB."

    struct Entry: Equatable, Sendable {
        var part: WFMemoryNote.Part
        var text: String
        var why = ""
    }

    private static func oneLine(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// The memory as text: a heading for each part, an entry on a line, oldest first.
    static func text(name: String, notes: [WFMemoryNote]) -> String {
        let who = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = WFMemoryNote.Part.allCases.map { part in
            (["## \(part.title)"] + notes.filter { $0.part == part }.map { note in
                let why = oneLine(note.why)
                return "- \(oneLine(note.text))\(why.isEmpty ? "" : " (Why: \(why))")"
            }).joined(separator: "\n")
        }
        return (["# Memory of \(who.isEmpty ? "the agent" : who)"] + parts).joined(separator: "\n\n") + "\n"
    }

    /// The name the file is saved under.
    static func fileName(_ name: String) -> String { "\(name.replacingOccurrences(of: "/", with: "-"))-memory.md" }

    private static func groups(_ text: String, _ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let whole = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: whole.length)) else { return nil }
        return (0..<match.numberOfRanges).map { match.range(at: $0).location == NSNotFound ? "" : whole.substring(with: match.range(at: $0)) }
    }

    /// The entries of such a file. A line under another heading, or one that is no list entry, is left out.
    static func read(_ text: String) -> [Entry] {
        var found: [Entry] = [], part: WFMemoryNote.Part?
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let heading = groups(line, #"^#{1,6}\s+(.*?)\s*#*$"#) {
                part = WFMemoryNote.Part.allCases.first { $0.title.lowercased() == heading[1].lowercased() }
                continue
            }
            guard let part, let entry = groups(line, #"^[-*]\s+(.+)$"#) else { continue }
            let why = groups(entry[1], #"^(.*\S)\s+\(Why: (.*)\)$"#)
            found.append(Entry(part: part, text: (why?[1] ?? entry[1]).trimmingCharacters(in: .whitespaces), why: why?[2].trimmingCharacters(in: .whitespaces) ?? ""))
        }
        return found
    }

    /// Whether the text has one of the four headings at least.
    static func hasPart(_ text: String) -> Bool {
        text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").contains { raw in
            guard let heading = groups(raw.trimmingCharacters(in: .whitespaces), #"^#{1,6}\s+(.*?)\s*#*$"#) else { return false }
            return WFMemoryNote.Part.allCases.contains { $0.title.lowercased() == heading[1].lowercased() }
        }
    }

    struct Plan: Equatable, Sendable {
        var add: [Entry] = []
        /// How many the memory has already, and how many instructions do not fit.
        var there = 0, full = 0
    }

    /// What an import adds to a memory: the entries it has not, each once.
    static func plan(_ memory: [WFMemoryNote], _ entries: [Entry], instructionMax: Int = WFMember.instructionLimit) -> Plan {
        var has = Set(memory.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var room = instructionMax - memory.filter { $0.kind == .instruction }.count, plan = Plan()
        for entry in entries {
            let key = entry.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if key.isEmpty { continue }
            if has.contains(key) { plan.there += 1 } else if entry.part == .instruction, room <= 0 { plan.full += 1 } else {
                if entry.part == .instruction { room -= 1 }
                has.insert(key)
                plan.add.append(entry)
            }
        }
        return plan
    }

    /// "Added 5 entries. 2 were there already."
    static func said(_ plan: Plan) -> String {
        func count(_ n: Int) -> String { n == 1 ? "1 entry" : "\(n) entries" }
        var parts = [plan.add.isEmpty ? "Nothing new was added." : "Added \(count(plan.add.count))."]
        if plan.there > 0 { parts.append(plan.there == 1 ? "1 was there already." : "\(plan.there) were there already.") }
        if plan.full > 0 { parts.append("\(plan.full == 1 ? "1 instruction did" : "\(plan.full) instructions did") not fit: delete one first.") }
        return parts.joined(separator: " ")
    }
}

extension WFMember {
    /// Adds what a memory.md holds and this memory has not, each entry as the CEO's own, with now as its time.
    mutating func importMemory(_ text: String, at now: Date = Date()) -> String {
        let plan = WFMemoryFile.plan(memory, WFMemoryFile.read(text))
        for entry in plan.add { remember(entry.text, kind: entry.part.kind, why: entry.why, section: entry.part.section, at: now) }
        return WFMemoryFile.said(plan)
    }
}

// An agent's own AGENTS.md (spec section 68): the memory as a file on a desktop, kept the same as the team file in both
// directions. Pure; the Mac's `MacAgentsFiles` reads and writes the files.
enum WFAgentsFile {
    static let name = "AGENTS.md", folder = "agents"
    static let line = "Kept in AGENTS.md on this computer. Change the file and the memory follows."
    static let showButton = "Show AGENTS.md"
    /// Set on a desktop: shows the agent's file in Finder.
    @MainActor static var show: ((_ memberId: String) -> Void)?

    enum Step: Equatable, Sendable { case nothing, write, take }

    /// What to do with the text of the file, the text the memory gives now, and the text this device wrote or took in last.
    static func step(file: String?, memory: String, last: String?) -> Step {
        guard let file else { return .write }
        if file == memory { return .nothing }
        guard let last, file != last else { return .write }
        return .take
    }

    /// The memory a file changed by hand gives. Nil when the file is not taken in: too large, or none of the four headings.
    static func take(_ text: String, memory: [WFMemoryNote], now: Date, last: String? = nil) -> [WFMemoryNote]? {
        guard text.utf8.count <= WFMemoryFile.max else { return nil }
        guard WFMemoryFile.hasPart(text) else { return nil }
        func key(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        var wanted: [String: WFMemoryFile.Entry] = [:], fresh: [WFMemoryFile.Entry] = []
        let had = Set(memory.map { key($0.text) })
        var holder = WFMember()
        var instructions = 0, total = 0
        var order: [String] = []
        for entry in WFMemoryFile.read(text) {
            let k = key(entry.text)
            guard !k.isEmpty, wanted[k] == nil else { continue }
            guard total < WFMember.memoryLimit, entry.part != .instruction || instructions < WFMember.instructionLimit else { continue }
            total += 1
            if entry.part == .instruction { instructions += 1 }
            wanted[k] = entry
            order.append(k)
            if !had.contains(k) { fresh.append(entry) }
        }
        // An entry that neither the file nor the text written last has was saved while the file was being changed: it stays.
        let written = last.map { Set(WFMemoryFile.read($0).map { key($0.text) }) }
        var seen = Set<String>()
        for var note in memory {
            let k = key(note.text)
            guard let entry = wanted[k] else {
                if let written, !written.contains(k), seen.insert(k).inserted { holder.memory.append(note) }
                continue
            }
            guard seen.insert(k).inserted else { continue }
            note.kind = entry.part.kind
            note.section = entry.part.section
            note.why = entry.why
            holder.memory.append(note)
        }
        for entry in fresh {
            let text = WFMemoryNote.clean(entry.text)
            if !text.isEmpty { holder.memory.append(WFMemoryNote(at: now, text: text, kind: entry.part.kind, why: entry.why, by: "", section: entry.part.section)) }
        }
        return holder.memory
    }
}

extension WFMember {
    /// The text under "Delete all of <name>'s memory?" (spec section 68).
    var deleteAllMemoryText: String {
        let count = memory.count, kept = memory.filter(\.keep).count
        let entries = count == 1 ? "1 entry" : "\(count) entries"
        let keptPart = kept == 0 ? "" : count == 1 ? ", the kept one too" : ", the kept ones too"
        return "\(entries)\(keptPart). This cannot be undone."
    }
}
