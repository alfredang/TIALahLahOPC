import SwiftUI

/// Hub and spoke, Kanban or A2A, as a switch.
struct WFModePicker: View {
    @Binding var mode: WFMode

    var body: some View {
        #if os(macOS)
        LLSegmented(options: WFMode.allCases.map { ($0, $0.title) }, selection: $mode).accessibilityIdentifier("workforce.mode")
        #else
        Picker("How the team works", selection: $mode) { ForEach(WFMode.allCases) { Text($0.title).tag($0) } }
            .pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("workforce.mode")
        #endif
    }
}

/// Give a task to the whole company or a team (spec section 18). The team's own structure is picked
/// unless another is chosen for this task alone.
struct WFComposer: View {
    @Environment(Workforce.self) private var workforce
    /// The run it started, or nil when it became a card on the board.
    var onSent: (String?) -> Void
    @State private var task = ""
    @AppStorage("workforce.composer.team") private var teamID = WFTeam.everyoneID
    /// One agent the task goes to directly, instead of a team.
    @AppStorage("workforce.composer.agent") private var agentID = ""
    @State private var picked: WFMode?
    @State private var target = ""
    @State private var showingConsent = false
    @FocusState private var composing: Bool
    /// The project the task belongs to (spec section 20); none by default.
    @State private var projectID: String

    init(project: String = "", onSent: @escaping (String?) -> Void) {
        self.onSent = onSent
        _projectID = State(initialValue: project)
    }

    private var doc: WorkforceDoc { workforce.store.doc }

    @ViewBuilder private var projectMenu: some View {
        if !doc.openProjects.isEmpty {
            Picker("Project", selection: $projectID) {
                Text("No project").tag("")
                ForEach(doc.openProjects) { Text($0.name).tag($0.id) }
            }
            .fixedSize()
            .accessibilityIdentifier("workforce.composer.project")
        }
    }

