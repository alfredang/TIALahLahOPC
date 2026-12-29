import SwiftUI

// The Mac's own pages for the company, its connectors and its skills. On the iPhone and iPad the same
// things are sections of one Settings page (WFSetupView).

/// The Company page: who the company is. Every agent reads this at the start of every task.
struct WFCompanyView: View {
    @State private var saved = false

    var body: some View {
        Form {
            Section {
                // The same order as LahLah OPC: name, mission, vision, goals, about the business.
                WFCompanyFields(saved: { saved = true }, middle: AnyView(LLField("Goals") { WFGoalsRows() }))
            } header: {
                Text("Who the company is. Every AI agent reads this before each task, so its plans, research, products and replies fit your business. It is saved as you go, in the team file.")
                    .font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
            } footer: {
                if saved { Text("Saved. Agents use this from their next task.").foregroundStyle(LL.ok).accessibilityIdentifier("workforce.company.saved") }
            }
            .listRowBackground(Theme.card)
        }
        .formStyle(.ll)
    }
}

/// What all agents know about the CEO: how they want things done, and what they decided.
struct WFHandbookSection: View {
    @Environment(Workforce.self) private var workforce
    @State private var newNote = ""
    @State private var showsAll = false

    var body: some View {
        if let ceo = workforce.store.doc.ceo {
            let notes = ceo.instructions.reversed() + ceo.notes.reversed()
            Section {
                HStack {
                    TextField("Tell all your agents something", text: $newNote, prompt: Text("e.g. Keep reports to one page")).onSubmit { add(ceo) }.accessibilityIdentifier("workforce.handbook.new")
                    Button("Add") { add(ceo) }.disabled(WFMemoryNote.clean(newNote).isEmpty).accessibilityIdentifier("workforce.handbook.add")
                }
                ForEach(showsAll ? notes : Array(notes.prefix(12)), id: \.self) { row($0, ceo) }
                if notes.count > 12 { Button(showsAll ? "Show fewer" : "Show all \(notes.count)") { showsAll.toggle() } }
            } header: { Text("What your agents know about you") } footer: {
                Text("Every agent reads this before each task. They add to it when you tell one of them how you like things done or what you decided. Pinned entries are instructions they follow and never drop; the rest is background. Change or delete anything here.")
            }
        }
    }

    private func row(_ note: WFMemoryNote, _ ceo: WFMember) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(note.text).fixedSize(horizontal: false, vertical: true)
                if !note.why.isEmpty { Text("Why: \(note.why)").font(.ll(.footnote)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true) }
                Text("\(note.by.isEmpty ? "" : "Saved by \(note.by) · ")\(note.at.formatted(date: .abbreviated, time: .omitted))").font(.ll(.caption)).foregroundStyle(LL.faint)
            }
            Spacer(minLength: 8)
            let pinned = note.kind == .instruction
            LLIconButton(pinned ? "pin-off" : "pin", pinned ? "Keep as background" : "Make it an instruction") {
                workforce.store.forget(note, memberId: ceo.id)
                workforce.store.remember(note.text, kind: pinned ? .note : .instruction, why: note.why, by: note.by, memberId: ceo.id)
            }
            LLDeleteButton(label: "Delete this entry") { workforce.store.forget(note, memberId: ceo.id) }
        }
    }

    private func add(_ ceo: WFMember) {
        if workforce.store.remember(newNote, kind: .instruction, memberId: ceo.id) { newNote = "" }
    }
}

/// The Connectors page: the tools the agents can use. Google Workspace and programs on this Mac, and remote MCP servers.
struct WFConnectorsView: View {
    @Environment(Workforce.self) private var workforce
    @State private var editing: WFConnector?
    @State private var program: MacProgram?
    @State private var settingUpGoogle = false
    @State private var settingUpGitHub = false
    @State private var checks: [MacConnectors.Check] = []
    @State private var gitHub: (works: Bool, text: String)?
    @State private var deleting: WFConnector?
    @State private var testing: Set<String> = []
    @State private var results: [String: (works: Bool, text: String)] = [:]
    private var mac: MacConnectors { .shared }
    private var google: GoogleAccount { .shared }

