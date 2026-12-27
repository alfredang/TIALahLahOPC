import Foundation

// What the Live team view shows, worked out from the run records, and what dropping something on the
// org chart does. No views here, so scripts/test-workforce.swift covers it. The same rules as the
// Windows app (shared/workforce/live.ts and src/workforce/OrgChart.tsx).

/// What a member is doing. There is no percentage: no one knows how far a model has got.
struct WFLiveStatus: Equatable {
    enum State: String { case idle, thinking, waiting, done, failed }
    var state = State.idle
    var runId: String?
    /// While waiting: the member it waits for.
    var waitingFor: String?
}

/// One line of the "Live activity" list.
struct WFActivity: Identifiable, Equatable {
    enum Kind { case start, step, done, failed }
    var id: String
    var at: Date
    var kind: Kind
    var memberId: String
    /// Who gave the work; nil for the task itself.
    var fromId: String?
    var text = ""
    var detail = ""
}

/// Where a member stands on the floor: the org chart as rows, each manager above the middle of its reports.
struct WFFloorSpot: Equatable {
    var memberId: String
    var layer: Int
    /// The middle of the member, in slots of equal width.
    var x: Double
    var managerId: String?
}

struct WFFloorPlan: Equatable {
    var spots: [WFFloorSpot] = []
    var slots = 0
    var layers = 0
}

enum WFLive {
    /// Started earlier first. Runs made at the same moment keep the order they were made in (`runs` is newest first).
    static func children(of id: String, in runs: [WFRun]) -> [WFRun] {
        runs.filter { $0.parentRunId == id }.reversed().enumerated()
            .sorted { ($0.element.startedAt, $0.offset) < ($1.element.startedAt, $1.offset) }.map(\.element)
    }

    /// A top-level run and everything under it, in the order the runs started.
    static func tree(_ top: WFRun, in runs: [WFRun]) -> [WFRun] {
        var seen = Set<String>()
        func walk(_ run: WFRun) -> [WFRun] {
            seen.insert(run.id).inserted ? [run] + children(of: run.id, in: runs).flatMap(walk) : []
        }
        return walk(top)
    }

    private static func status(_ run: WFRun, _ runs: [WFRun]) -> WFLiveStatus {
        guard run.status == .running else { return WFLiveStatus(state: run.status == .failed ? .failed : .done, runId: run.id) }
        if let child = runs.first(where: { $0.parentRunId == run.id && $0.status == .running }) {
            return WFLiveStatus(state: .waiting, runId: run.id, waitingFor: child.memberId)
        }
        return WFLiveStatus(state: .thinking, runId: run.id)
    }

    /// What a member is doing: its part in this task, else whatever else it is running, else nothing.
    static func status(of memberId: String, tree: [WFRun], runs: [WFRun]) -> WFLiveStatus {
        let mine = tree.filter { $0.memberId == memberId }.map { status($0, runs) }
        if let busy = mine.last(where: { $0.state == .thinking }) ?? mine.last(where: { $0.state == .waiting }) ?? mine.last { return busy }
        if let other = runs.first(where: { $0.memberId == memberId && $0.status == .running }) { return status(other, runs) }
        return WFLiveStatus()
    }

    /// Everything that happened in a task, in order. A hand-off is told by the run it started, not twice.
    static func activity(_ top: WFRun, in runs: [WFRun]) -> [WFActivity] {
        var out: [WFActivity] = []
        func walk(_ run: WFRun, from: String?) {
            out.append(WFActivity(id: "\(run.id):start", at: run.startedAt, kind: .start, memberId: run.memberId, fromId: from, detail: run.input))
            var waiting = children(of: run.id, in: runs)
            for (index, step) in run.steps.enumerated() {
                if step.kind == .handoff, let next = waiting.first, step.title == "Asked \(next.memberName)" {
                    waiting.removeFirst()
                    walk(next, from: run.memberId)
                    continue
                }
                out.append(WFActivity(id: "\(run.id):\(index)", at: step.at, kind: .step, memberId: run.memberId, text: step.title, detail: step.detail))
            }
            for child in waiting { walk(child, from: run.memberId) }
            if run.status != .running {
                out.append(WFActivity(id: "\(run.id):end", at: run.endedAt ?? run.startedAt, kind: run.status == .failed ? .failed : .done,
                                      memberId: run.memberId, detail: run.error))
            }
        }
        walk(top, from: nil)
        return out
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return s < 60 ? "\(s) s" : "\(s / 60) min \(s % 60) s"
    }

