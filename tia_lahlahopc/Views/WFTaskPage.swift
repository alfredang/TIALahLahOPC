import SwiftData
import SwiftUI

/// What the Tasks list and a task's page say about one task (spec section 33): where it is, who has it and its project.
struct WFTaskFacts {
    var status: WFTaskStatus
    var assignee: String
    /// Empty when the task belongs to no project.
    var project: String
    /// The task's executions, newest first.
    var runs: [WFRun]
    var card: WFCard?
    /// The project's record in the team file, when it has one, and who that project is assigned to (spec section 34).
    var record: WFProject?
    var projectAssignee = WFProjectAssignee.none

    @MainActor init(_ item: PlannerItem, in store: WorkforceStore) {
        let id = item.id.uuidString, doc = store.doc
        runs = store.topLevelRuns.filter { $0.itemId == id }.sorted { $0.startedAt > $1.startedAt }
        card = doc.cards.last { $0.itemId == id }
        status = WFLive.taskStatus(done: item.isDone, runs: runs, card: card)
        assignee = WFLive.taskAssignee(runs: runs, card: card, named: item.assignedTo, in: doc)
        let folder = item.list.flatMap { $0.isProjectFolder ? $0.name : nil }
        record = Self.record(for: item, runs: runs, card: card, in: doc)
        project = folder ?? record?.name ?? ""
        projectAssignee = doc.assignee(of: record)
    }

    /// The project of the team file this task belongs to: the one named like its project folder, else the one its
    /// newest execution or card carries. A project that is archived still counts.
    @MainActor static func record(for item: PlannerItem, runs: [WFRun]? = nil, card: WFCard? = nil, in doc: WorkforceDoc) -> WFProject? {
        if let folder = item.list, folder.isProjectFolder { return doc.projects.first { $0.name.caseInsensitiveCompare(folder.name) == .orderedSame } }
        let id = item.id.uuidString, store = Workforce.shared.store
        let newest = runs?.first ?? store.topLevelRuns.filter { $0.itemId == id }.max { $0.startedAt < $1.startedAt }
        return doc.project(newest?.projectId ?? (card ?? doc.cards.last { $0.itemId == id })?.projectId)
    }
}

extension WFTaskStatus {
    var color: Color {
        switch self {
        case .todo: LL.muted
        case .working: LL.emberInk
        case .failed: LL.danger
        case .review: .blue
        case .done: LL.ok
        }
    }
}

/// Status, assignee and project of a task, on its row.
struct WFTaskMarks: View {
    var facts: WFTaskFacts

    var body: some View {
        HStack(spacing: 8) {
            WFStatusPill(text: facts.status.title, color: facts.status.color, icon: nil)
            Label(facts.assignee, systemImage: "person").labelStyle(.titleAndIcon)
            Label(facts.project.isEmpty ? "No project" : facts.project, systemImage: "folder").labelStyle(.titleAndIcon)
        }
        .font(.ll(size: 11.5)).foregroundStyle(LL.muted).lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(facts.status.title). Assignee: \(facts.assignee). \(facts.project.isEmpty ? "No project" : "Project: \(facts.project)")")
        .accessibilityIdentifier("task.marks")
    }
}

/// One task's own page: the task as the CEO gave it, who works on it drawn as a team, and every execution.
struct WFTaskPage: View {
    @Environment(Workforce.self) private var workforce
    @Query private var found: [PlannerItem]
    var back: () -> Void
    @State private var editing: PlannerItem?

    init(task: UUID, back: @escaping () -> Void) {
        _found = Query(filter: #Predicate<PlannerItem> { $0.id == task })
        self.back = back
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button(action: back) {
                    HStack(spacing: 4) {
                        LLIcon("chevron-right", size: 13).rotationEffect(.degrees(180))
                        Text("Tasks")
                    }
                    .font(.ll(.callout, .medium)).foregroundStyle(LL.emberInk).contentShape(Rectangle())
                }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityIdentifier("task.page.back")
                if let item = found.first {
                    page(item, WFTaskFacts(item, in: workforce.store))
                } else {
                    Text("This task is no longer here.").foregroundStyle(LL.muted)
                }
            }
            .padding(.init(top: 0, leading: 20, bottom: 20, trailing: 20))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $editing) { AddItemView(item: $0) }
        .accessibilityIdentifier("task.page")
    }

    @ViewBuilder private func page(_ item: PlannerItem, _ facts: WFTaskFacts) -> some View {
        let doc = workforce.store.doc, id = item.id.uuidString
        // 1. The task as the CEO gave it.
        WFPageCard {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(item.title).font(.ll(.title3, .bold)).foregroundStyle(LL.ink).textSelection(.enabled)
                WFStatusPill(text: facts.status.title, color: facts.status.color, icon: nil)
                Spacer(minLength: 8)
                if !item.isArchived { WFGiveTask(item: item) }
                Button("Edit") { editing = item }.llButton().accessibilityIdentifier("task.page.edit")
            }
            if !item.notes.isEmpty {
                Text(item.notes).font(.ll(.body)).foregroundStyle(LL.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
                fact("Given by", "\(doc.ceoName) on \(item.createdAt.formatted(date: .abbreviated, time: .shortened))")
                fact("Due", item.date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "No date")
                fact("Project", facts.project.isEmpty ? "No project" : facts.projectAssignee == .none ? facts.project : "\(facts.project), assigned to \(facts.projectAssignee.name)")
                fact("Assignee", facts.assignee)
                fact("Executions", "\(facts.runs.count)")
            }
            .padding(.top, 2)
        }
        .accessibilityIdentifier("task.page.given")

        // 2. Who works on it, drawn.
        WFPageHeader("Who works on it")
        if let run = facts.runs.first {
            let team = doc.team(run.teamId)
            Text(team.isEveryone ? "\(run.memberName), from the whole company" : "The team \(team.name), \(team.mode.title)")
                .font(.ll(.callout)).foregroundStyle(LL.muted)
            WFLiveTeamView(show: run.id, only: true).id(run.id)
        } else if let card = facts.card {
            Text("On the board of \(doc.team(card.teamId).name).").font(.ll(.callout)).foregroundStyle(LL.muted)
            WFBoardView(team: card.teamId)
        } else {
            WFPageCard {
                Text("No one yet. Give it to a team or an agent with the paper plane above, and the team shows here as it works.")
                    .foregroundStyle(LL.muted)
            }
        }

        // 3. Every execution.
        WFPageHeader("Execution history")
        WFExecutionView(scope: WFRunScope(holds: { $0.itemId == id }, empty: "This task has not been run yet. Give it to a team or an agent to start it."))
            .accessibilityIdentifier("task.page.executions")
    }

    private func fact(_ name: String, _ value: String) -> some View {
        GridRow {
            Text(name).font(.ll(.callout)).foregroundStyle(LL.muted)
            Text(value).font(.ll(.callout)).foregroundStyle(LL.ink).textSelection(.enabled)
        }
    }
}
