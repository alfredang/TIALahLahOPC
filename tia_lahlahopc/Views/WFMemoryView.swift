import SwiftUI
import SwiftData

// Memory in four levels (spec section 20): the company's, each project's, each team's and each agent's own.
// The owner reads and changes all of it here; the agents add to it as they work.

extension Notification.Name {
    /// Asks the main window to open a page of the sidebar; the object is the page's raw name.
    static let llOpenPage = Notification.Name("ll.openPage")
}

/// The entries of one keeper (a member, `team:<id>` or `project:<id>`): add one, pin it as an instruction, delete it.
struct WFMemoryList: View {
    @Environment(Workforce.self) private var workforce
    var keeper: String
    var prompt: String
    /// What a new entry is: on the shared levels what the owner types is an instruction.
    var adds = WFMemoryNote.Kind.instruction
    @State private var newNote = ""
    @State private var showsAll = false

    var body: some View {
        let memory = workforce.store.doc.memory(of: keeper)
        let notes = Array(memory.filter { $0.kind == .instruction }.reversed() + memory.filter { $0.kind == .note }.reversed())
        HStack {
            TextField("New entry", text: $newNote, prompt: Text(prompt)).labelsHidden().onSubmit(add)
            Button("Add", action: add).disabled(WFMemoryNote.clean(newNote).isEmpty)
        }
        ForEach(showsAll ? notes : Array(notes.prefix(6)), id: \.self) { row($0) }
        if notes.count > 6 { Button(showsAll ? "Show fewer" : "Show all \(notes.count)") { showsAll.toggle() } }
    }

    private func row(_ note: WFMemoryNote) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if note.kind == .instruction { WFTag("Instruction") }
                    Text(note.text).fixedSize(horizontal: false, vertical: true)
                }
                if !note.why.isEmpty { Text("Why: \(note.why)").font(.ll(.footnote)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true) }
                Text("\(note.by.isEmpty ? "You" : "Saved by \(note.by)") · \(note.at.formatted(date: .abbreviated, time: .omitted))").font(.ll(.caption)).foregroundStyle(LL.faint)
            }
            Spacer(minLength: 8)
            let pinned = note.kind == .instruction
            LLIconButton(pinned ? "pin-off" : "pin", pinned ? "Keep as background" : "Make it an instruction") {
                workforce.store.forget(note, memberId: keeper)
                workforce.store.remember(note.text, kind: pinned ? .note : .instruction, why: note.why, by: note.by, memberId: keeper)
            }
            LLDeleteButton(label: "Delete this entry") { workforce.store.forget(note, memberId: keeper) }
        }
    }

    private func add() {
        if workforce.store.remember(newNote, kind: adds, memberId: keeper) { newNote = "" }
    }
}

/// Company ▸ Memory: the four levels on one page.
struct WFMemoryView: View {
    @Environment(Workforce.self) private var workforce
    @State private var open: Set<String> = []

    var body: some View {
        let doc = workforce.store.doc
        Form {
            Section {
                if let ceo = doc.ceo {
                    WFMemoryList(keeper: ceo.id, prompt: "e.g. Keep reports to one page")
                } else {
                    Text("Add yourself as the CEO in Human first.").foregroundStyle(LL.muted)
                }
            } header: { level("Company", "\(doc.ceo?.memory.count ?? 0)") } footer: {
                Text("Every agent reads this before every task.")
            }
            .listRowBackground(Theme.card)

            Section {
                if doc.projects.isEmpty {
                    Button("Add a project…") { NotificationCenter.default.post(name: .llOpenPage, object: SidebarItem.projects.rawValue) }
                }
                ForEach(doc.projects) { project in
                    fold("project:\(project.id)", project.name + (project.archived ? " (archived)" : ""), project.memory.count) {
                        WFMemoryList(keeper: WFMemoryLevel.project(project.id), prompt: "e.g. The launch date is 3 March")
                    }
                }
            } header: { level("Projects", "\(doc.projects.reduce(0) { $0 + $1.memory.count })") } footer: {
                Text("Read by whoever works on a task of that project, in any team.")
            }
            .listRowBackground(Theme.card)

            Section {
                let teams = doc.allTeams.filter { !$0.isEveryone }
                if teams.isEmpty { Text("Give your people and agents a department, or make a team in Teams.").foregroundStyle(LL.muted) }
                ForEach(teams) { team in
                    fold("team:\(team.id)", team.name, doc.memory(of: WFMemoryLevel.team(team.id)).count) {
                        WFMemoryList(keeper: WFMemoryLevel.team(team.id), prompt: "e.g. Every post is checked by Muse before it goes out")
                    }
                }
            } header: { level("Teams", "\(doc.teamMemory.values.reduce(0) { $0 + $1.count })") } footer: {
                Text("Read by the members of that team: in the team's tasks, and in their other work when it is their department.")
            }
            .listRowBackground(Theme.card)

            Section {
                ForEach(doc.members.filter(\.isAgent)) { agent in
                    fold("agent:\(agent.id)", agent.nameAndRole, agent.memory.count) {
                        WFMemoryList(keeper: agent.id, prompt: "e.g. Quote prices in Singapore dollars")
                    }
                }
            } header: { level("Agents", "\(doc.members.filter(\.isAgent).reduce(0) { $0 + $1.memory.count })") } footer: {
                Text("What one agent was told and learnt about its own job. Its learned skills are on its own page, under Agent.")
            }
            .listRowBackground(Theme.card)
        }
        .formStyle(.ll)
        .llPage("Company Memory", subtitle: "What your agents keep from one task to the next. They follow every instruction, see the newest notes, and open the rest when a task needs it.")
        .accessibilityIdentifier("workforce.memory")
    }