    var body: some View {
        let team = doc.team(teamID), lead = doc.member(team.leadId), peopleOnly = !team.isEveryone && lead == nil
        let alone = doc.member(agentID).flatMap { $0.enabled ? $0 : nil }
        let mode: WFMode = alone.map { $0.isAgent ? WFMode.a2a : .kanban } ?? (peopleOnly ? .kanban : picked ?? team.mode)
        let members = doc.members(of: team).filter(\.enabled)
        VStack(alignment: .leading, spacing: 12) {
            TextField(alone.map { "What should \($0.displayName) do?" } ?? "What should the team do?", text: $task, axis: .vertical)
                .lineLimit(2...8)
                .textFieldStyle(.plain)
                .focused($composing)
                .accessibilityIdentifier("workforce.composer")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { teamMenu(team, alone); if alone == nil { structure(mode, peopleOnly) }; projectMenu }
                VStack(alignment: .leading, spacing: 10) { teamMenu(team, alone); if alone == nil { structure(mode, peopleOnly) }; projectMenu }
            }
            HStack(spacing: 10) {
                if let alone {
                    note(alone.isAgent ? "Goes to \(alone.displayName) alone" : "Goes on \(alone.displayName)'s list, on the board")
                } else {
                switch mode {
                case .hub:
                    note(lead.map { "Goes to \($0.displayName), who hands out the parts" } ?? "Add an AI agent first")
                case .a2a:
                    Picker("To", selection: $target) {
                        Text(lead.map { "\($0.displayName) (lead)" } ?? "The lead").tag("")
                        ForEach(members.filter { $0.isAgent && $0.id != lead?.id }) { Text($0.displayName).tag($0.id) }
                    }
                    .fixedSize()
                case .kanban:
                    Picker("Card for", selection: $target) {
                        Text(lead.map { "\($0.displayName) decides" } ?? doc.firstPerson(of: team).map { "\($0.displayName) (first in the team)" } ?? "No one yet").tag("")
                        ForEach(members) { Text($0.displayName).tag($0.id) }
                    }
                    .fixedSize()
                }
                }
                Spacer(minLength: 0)
                Button { send(mode) } label: {
                    Label(mode == .kanban ? "Add card" : "Send", systemImage: mode == .kanban ? "plus" : "paperplane.fill")
                }
                .llButton(prominent: true)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Send (⌘Return)")
                .disabled(task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (alone == nil && mode != .kanban && lead == nil))
                .accessibilityIdentifier("workforce.send")
            }
            // Hub and spoke is explained by who the task goes to, above.
            let changed = picked != nil && picked != team.mode && !peopleOnly
            if alone == nil, peopleOnly || mode != .hub || changed {
                HStack(spacing: 8) {
                    if peopleOnly { note("This team has no AI agent, so its tasks go on the board.") } else if mode != .hub { note(mode.blurb) }
                    if changed {
                        Button("Make this the team's default") { workforce.store.setMode(mode, forTeam: team.id); picked = nil }
                            .buttonStyle(.borderless).font(.ll(.footnote)).fixedSize()
                    }
                }
            }
        }
        .cardSurface()
        // Another team brings its own structure and people.
        .onChange(of: teamID) { (picked, target) = (nil, "") }
        .onChange(of: agentID) { (picked, target) = (nil, "") }
        .sheet(isPresented: $showingConsent) { WFConsentSheet { send(mode) } }
        // "Make it a task" on a CEO note leaves its text here (spec section 25).
        .onAppear {
            if let draft = UserDefaults.standard.string(forKey: "workforce.composer.draft"), !draft.isEmpty {
                task = draft
                UserDefaults.standard.removeObject(forKey: "workforce.composer.draft")
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.ll(.footnote)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
    }

    /// A team, or one agent.
    private func teamMenu(_ team: WFTeam, _ alone: WFMember?) -> some View {
        let agents = doc.members.filter { $0.isAgent && $0.enabled }, people = doc.members.filter { !$0.isAgent && $0.enabled }
        return Picker("Assign to", selection: Binding(get: { alone.map { "agent:\($0.id)" } ?? team.id }, set: { picked in
            if picked.hasPrefix("agent:") { agentID = String(picked.dropFirst(6)) } else { (agentID, teamID) = ("", picked) }
        })) {
            Section("Teams") { ForEach(doc.allTeams) { Text($0.name).tag($0.id) } }
            if !agents.isEmpty { Section("Agents") { ForEach(agents) { Text($0.displayName).tag("agent:\($0.id)") } } }
            if !people.isEmpty { Section("People") { ForEach(people) { Text($0.displayName).tag("agent:\($0.id)") } } }
        }
        .fixedSize()
        .accessibilityIdentifier("workforce.composer.team")
    }

    private func structure(_ mode: WFMode, _ peopleOnly: Bool) -> some View {
        WFModePicker(mode: Binding(get: { mode }, set: { (picked, target) = ($0, "") })).disabled(peopleOnly)
    }

    private func send(_ mode: WFMode) {
        let text = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // A card can wait on the board; a run needs the notice agreed first.
        if mode != .kanban, !workforce.store.settings.consented { showingConsent = true; return }
        // One member alone: an agent starts at once, a person gets a card.
        let alone = doc.member(agentID).flatMap { $0.enabled ? $0 : nil }
        let project = projectID.isEmpty ? nil : projectID
        let run = alone.map { workforce.engine.submit(text, to: $0.id, team: WFTeam.everyoneID, mode: $0.isAgent ? .a2a : .kanban, project: project) }
            ?? workforce.engine.submit(text, to: target.isEmpty ? nil : target, team: teamID, mode: picked, project: project)
        (task, target, picked, composing) = ("", "", nil, false)
        onSent(run)
    }
}

/// The cards of every team, or of one.
struct WFBoardView: View {
    @Environment(Workforce.self) private var workforce
    /// The notice opened from the board, which sends nothing by itself.
    @State private var reviewingConsent = false
    @State private var editingCard: WFCard?
    /// Nil shows the cards of every team.
    @State private var teamID: String?
    @Namespace private var slide
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(team: String? = nil) { _teamID = State(initialValue: team) }

