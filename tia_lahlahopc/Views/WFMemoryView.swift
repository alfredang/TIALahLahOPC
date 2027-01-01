import SwiftUI
import SwiftData

// Memory in four levels (spec section 20): the company's, each project's, each team's and each agent's own.
// The owner reads and changes all of it here; the agents add to it as they work.

extension Notification.Name {
    /// Asks the main window to open a page of the sidebar; the object is the page's raw name.
    static let llOpenPage = Notification.Name("ll.openPage")
}

/// The entries of one keeper (a member, `team:<id>` or `project:<id>`), in four parts: add one, keep it, change it, move it, delete it.
struct WFMemoryList: View {
    @Environment(Workforce.self) private var workforce
    var keeper: String
    /// `-debugMemoryPart fact` opens that part (pictures: a sent click cannot press the tabs).
    @State private var part = UserDefaults.standard.string(forKey: "debugMemoryPart").flatMap(WFMemoryNote.Part.init) ?? .instruction
    @State private var newNote = ""
    @State private var showsAll = false
    /// Why the last press did nothing.
    @State private var problem = ""
    @State private var editing: WFMemoryNote?
    @State private var newText = ""
    @State private var newWhy = ""
    @State private var clearing = false

    var body: some View {
        let memory = workforce.store.doc.memory(of: keeper)
        let months = workforce.store.doc.memoryMonths(of: keeper)
        let notes = Array(memory.filter { $0.part == part }.reversed())
        WFMemoryTabs(part: $part, memory: memory)
            .onChange(of: part) { showsAll = false; problem = ""; editing = nil }
        HStack {
            TextField("New entry", text: $newNote, prompt: Text(part.example)).labelsHidden().onSubmit(add)
            Button("Add", action: add).disabled(WFMemoryNote.clean(newNote).isEmpty)
        }
        if !problem.isEmpty { Text(problem).font(.ll(.footnote)).foregroundStyle(LL.danger) }
        ForEach(showsAll ? notes : Array(notes.prefix(6)), id: \.self) { note in
            if editing == note { editor(note) } else { row(note, months) }
        }
        if notes.count > 6 { Button(showsAll ? "Show fewer" : "Show all \(notes.count)") { showsAll.toggle() } }
        let kept = memory.filter(\.keep).count
        if memory.count > kept {
            Button(kept == 0 ? "Clear all memory" : "Clear all memory but the kept") { clearing = true }
                .confirmationDialog("Clear this memory?", isPresented: $clearing, titleVisibility: .visible) {
                    Button("Delete \(WFMemoryRulesFields.entries(memory.count - kept))", role: .destructive) { workforce.store.clearMemory(of: keeper) }
                } message: { Text((kept == 0 ? "" : "The kept entries stay. ") + "This cannot be undone.") }
                .accessibilityIdentifier("workforce.memory.clear")
        }
    }

