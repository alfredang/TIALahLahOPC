import SwiftUI

/// The dialog New group chat (spec section 60): a name, the agents and the lead. Start chat makes a team of the CEO's
/// own, by the same operation as Create team, and the panel opens on it with a new chat.
struct WFGroupChatSheet: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var ticked: [String] = []
    @State private var chosen = ""
    @State private var problem: String?

    var body: some View {
        let agents = workforce.store.doc.assistants
        let lead = WFAssistant.groupLead(ticked: ticked, chosen: chosen)
        WFSheet(title: WFAssistant.groupTitle, saveTitle: WFAssistant.groupStart, canSave: true, height: 520, save: start) {
            Section {
                TextField("Name", text: $name).accessibilityIdentifier("groupChat.name")
                Picker("Lead", selection: Binding(get: { lead }, set: { chosen = $0 })) {
                    if ticked.isEmpty { Text("The first agent you tick").tag("") }
                    ForEach(agents.filter { ticked.contains($0.id) }) { Text($0.displayName).tag($0.id) }
                }
                .disabled(ticked.isEmpty)
                .accessibilityIdentifier("groupChat.lead")
            } footer: {
                Text(problem ?? "The lead answers you and hands parts to the others. You see what each one answered.")
                    .foregroundStyle(problem == nil ? LL.muted : LL.danger)
            }
            Section("Agents") {
                ForEach(agents) { agent in
                    Toggle(isOn: Binding(get: { ticked.contains(agent.id) }, set: { on in
                        ticked.removeAll { $0 == agent.id }
                        if on { ticked.append(agent.id) }
                        problem = nil
                    })) { Text(WorkforceEngine.label(agent)) }
                }
            }
        }
        .onAppear { if name.isEmpty { name = WFAssistant.groupChatName(taken: workforce.store.doc.allTeams.map(\.name)) } }
    }

    private func start() {
        if let wrong = WFAssistant.groupChatCheck(name: name, ticked: ticked) { problem = wrong; return }
        guard !WFAssistantPanel.busy else { problem = "Wait for the answer that is being made, then start the chat."; return }
        // The same group chat is there already (a sample company brings one): it is opened, not made twice (spec section 71).
        if let there = WFAssistant.sameGroupChat(workforce.store.doc.teams, name: name, ticked: ticked, chosen: chosen) {
            WFAssistantPanel.open(WFAssistant.teamPrefix + there)
            dismiss()
            return
        }
        let record = WFAssistant.groupChat(name: name, ticked: ticked, chosen: chosen)
        problem = workforce.store.save(record)
        guard problem == nil else { return }
        WFAssistantPanel.open(WFAssistant.teamPrefix + record.id)
        dismiss()
    }
}