    private func level(_ title: String, _ count: String) -> some View {
        HStack(spacing: 6) { Text(title); Text(count).foregroundStyle(LL.faint) }
    }

    @ViewBuilder
    private func fold<Content: View>(_ id: String, _ title: String, _ count: Int, @ViewBuilder _ content: () -> Content) -> some View {
        let isOpen = open.contains(id)
        Button { if !open.insert(id).inserted { open.remove(id) } } label: {
            HStack(spacing: 8) {
                LLIcon("chevron-right", size: 13).foregroundStyle(LL.muted).rotationEffect(.degrees(isOpen ? 90 : 0))
                Text(title).fontWeight(.semibold)
                Spacer(minLength: 8)
                Text(count == 0 ? "Empty" : "\(count) entr\(count == 1 ? "y" : "ies")").font(.ll(.footnote)).foregroundStyle(LL.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? "Open" : "Closed")
        if isOpen { content() }
    }
}

/// Work ▸ Projects: each piece of work that runs across teams, the goal it serves, what the agents know about it and its tasks.
struct WFProjectsView: View {
    @Environment(Workforce.self) private var workforce
    @Query(filter: #Predicate<PlannerItem> { !$0.isArchived }, sort: \PlannerItem.createdAt) private var items: [PlannerItem]
    @Query(sort: \PlannerList.createdAt) private var lists: [PlannerList]
    /// Opens a project folder's board.
    var onOpenFolder: (UUID) -> Void = { _ in }
    @State private var newName = ""
    @State private var showsArchived = false
    @State private var newTaskFor: WFProject?

    /// The planner's project folders (the leaf lists under "Projects"), by name.
    private var folders: [PlannerList] {
        lists.filter(\.isProjectFolder).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var goals: [String] { items.filter { $0.isGoal && !$0.isDone }.map(\.title) }

    var body: some View {
        let doc = workforce.store.doc
        let shown = doc.projects.filter { showsArchived || !$0.archived }
        Form {
            Section {
                HStack {
                    TextField("New project", text: $newName, prompt: Text("e.g. Spring launch")).labelsHidden().onSubmit(add).accessibilityIdentifier("workforce.projects.new")
                    Button("Add project", action: add).disabled(WFGroup.clean(newName).isEmpty)
                }
            } footer: {
                Text("A project is a piece of work that serves one of the company's goals and is made of tasks. Agents who work on its tasks read what is written here.")
            }
            .listRowBackground(Theme.card)
            ForEach(shown) { project in
                Section { ProjectFields(project: project, goals: goals) { newTaskFor = project } } header: {
                    Text(project.name + (project.archived ? " (archived)" : ""))
                }
                .listRowBackground(Theme.card)
            }
            if doc.projects.contains(where: \.archived) {
                Toggle("Show archived projects", isOn: $showsArchived)
            }
            if !folders.isEmpty {
                Section {
                    ForEach(folders) { folder in
                        let open = items.filter { $0.list?.id == folder.id && $0.kind == .task && !$0.isDone }.count
                        Button { onOpenFolder(folder.id) } label: {
                            HStack(spacing: 8) {
                                LLIcon("folder-kanban").foregroundStyle(LL.emberInk)
                                Text(folder.name).foregroundStyle(LL.ink)
                                if let parent = folder.parent, parent.parent != nil { Text(parent.name).font(.ll(.caption)).foregroundStyle(LL.muted) }
                                Spacer()
                                let record = doc.projects.first { $0.name.caseInsensitiveCompare(folder.name) == .orderedSame }
                                Label(doc.assignee(of: record).name, systemImage: "person").font(.ll(.callout)).foregroundStyle(LL.muted)
                                Text(open == 1 ? "1 open task" : "\(open) open tasks").font(.ll(.callout)).foregroundStyle(LL.muted)
                                LLIcon("chevron-right", size: 13).foregroundStyle(LL.muted)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            // Assigning a folder makes it a project of the team file under the same name.
                            let record = doc.projects.first { $0.name.caseInsensitiveCompare(folder.name) == .orderedSame } ?? WFProject(name: folder.name)
                            WFProjectAssigneePicker.choices(for: record, in: workforce.store)
                        }
                        .help("Right-click to assign this project to a team, an agent or a person")
                        .accessibilityIdentifier("workforce.projects.folder")
                    }
                } header: {
                    Text("Project folders")
                } footer: {
                    Text("Folders of tasks from the planner, each with its own board. They are also under Projects in the sidebar.")
                }
                .listRowBackground(Theme.card)
            }
        }
        .formStyle(.ll)
        .llPage("Projects", subtitle: "Goals → Projects → Tasks. \(doc.openProjects.count) open")
        .sheet(item: $newTaskFor) { project in
            VStack(alignment: .leading, spacing: 12) {
                Text("New task in \(project.name)").font(.ll(.title3, .bold))
                WFComposer(project: project.id) { _ in newTaskFor = nil }
                HStack { Spacer(); Button("Cancel") { newTaskFor = nil }.llButton() }
            }
            .padding(20).frame(width: 620)
        }
        .accessibilityIdentifier("workforce.projects")
    }

    private func add() {
        let name = WFGroup.clean(newName)
        guard !name.isEmpty else { return }
        workforce.store.save(WFProject(name: name))
        newName = ""
    }
}

/// Who a project is assigned to: a team, one agent, one human, or no one (spec section 34).
struct WFProjectAssigneePicker: View {
    @Environment(Workforce.self) private var workforce
    var project: WFProject

    var body: some View {
        let doc = workforce.store.doc
        LabeledContent("Assigned to") {
            Menu(doc.assignee(of: project).name) { Self.choices(for: project, in: workforce.store) }
                .fixedSize().accessibilityIdentifier("workforce.project.assignee")
        }
        .help("The team, agent or person this project belongs to. Its tasks go to its members.")
    }

    @MainActor @ViewBuilder static func choices(for project: WFProject, in store: WorkforceStore) -> some View {
        let doc = store.doc
        Button("No one") { set(project, team: nil, member: nil, in: store) }
        Section("A team") {
            ForEach(doc.allTeams.filter { !$0.isEveryone }) { team in Button(team.name) { set(project, team: team.id, member: nil, in: store) } }
        }
        Section("An agent") {
            ForEach(doc.members.filter(\.isAgent)) { agent in Button(agent.displayName) { set(project, team: nil, member: agent.id, in: store) } }
        }
        Section("A person") {
            ForEach(doc.members.filter { !$0.isAgent }) { person in Button(person.displayName) { set(project, team: nil, member: person.id, in: store) } }
        }
    }

    @MainActor private static func set(_ project: WFProject, team: String?, member: String?, in store: WorkforceStore) {
        var changed = project
        (changed.teamId, changed.memberId) = (team, member)
        store.save(changed)
    }
}

private struct ProjectFields: View {
    @Environment(Workforce.self) private var workforce
    var project: WFProject
    var goals: [String]
    var newTask: () -> Void
    @State private var name = ""
    @State private var about = ""
    @State private var showsTasks = false

    var body: some View {
        let store = workforce.store
        TextField("Name", text: $name).onSubmit { change { $0.name = name } }
        Picker("Serves the goal", selection: Binding(get: { project.goal }, set: { goal in change { $0.goal = goal } })) {
            Text("None").tag("")
            ForEach(goals, id: \.self) { Text($0).tag($0) }
            if !project.goal.isEmpty, !goals.contains(project.goal) { Text(project.goal).tag(project.goal) }
        }
        .help(goals.isEmpty ? "Add a goal on the Company page first" : "The company goal this project works towards")
        WFProjectAssigneePicker(project: project)
        TextField("About", text: $about, prompt: Text("What it is, for whom, by when. One paragraph."), axis: .vertical).lineLimit(2...6)
            .onSubmit { change { $0.about = about } }
        if about != project.about || name != project.name {
            Button("Save") { change { ($0.name, $0.about) = (name, about) } }.llButton(prominent: true)
        }
        WFMemoryList(keeper: WFMemoryLevel.project(project.id), prompt: "Tell the agents something about this project")
        let runs = store.topLevelRuns.filter { $0.projectId == project.id && $0.origin != WorkforceEngine.reviewOrigin }
        let cards = store.doc.cards.filter { $0.projectId == project.id }
        HStack {
            Button("\(showsTasks ? "Hide" : "Show") \(runs.count) task\(runs.count == 1 ? "" : "s")\(cards.isEmpty ? "" : " and \(cards.count) card\(cards.count == 1 ? "" : "s")")") { showsTasks.toggle() }
                .disabled(runs.isEmpty && cards.isEmpty)
            Spacer()
            if !project.archived { Button("New task", action: newTask).llButton() }
            Button(project.archived ? "Reopen" : "Archive") { change { $0.archived.toggle() } }.llButton()
            LLDeleteButton(label: "Delete this project and its memory") { store.deleteProject(project.id) }
        }
        if showsTasks {
            ForEach(runs.prefix(30)) { run in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle().fill(run.status == .failed ? LL.danger : run.status == .running ? LL.emberInk : LL.ok).frame(width: 7, height: 7)
                    Text(WFUpdate.short(run.input, 80)).lineLimit(1)
                    Spacer(minLength: 8)
                    Text("\(run.memberName) · \(run.startedAt.formatted(.dateTime.day().month().hour().minute()))").font(.ll(.footnote)).foregroundStyle(LL.muted)
                }
            }
            ForEach(cards.prefix(30)) { card in
                HStack(spacing: 10) {
                    LLIcon("kanban", size: 13).foregroundStyle(LL.muted)
                    Text(card.title).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(card.status.rawValue.capitalized).font(.ll(.footnote)).foregroundStyle(LL.muted)
                }
            }
        }
        EmptyView().onAppear { (name, about) = (project.name, project.about) }
    }

    private func change(_ edit: (inout WFProject) -> Void) {
        var next = workforce.store.doc.project(project.id) ?? project
        edit(&next)
        workforce.store.save(next)
    }
}

/// The company's goals, on the Company page beside its mission (spec section 24). The goals are the planner's goal items,
/// so the phone shows the same ones.
struct WFGoalsSection: View {
    var body: some View {
        Section { WFGoalsRows() } header: { Text("Goals") }
    }
}

/// The rows of the goals, without a section of their own: Company Profile shows them between Vision and About.
struct WFGoalsRows: View {
    @Environment(\.modelContext) private var context
    @Environment(Workforce.self) private var workforce
    @Query(filter: #Predicate<PlannerItem> { !$0.isArchived }, sort: \PlannerItem.createdAt) private var items: [PlannerItem]
    @State private var newGoal = ""

    var body: some View {
        let goals = items.filter(\.isGoal)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("New goal", text: $newGoal, prompt: Text("e.g. More than 5 franchisees by 2027")).labelsHidden().onSubmit(add).accessibilityIdentifier("workforce.goals.new")
                Button("Add", action: add).disabled(newGoal.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ForEach(goals) { goal in
                HStack(spacing: 10) {
                    Button { goal.toggleDone() } label: {
                        Image(systemName: goal.isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(goal.isDone ? LL.ok : LL.muted)
                    }
                    .buttonStyle(.plain).help(goal.isDone ? "Achieved. Click to reopen." : "Mark as achieved").accessibilityLabel(goal.isDone ? "Achieved" : "Mark as achieved")
                    Text(goal.title).strikethrough(goal.isDone).foregroundStyle(goal.isDone ? LL.muted : LL.ink)
                    Spacer(minLength: 8)
                    let projects = workforce.store.doc.projects.filter { $0.goal == goal.title }
                    if !projects.isEmpty { Text(projects.map(\.name).joined(separator: ", ")).font(.ll(.footnote)).foregroundStyle(LL.muted).lineLimit(1) }
                }
            }
            Button("Open the goals with their pages") { NotificationCenter.default.post(name: .llOpenPage, object: SidebarItem.goals.rawValue) }
            Text("What the company wants to reach. A project serves a goal, and a task belongs to a project: Goals → Projects → Tasks.")
                .font(.ll(.footnote)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func add() {
        let title = newGoal.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        context.insert(PlannerItem(title: title, kind: .goal))
        newGoal = ""
    }
}