    var body: some View {
        let connectors = workforce.store.doc.connectors
        let googleLink = connectors.first { $0.isLocal && MacConnectors.name($0) == MacConnectors.google }
        let gitHubLink = connectors.first { $0.isLocal && MacConnectors.name($0) == MacConnectors.github }
        let programs = connectors.filter { $0.isLocal && !$0.isClaude && ![MacConnectors.google, MacConnectors.github].contains(MacConnectors.name($0)) }
        let claude = connectors.filter(\.isClaude)
        let remote = connectors.filter { !$0.isLocal }
        let showsGoogle = googleLink != nil || google.isSignedIn || google.signingIn
        // The same page as in LahLah OPC: what is connected, then what is ready to connect.
        WFPage(intro: "Services and programs your agents can use as tools. Switch them on per agent in the member editor. Anything that sends, changes or deletes waits for your yes, here or in the Telegram or WhatsApp chat the task came from.",
               add: "Add connector", id: "workforce.addConnector", action: { editing = WFConnector() }) {
            if !showsGoogle && gitHubLink == nil && programs.isEmpty && claude.isEmpty && remote.isEmpty {
                Text("No connectors yet. Pick one below, or add your own.").font(.ll(.callout)).foregroundStyle(LL.muted)
                    .accessibilityIdentifier("workforce.noConnectors")
            }
            if showsGoogle { googleCard(googleLink) }
            if let gitHubLink { gitHubCard(gitHubLink) }
            ForEach(programs) { card($0) }
            claudeCards(claude)
            ForEach(remote) { card($0) }

            WFPageHeader("Ready to connect")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
                ready("Google Workspace", "Gmail, Calendar, Drive, Docs, Sheets and Contacts, with your own Google sign-in.", connected: showsGoogle) {
                    if google.hasClient { Task { await google.signIn() } } else { settingUpGoogle = true }
                }
                ready("GitHub", "Repositories, issues, pull requests and code search.", connected: gitHubLink != nil) { mac.link(restore: true) }
                ready("Notion", "Pages and databases of your workspace. Needs a Notion integration token.", connected: programs.contains { $0.name == "Notion" }) {
                    program = MacProgram(id: "", title: "Notion", command: ["npx", "-y", "@notionhq/notion-mcp-server"])
                }
                ForEach(WFReadyConnector.all) { item in
                    ready(item.name, item.about, connected: remote.contains { $0.url == item.url }) {
                        var connector = WFConnector()
                        connector.name = item.name
                        connector.url = item.url
                        editing = connector
                    }
                }
                ForEach(mac.claudeServers.filter { server in server.connected && !claude.contains { $0.claudeServer == server.server } }) { server in
                    ready(server.title, "From your Claude account, for agents on the Claude plan.", connected: false) { mac.add(server) }
                }
                ready("From your Claude account", "Connectors you signed in to in Claude, such as Microsoft 365, Google Sheets or Higgsfield.",
                      connected: false, button: mac.readingClaude ? "Reading…" : "Read from Claude", id: "workforce.readClaudeConnectors") {
                    Task { await mac.readClaude() }
                }
                .disabled(mac.readingClaude)
                ready("A program on this Mac", "An MCP server you start with a command, such as npx or uvx.", connected: false, button: "Add program", id: "workforce.addProgram") {
                    program = MacProgram(id: "", title: "", command: [])
                }
                ready("Your own", "Any MCP server by its address.", connected: false, button: "Add your own", id: "workforce.addOwnConnector") { editing = WFConnector() }
            }
            .accessibilityIdentifier("workforce.readyToConnect")
        }
        .sheet(item: $editing) { WFConnectorEditor(connector: $0) }
        .sheet(item: $program) { MacProgramEditor(program: $0) }
        .sheet(isPresented: $settingUpGoogle) { GoogleClientEditor() }
        .sheet(isPresented: $settingUpGitHub, onDismiss: { Task { await checkGitHub() } }) { GitHubTokenEditor() }
        .task(id: google.isSignedIn) { await checkGoogle() }
        .task { await checkGitHub() }
        .confirmationDialog("Delete \(deleting?.name ?? "this connector")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete connector", role: .destructive) {
                if let deleting {
                    if deleting.isLocal { mac.remove(deleting) }
                    workforce.store.deleteConnector(deleting.id)
                }
                deleting = nil
            }
        } message: { Text(deleting?.isLocal == true ? "Agents that use it lose its tools. The program itself stays on this Mac." : "Agents that use it lose its tools. Its token is removed from this Mac.") }
    }

    /// One card of "Ready to connect": icon, name, what it does, then Connect or a Connected tag.
    private func ready(_ name: String, _ about: String, connected: Bool, button: String = "Connect", id: String = "", action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 10) {
            LLIcon("cable", size: 18).foregroundStyle(LL.emberInk)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.ll(.body, .semibold)).foregroundStyle(LL.ink)
                Text(about).font(.ll(size: 12.5)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if connected {
                Text("Connected").font(.ll(.caption2, .semibold)).foregroundStyle(LL.ok).fixedSize()
                    .padding(.horizontal, 8).padding(.vertical, 2).overlay(Capsule().strokeBorder(LL.ok.opacity(0.5)))
            } else {
                Button(button, action: action).llButton().fixedSize()
                    .accessibilityLabel(button == "Connect" ? "Connect \(name)" : button)
                    .accessibilityIdentifier(id.isEmpty ? "workforce.connect.\(name)" : id)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
    }

    private func googleCard(_ connector: WFConnector?) -> some View {
        WFPageCard {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Google Workspace").font(.ll(.body, .semibold))
                WFTag(google.isSignedIn ? "Signed in" : "Not signed in")
                Spacer()
                if let connector { enabled(connector) }
            }
            Text("Gmail, Calendar, Drive, Docs, Sheets and Contacts, with your own Google sign-in. The sign-in stays in this Mac's Keychain; agents never see it.")
                .font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            if google.isSignedIn {
                HStack(spacing: 14) {
                    if checks.isEmpty { Text("Checking Gmail, Calendar and Drive…").foregroundStyle(LL.muted) }
                    ForEach(checks) { state($0.service, works: $0.works) }
                }
                .font(.ll(.callout)).accessibilityIdentifier("workforce.google.services")
                ForEach(checks.filter { !$0.works }) { Text("\($0.service): \($0.text)").font(.ll(.footnote)).foregroundStyle(LL.danger).fixedSize(horizontal: false, vertical: true) }
            }
            if let connector { users(connector) }
            if let problem = google.problem { Text(problem).font(.ll(.footnote)).foregroundStyle(LL.danger).fixedSize(horizontal: false, vertical: true) }
            if let connector { result(connector) }
            HStack(spacing: 8) {
                if google.signingIn {
                    Text("Finish in your browser…").font(.ll(.callout)).foregroundStyle(LL.muted)
                    Button("Cancel") { google.finishSignIn() }.llButton()
                } else if google.isSignedIn {
                    if let connector { test(button: connector) } else {
                        Button("Give to agents") { mac.link(restore: true) }.llButton()
                    }
                    Button("Sign in again") { Task { await google.signIn() } }.llButton()
                    Button("Sign out") { google.signOut() }.llButton()
                } else {
                    Button("Sign in with Google") { if google.hasClient { Task { await google.signIn() } } else { settingUpGoogle = true } }.llButton(prominent: true)
                    if google.hasClient { Button("Change app details") { settingUpGoogle = true }.llButton() }
                }
            }
        }
    }

    private func state(_ name: String, works: Bool) -> some View {
        HStack(spacing: 5) {
            Circle().fill(works ? LL.ok : LL.danger).frame(width: 7, height: 7)
            Text(works ? name : "\(name) does not answer").foregroundStyle(LL.ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) \(works ? "connected" : "does not answer")")
    }

    private func checkGoogle() async {
        checks = []
        guard google.isSignedIn else { return }
        checks = Workforce.isDemo ? MacConnectors.googleReads.map { MacConnectors.Check(service: $0.service, works: true, text: "") } : await mac.checkGoogle()
    }

    private func checkGitHub() async {
        if Workforce.isDemo { gitHub = (true, "Signed in as sam-lee, with the GitHub app on this Mac."); return }
        gitHub = nil
        gitHub = await GitHubTools.check()
    }

    private func gitHubCard(_ connector: WFConnector?) -> some View {
        WFPageCard {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("GitHub").font(.ll(.body, .semibold))
                WFTag(gitHub.map { $0.works ? "Signed in" : "Not signed in" } ?? "Checking…")
                Spacer()
                if let connector { enabled(connector) }
            }
            Text("Repositories, issues, pull requests and code search. Agents read at once; a change on GitHub waits for your yes.")
                .font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            if let gitHub { Text(gitHub.text).font(.ll(.callout)).foregroundStyle(gitHub.works ? LL.ink : LL.danger).fixedSize(horizontal: false, vertical: true) }
            if let connector { users(connector); result(connector) }
            HStack(spacing: 8) {
                if let connector { test(button: connector) } else { Button("Give to agents") { mac.link(restore: true) }.llButton() }
                Button("Use a token") { settingUpGitHub = true }.llButton()
            }
        }
    }

    /// Connectors the owner already has in Claude: Microsoft 365, Google Sheets and Slides, Higgsfield and the like.
    @ViewBuilder private func claudeCards(_ mine: [WFConnector]) -> some View {
        ForEach(mine) { connector in
            WFPageCard {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(connector.name).font(.ll(.body, .semibold))
                    if let server = mac.claudeServers.first(where: { $0.server == connector.claudeServer }), !server.connected { WFTag("Sign in again in Claude") }
                    Spacer()
                    enabled(connector)
                }
                Text("For agents on the Claude plan. You sign in to it in Claude, not here.").font(.ll(.callout)).foregroundStyle(LL.muted)
                users(connector)
                Button("Delete") { deleting = connector }.llButton()
            }
        }
    }

    private func card(_ connector: WFConnector) -> some View {
        WFPageCard {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(connector.name.isEmpty ? "Connector" : connector.name).font(.ll(.body, .semibold))
                if !workforce.store.secrets.secret(WFSecretKey.connector(connector.id)).isEmpty { WFTag("Token set") }
                Spacer()
                enabled(connector)
            }
            let command = mac.programs.first { $0.id == MacConnectors.name(connector) }?.command
            Text(connector.isLocal ? command.map { $0.joined(separator: " ") } ?? "Set up on another Mac." : connector.place)
                .font(.ll(.callout)).foregroundStyle(LL.muted).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            users(connector)
            result(connector)
            HStack(spacing: 8) {
                test(button: connector)
                Button("Edit") {
                    if connector.isLocal { program = mac.programs.first { $0.id == MacConnectors.name(connector) } } else { editing = connector }
                }
                .llButton().disabled(connector.isLocal && command == nil)
                Button("Delete") { deleting = connector }.llButton()
            }
        }
    }

    private func enabled(_ connector: WFConnector) -> some View {
        Toggle("Enabled", isOn: Binding(get: { connector.enabled }, set: { on in
            var changed = connector
            changed.enabled = on
            workforce.store.save(changed)
        }))
        .toggleStyle(.switch).controlSize(.small).labelsHidden()
        .accessibilityLabel("\(connector.name) enabled")
    }

    private func users(_ connector: WFConnector) -> some View {
        let names = workforce.store.doc.members.filter { $0.connectorIds.contains(connector.id) }.map(\.displayName)
        return Text(names.isEmpty ? "No agent uses it yet." : "Used by \(names.joined(separator: ", ")).").font(.ll(.caption)).foregroundStyle(LL.muted)
    }

    @ViewBuilder private func result(_ connector: WFConnector) -> some View {
        if let result = results[connector.id] {
            Text(result.text).font(.ll(.footnote)).foregroundStyle(result.works ? LL.ok : LL.danger).lineLimit(6).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func test(button connector: WFConnector) -> some View {
        Button(testing.contains(connector.id) ? "Testing…" : "Test") { test(connector) }.llButton().disabled(testing.contains(connector.id))
    }

    private func test(_ connector: WFConnector) {
        testing.insert(connector.id)
        results[connector.id] = nil
        Task {
            do {
                let names = connector.isLocal ? try await mac.tools(connector, fresh: true).map(\.name)
                    : try await WFMCPClient.make(connector: connector, token: workforce.store.secrets.secret(WFSecretKey.connector(connector.id)), http: workforce.engine.http).listTools().map(\.name)
                results[connector.id] = (true, names.isEmpty ? "Connected. The server offers no tools." : "Connected. \(names.count) tool\(names.count == 1 ? "" : "s"): \(names.joined(separator: ", "))")
            } catch {
                results[connector.id] = (false, WorkforceEngine.text(of: error))
            }
            testing.remove(connector.id)
        }
    }
}

/// A program on this Mac that serves tools: its name, command and keys.
private struct MacProgramEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var program: MacProgram
    @State private var command = ""
    @State private var environment = ""

    var body: some View {
        WFSheet(title: program.id.isEmpty ? "New program" : program.title, canSave: !program.title.trimmingCharacters(in: .whitespaces).isEmpty && !MacProgram.split(command).isEmpty, save: save) {
            Section {
                TextField("Name", text: $program.title, prompt: Text("e.g. Files"))
                TextField("Command", text: $command, prompt: Text("npx -y @modelcontextprotocol/server-filesystem ~/Documents"), axis: .vertical).lineLimit(1...4)
            } footer: { Text("The program must speak MCP over its standard input and output. It runs as you, so add only programs you trust. It starts when an agent uses it.").font(.ll(.footnote)).foregroundStyle(LL.muted) }
            Section {
                TextField("Keys and settings", text: $environment, prompt: Text("API_KEY=…"), axis: .vertical).lineLimit(2...6)
            } footer: {
                Text(program.title == "Notion" ? "Put your token after NOTION_TOKEN=. Make one at [notion.so/profile/integrations](https://www.notion.so/profile/integrations) (an internal integration), then share the pages it may read with it in Notion. Kept in this Mac's Keychain."
                     : "One NAME=value per line. Kept in this Mac's Keychain.").font(.ll(.footnote)).foregroundStyle(LL.muted)
            }
        }
        .onAppear {
            command = program.command.map { $0.contains(where: \.isWhitespace) ? "\"\($0)\"" : $0 }.joined(separator: " ")
            environment = Workforce.shared.store.secrets.secret(program.environmentKey)
            if program.id.isEmpty, program.title == "Notion" { environment = "NOTION_TOKEN=" }
        }
    }

    private func save() {
        if program.id.isEmpty { program.id = "p" + UUID().uuidString.lowercased().prefix(8) }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        program.command = MacProgram.split(command).map { $0 == "~" || $0.hasPrefix("~/") ? home + $0.dropFirst() : $0 }
        MacConnectors.shared.save(program, environment: environment)
        dismiss()
    }
}

