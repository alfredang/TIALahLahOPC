import SwiftUI

// The phone's five sections (Company, Workforce, Project, Schedules, Settings) and the pages inside
// each, in the same order as on the Mac. The pages that already existed (Projects, Tasks, the
// calendar, the dashboard) are used as they are.

/// One bottom tab with its pages. A section with several pages shows them as a bar at the top.
struct AppSectionView: View {
    var section: AppNavigator.Section
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.verticalSizeClass) private var heightClass

    var body: some View {
        @Bindable var navigator = navigator
        let page = navigator.page(of: section)
        VStack(spacing: 0) {
            if section.pages.count > 1 {
                Picker(section.title, selection: Binding(get: { page }, set: { navigator.tab = $0 })) {
                    ForEach(section.pages, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 16)
                .padding(.vertical, heightClass == .compact ? 4 : 8)
                .accessibilityIdentifier("section.areas")
                Divider()
            }
            content(page)
        }
        .background(Theme.bg)
        .environment(Workforce.shared)
    }

    @ViewBuilder private func content(_ page: AppNavigator.Tab) -> some View {
        switch page {
        case .profile: stack("Company Profile") { CompanyProfilePhoneView() }
        case .updates: stack("CEO Update") { WFHomeView(showTeam: { navigator.tab = .agents }) }
        case .notes: stack("CEO Notes") { CEONotesPhoneView() }
        case .everyone: stack("Workforce") { WFTeamView() }
        case .humans: stack("Human") { WFTeamView(kind: .human) }
        case .agents: stack("Agents") { WFTeamView(kind: .agent) }
        case .teams: stack("Teams") { TeamsPhoneView() }
        // No title bar: the bar above already says Org chart, and a phone on its side needs the height.
        case .chart: stack("Org chart") { OrgChartPhoneView().toolbar(heightClass == .compact ? .hidden : .visible, for: .navigationBar) }
        case .projects: ProjectsView()
        case .tasks: TodoListView()
        case .work: stack("Work") { WFWorkView() }
        case .workflows: stack("Workflows") { WorkflowsPhoneView() }
        case .executions: stack("Executions") { ExecutionsPhoneView() }
        case .jobs: stack("Scheduled Jobs") { JobsPhoneView() }
        case .schedule: CalendarView()
        case .settings: stack("Settings") { SettingsPhoneView() }
        }
    }

    private func stack<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            content()
                .background(Theme.bg)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: WFRunLink.self) { WFRunDetailView(runID: $0.id) }
                .toolbar { ToolbarItem(placement: .topBarTrailing) { AppMoreMenu() } }
        }
    }
}

// MARK: Workforce

/// Workforce ▸ Org chart: who reports to whom. A phone turns on its side for it (`MainTabView.turn`).
struct OrgChartPhoneView: View {
    @Environment(Workforce.self) private var workforce

    var body: some View {
        ScrollView {
            if workforce.store.doc.members.isEmpty {
                WFEmptyTeam().padding(18)
            } else {
                VStack(spacing: 10) {
                    WFOrgChartCard()
                    Text("Tap a member to edit them or change who they report to.")
                        .font(.ll(.caption))
                        .foregroundStyle(Theme.faintText)
                }
                .frame(maxWidth: .infinity)
                .cardSurface()
                .padding(.horizontal, 18).padding(.vertical, 10)
            }
        }
    }
}

// MARK: Company

/// Company ▸ Company Profile: who the company is. Every agent reads it before each task.
struct CompanyProfilePhoneView: View {
    var body: some View {
        Form {
            Section {
                WFCompanyFields()
                WFCoordinatorPicker()
                WFReviewToggle()
            } footer: {
                Text("Agents are told the company name, the mission, the vision and what you write about the business. The coordinator gets new work in Hub & Spoke and sorts new cards in Kanban.")
            }
            .listRowBackground(Theme.card)
            WFCompanyFileSection()
                .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
    }
}

/// Company ▸ CEO Notes (spec section 25): the CEO's sticky notes, in their colours.
struct CEONotesPhoneView: View {
    @Environment(Workforce.self) private var workforce
    @State private var editing: WFCEONote?

