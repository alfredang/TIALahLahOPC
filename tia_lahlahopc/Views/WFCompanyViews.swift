import SwiftUI

// The Mac's own pages for the company, its connectors and its skills. On the iPhone and iPad the same
// things are sections of one Settings page (WFSetupView).

/// The Company page: who the company is. Every agent reads this at the start of every task.
struct WFCompanyView: View {
    @State private var saved = false

    var body: some View {
        Form {
            Section {
                WFCompanyFields { saved = true }
            } header: {
                Text("Every AI agent reads this before each task, so its plans, research, products and replies fit your business. It is saved as you go, in the team file.")
                    .font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
            } footer: {
                if saved { Text("Saved. Agents use this from their next task.").foregroundStyle(LL.ok).accessibilityIdentifier("workforce.company.saved") }
            }
            .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .formStyle(.grouped)
    }
}

/// The Connectors page: remote MCP servers whose tools the agents can use.
struct WFConnectorsView: View {
    @Environment(Workforce.self) private var workforce
    @State private var editing: WFConnector?
    @State private var deleting: WFConnector?
    @State private var testing: Set<String> = []
    @State private var results: [String: (works: Bool, text: String)] = [:]
    private var hermes: HermesConnectors { .shared }

    var body: some View {
        let doc = workforce.store.doc
        WFPage(intro: "A connector is a remote MCP server, such as a wiki, a calendar or your own tools. Add it here, then switch it on for the agents that may use it, or drag it onto them on the org chart.",
               add: "Add connector", id: "workforce.addConnector", action: { editing = WFConnector() }) {
            if HermesConnectors.isInstalled {
                WFPageCard {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Hermes Agent").font(.ll(.body, .semibold))
                            Text("The connectors Hermes Agent has switched on work here too, with its logins. Every AI agent gets them. Before one sends, changes or deletes something, you are asked.")
                                .font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                            if let problem = hermes.problem { Text(problem).font(.ll(.footnote)).foregroundStyle(LL.danger).fixedSize(horizontal: false, vertical: true) }
                        }
                        Spacer(minLength: 0)
                        Button(hermes.reading ? "Reading…" : "Read again") { Task { await hermes.refresh(restore: true) } }
                            .llButton().disabled(hermes.reading)
                            .help("Looks for new connectors in Hermes Agent, and brings back any you deleted here")
                    }
                }
            }
            if doc.connectors.isEmpty {
                WFPageCard { Text("No connectors yet. To try one, add DeepWiki with the address https://mcp.deepwiki.com/mcp. It needs no token.").foregroundStyle(LL.muted).textSelection(.enabled) }
            }
            ForEach(doc.connectors) { connector in
                let users = doc.members.filter { $0.connectorIds.contains(connector.id) }
                WFPageCard {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(connector.name.isEmpty ? "Connector" : connector.name).font(.ll(.body, .semibold))
                        if !workforce.store.secrets.secret(WFSecretKey.connector(connector.id)).isEmpty { WFTag("Token set") }
                        Spacer()
                        Toggle("Enabled", isOn: Binding(get: { connector.enabled }, set: { on in
                            var changed = connector
                            changed.enabled = on
                            workforce.store.save(changed)
                        }))
                        .toggleStyle(.switch).controlSize(.small).labelsHidden()
                        .accessibilityLabel("\(connector.name) enabled")
                    }
                    Text(connector.place).font(.ll(.callout)).foregroundStyle(LL.muted).textSelection(.enabled)
                    Text(users.isEmpty ? "No agent uses it yet." : "Used by \(users.map(\.displayName).joined(separator: ", ")).").font(.ll(.caption)).foregroundStyle(LL.muted)
                    if let result = results[connector.id] {
                        Text(result.text).font(.ll(.footnote)).foregroundStyle(result.works ? LL.ok : LL.danger).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        Button(testing.contains(connector.id) ? "Testing…" : "Test") { test(connector) }.llButton().disabled(testing.contains(connector.id))
                        if !connector.isLocal { Button("Edit") { editing = connector }.llButton() }
                        Button("Delete") { deleting = connector }.llButton()
                    }
                }
            }
        }
        .sheet(item: $editing) { WFConnectorEditor(connector: $0) }
        .confirmationDialog("Delete \(deleting?.name ?? "this connector")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete connector", role: .destructive) {
                if let deleting { workforce.store.deleteConnector(deleting.id) }
                deleting = nil
            }
        } message: { Text(deleting?.isLocal == true ? "Agents that use it lose its tools. Nothing changes in Hermes Agent." : "Agents that use it lose its tools. Its token is removed from this Mac.") }
    }

    private func test(_ connector: WFConnector) {
        testing.insert(connector.id)
        results[connector.id] = nil
        Task {
            var connector = connector
            var token = workforce.store.secrets.secret(WFSecretKey.connector(connector.id))
            let opened = connector.isLocal
            defer { if opened { hermes.close(token) } }
            do {
                if opened { (connector.url, token) = try await hermes.open(connector, for: "") }
                let tools = try await WFMCPClient.make(connector: connector, token: token, http: workforce.engine.http).listTools()
                results[connector.id] = (true, tools.isEmpty ? "Connected. The server offers no tools." : "Connected. \(tools.count) tool\(tools.count == 1 ? "" : "s"): \(tools.map(\.name).joined(separator: ", "))")
            } catch {
                results[connector.id] = (false, WorkforceEngine.text(of: error))
            }
            testing.remove(connector.id)
        }
    }
}

