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