    var body: some View {
        let doc = workforce.store.doc, used = Set(doc.cards.map { $0.teamId ?? "" })
        let teams = doc.allTeams.filter { used.contains($0.id) || $0.mode == .kanban }
        let shown = doc.cards.filter { teamID == nil || ($0.teamId ?? "") == teamID }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if teams.count > 1 {
                    Picker("Team", selection: $teamID) {
                        Text("All teams").tag(String?.none)
                        ForEach(teams) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .fixedSize()
                }
                Spacer(minLength: 0)
                #if os(iOS)
                if !workforce.store.settings.runsAgentsHere {
                    Text("Agents run on your Mac").font(.ll(.caption)).foregroundStyle(Theme.faintText).fixedSize()
                }
                #endif
            }
            #if os(macOS)
            if !workforce.store.settings.runsAgentsHere {
                Text("Agents are switched off on this Mac, so cards wait. Turn on “Run agents on this Mac” in \(WFPlace.settings).")
                    .font(.ll(.footnote)).foregroundStyle(Theme.secondaryText)
            } else if !workforce.store.settings.consented {
                HStack(spacing: 6) {
                    Text("Cards wait until you agree to send tasks to your model provider.").foregroundStyle(Theme.secondaryText)
                    Button("Review and agree") { reviewingConsent = true }.buttonStyle(.link)
                }
                .font(.ll(.footnote))
            }
            #endif
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(WFCardStatus.allCases) { status in
                        column(status, shown.filter { $0.status == status }.sorted { $0.updatedAt > $1.updatedAt }, doc)
                    }
                }
            }
            .scrollIndicators(.hidden)
            // A card slides to its new column when its status changes.
            .animation(reduceMotion ? nil : .snappy(duration: 0.45), value: doc.cards.map { "\($0.id)\($0.status.rawValue)" })
        }
        .sheet(isPresented: $reviewingConsent) { WFConsentSheet() }
        .background { Color.clear.sheet(item: $editingCard) { WFCardEditor(card: $0) } }
        .accessibilityIdentifier("workforce.board")
    }

    private func column(_ status: WFCardStatus, _ cards: [WFCard], _ doc: WorkforceDoc) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(status.color).frame(width: 8, height: 8)
                Text(status.title).font(.ll(.subheadline, .semibold))
                Text("\(cards.count)").font(.ll(.caption)).foregroundStyle(Theme.faintText)
                Spacer(minLength: 0)
            }
            ForEach(cards) { card in
                Button { editingCard = card } label: { WFCardTile(card: card, doc: doc) }
                    .buttonStyle(.plain)
                    .matchedGeometryEffect(id: card.id, in: slide)
                    #if os(macOS)
                    .draggable(card.id)
                    #endif
            }
            if cards.isEmpty {
                Text("No cards").font(.ll(.caption)).foregroundStyle(Theme.faintText).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
            }
        }
        .frame(width: 210, alignment: .topLeading)
        .padding(12)
        .background(Theme.card.opacity(0.6), in: Theme.rowShape)
        #if os(macOS)
        .dropDestination(for: String.self) { ids, _ in ids.first.map { workforce.store.moveCard($0, to: status) } ?? false }
        #endif
        .accessibilityIdentifier("workforce.column.\(status.rawValue)")
    }
}

/// The department of a member: typed, or picked from those in use. One department is one team.
struct WFDepartmentField: View {
    @Environment(Workforce.self) private var workforce
    @Binding var department: String

    var body: some View {
        let used = workforce.store.doc.departments
        HStack(spacing: 8) {
            TextField("Department", text: $department, prompt: Text("Such as Marketing")).accessibilityIdentifier("workforce.member.department")
            if !used.isEmpty {
                Menu {
                    ForEach(used, id: \.self) { name in Button(name) { department = name } }
                    if !department.isEmpty { Divider(); Button("No department") { department = "" } }
                } label: { Image(systemName: "chevron.up.chevron.down").font(.system(size: 11)) }
                    #if os(macOS)
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    #endif
                    .fixedSize()
                    .accessibilityLabel("Departments in use")
            }
        }
    }
}