    private var notes: [WFCEONote] { workforce.store.doc.ceoNotes }

    static func colour(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    var body: some View {
        ScrollView {
            if notes.isEmpty {
                Text("No notes yet. Add one with the plus: an idea, a reminder to yourself, something to ask the team. Agents never read them.")
                    .font(.ll(.callout)).foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading).cardSurface().padding(18)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                ForEach(notes) { note in
                    Button { editing = note } label: {
                        Text(note.text.isEmpty ? "Empty note" : note.text)
                            .font(.ll(.callout)).foregroundStyle(Color.black.opacity(0.85))
                            .multilineTextAlignment(.leading).lineLimit(8)
                            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                            .padding(12)
                            .background(Self.colour(note.hex), in: RoundedRectangle(cornerRadius: 6))
                            .shadow(color: .black.opacity(0.12), radius: 3, y: 2)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Delete", role: .destructive) { workforce.store.setNotes(notes.filter { $0.id != note.id }) }
                    }
                    .accessibilityIdentifier("ceoNotes.note")
                }
            }
            .padding(18)
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    var note = WFCEONote()
                    (note.x, note.y) = (workforce.store.doc.freeNotePlace.x, workforce.store.doc.freeNotePlace.y)
                    editing = note
                } label: { Label("Add note", systemImage: "plus") }
                .accessibilityIdentifier("ceoNotes.add")
            }
        }
        .sheet(item: $editing) { note in
            CEONoteEditor(note: note) { saved in
                var all = notes.filter { $0.id != note.id }
                if let saved {
                    if let index = notes.firstIndex(where: { $0.id == note.id }) { all.insert(saved, at: min(index, all.count)) } else { all.append(saved) }
                }
                workforce.store.setNotes(all)
            }
        }
    }
}

private struct CEONoteEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var note: WFCEONote
    /// Called with the note to keep, or nil to delete it.
    var done: (WFCEONote?) -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                TextEditor(text: $note.text)
                    .font(.ll(.body)).foregroundStyle(Color.black.opacity(0.85))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(CEONotesPhoneView.colour(note.hex), in: RoundedRectangle(cornerRadius: 8))
                    .frame(minHeight: 180, maxHeight: 280)
                    .accessibilityIdentifier("ceoNotes.text")
                HStack(spacing: 12) {
                    ForEach(WFCEONote.colours, id: \.name) { colour in
                        Button { note.color = colour.name } label: {
                            Circle().fill(CEONotesPhoneView.colour(colour.hex)).frame(width: 30, height: 30)
                                .overlay(Circle().strokeBorder(Color.primary.opacity(note.color == colour.name ? 0.8 : 0.15), lineWidth: note.color == colour.name ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(colour.name.capitalized)
                    }
                }
                Button("Delete note", role: .destructive) { done(nil); dismiss() }
                Spacer()
            }
            .padding(18)
            .navigationTitle("Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        note.text = String(note.text.prefix(WFCEONote.textLimit))
                        note.at = Date()
                        done(note)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: Workforce

/// Workforce ▸ Teams (spec section 18): every team with how it works and who leads it.
struct TeamsPhoneView: View {
    @Environment(Workforce.self) private var workforce
    @State private var editing: WFTeamRecord?
    @State private var problem = ""

    private var doc: WorkforceDoc { workforce.store.doc }

    var body: some View {
        List {
            Section {
                ForEach(doc.allTeams) { team in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(team.name).font(.ll(.callout, .semibold))
                            Spacer()
                            if team.kind == .own {
                                Button("Edit") { editing = doc.teams.first { $0.id == team.id } }.font(.ll(.caption))
                            }
                        }
                        Text("\(team.memberIds.count) member\(team.memberIds.count == 1 ? "" : "s")" + (doc.member(team.leadId).map { " · Lead: \($0.displayName)" } ?? ""))
                            .font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                        Picker("How \(team.name) works", selection: Binding(get: { team.mode }, set: { workforce.store.setMode($0, forTeam: team.id) })) {
                            ForEach(WFMode.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("teams.team.\(team.name)")
                }
            } footer: {
                Text("A department of the org chart is a team by itself. Add a team of your own for work that crosses departments.")
            }
            .listRowBackground(Theme.card)
            Section {
                Button { editing = WFTeamRecord(name: "") } label: { Label("Add team", systemImage: "plus") }
                    .accessibilityIdentifier("teams.add")
            }
            .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
        .sheet(item: $editing) { team in TeamPhoneEditor(team: team, isNew: !doc.teams.contains { $0.id == team.id }) }
    }
}

private struct TeamPhoneEditor: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    @State var team: WFTeamRecord
    var isNew: Bool
    @State private var problem = ""

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Name", text: $team.name) } footer: { if !problem.isEmpty { Text(problem).foregroundStyle(.red) } }
                Section("Members") {
                    ForEach(workforce.store.doc.members) { member in
                        Toggle(member.displayName, isOn: Binding(get: { team.memberIds.contains(member.id) }, set: { on in
                            if on { team.memberIds.append(member.id) } else { team.memberIds.removeAll { $0 == member.id } }
                        }))
                    }
                }
                Section("How it works") {
                    Picker("Type", selection: $team.mode) { ForEach(WFMode.allCases) { Text($0.title).tag($0) } }
                    Picker("Lead", selection: Binding(get: { team.leadId ?? "" }, set: { team.leadId = $0.isEmpty ? nil : $0 })) {
                        Text("Chosen by the app").tag("")
                        ForEach(workforce.store.doc.members.filter { $0.isAgent && team.memberIds.contains($0.id) }) { Text($0.displayName).tag($0.id) }
                    }
                }
                if !isNew { Section { Button("Delete team", role: .destructive) { workforce.store.deleteTeam(team.id); dismiss() } } }
            }
            .navigationTitle(isNew ? "New team" : team.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { if let why = workforce.store.save(team) { problem = why } else { dismiss() } }
                }
            }
        }
    }
}

