import Foundation

/// One record of the team file's `teams` (spec section 18): a team a person made, or the lead and the
/// structure they chose for a default team.
struct WFTeamRecord: Hashable, Sendable, Identifiable {
    var id = UUID().uuidString.lowercased()
    var name = ""
    var memberIds: [String] = []
    var leadId: String?
    var mode = WFMode.hub
    var extra: [String: JSONValue] = [:]

    init(id: String = UUID().uuidString.lowercased(), name: String, memberIds: [String] = [], leadId: String? = nil, mode: WFMode = .hub) {
        (self.id, self.name, self.memberIds, self.leadId, self.mode) = (id, name, memberIds, leadId, mode)
    }

    /// Nil for one without an id or a name: a bad team is skipped, not a reason to refuse a file.
    init?(json: JSONValue) {
        var reader = JSONReader(json)
        let id = reader.string("id"), name = WFGroup.clean(reader.string("name"))
        guard !id.isEmpty, !name.isEmpty else { return nil }
        self.id = id
        self.name = name
        memberIds = reader.array("memberIds").compactMap(\.stringValue)
        leadId = reader.optionalString("leadId")
        mode = WFMode(rawValue: reader.string("mode")) ?? .hub
        extra = reader.rest
    }

    var json: JSONValue {
        var object = extra
        object["id"] = .string(id)
        object["name"] = .string(name)
        object["memberIds"] = .array(memberIds.map(JSONValue.string))
        if let leadId { object["leadId"] = .string(leadId) }
        object["mode"] = .string(mode.rawValue)
        return .object(object)
    }

    /// The team follows the org chart; only its lead and structure are stored.
    var isDefault: Bool { id.hasPrefix(WFTeam.departmentPrefix) || id.hasPrefix(WFTeam.branchPrefix) }
}

/// A team as the app shows and uses it, worked out from the chart and the stored records.
struct WFTeam: Hashable, Sendable, Identifiable {
    enum Kind: Sendable { case everyone, department, branch, own }
    static let departmentPrefix = "dept:", branchPrefix = "branch:"
    /// The id of the whole company, which a run or a card leaves out.
    static let everyoneID = ""

    var id = WFTeam.everyoneID
    var name = "Everyone"
    var kind = Kind.everyone
    var memberIds: [String] = []
    /// The agent that gets the team's tasks. Nil when the team has no enabled agent.
    var leadId: String?
    var mode = WFMode.hub

    var isEveryone: Bool { kind == .everyone }
    /// What a run or a card stores.
    var storedID: String? { isEveryone ? nil : id }
}

extension WorkforceDoc {
    /// The department a member works in: its own, else that of the nearest manager below the CEO who has one.
    func department(of member: WFMember) -> String? {
        let top = ceo?.id
        var seen = Set<String>(), current: WFMember? = member
        while let next = current, seen.insert(next.id).inserted {
            if next.id == top, next.id != member.id { return nil }
            let own = WFGroup.clean(next.department)
            if !own.isEmpty { return own }
            current = self.member(next.managerId)
        }
        return nil
    }

    /// Managers above a member.
    private func depth(of member: WFMember) -> Int {
        var seen = Set<String>([member.id]), current = member.managerId, steps = 0
        while let next = current, seen.insert(next).inserted, let manager = self.member(next) {
            steps += 1
            current = manager.managerId
        }
        return steps
    }

    /// The highest in the chart; the first in member order when two are equally high.
    private func highest(_ candidates: [WFMember]) -> WFMember? {
        candidates.enumerated().min { (depth(of: $0.element), $0.offset) < (depth(of: $1.element), $1.offset) }?.element
    }

