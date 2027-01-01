import SwiftUI

/// Company Setting ▸ Agents: the company's default tools and skills (spec section 69).
struct WFDefaultsSection: View {
    private var workforce = Workforce.shared
    private static let builtin = [("planner", "Planner"), ("board", "Team board")]

    init() {}

    private struct Entry: Identifiable {
        var id: String
        var list: WFAllowList
        var name: String
        var key: String { "\(list)|\(id)" }
    }

    private var all: [Entry] {
        let doc = workforce.store.doc
        return Self.builtin.map { Entry(id: $0.0, list: .builtin, name: $0.1) }
            + doc.connectors.map { Entry(id: $0.id, list: .connectors, name: $0.name) }
            + doc.skills.filter { !$0.isLearned }.map { Entry(id: $0.id, list: .skills, name: "Skill: \($0.name)") }
    }

    var body: some View {
        let doc = workforce.store.doc
        let on = all.filter { doc.isDefault($0.id, in: $0.list) }, rest = all.filter { !doc.isDefault($0.id, in: $0.list) }
        Section {
            if on.isEmpty { Text("No defaults. Each agent has only what is on its own list.").foregroundStyle(Theme.secondaryText) }
            ForEach(on, id: \.key) { entry in
                HStack {
                    Text(entry.name)
                    Spacer()
                    Button("Remove") { workforce.store.update { $0.setDefault(entry.id, in: entry.list, false) } }
                        .buttonStyle(.borderless).accessibilityIdentifier("workforce.defaults.remove.\(entry.name)")
                }
            }
            if !rest.isEmpty {
                Menu("Add to the defaults") {
                    ForEach(rest, id: \.key) { entry in
                        Button(entry.name) { workforce.store.update { $0.setDefault(entry.id, in: entry.list, true) } }
                    }
                }
                .accessibilityIdentifier("workforce.defaults.add")
            }
        } header: { Text("Default tools and skills") } footer: {
            Text("Every agent has these, switched on. Switch one off for a single agent on its page, under Tools & Skills.")
        }
    }
}

/// Company Setting ▸ Agents: the agents that resigned, the newest first (spec section 70).
struct WFResignedSection: View {
    private var workforce = Workforce.shared

    init() {}

    var body: some View {
        let resigned = workforce.store.doc.resigned
        if !resigned.isEmpty {
            Section("Resigned agents") {
                ForEach(Array(resigned.reversed().enumerated()), id: \.offset) { _, agent in
                    Text(agent.line).foregroundStyle(Theme.secondaryText)
                }
            }
        }
    }
}
