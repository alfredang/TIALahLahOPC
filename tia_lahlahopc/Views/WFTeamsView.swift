import SwiftUI

/// Teams: the departments and branches of the org chart, and the ones the owner makes. Each has a lead and
/// a structure of its own, which a task given to it follows (spec section 18).
struct WFTeamsView: View {
    @Environment(Workforce.self) private var workforce
    @State private var editing: WFTeamRecord?
    @State private var deleting: WFTeam?

    var body: some View {
        let doc = workforce.store.doc
        VStack(spacing: 0) {
            LLPageHeader(title: "Teams") {
                Button { editing = WFTeamRecord(name: "") } label: { Label("Create team", systemImage: "plus") }
                    .llButton(prominent: true).accessibilityIdentifier("teams.create")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("A task can go to any team. People in the same department are a team already; set the department on a member's page. The structure is how the team works when a task does not say otherwise.")
                        .font(.ll(size: 12.5)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                    ForEach(doc.allTeams) { team in card(team, doc) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.init(top: 0, leading: 20, bottom: 16, trailing: 20))
            }
        }
        .background(Theme.bg)
        .sheet(item: $editing) { WFTeamEditor(record: $0) }
        .confirmationDialog("Delete the team \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete team", role: .destructive) { if let deleting { workforce.store.deleteTeam(deleting.id) } }
        } message: { Text("Its members stay, and its cards stay on the board.") }
    }

    private func card(_ team: WFTeam, _ doc: WorkforceDoc) -> some View {
        let members = doc.members(of: team), agents = members.filter { $0.isAgent && $0.enabled }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(team.name).font(.ll(size: 15, weight: .semibold)).foregroundStyle(LL.ink).accessibilityAddTraits(.isHeader)
                Text(kind(team)).font(.ll(size: 11, weight: .semibold)).foregroundStyle(LL.muted)
                    .padding(.horizontal, 8).padding(.vertical, 2).overlay(Capsule().strokeBorder(LL.hairlineStrong))
                Spacer(minLength: 0)
                // A team with a lead can be asked in the assistant panel (spec section 44).
                if let lead = doc.chatLead(of: team) {
                    Button { WFAssistantPanel.open(WFAssistant.choice(of: team)) } label: { Label("Chat", systemImage: "bubble.left") }
                        .llButton().help("Ask the \(team.name) team. \(lead.name) answers.")
                        .accessibilityIdentifier("team.chat.\(team.name)")
                }
                if team.kind == .own {
                    Button("Edit") { editing = doc.teams.first { $0.id == team.id } }.llButton()
                    Button("Delete") { deleting = team }.llButton()
                }
            }
            HStack(spacing: 14) {
                HStack(spacing: -7) {
                    ForEach(members.prefix(9)) { WFAvatar(member: $0, size: 28).background(LL.panel, in: Circle()).help($0.nameAndRole) }
                }
                Text(names(members)).font(.ll(size: 13)).foregroundStyle(LL.muted).lineLimit(2)
            }
            HStack(spacing: 14) {
                if agents.isEmpty {
                    Text("No AI agent, so its tasks go on the board.").font(.ll(size: 13)).foregroundStyle(LL.muted)
                } else {
                    HStack(spacing: 6) {
                        Text("Lead").font(.ll(size: 13, weight: .medium)).foregroundStyle(LL.ink)
                        LLMenu(title: "Lead of \(team.name)", options: agents.map { (Optional($0.id), $0.displayName) },
                               selection: Binding(get: { team.leadId }, set: { workforce.store.setLead($0, forTeam: team.id) }))
                    }
                    WFModePicker(mode: Binding(get: { team.mode }, set: { workforce.store.setMode($0, forTeam: team.id) }))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
        .accessibilityIdentifier("team.\(team.name)")
    }

    private func kind(_ team: WFTeam) -> String {
        switch team.kind {
        case .everyone: "Whole company"
        case .department: "Department"
        case .branch: "From the org chart"
        case .own: "Your team"
        }
    }

    private func names(_ members: [WFMember]) -> String {
        let shown = members.prefix(6).map(\.displayName).joined(separator: ", ")
        return members.isEmpty ? "No members" : members.count > 6 ? "\(shown) and \(members.count - 6) more" : shown
    }
}

private struct WFTeamEditor: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    @State var record: WFTeamRecord
    @State private var problem: String?

    var body: some View {
        let doc = workforce.store.doc, agents = doc.members.filter { record.memberIds.contains($0.id) && $0.isAgent }
        WFSheet(title: doc.teams.contains { $0.id == record.id } ? "Edit team" : "Create team", canSave: !WFGroup.clean(record.name).isEmpty && !record.memberIds.isEmpty, height: 560, save: {
            if !agents.contains(where: { $0.id == record.leadId }) { record.leadId = nil }
            problem = workforce.store.save(record)
            if problem == nil { dismiss() }
        }) {
            Section {
                TextField("Name", text: $record.name).accessibilityIdentifier("team.name")
                Picker("Lead", selection: $record.leadId) {
                    Text("Highest in the org chart").tag(String?.none)
                    ForEach(agents) { Text($0.displayName).tag(Optional($0.id)) }
                }
                Picker("Structure", selection: $record.mode) { ForEach(WFMode.allCases) { Text($0.title).tag($0) } }
            } footer: { Text(problem ?? record.mode.blurb).foregroundStyle(problem == nil ? LL.muted : LL.danger) }
            Section("Members") {
                ForEach(doc.members) { member in
                    Toggle(isOn: Binding(get: { record.memberIds.contains(member.id) }, set: { on in
                        record.memberIds.removeAll { $0 == member.id }
                        if on { record.memberIds.append(member.id) }
                    })) { Text(WorkforceEngine.label(member)) }
                }
            }
        }
    }
}