// MARK: Workflows

/// Whether a run belongs to a workflow: a scheduled job, the onboarding or the re-training.
private func isWorkflowRun(_ run: WFRun) -> Bool { run.origin == "schedule" || run.origin == WFOnboarding.origin || run.origin == WFTraining.origin }

/// Workflows ▸ Workflows: the onboarding every agent goes through, then every scheduled workflow with its
/// state, its next run and how its last run ended. A row opens the workflow's steps and executions.
struct WorkflowsPhoneView: View {
    @Environment(Workforce.self) private var workforce

    private var doc: WorkforceDoc { workforce.store.doc }

    var body: some View {
        let onboardings = workforce.store.topLevelRuns.filter { $0.origin == WFOnboarding.origin }
        let jobs = doc.members.filter(\.isAgent).flatMap { agent in agent.schedules.map { (agent, $0) } }
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                WFHeader("Agent workflow")
                NavigationLink { OnboardingPhoneView() } label: {
                    row("Agent onboarding", ["Built in · \(WFOnboarding.line(doc))",
                                             onboardings.first.map { "\(onboardings.count) execution\(onboardings.count == 1 ? "" : "s") · last \($0.startedAt.formatted(date: .abbreviated, time: .shortened))" } ?? "No execution yet"],
                        symbol: "book", mark: onboardings.first?.status)
                }
                .buttonStyle(.plain).accessibilityIdentifier("workflows.onboarding")
                .padding(.horizontal, 14)
                .background(Theme.card, in: Theme.cardShape)
                let trainings = workforce.store.topLevelRuns.filter { $0.origin == WFTraining.origin }
                NavigationLink { TrainingPhoneView() } label: {
                    row(WFTraining.name, ["Built in · \(WFTraining.line(doc, now: Date()))",
                                          trainings.first.map { "\(trainings.count) execution\(trainings.count == 1 ? "" : "s") · last \($0.startedAt.formatted(date: .abbreviated, time: .shortened))" } ?? "No execution yet"],
                        symbol: "arrow.triangle.2.circlepath", mark: trainings.first?.status)
                }
                .buttonStyle(.plain).accessibilityIdentifier("workflows.retraining")
                .padding(.horizontal, 14)
                .background(Theme.card, in: Theme.cardShape)

                WFHeader("Scheduled workflows (\(jobs.count))").padding(.top, 12)
                if jobs.isEmpty {
                    Text("No scheduled workflows yet. Add a job under Routines, Scheduled Jobs: it appears here with its steps and every execution.")
                        .font(.ll(.callout)).foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardSurface()
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(jobs.enumerated()), id: \.element.1.id) { index, job in
                            let (agent, schedule) = job
                            let runs = workforce.store.topLevelRuns.filter { $0.origin == "schedule" && $0.memberId == agent.id && $0.input == schedule.prompt }
                            let active = schedule.enabled && agent.enabled
                            if index > 0 { Divider() }
                            NavigationLink { WorkflowPhoneView(agentID: agent.id, scheduleID: schedule.id) } label: {
                                row(schedule.name.isEmpty ? "Untitled job" : schedule.name,
                                    ["\(agent.displayName) · \(active ? "Active" : "Paused")" + (active ? (WFScheduleMath.nextRun(schedule, after: Date()).map { " · next \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "") : ""),
                                     runs.first.map { "\(runs.count) execution\(runs.count == 1 ? "" : "s") · last \($0.startedAt.formatted(date: .abbreviated, time: .shortened))" } ?? "No execution yet"],
                                    symbol: "arrow.triangle.branch", mark: runs.first?.status)
                            }
                            .buttonStyle(.plain).accessibilityIdentifier("workflows.job.\(schedule.name)")
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(Theme.card, in: Theme.cardShape)
                }
            }
            .padding(18)
        }
    }

    private func row(_ title: String, _ details: [String], symbol: String, mark: WFRun.Status?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Theme.accent).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ll(.callout, .semibold)).foregroundStyle(.primary).lineLimit(1)
                ForEach(details, id: \.self) { Text($0).font(.ll(.caption)).foregroundStyle(Theme.secondaryText).lineLimit(2) }
            }
            Spacer(minLength: 0)
            if let mark {
                switch mark {
                case .running: ProgressView().controlSize(.small)
                case .succeeded: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.calendarMissed)
                }
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.faintText)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

