import SwiftUI

// The Mac's own pages for the company, its connectors and its skills. On the iPhone and iPad the same
// things are sections of one Settings page (WFSetupView).

/// The Company page: who the company is. Every agent reads this at the start of every task.
struct WFCompanyView: View {
    @State private var saved = false

    var body: some View {
        Form {
            Section {
                // The same order as LahLah OPC: name, mission, vision, about the business. The goals are on CEO ▸ CEO Goals.
                WFCompanyFields(saved: { saved = true })
            } header: {
                Text("Who the company is. Every AI agent reads this before each task, so its plans, research, products and replies fit your business. It is saved as you go, in the team file.")
                    .font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
            } footer: {
                if saved { Text("Saved. Agents use this from their next task.").foregroundStyle(LL.ok).accessibilityIdentifier("workforce.company.saved") }
            }
            .listRowBackground(Theme.card)
            WFCompanyFileSection()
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
                WFMemoryFrom(note: note, months: workforce.store.doc.memoryMonths)
            }
            Spacer(minLength: 8)
            WFKeepButton(note: note) { workforce.store.keep(note, !note.keep, memberId: ceo.id) }
            let pinned = note.kind == .instruction
            LLIconButton(pinned ? "pin-off" : "pin", pinned ? "Keep as background" : "Make it an instruction") {
                workforce.store.move(note, to: pinned ? .fact : .instruction, memberId: ceo.id)
            }
            LLDeleteButton(label: "Delete this entry") { workforce.store.forget(note, memberId: ceo.id) }
                .disabled(note.keep).opacity(note.keep ? 0.4 : 1).help(note.keep ? WFMemoryRules.stillKept : "")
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
    @State private var settingUpSystems = false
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
        let systemsLink = connectors.first { $0.isLocal && MacConnectors.name($0) == CompanySystems.connector }
        let programs = connectors.filter { $0.isLocal && !$0.isClaude && ![MacConnectors.google, MacConnectors.github, CompanySystems.connector].contains(MacConnectors.name($0)) }
        let claude = connectors.filter(\.isAccountOnly)
        let remote = connectors.filter { !$0.isLocal && !$0.isAccountOnly }
        // What the owner's Claude and ChatGPT accounts have connected (spec section 52).
        let accounts = mac.accounts
        let extras = WFAccounts.only(accounts, connectors: connectors, readyNames: ["GitHub", "Notion"] + WFReadyConnector.all.map(\.name))
        let showsGoogle = googleLink != nil || google.isSignedIn || google.signingIn
        // The same page as in LahLah OPC: what is connected, then what is ready to connect.
        WFPage(intro: "Services and programs your agents can use as tools. Switch them on per agent in the member editor. Anything that sends, changes or deletes waits for your yes, here or in the Telegram or WhatsApp chat the task came from.",
               add: "Add connector", id: "workforce.addConnector", action: { editing = WFConnector() }) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("An agent on the Claude or ChatGPT plan uses the connectors of that account by itself: no sign-in here. To use another account for a connector, press Use another account on its card.")
                    .font(.ll(size: 12.5)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                Button(mac.readingClaude || mac.readingChatGPT ? "Checking…" : "Check again") { Task { await mac.readAccounts() } }
                    .buttonStyle(.link).font(.ll(size: 12.5)).disabled(mac.readingClaude || mac.readingChatGPT)
                    .help("Asks Claude Code and Codex which connectors your accounts have. It can take a minute.")
                    .accessibilityIdentifier("workforce.checkAccounts")
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("workforce.accounts")
            if !showsGoogle && gitHubLink == nil && programs.isEmpty && claude.isEmpty && remote.isEmpty {
                Text("No connectors yet. Pick one below, or add your own.").font(.ll(.callout)).foregroundStyle(LL.muted)
                    .accessibilityIdentifier("workforce.noConnectors")
            }
            // Connected or ready to connect, a connector is always a card, three in a row.
            WFCards {
                if showsGoogle { googleCard(googleLink) }
                if let gitHubLink { gitHubCard(gitHubLink) }
                systemsCard(systemsLink)
                ForEach(programs) { card($0) }
                claudeCards(claude)
                ForEach(remote) { card($0) }
            }
            .accessibilityIdentifier("workforce.connected")

            // What is ready to connect, in groups (spec section 63).
            WFPageHeader("Ready to connect")
            VStack(alignment: .leading, spacing: 14) {
                let cards = readyCards(showsGoogle: showsGoogle, gitHub: gitHubLink != nil, connectors: connectors, programs: programs, claude: claude, remote: remote,
                                       accounts: accounts, extras: extras)
                ForEach(WFConnectorGroup.allCases) { group in
                    let mine = cards.filter { $0.group == group }
                    if !mine.isEmpty {
                        Text(group.title.uppercased()).font(.ll(size: 11, weight: .bold)).kerning(0.8).foregroundStyle(LL.muted)
                            .accessibilityIdentifier("workforce.group.\(group.rawValue)")
                        WFCards {
                            ForEach(mine) { $0.view }
                        }
                    }
                }
            }
            .accessibilityIdentifier("workforce.readyToConnect")
        }
        .sheet(item: $editing) { WFConnectorEditor(connector: $0) }
        .sheet(item: $program) { MacProgramEditor(program: $0) }
        .sheet(isPresented: $settingUpGoogle) { GoogleClientEditor() }
        .sheet(isPresented: $settingUpGitHub, onDismiss: { Task { await checkGitHub() } }) { GitHubTokenEditor() }
        .sheet(isPresented: $settingUpSystems) { CompanySystemsEditor() }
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

    /// One card under "Ready to connect", with the group it is in.
    private struct ReadyCard: Identifiable {
        var id: String
        var group: WFConnectorGroup
        var place: Int
        var view: AnyView
    }

    /// Every card of "Ready to connect", in the order of its group (spec section 63). No card is there twice.
    private func readyCards(showsGoogle: Bool, gitHub: Bool, connectors: [WFConnector], programs: [WFConnector], claude: [WFConnector], remote: [WFConnector],
                            accounts: [WFRunnerKind: WFAccounts.List], extras: [(name: String, kinds: [WFRunnerKind])]) -> [ReadyCard] {
        var cards: [ReadyCard] = []
        func add<V: View>(_ name: String, group: WFConnectorGroup? = nil, _ view: V) {
            guard !cards.contains(where: { $0.id == name }) else { return }
            cards.append(ReadyCard(id: name, group: group ?? WFCatalog.group(name), place: group == nil ? WFCatalog.place(name) : cards.count, view: AnyView(view)))
        }
        add("Google Workspace", ready("Google Workspace", "Gmail, Calendar, Drive, Docs, Sheets and Contacts, with your own Google sign-in.", connected: showsGoogle) {
            if google.hasClient { Task { await google.signIn() } } else { settingUpGoogle = true }
        })
        add("GitHub", ready("GitHub", "Repositories, issues, pull requests and code search.", connected: gitHub) { mac.link(restore: true) })
        add("Notion", ready("Notion", "Pages and databases of your workspace. Needs a Notion integration token.", connected: programs.contains { $0.name == "Notion" }) {
            program = MacProgram(id: "", title: "Notion", command: ["npx", "-y", "@notionhq/notion-mcp-server"])
        })
        // The Microsoft program: mail, calendar and contacts, or SharePoint, each with its own sign-in (spec section 54).
        for item in WFReadyConnector.programs {
            add(item.name, ready(item.name, item.about, connected: connectors.contains { $0.url == item.url }) { mac.add(item) })
        }
        for item in WFReadyConnector.all {
            var fresh = WFConnector()
            (fresh.name, fresh.url) = (item.name, item.url)
            let mine = remote.first { $0.url == item.url }
            // Not connected here with a key of its own, and an account has it: no sign-in is needed.
            let through = mine.map(mac.ownConnected) == true ? [] : WFAccounts.kinds(with: mine ?? fresh, ready: item.name, accounts: accounts)
            add(item.name, ready(item.name, item.about, connected: mine != nil, manage: mine, through: through, addNow: { workforce.store.save(fresh) }) { editing = fresh })
        }
        // Connectors that only an account has: Gmail, a calendar, Microsoft 365 and the like. One with a group is shown there.
        func account(_ extra: (name: String, kinds: [WFRunnerKind]), group: WFConnectorGroup?) {
            add(extra.name, group: group, ready(extra.name, extra.kinds == [.codex]
                ? "From \(WFAccounts.words(extra.kinds)). Agents on the ChatGPT plan can read from it."
                : "From \(WFAccounts.words(extra.kinds)). Agents on that plan can use it; reading runs, a change waits for your yes\(extra.kinds.contains(.codex) ? " (on ChatGPT it is not done)" : "").",
                connected: false, button: "Add", id: "workforce.addAccount.\(extra.name)") { mac.add(account: extra.name) })
        }
        for extra in extras where WFCatalog.group(extra.name) != .other { account(extra, group: nil) }
        // Signed in to in Claude and not added yet: a card to add, in the group of its name.
        let waiting = mac.claudeServers.filter { server in server.connected && !server.name.lowercased().hasPrefix("claude.ai ") && !claude.contains { $0.claudeServer == server.server } }
        for server in waiting where WFCatalog.group(server.title) != .other {
            add(server.title, ready(server.title, "From your Claude account, for agents on the Claude plan.", connected: false) { mac.add(server) })
        }
        for card in WFCatalog.added {
            switch card.way {
            case .key, .none:
                add(card.name, ready(card.name, card.about, connected: remote.contains { $0.url == card.url }, manage: remote.first { $0.url == card.url }) {
                    var connector = WFConnector()
                    (connector.name, connector.url) = (card.name, card.url)
                    editing = connector
                })
            case .browser:
                // This app does not sign in in the browser: the owner's Claude account does.
                add(card.name, ready(card.name, card.about + " " + WFCatalog.claudeFirst, connected: claude.contains { $0.name == card.name },
                                     button: mac.readingClaude ? "Reading…" : "Read from Claude", id: "workforce.connect.\(card.name)") { Task { await mac.readClaude() } }
                    .disabled(mac.readingClaude))
            case .app:
                let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: card.bundleId)
                add(card.name, ready(card.name, card.about, connected: installed != nil, button: "Download", id: "workforce.download.\(card.name)", tag: "Installed",
                                     open: installed.map { url in { NSWorkspace.shared.open(url) } }) {
                    if let page = URL(string: card.download) { NSWorkspace.shared.open(page) }
                })
            }
        }
        if !cards.contains(where: { $0.id == "Canva" }) {
            add("Canva", ready("Canva", "Finds, creates and exports your Canva designs. " + WFCatalog.claudeFirst, connected: claude.contains { $0.name == "Canva" },
                               button: mac.readingClaude ? "Reading…" : "Read from Claude", id: "workforce.connect.Canva") { Task { await mac.readClaude() } }
                .disabled(mac.readingClaude))
        }
        for extra in extras { account(extra, group: .other) }
        for server in waiting {
            add(server.title, group: .other, ready(server.title, "From your Claude account, for agents on the Claude plan.", connected: false) { mac.add(server) })
        }
        add("From your Claude account", group: .other, ready("From your Claude account", "Connectors you signed in to in Claude, such as Microsoft 365, Google Sheets or Higgsfield.",
              connected: false, button: mac.readingClaude ? "Reading…" : "Read from Claude", id: "workforce.readClaudeConnectors") {
            Task { await mac.readClaude() }
        }
        .disabled(mac.readingClaude))
        add("A program on this Mac", group: .other, ready("A program on this Mac", "An MCP server you start with a command, such as npx or uvx.", connected: false, button: "Add program", id: "workforce.addProgram") {
            program = MacProgram(id: "", title: "", command: [])
        })
        add("Your own", group: .other, ready("Your own", "Any MCP server by its address.", connected: false, button: "Add your own", id: "workforce.addOwnConnector") { editing = WFConnector() })
        return cards.enumerated().sorted { ($0.element.place, $0.offset) < ($1.element.place, $1.offset) }.map(\.element)
    }