/// Another GitHub sign-in than the one of the command line app.
private struct GitHubTokenEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""

    var body: some View {
        WFSheet(title: "GitHub token", canSave: true, save: {
            Workforce.shared.store.secrets.setSecret(token.trimmingCharacters(in: .whitespacesAndNewlines), for: GitHubTools.tokenKey)
            MacConnectors.shared.forget(MacConnectors.github)
            dismiss()
        }) {
            Section {
                SecureField("Personal access token", text: $token)
            } footer: {
                Text("Leave it empty to use the sign-in of the GitHub command line app (gh auth login). A token of your own can be limited to a few repositories. It stays in this Mac's Keychain. [Make a token](https://github.com/settings/personal-access-tokens)")
                    .font(.ll(.footnote)).foregroundStyle(LL.muted)
            }
        }
        .onAppear { token = Workforce.shared.store.secrets.secret(GitHubTools.tokenKey) }
    }
}

/// Google asks every app for its own identity: an OAuth client of the type "Desktop app".
private struct GoogleClientEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var id = ""
    @State private var secret = ""

    var body: some View {
        WFSheet(title: "Google app details", saveTitle: "Sign in", canSave: !id.isEmpty && !secret.isEmpty, save: {
            GoogleAccount.shared.setClient(id: id.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret.trimmingCharacters(in: .whitespacesAndNewlines))
            dismiss()
            Task { await GoogleAccount.shared.signIn() }
        }) {
            Section {
                TextField("Client ID", text: $id, prompt: Text("….apps.googleusercontent.com"))
                SecureField("Client secret", text: $secret)
            } footer: {
                Text("In Google Cloud Console, make an OAuth client of the type Desktop app, and switch on the Gmail, Calendar, Drive, Docs, Sheets and People APIs. [Open the console](https://console.cloud.google.com/auth/clients)")
                    .font(.ll(.footnote)).foregroundStyle(LL.muted)
            }
        }
    }
}