    /// Who stands on the floor. A small team is shown whole; a large one (a roster of staff) shows its
    /// agents, whoever is part of this task, and the people an agent reports to.
    static func onFloor(_ doc: WorkforceDoc, involved: Set<String>, wholeTeamUpTo limit: Int = 14) -> Set<String> {
        let enabled = doc.members.filter(\.enabled)
        guard enabled.count > limit else { return Set(enabled.map(\.id)).union(involved) }
        let agents = enabled.filter(\.isAgent)
        return Set(agents.map(\.id)).union(involved).union(agents.compactMap { doc.member($0.managerId)?.id })
    }

    /// A member that is not shown is skipped, and its reports hang from the next one up.
    static func floorPlan(_ members: [WFMember], shown: Set<String>) -> WFFloorPlan {
        let byId = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let visible = members.filter { shown.contains($0.id) }
        func manager(_ member: WFMember) -> String? {
            var seen: Set<String> = [member.id]
            var up = member.managerId
            while let id = up, seen.insert(id).inserted, let next = byId[id] {
                if shown.contains(id) { return id }
                up = next.managerId
            }
            return nil
        }
        let above = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, manager($0)) })
        var plan = WFFloorPlan()
        func place(_ member: WFMember, _ layer: Int) -> Double {
            plan.layers = max(plan.layers, layer + 1)
            let xs = visible.filter { above[$0.id] == .some(member.id) }.map { place($0, layer + 1) }
            var x = 0.0
            if let first = xs.first, let last = xs.last { x = (first + last) / 2 } else {
                x = Double(plan.slots) + 0.5
                plan.slots += 1
            }
            plan.spots.append(WFFloorSpot(memberId: member.id, layer: layer, x: x, managerId: above[member.id] ?? nil))
            return x
        }
        for root in visible where (above[root.id] ?? nil) == nil { _ = place(root, 0) }
        return plan
    }
}

/// What is being dragged on the org chart.
enum WFChartDrag: Equatable {
    /// A member's box: it will report to where it is dropped.
    case member(String)
    /// The + under a box: whoever it is dropped on will report to this member.
    case line(String)
    case newMember(WFMemberKind)
    case template(String)
    case connector(String)
}

enum WFChartDrop: Equatable {
    /// Saved, or nothing to change.
    case done
    /// A new member to fill in; not saved yet.
    case edit(WFMember)
    case problem(String)
}

extension WorkforceStore {
    /// A card dropped on another column takes its status, as the card editor's Status picker does.
    @discardableResult
    func moveCard(_ id: String, to status: WFCardStatus) -> Bool {
        guard var card = doc.cards.first(where: { $0.id == id }), card.status != status else { return false }
        card.status = status
        if status != .running { card.runningOn = "" }
        save(card)
        return true
    }

    func newMember(_ kind: WFMemberKind, under managerId: String?) -> WFMember {
        var member = WFMember()
        member.kind = kind
        member.managerId = managerId
        if kind == .agent { member.model = settings.newAgentModel } else { member.builtinTools = [] }
        return member
    }

    func setManager(_ id: String, _ managerId: String?) -> WFChartDrop {
        guard var member = doc.member(id), id != managerId, member.managerId != managerId else { return .done }
        // The roster mirror would put them back within 15 minutes.
        if member.hrSlug != nil, settings.mirrorsRoster {
            return .problem("\(member.displayName) comes from the staff list, which sets who they report to. Change it there, or switch off “Keep the team in step with this Mac's agents and staff” in Models & Connectors.")
        }
        member.managerId = managerId
        do { try save(member) } catch { return .problem((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }
        return .done
    }

    /// Drops something on a member's box, or on the strip at the top (`targetId` nil).
    func drop(_ what: WFChartDrag, on targetId: String?) -> WFChartDrop {
        switch what {
        case .member(let id):
            return setManager(id, targetId)
        case .line(let manager):
            guard let targetId else { return .problem("Drop the line on the box of the person or agent who should report here.") }
            return setManager(targetId, manager)
        case .newMember(let kind):
            return .edit(newMember(kind, under: targetId))
        case .template(let id):
            guard let template = WFRoleTemplate.all.first(where: { $0.id == id }) else { return .done }
            return setManager(add(template).id, targetId)
        case .connector(let id):
            guard var agent = doc.member(targetId), agent.isAgent else {
                return .problem("A connector gives tools to an AI agent. Drop it on an agent's box.")
            }
            guard !agent.connectorIds.contains(id) else { return .done }
            agent.connectorIds.append(id)
            try? save(agent)
            return .done
        }
    }
}
