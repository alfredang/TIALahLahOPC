import SwiftUI

/// The view of the Tasks page that is open.
enum TasksLook: String {
    case todo, live, board, execution, history
    static let key = "tasks.look"

    @MainActor static func show(_ look: TasksLook) { UserDefaults.standard.set(look.rawValue, forKey: key) }
    static func isShown(_ look: TasksLook) -> Bool { (UserDefaults.standard.string(forKey: key).flatMap(TasksLook.init) ?? .todo) == look }
}

/// Tasks: the owner's tasks, the same list as Tasks on the iPhone, and what the team does with the tasks it
/// is given: live, on the board, step by step in the log, and past ones. The same as LahLah OPC's Tasks page.
struct WFTasksView: View {
    @Environment(Workforce.self) private var workforce
    @AppStorage(TasksLook.key) private var look = TasksLook.todo
    @State private var pinnedOnly = false
    /// A task picked in History, to show on the live team.
    @State private var shown: String?
    /// A task whose log is to be shown.
    @State private var logged: String?
    /// A task whose own page is open.
    @State private var opened: UUID?

    var body: some View {
        VStack(spacing: 0) {
            LLPageHeader(title: "Tasks") {
                LLSegmented(options: [(.todo, "Tasks"), (.live, "Live team"), (.board, "Board"), (.execution, "Execution"), (.history, "History")],
                            selection: Binding(get: { look }, set: { (shown, logged, opened, look) = (nil, nil, nil, $0) }))
                    .accessibilityIdentifier("tasks.look")
            }
            if look == .todo, let opened {
                WFTaskPage(task: opened) { self.opened = nil }.id(opened)
            } else if look == .todo {
                MacPlannerPane(selection: .category(pinnedOnly ? .pinned : .all), pinnedOnly: $pinnedOnly, onOpenTask: { opened = $0 })
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if workforce.store.doc.members.isEmpty {
                            WFEmptyTeam()
                        } else {
                            // The live view shows the new task where you are.
                            if look != .history { WFComposer { run in (shown, logged, look) = (nil, nil, run == nil ? .board : .live) } }
                            switch look {
                            case .board: WFBoardView()
                            case .execution: WFExecutionView(work: logged).id(logged)
                            case .history: WFHistoryView(show: { (shown, look) = ($0, .live) }, showLog: { (logged, look) = ($0, .execution) })
                            default: WFLiveTeamView(show: shown).id(shown)
                            }
                        }
                    }
                    .padding(.init(top: 0, leading: 20, bottom: 16, trailing: 20))
                }
            }
        }
        .background(Theme.bg)
        // A task's own log, from its row.
        .onChange(of: MacCommands.shared.taskLog, initial: true) {
            guard let run = MacCommands.shared.taskLog else { return }
            MacCommands.shared.taskLog = nil
            (logged, look) = (run, .execution)
        }
    }
}

/// On a task: give it to the whole company, a team or an agent, then who does it and how far it is.
/// The task stays the owner's: it is not ticked off by itself.
struct WFGiveTask: View {
    var item: PlannerItem
    /// On the Tasks list the status has a pill of its own, so the menu is only the paper plane.
    var iconOnly = false
    @State private var asking: (() -> Void)?

    var body: some View {
        let store = Workforce.shared.store, id = item.id.uuidString
        let run = store.topLevelRuns.first { $0.itemId == id }, card = store.doc.cards.last { $0.itemId == id }
        Menu {
            if let run { Button("Show its log") { MacCommands.shared.taskLog = run.id } }
            if card != nil { Button("Show the board") { TasksLook.show(.board); MacCommands.shared.page = .work } }
            if run != nil || card != nil { Divider() }
            // A task of a project goes to the project: its team, or one of its members (spec section 34).
            let doc = store.doc, project = WFTaskFacts.record(for: item, in: doc), assignee = doc.assignee(of: project)
            let teams = doc.allTeams.filter { doc.project(project, takes: $0) }
            let agents = doc.members.filter { $0.isAgent && $0.enabled && doc.project(project, takes: $0) }
            if let project, assignee != .none { Text("Project \(project.name): \(assignee.name)") }
            if !teams.isEmpty {
                Section(assignee == .none ? "Give to a team" : "Give to the project's team") {
                    ForEach(teams) { team in Button(team.name) { give { engine in engine.submit(text, team: team.id, item: id) } } }
                }
            }
            if !agents.isEmpty {
                Section(assignee == .none ? "Give to an agent" : "Give to an agent of the project") {
                    ForEach(agents) { agent in
                        Button(agent.displayName) { give { $0.start(agent, input: text, origin: "task", item: id) } }
                    }
                }
            }
            if assignee != .none {
                let people = doc.members(of: project).filter { !$0.isAgent }
                if !people.isEmpty {
                    Section("Name a person of the project") {
                        ForEach(people) { person in Button(person.displayName) { item.assignedTo = person.displayName } }
                    }
                }
            }
        } label: {
            if iconOnly {
                Image(systemName: "paperplane").foregroundStyle(.secondary)
            } else if let run {
                Text(status(run)).foregroundStyle(run.status == .failed ? LL.danger : run.status == .running ? LL.emberInk : LL.muted)
            } else if let card {
                Text(card.status == .done ? "Done on the board" : "On the board").foregroundStyle(LL.muted)
            } else {
                Image(systemName: "paperplane").foregroundStyle(.secondary)
            }
        }
        .font(.ll(size: 11.5, weight: .medium))
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(run == nil && card == nil ? "Give it to the team" : "Its log, or give it to someone else")
        .accessibilityLabel(run.map(status) ?? "Give it to the team")
        .sheet(isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            WFConsentSheet { asking?() }.environment(Workforce.shared)
        }
    }

    private var text: String { [item.title, item.notes].filter { !$0.isEmpty }.joined(separator: "\n\n") }

    private func status(_ run: WFRun) -> String {
        switch run.status {
        case .running: "\(run.memberName) is working"
        case .succeeded: "Done by \(run.memberName)"
        case .failed: "\(run.memberName) could not do it"
        }
    }

    private func give(_ send: @escaping (WorkforceEngine) -> String?) {
        let workforce = Workforce.shared
        guard workforce.store.settings.consented else { asking = { _ = send(workforce.engine) }; return }
        _ = send(workforce.engine)
    }
}