/// A small form in a sheet.
struct WFSheet<Content: View>: View {
    var title: String
    var saveTitle = "Save"
    var canSave: Bool
    var height: CGFloat = 420
    var save: () -> Void
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.ll(size: 18, weight: .bold)).foregroundStyle(LL.ink).padding([.horizontal, .top], 20)
            Form { content.listRowBackground(Theme.card) }
                .formStyle(.grouped).scrollContentBackground(.hidden)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.llButton().keyboardShortcut(.cancelAction)
                Button(saveTitle, action: save).llButton(prominent: true).disabled(!canSave).keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 520, height: height)
        .background(Theme.bg)
    }
}

/// The Skills page: instructions written once and given to any number of agents.
struct WFSkillsView: View {
    @Environment(Workforce.self) private var workforce
    @State private var editing: WFSkill?
    @State private var deleting: WFSkill?
    @State private var browsing = false

    var body: some View {
        let doc = workforce.store.doc
        WFPage(intro: "A skill is a set of instructions for a kind of task. Write one once and give it to any number of agents. Agents also write their own, when they work out a way of doing something that will be needed again.", add: "Add skill", id: "workforce.addSkill", action: { editing = WFSkill() }) {
            HStack(spacing: 8) {
                Button("Add from library…") { browsing = true }.llButton().accessibilityIdentifier("workforce.skillLibrary")
                Button("Import a skill folder…") { SkillLibrary.importFolder(into: workforce.store) }.llButton()
                Text("\(SkillLibrary.entries().count) in the library on this Mac").font(.ll(.footnote)).foregroundStyle(LL.muted)
            }
            if doc.skills.isEmpty { WFPageCard { Text("No skills yet. A good first one is your house style for writing.").foregroundStyle(LL.muted) } }
            ForEach(doc.skills) { skill in
                let count = doc.members.filter { $0.skillIds.contains(skill.id) }.count
                WFPageCard {
                    HStack(spacing: 8) {
                        Text(skill.name.isEmpty ? "Skill" : skill.name).font(.ll(.body, .semibold))
                        WFTag("\(count) agent\(count == 1 ? "" : "s")")
                        if skill.isLearned { WFTag("Learned by \(doc.member(skill.learnedBy)?.displayName ?? "an agent")") }
                        if !skill.source.isEmpty { WFTag(skill.source == "library" ? "Library" : "Imported") }
                        Spacer()
                    }
                    if !skill.description.isEmpty { Text(skill.description).font(.ll(.callout)).foregroundStyle(LL.muted) }
                    HStack(spacing: 8) {
                        Button("Edit") { editing = skill }.llButton()
                        Button("Delete") { deleting = skill }.llButton()
                        if skill.isLearned {
                            Spacer()
                            Toggle("Locked", isOn: Binding(get: { skill.locked }, set: { on in
                                var changed = skill
                                changed.locked = on
                                workforce.store.save(changed)
                            }))
                            .toggleStyle(.switch).controlSize(.small).tint(LL.ember).help("A locked skill stays as it is. An unlocked one is improved by the agent that wrote it.")
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $browsing) { SkillLibraryView().environment(workforce) }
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
struct WFPage<Content: View>: View {
    var intro: String
    var add = ""
    var id = ""
    var action: () -> Void = {}
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 16) {
                    Text(intro).font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 640, alignment: .leading)
                    Spacer(minLength: 0)
                    if !add.isEmpty { Button(action: action) { Label(add, systemImage: "plus") }.llButton(prominent: true).accessibilityIdentifier(id) }
                }
                .padding(.bottom, 4)
                content
            }
            .padding(.init(top: 0, leading: 20, bottom: 16, trailing: 20))
        }
        .background(Theme.bg)
    }
}

struct WFPageCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
    }
}

struct WFPageHeader: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.ll(size: 13, weight: .semibold)).foregroundStyle(LL.ink).padding(.top, 8).accessibilityAddTraits(.isHeader) }
}

struct WFTag: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.ll(.caption2, .semibold)).foregroundStyle(LL.muted).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 2).overlay(Capsule().strokeBorder(LL.hairlineStrong))
    }
}