/// Workflows ▸ Executions: every run, newest first. "Workflows" keeps to the runs of scheduled workflows and
/// the onboarding; "All" adds the tasks you gave by hand.
struct ExecutionsPhoneView: View {
    @Environment(Workforce.self) private var workforce
    @State private var everything = false

    var body: some View {
        let all = workforce.store.topLevelRuns
        let runs = everything ? all : all.filter(isWorkflowRun)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Show", selection: $everything) {
                    Text("Workflows").tag(false)
                    Text("All").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden()
                .accessibilityIdentifier("executions.scope")
                HStack(spacing: 14) {
                    count("Running", runs.filter { $0.status == .running }.count, Theme.accent)
                    count("Done", runs.filter { $0.status == .succeeded }.count, .green)
                    count("Failed", runs.filter { $0.status == .failed }.count, Theme.calendarMissed)
                }
                if runs.isEmpty {
                    Text(everything ? "Executions appear here: every task and scheduled workflow an agent has worked on, with each step."
                                    : "No workflow has run on this device yet. A scheduled workflow appears here each time it runs. Choose All to see the tasks you gave by hand.")
                        .font(.ll(.callout)).foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardSurface()
                } else {
                    VStack(spacing: 0) {
                        ForEach(runs) { run in
                            NavigationLink(value: WFRunLink(id: run.id)) { WFRunRow(run: run) }.buttonStyle(.plain)
                            if run.id != runs.last?.id { Divider() }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(Theme.card, in: Theme.cardShape)
                }
            }
            .padding(18)
        }
    }