    /// Every team in the order shown: the whole company, the departments and branches of the chart, then a person's own.
    var allTeams: [WFTeam] {
        let top = ceo?.id
        var found: [WFTeam] = []
        for member in members where member.id != top {
            let id: String, name: String, kind: WFTeam.Kind
            if let department = department(of: member) {
                (id, name, kind) = (WFTeam.departmentPrefix + department.lowercased(), department, .department)
            } else {
                var head = member, seen = Set([member.id])
                while let manager = self.member(head.managerId), manager.id != top, seen.insert(manager.id).inserted { head = manager }
                (id, name, kind) = (WFTeam.branchPrefix + head.id, "\(head.displayName)'s team", .branch)
            }
            if let index = found.firstIndex(where: { $0.id == id }) { found[index].memberIds.append(member.id) }
            else { found.append(WFTeam(id: id, name: name, kind: kind, memberIds: [member.id])) }
        }
        found.removeAll { team in
            team.kind == .branch && (team.memberIds.count < 2 || !team.memberIds.contains { self.member($0)?.isAgent == true })
        }
        if let ceo, !WFGroup.clean(ceo.department).isEmpty,
           let index = found.firstIndex(where: { $0.id == WFTeam.departmentPrefix + WFGroup.clean(ceo.department).lowercased() }) {
            found[index].memberIds.insert(ceo.id, at: 0)
        }
        for index in found.indices {
            let record = teams.first { $0.id == found[index].id }
            found[index].mode = record?.mode ?? .hub
            found[index].leadId = lead(record?.leadId, among: found[index].memberIds)
        }
        let known = Set(members.map(\.id))
        let own = teams.filter { !$0.isDefault }.map { record in
            let ids = record.memberIds.filter(known.contains)
            return WFTeam(id: record.id, name: record.name, kind: .own, memberIds: ids, leadId: lead(record.leadId, among: ids), mode: record.mode)
        }
        return [everyone] + found + own
    }

    var everyone: WFTeam { WFTeam(memberIds: members.map(\.id), leadId: coordinator?.id, mode: mode) }

    private func lead(_ chosen: String?, among ids: [String]) -> String? {
        let agents = members.filter { ids.contains($0.id) && $0.isAgent && $0.enabled }
        return agents.first { $0.id == chosen }?.id ?? highest(WorkforceDoc.ableToLead(agents))?.id
    }

    /// The team with this id. None, or one that is gone, is the whole company.
    func team(_ id: String?) -> WFTeam {
        guard let id, !id.isEmpty else { return everyone }
        return allTeams.first { $0.id == id } ?? everyone
    }

    func members(of team: WFTeam) -> [WFMember] { members.filter { team.memberIds.contains($0.id) } }

    /// Who gets a task of a team without an agent.
    func firstPerson(of team: WFTeam) -> WFMember? { highest(members(of: team).filter { !$0.isAgent }) }

    /// Why a person's own team cannot be saved like this, or nil when it can.
    func teamProblem(_ record: WFTeamRecord) -> String? {
        let name = WFGroup.clean(record.name)
        if name.isEmpty { return "Give the team a name." }
        if record.memberIds.isEmpty { return "Choose at least one member." }
        let taken = allTeams.contains { $0.id != record.id && $0.name.lowercased() == name.lowercased() }
        return taken ? "There is already a team called \(name)." : nil
    }

    /// Changes the stored record of a team, making one for a default team that has none yet.
    mutating func changeTeam(_ id: String, _ change: (inout WFTeamRecord) -> Void) {
        if let index = teams.firstIndex(where: { $0.id == id }) { change(&teams[index]); return }
        guard let team = allTeams.first(where: { $0.id == id }), !team.isEveryone else { return }
        var record = WFTeamRecord(id: id, name: team.name, mode: team.mode)
        change(&record)
        teams.append(record)
    }

    /// The departments in use, for a picker.
    var departments: [String] {
        var seen = Set<String>()
        return members.map { WFGroup.clean($0.department) }.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}

extension WorkforceStore {
    /// Makes a team or changes one a person made. Returns why it could not, or nil when it did.
    @discardableResult
    func save(_ team: WFTeamRecord) -> String? {
        if let problem = doc.teamProblem(team) { return problem }
        var team = team
        team.name = WFGroup.clean(team.name)
        update(meta: true) { doc in
            if let index = doc.teams.firstIndex(where: { $0.id == team.id }) { doc.teams[index] = team } else { doc.teams.append(team) }
        }
        return nil
    }

    /// Its cards stay on the board, for the whole company.
    func deleteTeam(_ id: String) { update(meta: true) { doc in doc.teams.removeAll { $0.id == id && !$0.isDefault } } }

    func setMode(_ mode: WFMode, forTeam id: String) {
        if id == WFTeam.everyoneID { setMeta { $0.mode = mode } } else { update(meta: true) { $0.changeTeam(id) { $0.mode = mode } } }
    }

    func setLead(_ memberID: String?, forTeam id: String) {
        if id == WFTeam.everyoneID { setMeta { $0.coordinatorId = memberID } } else { update(meta: true) { $0.changeTeam(id) { $0.leadId = memberID } } }
    }

    func setDepartment(_ department: String, for memberID: String) {
        update { doc in
            guard let index = doc.members.firstIndex(where: { $0.id == memberID }), doc.members[index].department != WFGroup.clean(department) else { return }
            doc.members[index].department = WFGroup.clean(department)
            doc.members[index].updatedAt = Date()
        }
    }
}