    private func editor(_ note: WFMemoryNote) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Entry", text: $newText, axis: .vertical).labelsHidden().lineLimit(1...4)
            TextField("Why", text: $newWhy, prompt: Text("Why (optional)"), axis: .vertical).labelsHidden().lineLimit(1...3)
            HStack {
                Button("Save entry") {
                    if workforce.store.reword(note, newText, why: newWhy, memberId: keeper) { (editing, problem) = (nil, "") } else { problem = "Another entry says the same." }
                }
                .llButton(prominent: true).disabled(WFMemoryNote.clean(newText).isEmpty)
                Button("Cancel") { (editing, problem) = (nil, "") }
            }
        }
    }

    private func row(_ note: WFMemoryNote, _ months: Int) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(note.text).fixedSize(horizontal: false, vertical: true)
                if !note.why.isEmpty { Text("Why: \(note.why)").font(.ll(.footnote)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true) }
                WFMemoryFrom(note: note, months: months)
            }
            Spacer(minLength: 8)
            WFKeepButton(note: note) { problem = workforce.store.keep(note, !note.keep, memberId: keeper) ? "" : WFMemoryRules.keptFull }
            Menu {
                Button("Edit…") { (editing, newText, newWhy, problem) = (note, note.text, note.why, "") }
                Divider()
                ForEach(WFMemoryNote.Part.allCases.filter { $0 != note.part }, id: \.self) { other in
                    Button("To \(other.title)") {
                        var holder = WFMember()
                        holder.memory = workforce.store.doc.memory(of: keeper)
                        problem = holder.moveProblem(note, to: other) ?? ""
                        if problem.isEmpty { workforce.store.move(note, to: other, memberId: keeper) }
                    }
                }
            } label: {
                // The same height as Delete beside it.
                Text("Change").font(.ll(size: 12, weight: .medium)).foregroundStyle(LL.ink)
                    .padding(.horizontal, 9).frame(minHeight: 27)
                    .background(LL.card, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(LL.hairlineStrong))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Change or move this entry")
            LLDeleteButton(label: "Delete this entry") { workforce.store.forget(note, memberId: keeper) }
                .disabled(note.keep).opacity(note.keep ? 0.4 : 1).help(note.keep ? WFMemoryRules.stillKept : "")
        }
    }

    private func add() {
        let saved = workforce.store.remember(newNote, kind: part.kind, section: part.section, memberId: keeper)
        if saved { newNote = "" }
        problem = !saved && part == .instruction && !WFMemoryNote.clean(newNote).isEmpty ? "There is room for \(WFMember.instructionLimit) instructions, and it is full. Delete one first." : ""
    }
}

/// The daily tidy (spec section 67): its switch, when it last ran and what it did, and Tidy now.
private struct WFMemoryTidySwitch: View {
    @Environment(Workforce.self) private var workforce
    @State private var tidying = false

    var body: some View {
        let store = workforce.store
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Tidy the memories every day", isOn: Binding(get: { store.doc.memoryRules.tidy }, set: { store.setTidiesMemory($0) }))
                .toggleStyle(.switch).tint(LL.ember)
                .accessibilityIdentifier("workforce.memory.tidy")
            Text("Once a day an agent reads each memory and takes out what is out of date, repeated or too small to matter. Instructions and kept entries are never touched.")
                .font(.ll(.footnote)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Text(tidying ? "Tidying…" : WFTidyRecord.lastLine(store.tidyLog, tidiedAt: store.doc.memoryTidiedAt))
                    .font(.ll(.footnote)).foregroundStyle(LL.ink)
                    .accessibilityIdentifier("workforce.memory.tidy.last")
                Spacer(minLength: 0)
                if tidying { ProgressView().controlSize(.small) }
                Button("Tidy now") {
                    tidying = true
                    Task {
                        await workforce.engine.tidyMemories(all: true)
                        tidying = false
                    }
                }
                .llButton()
                .disabled(tidying || !store.settings.runsAgentsHere || !store.settings.consented)
                .help(store.settings.runsAgentsHere && store.settings.consented ? "Read every memory with 8 entries or more that may go" : "Agents do not run on this Mac yet (Company Setting ▸ Agents)")
                .accessibilityIdentifier("workforce.memory.tidy.now")
            }
        }
    }
}

/// What the tidy took out in the last 30 days, the newest first, each with Put back.
private struct WFTidyLogSection: View {
    @Environment(Workforce.self) private var workforce
    @State private var showsAll = false
    @State private var problem = ""

    var body: some View {
        let rows = workforce.store.tidyLog.reversed().flatMap { record in record.gone.map { (record, $0) } }
        if !rows.isEmpty {
            Section {
                if !problem.isEmpty { Text(problem).foregroundStyle(LL.danger) }
                ForEach(Array(rows.prefix(showsAll ? rows.count : 6)), id: \.1.id) { record, entry in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.note?.text ?? "").fixedSize(horizontal: false, vertical: true)
                            Text(entry.into.isEmpty ? "Removed\(entry.why.isEmpty ? "" : ": \(entry.why)")" : "Merged into: \(entry.into)")
                                .font(.ll(.footnote)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                            Text("\(record.name) · \(record.at.formatted(.dateTime.day().month(.abbreviated).year()))").font(.ll(.caption)).foregroundStyle(LL.faint)
                        }
                        Spacer(minLength: 8)
                        Button("Put back") { problem = workforce.store.putBack(entry, of: record) ?? "" }.llButton()
                            .accessibilityLabel("Put back: \(entry.note?.text ?? "")")
                    }
                }
                if rows.count > 6, !showsAll { Button("Show all \(rows.count)") { showsAll = true }.buttonStyle(.borderless) }
            } header: { Text("What the tidy took out") } footer: {
                Text("Kept for \(WFMemoryTidy.logDays) days on this Mac. Put back adds the entry again as it was.")
            }
            .listRowBackground(Theme.card)
            .accessibilityIdentifier("workforce.memory.tidy.log")
        }
    }
}