    private func count(_ title: String, _ value: Int, _ colour: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(colour).frame(width: 8, height: 8)
            Text("\(title) \(value)").font(.ll(.caption, .semibold)).foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The numbered boxes of a flow, one under the other.
struct FlowStepsPhoneView: View {
    var steps: [WFWorkflowStep]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(index + 1)").font(.ll(.caption, .bold)).foregroundStyle(Theme.secondaryText)
                        .frame(width: 24, height: 24).overlay(Circle().strokeBorder(Theme.faintText.opacity(0.5)))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.title).font(.ll(.callout, .semibold))
                        ForEach(step.points, id: \.self) { Text("• \($0)").font(.ll(.caption)).foregroundStyle(Theme.secondaryText) }
                        ForEach(step.decisions, id: \.question) { Text("• \($0.question) \($0.action)").font(.ll(.caption)).foregroundStyle(Theme.secondaryText) }
                    }
                    Spacer(minLength: 0)
                }
                .cardSurface(padding: 12)
            }
        }
    }
}

/// Agent onboarding (spec section 29): the five boxes, and every agent with its status.
struct OnboardingPhoneView: View {
    @Environment(Workforce.self) private var workforce

    private var doc: WorkforceDoc { workforce.store.doc }

    private func state(_ member: WFMember) -> WFOnboarding.State {
        WFOnboarding.state(member, doc: doc, running: workforce.store.runs.contains { $0.origin == WFOnboarding.origin && $0.memberId == member.id && $0.status == .running })
    }

    var body: some View {
        let agents = doc.members.filter { $0.isAgent && !$0.isOutside }
        let runs = workforce.store.topLevelRuns.filter { $0.origin == WFOnboarding.origin }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Every agent reads the company before it works: the profile, the Company Ontology and what you told all agents. It then confirms and gets the badge Onboarded.")
                    .font(.ll(.callout)).foregroundStyle(Theme.secondaryText)
                FlowStepsPhoneView(steps: WFOnboarding.steps(doc))
                WFHeader("Agents")
                VStack(spacing: 0) {
                    ForEach(agents) { agent in
                        let state = state(agent)
                        HStack(spacing: 10) {
                            WFAvatar(member: agent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(agent.displayName).font(.ll(.callout, .semibold))
                                Text("\(agent.enabled ? "Active" : "Stopped") · \(WFOnboarding.label(state))")
                                    .font(.ll(.caption)).foregroundStyle(state == .confirmed && agent.enabled ? Color.green : agent.enabled ? Theme.secondaryText : Color.red)
                            }
                            Spacer(minLength: 0)
                            Button(agent.onboardedAt == nil ? "Onboard" : "Again") { workforce.engine.onboard(agent) }
                                .llButton().disabled(state == .running || !agent.enabled)
                                .accessibilityIdentifier("onboarding.start.\(agent.displayName)")
                        }
                        .padding(.vertical, 10)
                        if agent.id != agents.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 14)
                .background(Theme.card, in: Theme.cardShape)
                if !workforce.store.settings.runsAgentsHere {
                    Text("Agents run on your Mac. Onboarding started here runs on this device only when “Run agents on this device” is on in Settings.")
                        .font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                }
                WFHeader("Executions (\(runs.count))")
                if runs.isEmpty {
                    Text("No agent has been onboarded on this device yet.").font(.ll(.callout)).foregroundStyle(Theme.secondaryText)
                } else {
                    VStack(spacing: 0) {
                        ForEach(runs.prefix(20)) { run in
                            NavigationLink(value: WFRunLink(id: run.id)) { WFRunRow(run: run) }.buttonStyle(.plain)
                            if run.id != runs.prefix(20).last?.id { Divider() }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(Theme.card, in: Theme.cardShape)
                }
            }
            .padding(18)
        }
        .background(Theme.bg)
        .navigationTitle("Agent onboarding")
    }
}

/// Ontology re-training (spec section 79): the boxes, every agent with where it stands, and the runs.
/// The day and the switch are changed in the desktop app, which runs it.
struct TrainingPhoneView: View {
    @Environment(Workforce.self) private var workforce

    private var doc: WorkforceDoc { workforce.store.doc }

