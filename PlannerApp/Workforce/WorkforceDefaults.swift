import Foundation

// The company's default tools and skills (spec section 69) and the agents' badge IDs (spec section 70). Pure.

extension WFSwitchedOff {
    /// The list of one kind: the defaults have the same three names as `switchedOff`.
    subscript(list: WFAllowList) -> [String] {
        get {
            switch list {
            case .connectors: connectorIds
            case .builtin: builtinTools
            case .skills: skillIds
            }
        }
        set {
            switch list {
            case .connectors: connectorIds = newValue
            case .builtin: builtinTools = newValue
            case .skills: skillIds = newValue
            }
        }
    }
}

extension WorkforceDoc {
    static let defaultLists: [WFAllowList] = [.connectors, .builtin, .skills]

    /// Whether something is one of the company's defaults.
    func isDefault(_ id: String, in list: WFAllowList) -> Bool { defaults?[list].contains(id) ?? false }

    /// Keeps the defaults to what the company has, each once, and puts each on the list of every agent that has it
    /// neither on its list nor switched off.
    mutating func applyDefaults(now: Date = Date()) {
        guard var lists = defaults else { return }
        let known: [WFAllowList: Set<String>] = [.connectors: Set(connectors.map(\.id)), .builtin: Set(WFMember.builtinToolNames), .skills: Set(skills.map(\.id))]
        for list in Self.defaultLists {
            var seen = Set<String>()
            lists[list] = lists[list].filter { known[list]?.contains($0) == true && seen.insert($0).inserted }
        }
        if lists != defaults { defaults = lists }
        for index in members.indices where members[index].isAgent {
            for list in Self.defaultLists {
                for id in lists[list] where members[index].place(of: id, in: list) == .gone {
                    members[index].put(id, in: list, .on)
                    members[index].updatedAt = now
                }
            }
        }
    }

    /// Puts something on the defaults or takes it off. Taking it off changes no agent.
    mutating func setDefault(_ id: String, in list: WFAllowList, _ on: Bool) {
        var lists = defaults ?? WFSwitchedOff()
        lists[list].removeAll { $0 == id }
        if on { lists[list].append(id) }
        defaults = lists
        applyDefaults()
    }
}

/// An agent that was deleted: it resigned, and its badge stays its own (spec section 70).
struct WFResigned: Hashable, Sendable {
    var badge = ""
    var name = ""
    var role = ""
    var at = Date()
    var extra: [String: JSONValue] = [:]

    init(badge: String, name: String, role: String, at: Date) { (self.badge, self.name, self.role, self.at) = (badge, name, role, at) }

    init(json: JSONValue) {
        var reader = JSONReader(json)
        badge = reader.string("badge")
        name = reader.string("name")
        role = reader.string("role")
        at = reader.date("at") ?? Date(timeIntervalSince1970: 0)
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        object["badge"] = .string(badge)
        object["name"] = .string(name)
        if !role.isEmpty { object["role"] = .string(role) }
        object["at"] = WFTime.json(at)
        return .object(object)
    }

    /// "A0003 · Mia, Marketing · resigned 1 Jan 2027"
    var line: String {
        "\(badge) · \(name)\(role.isEmpty ? "" : ", \(role)") · resigned \(at.formatted(.dateTime.day().month(.abbreviated).year()))"
    }
}

enum WFBadge {
    static let resignedLimit = 500

    /// `A0001`, `A0123`, `A10000`.
    static func text(_ number: Int) -> String { "A" + String(repeating: "0", count: max(0, 4 - String(number).count)) + String(number) }

    /// The number of a badge, or nil when it is not one: `A` and four digits or more, above 0.
    static func number(_ badge: String) -> Int? {
        guard badge.hasPrefix("A") else { return nil }
        let digits = badge.dropFirst()
        guard digits.count >= 4, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(digits), number > 0, text(number) == badge else { return nil }
        return number
    }
}

extension WorkforceDoc {
    /// Gives every agent its badge (spec section 70): a number is never given twice.
    mutating func giveBadges(now: Date = Date()) {
        var last = max(lastBadge, resigned.compactMap { WFBadge.number($0.badge) }.max() ?? 0)
        last = max(last, members.filter(\.isAgent).compactMap { WFBadge.number($0.badge) }.max() ?? 0)
        var taken = Set<String>()
        for index in members.indices where !members[index].badge.isEmpty {
            if !members[index].isAgent || WFBadge.number(members[index].badge) == nil || !taken.insert(members[index].badge).inserted {
                members[index].badge = ""
                members[index].updatedAt = now
            }
        }
        for index in members.indices where members[index].isAgent && members[index].badge.isEmpty {
            last += 1
            members[index].badge = WFBadge.text(last)
            members[index].updatedAt = now
        }
        if last != lastBadge { lastBadge = last }
    }

    /// Notes that an agent resigned, before it is taken out of the team.
    mutating func noteResigned(_ member: WFMember, at now: Date) {
        guard member.isAgent, !member.badge.isEmpty else { return }
        resigned.append(WFResigned(badge: member.badge, name: member.displayName, role: member.role, at: now))
        if resigned.count > WFBadge.resignedLimit { resigned.removeFirst(resigned.count - WFBadge.resignedLimit) }
    }
}