    /// Three cards in a row, each as wide as the others.
    private static let cardHeight: CGFloat = 132

    /// One card of "Ready to connect": icon and name, what it does, then Connect or a Connected tag at the foot.
    /// `manage` is the connected connector of this card: the card then has Change… and Disconnect, so it can be pressed again.
    private func ready(_ name: String, _ about: String, connected: Bool, button: String = "Connect", id: String = "", manage: WFConnector? = nil,
                       tag: String = "Connected", open: (() -> Void)? = nil, through: [WFRunnerKind] = [], addNow: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                LLIcon("cable", size: 18).foregroundStyle(LL.emberInk)
                Text(name).font(.ll(.body, .semibold)).foregroundStyle(LL.ink).lineLimit(2)
            }
            Text(about).font(.ll(size: 12.5)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            HStack {
                Spacer(minLength: 0)
                if !through.isEmpty {
                    // The agent's own AI account has it. A key of the app's own takes its place: that is "another account".
                    Text("\(manage == nil ? "In" : "Through") \(WFAccounts.words(through))").font(.ll(.caption2, .semibold)).foregroundStyle(LL.ok).lineLimit(2)
                        .padding(.horizontal, 8).padding(.vertical, 2).overlay(Capsule().strokeBorder(LL.ok.opacity(0.5)))
                        .accessibilityIdentifier("workforce.account.\(name)")
                    if manage == nil, let addNow {
                        Button("Add", action: addNow).llButton(prominent: true).fixedSize()
                            .help("Adds it without a sign-in. Then switch it on for an agent in the member editor.").accessibilityLabel("Add \(name)")
                    }
                    Button("Use another account…") { if let manage { editing = manage } else { action() } }.llButton().fixedSize()
                        .help("Paste a key of your own here. It is then used in place of the AI account's.").accessibilityLabel("Use another account for \(name)")
                    if let manage {
                        Button("Remove") { deleting = manage }.llButton().fixedSize()
                            .help("Removes \(name) from this company. Agents can no longer use it.").accessibilityLabel("Remove \(name)")
                    }
                } else if connected {
                    Text(tag).font(.ll(.caption2, .semibold)).foregroundStyle(LL.ok).fixedSize()
                        .padding(.horizontal, 8).padding(.vertical, 2).overlay(Capsule().strokeBorder(LL.ok.opacity(0.5)))
                    if let open { Button("Open", action: open).llButton().fixedSize().accessibilityLabel("Open \(name)") }
                    if let manage {
                        Button("Change…") { editing = manage }.llButton().fixedSize()
                            .help("Change the API key or the address").accessibilityLabel("Change \(name)")
                        Button("Disconnect") { deleting = manage }.llButton().fixedSize()
                            .help("Removes \(name) and its key. Agents can no longer use it.").accessibilityLabel("Disconnect \(name)")
                    }
                } else {
                    Button(button, action: action).llButton().fixedSize()
                        .accessibilityLabel(button == "Connect" ? "Connect \(name)" : button)
                        .accessibilityIdentifier(id.isEmpty ? "workforce.connect.\(name)" : id)
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: Self.cardHeight, alignment: .topLeading)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
    }

    /// One connected connector, as a card: icon, name and tags, small lines under them, then the switch and the buttons at the foot.
    private func row<Lines: View, Buttons: View>(_ title: String, tags: [String] = [], connector: WFConnector?,
                                                 @ViewBuilder lines: () -> Lines, @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                LLIcon("cable", size: 18).foregroundStyle(LL.emberInk)
                Text(title).font(.ll(.body, .semibold)).foregroundStyle(LL.ink).lineLimit(2)
                Spacer(minLength: 0)
                ForEach(tags, id: \.self) { WFTag($0).fixedSize() }
            }
            VStack(alignment: .leading, spacing: 2) {
                lines()
                if let connector { users(connector) }
            }
            .font(.ll(size: 12.5)).foregroundStyle(LL.muted)
            if let connector { result(connector) }
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                if let connector { enabled(connector) }
                Spacer(minLength: 0)
                buttons()
            }
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: Self.cardHeight, alignment: .topLeading)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
        .opacity(connector?.enabled == false ? 0.6 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workforce.connector.\(title)")
    }

    private func googleCard(_ connector: WFConnector?) -> some View {
        row("Google Workspace", tags: [google.isSignedIn ? "Signed in" : "Not signed in"], connector: connector) {
            if google.isSignedIn {
                if checks.isEmpty { Text("Checking Gmail, Calendar and Drive…") }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 2) {
                    ForEach(checks) { state($0.service, works: $0.works) }
                }
                .accessibilityIdentifier("workforce.google.services")
                ForEach(checks.filter { !$0.works }) { Text("\($0.service): \($0.text)").foregroundStyle(LL.danger).fixedSize(horizontal: false, vertical: true) }
            }
            if let problem = google.problem { Text(problem).foregroundStyle(LL.danger).fixedSize(horizontal: false, vertical: true) }
            if google.signingIn { Text("Finish in your browser…") }
        } buttons: {
            if google.signingIn {
                Button("Cancel") { google.finishSignIn() }.llButton()
            } else if google.isSignedIn {
                if let connector { test(button: connector) } else { Button("Give to agents") { mac.link(restore: true) }.llButton() }
                Menu {
                    Button("Sign in again") { Task { await google.signIn() } }
                    Button("Change app details") { settingUpGoogle = true }
                    Button("Sign out") { google.signOut() }
                } label: { LLIcon("pencil", size: 15).foregroundStyle(LL.ink) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 28, height: 28)
                .help("Sign-in").accessibilityLabel("Google sign-in")
            } else {
                Button("Sign in") { if google.hasClient { Task { await google.signIn() } } else { settingUpGoogle = true } }.llButton(prominent: true)
            }
        }
    }

    private func state(_ name: String, works: Bool) -> some View {
        HStack(spacing: 5) {
            Circle().fill(works ? LL.ok : LL.danger).frame(width: 7, height: 7)
            Text(works ? name : "\(name) does not answer")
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

    /// The company's own systems (this edition only): always a card, so the owner finds where the keys go.
    private func systemsCard(_ connector: WFConnector?) -> some View {
        let ready = CompanySystems.ready.map(\.title)
        return row(CompanySystems.title, tags: ["\(ready.count) of \(CompanySystems.all.count) set up"], connector: connector) {
            Text(ready.isEmpty ? "LMS/TMS, storefront and HRMS: live facts for your agents, read only. Give each its key to start."
                 : "Agents read live from: \(ready.joined(separator: ", ")). They can only read, and only the paths you list.")
                .foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
        } buttons: {
            if let connector { test(button: connector) }
            LLIconButton("pencil", "Set up") { settingUpSystems = true }
        }
    }

    private func gitHubCard(_ connector: WFConnector?) -> some View {
        row("GitHub", tags: [gitHub.map { $0.works ? "Signed in" : "Not signed in" } ?? "Checking…"], connector: connector) {
            if let gitHub { Text(gitHub.text).foregroundStyle(gitHub.works ? LL.muted : LL.danger).fixedSize(horizontal: false, vertical: true) }
        } buttons: {
            if let connector { test(button: connector) } else { Button("Give to agents") { mac.link(restore: true) }.llButton() }
            LLIconButton("pencil", "Use a token") { settingUpGitHub = true }
        }
    }

    /// Connectors the owner already has in Claude: Microsoft 365, Google Sheets and Slides, Higgsfield and the like.
    @ViewBuilder private func claudeCards(_ mine: [WFConnector]) -> some View {
        ForEach(mine) { connector in
            let signedOut = connector.isClaude && (mac.claudeServers.first { $0.server == connector.claudeServer }.map { !$0.connected } ?? false)
            let kinds = WFAccounts.kinds(with: connector, accounts: mac.accounts)
            row(connector.name, tags: signedOut ? ["Sign in again in Claude"] : [], connector: connector) {
                Text(kinds.isEmpty ? (connector.isClaude ? "From Claude Code on this Mac, for agents on the Claude plan." : "None of your accounts has it now. Connect it in Claude or ChatGPT, then press Check again.")
                     : kinds == [.codex] ? "Through \(WFAccounts.words(kinds)): agents on the ChatGPT plan can read from it."
                     : "Through \(WFAccounts.words(kinds)). Reading runs; a change waits for your yes\(kinds.contains(.codex) ? " (on ChatGPT it is not done)" : "").")
                    .fixedSize(horizontal: false, vertical: true)
            } buttons: {
                LLDeleteButton(label: "Delete \(connector.name)") { deleting = connector }
            }
        }
    }

    private func card(_ connector: WFConnector) -> some View {
        let found = connector.isLocal ? mac.program(MacConnectors.name(connector)) : nil
        let command = found?.command, signsIn = found?.signsIn == true
        let who = signsIn ? mac.signedIn(connector) : ""
        let hasToken = !signsIn && !workforce.store.secrets.secret(WFSecretKey.connector(connector.id)).isEmpty
        return row(connector.name.isEmpty ? "Connector" : connector.name, tags: signsIn ? [who.isEmpty ? "Not signed in" : "Signed in"] : hasToken ? ["Token set"] : [], connector: connector) {
            Text(connector.isLocal ? command.map { $0.joined(separator: " ") } ?? "A program that is not set up on this Mac." : connector.place)
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            if signsIn {
                // The company's account. An agent's own is in the member editor, under Tools.
                Text(who.isEmpty ? "Sign in, type the code on the page that opens, then press Check." : "Signed in as \(who).").fixedSize(horizontal: false, vertical: true)
                WFSignInButtons(connector: connector, own: nil, signsOut: !who.isEmpty)
            }
        } buttons: {
            test(button: connector)
            LLIconButton("pencil", "Edit \(connector.name)") {
                if connector.isLocal { program = mac.program(MacConnectors.name(connector)) } else { editing = connector }
            }
            .disabled(connector.isLocal && command == nil)
            LLDeleteButton(label: "Delete \(connector.name)") { deleting = connector }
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
        return Text(names.isEmpty ? "No agent uses it yet." : names.count > 4 ? "Used by \(names.count) agents." : "Used by \(names.joined(separator: ", ")).")
            .help(names.joined(separator: ", "))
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
                     : program.signsIn ? "One NAME=value per line. Kept in this Mac's Keychain. A personal Outlook.com account needs MS365_MCP_TENANT_ID=consumers. The sign-in itself is on the connector's card."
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
    @State private var shopping = false

    var body: some View {
        let doc = workforce.store.doc
        WFPage(intro: "A skill is a set of instructions for a kind of task. Write one once and give it to any number of agents. Agents also write their own, when they work out a way of doing something that will be needed again.", add: "Add skill", id: "workforce.addSkill", action: { editing = WFSkill() }) {
            HStack(spacing: 8) {
                Button("Add from library…") { browsing = true }.llButton().accessibilityIdentifier("workforce.skillLibrary")
                Button(WFSkillShop.button) { shopping = true }.llButton().accessibilityIdentifier("workforce.skillShop")
                Button("Import a skill folder…") { SkillLibrary.importFolder(into: workforce.store) }.llButton()
                Text("\(SkillLibrary.entries().count) in the library on this Mac").font(.ll(.footnote)).foregroundStyle(LL.muted)
            }
            if doc.skills.isEmpty { WFPageCard { Text("No skills yet. A good first one is your house style for writing.").foregroundStyle(LL.muted) } }
            // A skill is a card, three in a row, like a connector.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 180), spacing: 10, alignment: .top), count: 3), alignment: .leading, spacing: 10) {
                ForEach(doc.skills) { skill in
                    let count = doc.members.filter { $0.skillIds.contains(skill.id) }.count
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            LLIcon("sparkles", size: 18).foregroundStyle(LL.emberInk)
                            Text(skill.name.isEmpty ? "Skill" : skill.name).font(.ll(.body, .semibold)).foregroundStyle(LL.ink).lineLimit(2)
                        }
                        HStack(spacing: 6) {
                            WFTag("\(count) agent\(count == 1 ? "" : "s")")
                            if skill.isLearned { WFTag("Learned by \(doc.member(skill.learnedBy)?.displayName ?? "an agent")") }
                            if !skill.source.isEmpty { WFTag(skill.source == "library" ? "Library" : "Imported") }
                        }
                        if !skill.description.isEmpty {
                            Text(skill.description).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(4).fixedSize(horizontal: false, vertical: true).help(skill.description)
                        }
                        Spacer(minLength: 4)
                        HStack(spacing: 8) {
                            if skill.isLearned {
                                Toggle("Locked", isOn: Binding(get: { skill.locked }, set: { on in
                                    var changed = skill
                                    changed.locked = on
                                    workforce.store.save(changed)
                                }))
                                .toggleStyle(.switch).controlSize(.small).tint(LL.ember).help("A locked skill stays as it is. An unlocked one is improved by the agent that wrote it.")
                            }
                            Spacer(minLength: 0)
                            LLIconButton("pencil", "Edit \(skill.name)") { editing = skill }
                            LLDeleteButton(label: "Delete \(skill.name)") { deleting = skill }
                        }
                    }
                    .padding(12).frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
                    .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("workforce.skill.\(skill.name)")
                }
            }
        }
        .sheet(isPresented: $browsing) { SkillLibraryView().environment(workforce) }
        .sheet(isPresented: $shopping) { WFSkillShopSheet().environment(workforce) }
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

/// Cards or a list: the switch on the pages that offer both, and the three columns the cards sit in.
struct WFLayoutSwitch: View {
    @Binding var layout: String
    /// Three cards in a row, and fewer where a card would be too narrow for its buttons (a small window with the assistant open).
    static func inARow(_ width: CGFloat?) -> Int { width.map { min(3, max(1, Int(($0 + 10) / 230))) } ?? 3 }

    var body: some View {
        LLSegmented(options: [("cards", "Cards"), ("list", "List")], selection: $layout)
            .accessibilityIdentifier("workforce.layout")
    }
}

/// The cards of a page, three in a row where there is room.
struct WFCards<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var width: CGFloat?

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 180), spacing: 10, alignment: .top), count: WFLayoutSwitch.inARow(width)), alignment: .leading, spacing: 10) { content }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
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