    var body: some View {
        let agents = doc.members.filter(WFTraining.takesPart), plan = doc.ontologyTraining
        let runs = workforce.store.topLevelRuns.filter { $0.origin == WFTraining.origin }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(WFTraining.lead).font(.ll(.callout)).foregroundStyle(Theme.secondaryText)
                Text("\(plan.on ? "On: day \(plan.day) of every month at \(WFTraining.hour):00." : "Off.") You change this in the desktop app.")
                    .font(.ll(.callout, .semibold))
                FlowStepsPhoneView(steps: WFTraining.steps(doc))
                WFHeader("Agents")
                VStack(spacing: 0) {
                    ForEach(agents) { agent in
                        let state = workforce.retraining(agent)
                        HStack(spacing: 10) {
                            WFAvatar(member: agent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(agent.displayName).font(.ll(.callout, .semibold))
                                Text(state == .none ? WFTraining.learned(agent).map { "Last learned \(WFTraining.words($0))" } ?? "Not onboarded" : WFTraining.label(state))
                                    .font(.ll(.caption)).foregroundStyle(state == .missed ? Color.red : state == .trained ? Color.green : Theme.secondaryText)
                            }
                            Spacer(minLength: 0)
                            Button(WFTraining.trainNow) { workforce.engine.retrain(agent) }
                                .llButton().disabled(state == .running || !agent.enabled)
                                .accessibilityIdentifier("retraining.start.\(agent.displayName)")
                        }
                        .padding(.vertical, 10)
                        if agent.id != agents.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 14)
                .background(Theme.card, in: Theme.cardShape)
                WFHeader("Executions (\(runs.count))")
                if runs.isEmpty {
                    Text("No agent has been re-trained on this device yet.").font(.ll(.callout)).foregroundStyle(Theme.secondaryText)
                } else {
                    VStack(spacing: 0) {
                        ForEach(runs.prefix(20)) { run in
                            NavigationLink(value: WFRunLink(id: run.id)) { WFRunRow(run: run) }.buttonStyle(.plain)
                            if run.id != runs.prefix(20).last?.id { Divider() }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(Theme.card, in: Theme.cardShape)
                }
            }
            .padding(18)
        }
        .background(Theme.bg)
        .navigationTitle(WFTraining.name)
    }
}

/// One scheduled workflow (spec section 27): its trigger, its steps and its latest runs.
struct WorkflowPhoneView: View {
    @Environment(Workforce.self) private var workforce
    var agentID: String
    var scheduleID: String