/// The Skills page: instructions written once and given to any number of agents.
struct WFSkillsView: View {
    @Environment(Workforce.self) private var workforce
    @State private var editing: WFSkill?
    @State private var deleting: WFSkill?

    var body: some View {
        let doc = workforce.store.doc
        WFPage(intro: "A skill is a set of instructions you write once and give to any number of agents.", add: "Add skill", id: "workforce.addSkill", action: { editing = WFSkill() }) {
            if doc.skills.isEmpty { WFPageCard { Text("No skills yet. A good first one is your house style for writing.").foregroundStyle(LL.muted) } }
            ForEach(doc.skills) { skill in
                let count = doc.members.filter { $0.skillIds.contains(skill.id) }.count
                WFPageCard {
                    HStack(spacing: 8) {
                        Text(skill.name.isEmpty ? "Skill" : skill.name).font(.ll(.body, .semibold))
                        WFTag("\(count) agent\(count == 1 ? "" : "s")")
                        Spacer()
                    }
                    if !skill.description.isEmpty { Text(skill.description).font(.ll(.callout)).foregroundStyle(LL.muted) }
                    HStack(spacing: 8) {
                        Button("Edit") { editing = skill }.llButton()
                        Button("Delete") { deleting = skill }.llButton()
                    }
                }
            }
        }
        .sheet(item: $editing) { WFSkillEditor(skill: $0) }
        .confirmationDialog("Delete \(deleting?.name ?? "this skill")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete skill", role: .destructive) {
                if let deleting { workforce.store.deleteSkill(deleting.id) }
                deleting = nil
            }
        } message: { Text("The agents that have it no longer follow these instructions.") }
    }
}

/// An introduction with an add button, and a list of cards.
private struct WFPage<Content: View>: View {
    var intro: String
    var add: String
    var id: String
    var action: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 16) {
                    Text(intro).font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 640, alignment: .leading)
                    Spacer(minLength: 0)
                    Button(action: action) { Label(add, systemImage: "plus") }.llButton(prominent: true).accessibilityIdentifier(id)
                }
                .padding(.bottom, 4)
                content
            }
            .padding(18)
        }
        .background(Theme.bg)
    }
}

private struct WFPageCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
    }
}

private struct WFTag: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.ll(.caption2, .semibold)).foregroundStyle(LL.muted).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 2).overlay(Capsule().strokeBorder(LL.hairlineStrong))
    }
}