/// Company ▸ Memory: the CEO's rules, and the four levels, on one page.
struct WFMemoryView: View {
    @Environment(Workforce.self) private var workforce
    @State private var open: Set<String> = []

    var body: some View {
        let doc = workforce.store.doc
        Form {
            Section {
                WFMemoryRulesFields()
                VStack(alignment: .leading, spacing: 4) {
                    rule("Every agent reads the company's memory before every task. Each agent also has its own, below.")
                    rule(doc.memoryMonths == 0 ? "Nothing is deleted because of its age."
                         : "Facts, preferences and commitments are deleted \(WFMemoryRules.words(doc.memoryMonths)) after they were saved. Saved again, their time starts again.")
                    rule("Instructions are never deleted by age, and neither is an entry you press Keep on. No agent can change or delete a kept entry.")
                    rule("Agents follow the rules you write here whenever they save something.")
                }
                let soon = doc.memoryGoingSoon()
                if soon > 0 {
                    Text("\(WFMemoryRulesFields.entries(soon)) \(soon == 1 ? "goes" : "go") in the next \(WFMemoryRules.soonDays) days. Press Keep on the ones that matter.").fontWeight(.medium)
                }
                WFMemoryTidySwitch()
            } header: { Text("Memory rules") }
            .listRowBackground(Theme.card)

            WFTidyLogSection()

            Section {
                if let ceo = doc.ceo {
                    WFMemoryList(keeper: ceo.id)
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
                        WFMemoryList(keeper: WFMemoryLevel.project(project.id))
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
                        WFMemoryList(keeper: WFMemoryLevel.team(team.id))
                    }
                }
            } header: { level("Teams", "\(doc.teamMemory.values.reduce(0) { $0 + $1.count })") } footer: {
                Text("Read by the members of that team: in the team's tasks, and in their other work when it is their department.")
            }
            .listRowBackground(Theme.card)

            Section {
                ForEach(doc.members.filter(\.isAgent)) { agent in
                    fold("agent:\(agent.id)", agent.nameAndRole, agent.memory.count) {
                        WFMemoryList(keeper: agent.id)
                        WFAgentMemoryRules(memberId: agent.id)
                    }
                }
            } header: { level("Agents", "\(doc.members.filter(\.isAgent).reduce(0) { $0 + $1.memory.count })") } footer: {
                Text("What one agent was told and learnt about its own job. Its learned skills are on its own page, under Agent.")
            }
            .listRowBackground(Theme.card)
        }
        .formStyle(.ll)
        .llPage("Company Memory", subtitle: "What your agents keep from one task to the next. They follow every instruction, see the newest facts, preferences and commitments, and open the rest when a task needs it.")
        .accessibilityIdentifier("workforce.memory")
    }

    private func rule(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.ll(.footnote)).foregroundStyle(LL.muted)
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

    /// Cards, three in a row, or a list: the owner's choice, remembered.
    @AppStorage("projects.layout") private var layout = "cards"
    /// The project whose details are open under the cards, by id.
    @State private var open: String?

    var body: some View {
        let doc = workforce.store.doc
        let shown = doc.projects.filter { showsArchived || !$0.archived }
        let cards = layout != "list"
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    TextField("New project", text: $newName, prompt: Text("e.g. Spring launch")).labelsHidden().onSubmit(add).frame(maxWidth: 420)
                        .accessibilityIdentifier("workforce.projects.new")
                    Button("Add project", action: add).disabled(WFGroup.clean(newName).isEmpty)
                    Spacer(minLength: 0)
                    WFLayoutSwitch(layout: $layout)
                }
                Text("A project is a piece of work that serves one of the company's goals and is made of tasks. Agents who work on its tasks read what is written here. Open one to change it.")
                    .font(.ll(size: 12.5)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                if shown.isEmpty && folders.isEmpty { Text("No projects yet.").foregroundStyle(LL.muted) }
                if cards {
                    LazyVGrid(columns: WFLayoutSwitch.threeCards, alignment: .leading, spacing: 10) {
                        ForEach(shown) { projectCard($0, doc) }
                    }
                    .accessibilityIdentifier("workforce.projects.cards")
                } else if !shown.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(shown) { project in
                            projectRow(project, doc)
                            if project.id != shown.last?.id { Rectangle().fill(LL.hairline).frame(height: 1) }
                        }
                    }
                    .llRows()
                    .accessibilityIdentifier("workforce.projects.list")
                }
                if let project = shown.first(where: { $0.id == open }) {
                    WFPageHeader(project.name + (project.archived ? " (archived)" : ""))
                    WFPageCard { ProjectFields(project: project, goals: goals) { newTaskFor = project } }
                        .id(project.id)
                        .accessibilityIdentifier("workforce.project.details")
                }
                if doc.projects.contains(where: \.archived) {
                    Toggle("Show archived projects", isOn: $showsArchived)
                }
                if !folders.isEmpty {
                    WFPageHeader("Project folders")
                    if cards {
                        LazyVGrid(columns: WFLayoutSwitch.threeCards, alignment: .leading, spacing: 10) {
                            ForEach(folders) { folderCard($0, doc) }
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(folders) { folder in
                                folderRow(folder, doc).padding(.horizontal, 12).padding(.vertical, 9)
                                if folder.id != folders.last?.id { Rectangle().fill(LL.hairline).frame(height: 1) }
                            }
                        }
                        .llRows()
                    }
                    Text("Folders of tasks from the planner, each with its own board. They are also under Projects in the sidebar. Right-click one to assign it.")
                        .font(.ll(size: 12.5)).foregroundStyle(LL.muted)
                }
            }
            .buttonStyle(LLButtonStyle())
            .toggleStyle(LLToggleStyle())
            .textFieldStyle(LLFieldStyle())
            .padding(.init(top: 0, leading: 20, bottom: 16, trailing: 20))
        }
        .onAppear { if UserDefaults.standard.bool(forKey: "debugProjectOpen") { open = shown.first?.id } }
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

    private func tasks(of project: WFProject) -> Int {
        workforce.store.topLevelRuns.filter { $0.projectId == project.id && !WorkforceEngine.isQuiet($0.origin) }.count
    }

    /// A project as a card: what it is, who has it, and how much was done in it.
    private func projectCard(_ project: WFProject, _ doc: WorkforceDoc) -> some View {
        let count = tasks(of: project), on = open == project.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                LLIcon("folder-kanban", size: 18).foregroundStyle(LL.emberInk)
                Text(project.name).font(.ll(.body, .semibold)).foregroundStyle(LL.ink).lineLimit(2)
            }
            HStack(spacing: 6) {
                WFTag(doc.assignee(of: project).name)
                WFTag("\(count) task\(count == 1 ? "" : "s")")
                if project.archived { WFTag("Archived") }
            }
            if !project.goal.isEmpty { Text("Goal: \(project.goal)").font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1) }
            if !project.about.isEmpty {
                Text(project.about).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(project.about)
            }
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                Button(on ? "Hide details" : "Details") { open = on ? nil : project.id }.llButton()
                    .accessibilityIdentifier("workforce.project.open.\(project.name)")
                Spacer(minLength: 0)
                if !project.archived { Button("New task") { newTaskFor = project }.llButton() }
            }
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? LL.ember : LL.hairline))
        .contentShape(Rectangle())
        .onTapGesture { open = on ? nil : project.id }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workforce.project.\(project.name)")
    }

    /// The same project as one line of the list.
    private func projectRow(_ project: WFProject, _ doc: WorkforceDoc) -> some View {
        let count = tasks(of: project), on = open == project.id
        return Button { open = on ? nil : project.id } label: {
            HStack(spacing: 8) {
                LLIcon("folder-kanban").foregroundStyle(LL.emberInk)
                Text(project.name + (project.archived ? " (archived)" : "")).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1)
                if !project.goal.isEmpty { Text(project.goal).font(.ll(.caption)).foregroundStyle(LL.muted).lineLimit(1) }
                Spacer()
                Label(doc.assignee(of: project).name, systemImage: "person").font(.ll(.callout)).foregroundStyle(LL.muted)
                Text("\(count) task\(count == 1 ? "" : "s")").font(.ll(.callout)).foregroundStyle(LL.muted)
                LLIcon(on ? "chevron-down" : "chevron-right", size: 13).foregroundStyle(LL.muted)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workforce.project.\(project.name)")
    }

    private func openTasks(in folder: PlannerList) -> Int { items.filter { $0.list?.id == folder.id && $0.kind == .task && !$0.isDone }.count }
    private func record(of folder: PlannerList, _ doc: WorkforceDoc) -> WFProject? { doc.projects.first { $0.name.caseInsensitiveCompare(folder.name) == .orderedSame } }

    /// A planner folder of tasks as a card; a click opens its board.
    private func folderCard(_ folder: PlannerList, _ doc: WorkforceDoc) -> some View {
        let count = openTasks(in: folder)
        return Button { onOpenFolder(folder.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    LLIcon("folder-kanban", size: 18).foregroundStyle(LL.emberInk)
                    Text(folder.name).font(.ll(.body, .semibold)).foregroundStyle(LL.ink).lineLimit(2).multilineTextAlignment(.leading)
                }
                HStack(spacing: 6) {
                    WFTag(doc.assignee(of: record(of: folder, doc)).name)
                    WFTag(count == 1 ? "1 open task" : "\(count) open tasks")
                }
                if let parent = folder.parent, parent.parent != nil { Text(parent.name).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1) }
                Spacer(minLength: 0)
            }
            .padding(12).frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { WFProjectAssigneePicker.choices(for: record(of: folder, doc) ?? WFProject(name: folder.name), in: workforce.store) }
        .help("Open the board. Right-click to assign this project to a team, an agent or a person")
        .accessibilityIdentifier("workforce.projects.folder")
    }

    private func folderRow(_ folder: PlannerList, _ doc: WorkforceDoc) -> some View {
        let count = openTasks(in: folder)
        return Button { onOpenFolder(folder.id) } label: {
            HStack(spacing: 8) {
                LLIcon("folder-kanban").foregroundStyle(LL.emberInk)
                Text(folder.name).foregroundStyle(LL.ink)
                if let parent = folder.parent, parent.parent != nil { Text(parent.name).font(.ll(.caption)).foregroundStyle(LL.muted) }
                Spacer()
                Label(doc.assignee(of: record(of: folder, doc)).name, systemImage: "person").font(.ll(.callout)).foregroundStyle(LL.muted)
                Text(count == 1 ? "1 open task" : "\(count) open tasks").font(.ll(.callout)).foregroundStyle(LL.muted)
                LLIcon("chevron-right", size: 13).foregroundStyle(LL.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { WFProjectAssigneePicker.choices(for: record(of: folder, doc) ?? WFProject(name: folder.name), in: workforce.store) }
        .help("Right-click to assign this project to a team, an agent or a person")
        .accessibilityIdentifier("workforce.projects.folder")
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
    @State private var name: String
    @State private var about: String
    @State private var showsTasks = false

    /// The fields start with what the project holds; the page gives each project its own identity.
    init(project: WFProject, goals: [String], newTask: @escaping () -> Void) {
        (self.project, self.goals, self.newTask) = (project, goals, newTask)
        (_name, _about) = (State(initialValue: project.name), State(initialValue: project.about))
    }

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
        WFMemoryList(keeper: WFMemoryLevel.project(project.id))
        let runs = store.topLevelRuns.filter { $0.projectId == project.id && !WorkforceEngine.isQuiet($0.origin) }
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