    var body: some View {
        let agent = workforce.store.doc.member(agentID), schedule = agent?.schedules.first { $0.id == scheduleID }
        ScrollView {
            if let agent, let schedule {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text(schedule.enabled && agent.enabled ? "Active" : "Paused").font(.ll(.caption, .bold))
                            .foregroundStyle(schedule.enabled && agent.enabled ? Color.green : Theme.secondaryText)
                        Spacer()
                        Button(schedule.enabled ? "Pause" : "Resume") { var changed = schedule; changed.enabled.toggle(); workforce.store.saveJob(changed, for: agent.id) }.llButton()
                        Button("Run now") { _ = workforce.engine.start(agent, input: schedule.prompt, origin: "schedule", job: schedule.id) }
                            .llButton(prominent: true).disabled(!agent.enabled || !workforce.store.settings.consented)
                    }
                    FlowStepsPhoneView(steps: [WFWorkflowStep(title: "Trigger", points: [WFScheduleMath.nextRun(schedule, after: Date()).map { "Next run: \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "No next run"])]
                                       + WFWorkflow.boxes(schedule.prompt, agent: agent.displayName)
                                       + [WFWorkflowStep(title: "Report to the CEO", points: ["The answer appears in CEO Update"])])
                    let runs = workforce.store.topLevelRuns.filter { $0.job == schedule.id || ($0.job == nil && $0.origin == "schedule" && $0.memberId == agent.id && $0.input == schedule.prompt) }.prefix(10)
                    if !runs.isEmpty {
                        WFHeader("Execution")
                        VStack(spacing: 0) {
                            ForEach(Array(runs)) { run in
                                NavigationLink(value: WFRunLink(id: run.id)) { WFRunRow(run: run) }.buttonStyle(.plain)
                                if run.id != runs.last?.id { Divider() }
                            }
                        }
                        .padding(.horizontal, 14)
                        .background(Theme.card, in: Theme.cardShape)
                    }
                }
                .padding(18)
            } else {
                Text("This workflow was deleted.").foregroundStyle(Theme.secondaryText).padding(18)
            }
        }
        .background(Theme.bg)
        .navigationTitle(schedule?.name.isEmpty == false ? schedule!.name : "Workflow")
    }
}

// MARK: Schedules

/// Schedules ▸ Scheduled jobs: every agent's jobs in one list.
struct JobsPhoneView: View {
    @Environment(Workforce.self) private var workforce
    @State private var editing: Editing?

    private struct Editing: Identifiable { var id: String { schedule.id }; var memberID: String; var schedule: WFSchedule }
    private var agents: [WFMember] { workforce.store.doc.members.filter(\.isAgent) }

    var body: some View {
        List {
            Section {
                if agents.allSatisfy({ $0.schedules.isEmpty }) {
                    Text("No scheduled jobs yet. Try a morning brief: every day at 7:00, “List today's appointments and the three tasks that matter most.”")
                        .font(.ll(.callout)).foregroundStyle(Theme.secondaryText)
                }
                ForEach(agents) { agent in
                    ForEach(agent.schedules) { schedule in
                        HStack {
                            Button { editing = Editing(memberID: agent.id, schedule: schedule) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(schedule.name.isEmpty ? "Untitled job" : schedule.name).font(.ll(.callout, .semibold)).foregroundStyle(.primary)
                                    Text(agent.displayName + (schedule.enabled && agent.enabled ? (WFScheduleMath.nextRun(schedule, after: Date()).map { " · Next \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "") : " · Paused"))
                                        .font(.ll(.caption)).foregroundStyle(Theme.secondaryText).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Toggle("\(schedule.name) on", isOn: Binding(get: { schedule.enabled }, set: { on in
                                var changed = schedule; changed.enabled = on; workforce.store.saveJob(changed, for: agent.id)
                            }))
                            .labelsHidden()
                        }
                    }
                }
            } footer: {
                Text("Jobs start on the device that runs your agents, usually your Mac, while LahLah OPC is open there.")
            }
            .listRowBackground(Theme.card)
            if let first = workforce.store.doc.coordinator ?? agents.first {
                Section {
                    Button { editing = Editing(memberID: first.id, schedule: WFSchedule()) } label: { Label("New scheduled job", systemImage: "plus") }
                        .accessibilityIdentifier("jobs.add")
                }
                .listRowBackground(Theme.card)
            }
        }
        .scrollContentBackground(.hidden)
        .sheet(item: $editing) { job in
            WFScheduleEditor(schedule: job.schedule, agents: agents, agentID: job.memberID) { saved, agentID in
                if let saved {
                    if let agentID, agentID != job.memberID { workforce.store.deleteJob(saved.id) }
                    workforce.store.saveJob(saved, for: agentID ?? job.memberID)
                } else { workforce.store.deleteJob(job.schedule.id) }
            }
        }
    }
}

// MARK: Settings

/// Settings: the app's own pages first, then models, keys, connectors and skills.
struct SettingsPhoneView: View {
    @Environment(AppNavigator.self) private var navigator

    var body: some View {
        WFSetupView(showsCompany: false, top: AnyView(
            Section("This app") {
                NavigationLink("Reminders and appearance") { RemindersSettingsView() }
                    .accessibilityIdentifier("settings.app")
                AppLockRow()
                AgentAlertsRow()
                ForEach([AppNavigator.More.archive, .feedback, .about]) { page in
                    Button { navigator.more = page } label: { Label(page.title, systemImage: page.symbol) }
                }
                AppVersionRows()
            }
        ))
    }
}
