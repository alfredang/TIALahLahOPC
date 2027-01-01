import SwiftUI
import UniformTypeIdentifiers

/// Setup on the iPhone and iPad: everything on one page. The Mac has a Company, a Connectors and a
/// Skills page of its own, and the rest in Settings (MacSettingsPane), made of the same sections.
struct WFSetupView: View {
    /// The phone has the company on its own page.
    var showsCompany = true
    /// Sections shown first.
    var top: AnyView?
    @Environment(Workforce.self) private var workforce
    @State private var editingConnector: WFConnector?
    @State private var editingSkill: WFSkill?
    @State private var shoppingSkills = false
    @State private var showingConsent = false

    private var doc: WorkforceDoc { workforce.store.doc }

    var body: some View {
        @Bindable var store = workforce.store
        Form {
            Group {
                if let top { top }
                if showsCompany {
                Section {
                    WFCompanyFields()
                    WFCoordinatorPicker()
                    WFReviewToggle()
                } header: { Text("Company") } footer: {
                    Text("Agents are told the company name, the mission, the vision and what you write about the business. The coordinator gets new work in Hub & Spoke and sorts new cards in Kanban.")
                }
                }

                Section {
                    ForEach(doc.connectors) { connector in
                        Button { editingConnector = connector } label: {
                            WFSetupRow(title: connector.name.isEmpty ? "Connector" : connector.name, detail: connector.place, off: !connector.enabled)
                        }
                        .buttonStyle(.plain)
                    }
                    Button { editingConnector = WFConnector() } label: { Label("Add connector", systemImage: "plus") }
                        .accessibilityIdentifier("workforce.addConnector")
                } header: { Text("Connectors (MCP)") } footer: {
                    Text("A connector is a remote MCP server. Its tools become available to the agents you switch it on for.")
                }

                Section {
                    ForEach(doc.skills) { skill in
                        Button { editingSkill = skill } label: { WFSetupRow(title: skill.name.isEmpty ? "Skill" : skill.name, detail: skill.description) }
                            .buttonStyle(.plain)
                    }
                    Button { editingSkill = WFSkill() } label: { Label("Add skill", systemImage: "plus") }
                    Button { shoppingSkills = true } label: { Label(WFSkillShop.button, systemImage: "square.and.arrow.down") }
                        .accessibilityIdentifier("workforce.skillShop")
                } header: { Text("Skills") } footer: {
                    Text("A skill is a set of instructions you write once and give to any number of agents.")
                }

                WFModelSections()

                Section {
                    Toggle("Run agents on this device", isOn: $store.settings.runsAgentsHere)
                    WFConsentRow { showingConsent = true }
                    if !workforce.store.syncNote.isEmpty {
                        Text(workforce.store.syncNote).font(.ll(.footnote)).foregroundStyle(Theme.calendarMissed)
                    }
                } header: { Text("This device") } footer: {
                    Text("With this on, this device works the board's cards and fires schedules while the app is open. Leave it off to let your Mac do the work; the team and the board sync through iCloud.")
                }

                WFTeamFileSection()
            }
            .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .formStyle(.grouped)
        .sheet(item: $editingConnector) { WFConnectorEditor(connector: $0) }
        .sheet(item: $editingSkill) { WFSkillEditor(skill: $0) }
        .sheet(isPresented: $shoppingSkills) { WFSkillShopSheet().environment(workforce) }
        .sheet(isPresented: $showingConsent) { WFConsentSheet() }
    }
}

// MARK: Pieces of the setup, shared with the Mac's own pages

/// The company's name, mission, vision and business. Typed into a draft and saved when a field is left
/// or the page closes, so each key press is not a change to the shared team.
struct WFCompanyFields: View {
    @Environment(Workforce.self) private var workforce
    /// Called after a change was saved.
    var saved: () -> Void = {}
    /// What the page shows between Vision and About the business: the goals, on the Mac's Company Profile.
    var middle: AnyView? = nil
    private enum Field { case name, mission, vision, revenue, about }
    @State private var name = ""
    @State private var mission = ""
    @State private var vision = ""
    @State private var revenue = ""
    @State private var about = ""
    @State private var loaded = false
    @FocusState private var focus: Field?

    private var doc: WorkforceDoc { workforce.store.doc }

    var body: some View {
        Group {
            box("Company name", $name, "Your company's name.", 1...1, .name)
                .accessibilityIdentifier("workforce.company.name")
            box("Mission", $mission, "What the company does, and for whom.", 2...6, .mission)
            box("Vision", $vision, "Where the company is going: what you want it to become.", 2...6, .vision)
            box("Revenue model", $revenue, "How the company earns: what it charges for, who pays, and how often.", 2...6, .revenue)
            if let middle { middle }
            box("About the business", $about, "What you sell and to whom, how the business earns, what you are working on now.", 5...16, .about)
                .accessibilityIdentifier("workforce.setup.about")
        }
        .onChange(of: focus) { save() }
        .onAppear { if !loaded { load() } }
        .onDisappear { save() }
        // Changed on another device, or by an import, while nothing is being typed here.
        .onChange(of: [doc.companyName, doc.mission, doc.vision, doc.revenueModel, doc.about]) { if focus == nil { load() } }
    }

    private func box(_ title: String, _ text: Binding<String>, _ prompt: String, _ lines: ClosedRange<Int>, _ field: Field) -> some View {
        #if os(macOS)
        LLField(title) {
            TextField(title, text: text, prompt: Text(prompt), axis: .vertical).labelsHidden().lineLimit(lines).textFieldStyle(LLFieldStyle()).focused($focus, equals: field)
        }
        #else
        TextField(title, text: text, prompt: Text("\(title): \(prompt)"), axis: .vertical).lineLimit(1...lines.upperBound).focused($focus, equals: field)
        #endif
    }

    private func load() {
        (name, mission, vision, revenue, about) = (doc.companyName, doc.mission, doc.vision, doc.revenueModel, doc.about)
        loaded = true
    }

    private func save() {
        guard loaded, (name, mission, vision, revenue, about) != (doc.companyName, doc.mission, doc.vision, doc.revenueModel, doc.about) else { return }
        workforce.store.setMeta {
            $0.companyName = String(name.prefix(200))
            $0.mission = String(mission.prefix(2_000))
            $0.vision = String(vision.prefix(2_000))
            $0.revenueModel = String(revenue.prefix(2_000))
            $0.about = String(about.prefix(8_000))
        }
        saved()
    }
}

struct WFCoordinatorPicker: View {
    @Environment(Workforce.self) private var workforce

    var body: some View {
        let doc = workforce.store.doc
        Picker("Coordinator", selection: Binding(get: { doc.coordinatorId ?? "" }, set: { value in
            workforce.store.setMeta { $0.coordinatorId = value.isEmpty ? nil : value }
        })) {
            Text(doc.coordinatorId == nil ? (doc.coordinator.map { "Automatic (\($0.displayName))" } ?? "Automatic") : "Automatic").tag("")
            ForEach(doc.members.filter(\.isAgent)) { Text($0.displayName).tag($0.id) }
        }
    }
}

struct WFReviewToggle: View {
    @Environment(Workforce.self) private var workforce

    var body: some View {
        Toggle("A person approves finished cards", isOn: Binding(get: { workforce.store.doc.reviewBeforeDone }, set: { value in
            workforce.store.setMeta { $0.reviewBeforeDone = value }
        }))
    }
}

/// Whether the notice about sending data to model providers is agreed, and the way to change that.
struct WFConsentRow: View {
    @Environment(Workforce.self) private var workforce
    var read: () -> Void

    var body: some View {
        if workforce.store.settings.consented {
            if let date = workforce.store.settings.consentedAt {
                Text("You agreed to send tasks to your model providers on \(date.formatted(date: .long, time: .omitted)).").font(.ll(.footnote)).foregroundStyle(Theme.secondaryText)
            }
            Button("Withdraw agreement to send data to model providers", role: .destructive) { workforce.store.settings.consented = false }
        } else {
            Button("Read and agree to the AI data notice", action: read)
        }
    }
}

struct WFSetupRow: View {
    var title: String
    var detail: String
    var off = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                if !detail.isEmpty { Text(detail).font(.ll(.caption)).foregroundStyle(Theme.secondaryText).lineLimit(1) }
            }
            Spacer()
            if off { Text("Off").font(.ll(.caption)).foregroundStyle(Theme.faintText) }
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faintText)
        }
        .contentShape(Rectangle())
    }
}

/// Export, import, and ready-made teams.
struct WFTeamFileSection: View {
    @Environment(Workforce.self) private var workforce
    @State private var exporting = false
    @State private var importing = false
    @State private var pendingImport: (data: Data, doc: WorkforceDoc)?
    @State private var pendingSample: WFSample?
    @State private var note = ""

    private var doc: WorkforceDoc { workforce.store.doc }

    var body: some View {
        Section {
            Button { exporting = true } label: { Label("Export team file", systemImage: "square.and.arrow.up") }
                .fileExporter(isPresented: $exporting, document: WFTeamFile(data: workforce.store.exportData()), contentType: .json, defaultFilename: "workforce") { result in
                    if case .failure(let error) = result { note = error.localizedDescription } else { note = "Team file exported." }
                }
            Button { importing = true } label: { Label("Import team file", systemImage: "square.and.arrow.down") }
                .fileImporter(isPresented: $importing, allowedContentTypes: [.json], onCompletion: read)
                .confirmationDialog("Replace the team with this file?", isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }), titleVisibility: .visible) {
                    Button("Replace team", role: .destructive, action: replace)
                } message: {
                    Text("Your \(doc.members.count) members and \(doc.cards.count) cards are replaced by the file's \(pendingImport?.doc.members.count ?? 0) members and \(pendingImport?.doc.cards.count ?? 0) cards, on all your Apple devices.")
                }
            if doc.members.isEmpty {
                Button { workforce.store.createStarterTeam() } label: { Label("Start a team: you and five AI agents", systemImage: "sparkles") }
            }
            Menu {
                ForEach(WFSample.all) { sample in
                    Button("\(sample.title), \(sample.summary)") { if doc.members.isEmpty { load(sample) } else { pendingSample = sample } }
                }
            } label: { Label("Load a sample company…", systemImage: "building.2") }
                .accessibilityIdentifier("workforce.setup.sample")
                .confirmationDialog("Replace your team with \(pendingSample?.title ?? "the sample")?", isPresented: Binding(get: { pendingSample != nil }, set: { if !$0 { pendingSample = nil } }), titleVisibility: .visible) {
                    Button("Replace team", role: .destructive) { if let pendingSample { load(pendingSample, replace: true) } }
                } message: {
                    Text(warning)
                }
            if !note.isEmpty { Text(note).font(.ll(.footnote)).foregroundStyle(Theme.secondaryText) }
        } header: { Text("Team file") } footer: {
            Text("workforce.json holds the company, team, org chart, connectors, skills and board. It opens in LahLah OPC on iPhone, iPad, Mac, Android and Windows. API keys and secrets are never in it.")
        }
    }

    private var warning: String {
        "Your company profile, projects, ontology pages, company and team memory, CEO notes, teams, \(doc.members.count) members, connectors, skills and \(doc.cards.count) cards are replaced, on all your Apple devices. Export the team file first to keep them."
    }

    private func load(_ sample: WFSample, replace: Bool = false) {
        pendingSample = nil
        note = workforce.loadSampleCompany(sample, replace: replace) ? "\(sample.title) is loaded. Its schedules are switched off." : "Not loaded: the team already has members."
    }

    private func read(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            pendingImport = (data, try WorkforceDoc(data: data))
        } catch {
            note = "Not imported: \(WorkforceEngine.text(of: error))"
        }
    }

    private func replace() {
        guard let pending = pendingImport else { return }
        do {
            try workforce.store.importData(pending.data)
            note = "Imported \(pending.doc.members.count) members and \(pending.doc.cards.count) cards."
        } catch {
            note = "Not imported: \(WorkforceEngine.text(of: error))"
        }
        pendingImport = nil
    }
}

/// The API keys, and the model new agents start on.
struct WFModelSections: View {
    @Environment(Workforce.self) private var workforce
    @State private var editingProvider: WFProvider?
    @State private var showsMoreProviders = false
    @State private var removingKey: WFProvider?
    @State private var testingKeys: Set<WFProvider> = []
    @State private var keyResults: [WFProvider: (works: Bool, message: String)] = [:]
    @State private var applyingToAll = false
    @State private var applyNote = ""

    private var doc: WorkforceDoc { workforce.store.doc }

    var body: some View {
        Section {
            ForEach(WFProvider.mainProviders) { mainProvider($0) }
            DisclosureGroup(isExpanded: $showsMoreProviders) {
                ForEach(WFProvider.moreProviders) { provider in
                    Button { editingProvider = provider } label: {
                        WFSetupRow(title: provider.title, detail: hasKey(provider) ? "API key saved on this device" : "No API key")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("workforce.provider.\(provider.rawValue)")
                }
            } label: {
                Text("More providers").accessibilityIdentifier("workforce.settings.moreProviders")
            }
        } header: {
            Text("AI models").sheet(item: $editingProvider) { WFProviderEditor(provider: $0) }
        } footer: {
            Text("Agents run on the provider you choose for each one, with your own API key. Keys stay in this device's Keychain.")
        }

        defaultModel
    }

    private func hasKey(_ provider: WFProvider) -> Bool {
        !workforce.store.secrets.secret(WFSecretKey.provider(provider)).isEmpty
    }

    /// One of the three main providers: its key status and the four things to do with a key.
    private func mainProvider(_ provider: WFProvider) -> some View {
        let saved = hasKey(provider)
        let id = provider.rawValue
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(provider.title).font(.ll(.body, .semibold))
                Spacer()
                Text(saved ? "API key saved" : "No API key")
                    .font(.ll(.caption))
                    .foregroundStyle(saved ? Theme.accent : Theme.secondaryText)
                    .accessibilityIdentifier("workforce.settings.status.\(id)")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { keyButtons(provider, saved: saved); keyLinks(provider, saved: saved) }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 16) { keyButtons(provider, saved: saved) }
                    HStack(spacing: 16) { keyLinks(provider, saved: saved) }
                }
            }
            .font(.ll(.callout))
            if let result = keyResults[provider] {
                Text(result.message)
                    .font(.ll(.footnote))
                    .foregroundStyle(result.works ? Theme.secondaryText : Theme.calendarMissed)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("workforce.settings.result.\(id)")
            }
        }
        // Borderless, so each button in the row takes its own tap.
        .buttonStyle(.borderless)
        .confirmationDialog("Remove the \(provider.title) API key?", isPresented: Binding(get: { removingKey == provider }, set: { if !$0 { removingKey = nil } }),
                            titleVisibility: .visible) {
            Button("Remove key", role: .destructive) {
                workforce.store.secrets.setSecret("", for: WFSecretKey.provider(provider))
                keyResults[provider] = nil
                removingKey = nil
            }
            .accessibilityIdentifier("workforce.settings.remove.confirm")
        } message: {
            Text("The key is deleted from this device's Keychain. Agents on \(provider.title) stop working on this device until you enter a key again.")
        }
    }

    @ViewBuilder
    private func keyButtons(_ provider: WFProvider, saved: Bool) -> some View {
        Button(saved ? "Replace key" : "Enter key") {
            keyResults[provider] = nil
            editingProvider = provider
        }
            .accessibilityIdentifier("workforce.settings.key.\(provider.rawValue)")
        if saved {
            Button("Remove key", role: .destructive) { removingKey = provider }
                .accessibilityIdentifier("workforce.settings.remove.\(provider.rawValue)")
        }
    }

    @ViewBuilder
    private func keyLinks(_ provider: WFProvider, saved: Bool) -> some View {
        Button(testingKeys.contains(provider) ? "Testing…" : "Test key") { testKey(provider) }
            .disabled(!saved || testingKeys.contains(provider))
            .accessibilityIdentifier("workforce.settings.test.\(provider.rawValue)")
        if let url = provider.keyURL {
            Link("Get a key", destination: url)
                .accessibilityIdentifier("workforce.settings.getKey.\(provider.rawValue)")
        }
    }

    private func testKey(_ provider: WFProvider) {
        testingKeys.insert(provider)
        keyResults[provider] = nil
        let key = workforce.store.secrets.secret(WFSecretKey.provider(provider))
        let baseURL = workforce.store.settings.baseURL(provider)
        Task {
            keyResults[provider] = await WFProviderClient.testKey(provider: provider, baseURL: baseURL, apiKey: key, http: workforce.engine.http)
            testingKeys.remove(provider)
        }
    }

    /// The provider the default-model pickers show: the stored one (its model id may still be
    /// being typed), else the app default's.
    private var defaultProvider: WFProvider {
        WFProvider(rawValue: workforce.store.settings.defaultProvider) ?? .anthropic
    }

    /// "from Claude Haiku 5.5", or "from their current models (3 on Claude Haiku 5.5, 2 on GPT-6 Luna)".
    private func currentModels(of members: [WFMember]) -> String {
        let counts = Dictionary(grouping: members) { WFModelRef.newAgent(provider: $0.model.provider, model: $0.model.model).label }.mapValues(\.count)
        guard counts.count > 1 else { return "from \(counts.keys.first ?? "")" }
        return "from their current models (\(counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.value) on \($0.key)" }.joined(separator: ", ")))"
    }

    private func setDefault(_ provider: WFProvider, model: String) {
        var settings = workforce.store.settings
        settings.defaultProvider = provider.rawValue
        settings.defaultModel = model
        workforce.store.settings = settings
        applyNote = ""
    }

    private var defaultModel: some View {
        let provider = defaultProvider
        let target = workforce.store.settings.newAgentModel
        let shownModel = target.provider == provider.rawValue ? target.model : ""
        let moving = doc.agents(notOn: target)
        let changing = moving.count
        let agents = "\(changing) AI agent\(changing == 1 ? "" : "s")"
        return Section {
            Picker("Provider", selection: Binding(get: { provider }, set: { setDefault($0, model: $0.model(keeping: target.model)) })) {
                // The three main providers, and any other that has a key on this device.
                ForEach(WFProvider.allCases.filter { WFProvider.mainProviders.contains($0) || $0 == provider || hasKey($0) }) {
                    Text($0.title).tag($0)
                }
            }
            .accessibilityIdentifier("workforce.settings.default.provider")
            if provider.modelChoices.isEmpty {
                TextField("Model id", text: Binding(get: { workforce.store.settings.defaultModel }, set: { setDefault(provider, model: $0) }),
                          prompt: Text("Type a model id"))
                    .wfPlainInput()
                    .accessibilityIdentifier("workforce.settings.default.modelId")
            } else {
                Picker("Model", selection: Binding(get: { shownModel }, set: { setDefault(provider, model: $0) })) {
                    if !provider.builtInModels.contains(shownModel) { Text(shownModel.isEmpty ? "Choose…" : shownModel).tag(shownModel) }
                    ForEach(provider.modelChoices, id: \.id) { Text($0.label).tag($0.id) }
                }
                .accessibilityIdentifier("workforce.settings.default.model")
            }
            Button("Use this model for all AI agents") {
                applyNote = ""
                applyingToAll = true
            }
            .accessibilityIdentifier("workforce.settings.applyAll")
            .confirmationDialog("Change \(agents) to \(target.label)?", isPresented: $applyingToAll, titleVisibility: .visible) {
                Button("Change \(agents)") {
                    guard changing > 0 else { return }
                    let changed = workforce.store.useModelForAllAgents(target)
                    applyNote = "Changed \(changed) AI agent\(changed == 1 ? "" : "s") to \(target.label)."
                }
                .disabled(changing == 0)
                .accessibilityIdentifier("workforce.settings.applyAll.confirm")
            } message: {
                Text(changing == 0
                     ? "Every AI agent is already on \(target.label) with the default effort. There is nothing to change."
                     : "\(agents) change\(changing == 1 ? "s" : "") \(currentModels(of: moving)) to \(target.label), switched-off agents included, and the effort goes back to the model's default. People are not changed. The team changes on all your Apple devices.")
            }
            if !applyNote.isEmpty {
                Text(applyNote).font(.ll(.footnote)).foregroundStyle(Theme.secondaryText)
                    .accessibilityIdentifier("workforce.settings.applyAll.note")
            }
        } header: { Text("Default model for new agents") } footer: {
            Text("New agents on this device start on \(target.label): a blank agent, a template, a starter team and the sample company. The choice is kept on this device, not in the team file.")
        }
    }
}

extension WFProvider {
    /// Where a key for this provider is created.
    var keyPage: String {
        switch self {
        case .anthropic: return "platform.claude.com"
        case .openai: return "platform.openai.com"
        case .deepseek: return "platform.deepseek.com"
        case .glm: return "z.ai (or open.bigmodel.cn in China)"
        case .kimi: return "platform.moonshot.ai (or platform.moonshot.cn in China)"
        case .openrouter: return "openrouter.ai"
        case .minimax: return "platform.minimax.io"
        }
    }
}

/// Company Profile ▸ the company profile file (spec section 43): out as JSON, and back in after the CEO says so.
struct WFCompanyFileSection: View {
    @Environment(Workforce.self) private var workforce
    @State private var exporting = false
    @State private var importing = false
    @State private var incoming: WFCompanyFile.Profile?
    @State private var note = ""

    private var doc: WorkforceDoc { workforce.store.doc }
    private var appName: String { "LahLah OPC \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")" }
    private var file: WFTeamFile {
        WFTeamFile(data: WFCompanyFile.json(WFCompanyFile.profile(of: doc), now: WFTime.string(Date()), app: appName).data(pretty: true))
    }

    var body: some View {
        Section {
            Button { exporting = true } label: { Label("Export company profile…", systemImage: "square.and.arrow.up") }
                .accessibilityIdentifier("workforce.company.export")
                .fileExporter(isPresented: $exporting, document: file, contentType: .json, defaultFilename: WFCompanyFile.fileName(doc.companyName)) { result in
                    if case .failure(let error) = result { note = error.localizedDescription } else { note = "Company profile exported." }
                }
            Button { importing = true } label: { Label("Import company profile…", systemImage: "square.and.arrow.down") }
                .accessibilityIdentifier("workforce.company.import")
                .fileImporter(isPresented: $importing, allowedContentTypes: [.json], onCompletion: read)
                .confirmationDialog("Replace the profile with the profile of \(incoming.map { $0.name.isEmpty ? "a company with no name" : $0.name } ?? "")?",
                                    isPresented: Binding(get: { incoming != nil }, set: { if !$0 { incoming = nil } }), titleVisibility: .visible) {
                    Button("Replace profile", role: .destructive, action: replace)
                } message: {
                    Text("The name, mission, vision, revenue model and about the business are replaced. The team, projects and tasks stay as they are.")
                }
            if !note.isEmpty { Text(note).font(.ll(.footnote)).foregroundStyle(.secondary).accessibilityIdentifier("workforce.company.file.note") }
        } header: { Text("Company profile file") } footer: {
            Text("The name, mission, vision, revenue model and about the business as one JSON file, for LahLah OPC on another device or computer. It holds no people, agents, tasks or keys. The whole company moves with the team file.")
        }
    }

    private func read(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count <= 20_000_000 else { note = "This file could not be read."; return }
        switch WFCompanyFile.read(data) {
        case .success(let profile): incoming = profile
        case .failure(let problem): note = problem.message
        }
    }

    private func replace() {
        guard let incoming else { return }
        workforce.store.setMeta { WFCompanyFile.apply(incoming, to: &$0) }
        note = "Imported the profile of \(incoming.name.isEmpty ? "the company" : incoming.name). Agents use it from their next task."
        self.incoming = nil
    }
}

/// The team file as a document, for the system's export sheet.
struct WFTeamFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct WFConnectorEditor: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    @State var connector: WFConnector
    @State private var token = ""
    @State private var testing = false
    @State private var result = ""
    @State private var failed = false

    private var isNew: Bool { !workforce.store.doc.connectors.contains { $0.id == connector.id } }
    /// The ready-made connector this is, when it takes a key.
    private var ready: WFReadyConnector? { WFReadyConnector.all.first { $0.url == connector.url && !$0.key.isEmpty } }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Name", text: $connector.name, prompt: Text("e.g. Team notes")).accessibilityIdentifier("workforce.connector.name")
                        TextField("https://…/mcp", text: $connector.url).wfPlainInput().accessibilityIdentifier("workforce.connector.url")
                        Toggle("Enabled", isOn: $connector.enabled)
                        SecureField(ready?.key ?? "Access token (optional)", text: $token).accessibilityIdentifier("workforce.connector.token")
                        if let ready, let page = URL(string: ready.keyPage) {
                            Link("Create a \(ready.name) API key", destination: page).accessibilityIdentifier("workforce.connector.keyPage")
                        }
                    } header: { Text("MCP server") } footer: {
                        Text("Remote MCP servers over Streamable HTTP. The token is sent as a Bearer header and stays in this device's Keychain. Tools appear to agents as \(connector.slug)__<tool>.")
                    }
                    Section {
                        Button(testing ? "Testing…" : "Test connection") { test() }
                            .disabled(testing || connector.url.isEmpty)
                            .accessibilityIdentifier("workforce.connector.test")
                        if !result.isEmpty {
                            Text(result).font(.ll(.footnote)).foregroundStyle(failed ? Theme.calendarMissed : Theme.secondaryText).textSelection(.enabled)
                                .accessibilityIdentifier("workforce.connector.result")
                        }
                    }
                    if !isNew {
                        Section { Button("Delete connector", role: .destructive) { workforce.store.deleteConnector(connector.id); dismiss() } }
                    }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .formStyle(.grouped)
            .navigationTitle(isNew ? "New connector" : connector.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        connector.url = connector.url.trimmingCharacters(in: .whitespacesAndNewlines)
                        workforce.store.secrets.setSecret(token, for: WFSecretKey.connector(connector.id))
                        workforce.store.save(connector)
                        dismiss()
                    }
                    .disabled(connector.name.trimmingCharacters(in: .whitespaces).isEmpty || connector.url.isEmpty)
                    .accessibilityIdentifier("workforce.connector.save")
                }
            }
            .onAppear { token = workforce.store.secrets.secret(WFSecretKey.connector(connector.id)) }
        }
        .wfSheetSize(width: 480, height: 460)
    }

    private func test() {
        testing = true
        result = ""
        let current = connector
        let secret = token
        Task {
            do {
                let tools = try await WFMCPClient.make(connector: current, token: secret, http: workforce.engine.http).listTools()
                failed = false
                result = tools.isEmpty ? "Connected. The server offers no tools." : "Connected. \(tools.count) tool\(tools.count == 1 ? "" : "s"): " + tools.map(\.name).joined(separator: ", ")
            } catch {
                failed = true
                result = WorkforceEngine.text(of: error)
            }
            testing = false
        }
    }
}

struct WFSkillEditor: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    @State var skill: WFSkill

    private var isNew: Bool { !workforce.store.doc.skills.contains { $0.id == skill.id } }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section("Skill") {
                        TextField("Name", text: $skill.name, prompt: Text("e.g. House style"))
                        TextField("One line on when to use it", text: $skill.description)
                    }
                    Section("Instructions") {
                        TextField("What an agent with this skill should do, step by step.", text: $skill.instructions, axis: .vertical)
                            .lineLimit(6...24)
                    }
                    if skill.isLearned {
                        Section {
                            Toggle("Lock this skill", isOn: $skill.locked).accessibilityIdentifier("workforce.skill.locked")
                        } footer: { Text("\(workforce.store.doc.member(skill.learnedBy)?.displayName ?? "An agent") worked this out from its own tasks and keeps improving it. Lock it to keep it as it is now.") }
                    }
                    if !isNew {
                        Section { Button("Delete skill", role: .destructive) { workforce.store.deleteSkill(skill.id); dismiss() } }
                    }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .formStyle(.grouped)
            .navigationTitle(isNew ? "New skill" : skill.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { workforce.store.save(skill); dismiss() }
                        .disabled(skill.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .wfSheetSize(width: 520, height: 560)
    }
}

struct WFProviderEditor: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    var provider: WFProvider
    @State private var key = ""
    @State private var baseURL = ""
    @State private var testing = false
    @State private var result = ""
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        SecureField("API key", text: $key).accessibilityIdentifier("workforce.provider.key")
                    } header: { Text("\(provider.title) API key") } footer: {
                        Text("Create a key at \(provider.keyPage). It is stored in this device's Keychain and sent only to \(provider.title).")
                    }
                    Section {
                        TextField(provider.defaultBaseURL, text: $baseURL).wfPlainInput()
                        if let china = provider.chinaBaseURL {
                            Button("Use the China endpoint") { baseURL = china }
                            Button("Use the international endpoint") { baseURL = "" }
                        }
                    } header: { Text("Base URL") } footer: {
                        Text("Leave empty for \(provider.defaultBaseURL).")
                    }
                    Section {
                        Button(testing ? "Testing…" : "Test the key (loads the model list)") { test() }
                            .disabled(testing || key.trimmingCharacters(in: .whitespaces).isEmpty)
                        if !result.isEmpty {
                            Text(result).font(.ll(.footnote)).foregroundStyle(failed ? Theme.calendarMissed : Theme.secondaryText)
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .formStyle(.grouped)
            .navigationTitle(provider.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        workforce.store.secrets.setSecret(key, for: WFSecretKey.provider(provider))
                        workforce.store.settings.baseURLs[provider.rawValue] = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                        dismiss()
                    }
                    .accessibilityIdentifier("workforce.provider.save")
                }
            }
            .onAppear {
                key = workforce.store.secrets.secret(WFSecretKey.provider(provider))
                baseURL = workforce.store.settings.baseURLs[provider.rawValue] ?? ""
            }
        }
        .wfSheetSize(width: 480, height: 460)
    }

    private func test() {
        testing = true
        result = ""
        let base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        // A key typed just now is saved first, then tested.
        workforce.store.secrets.setSecret(secret, for: WFSecretKey.provider(provider))
        workforce.store.settings.baseURLs[provider.rawValue] = base
        Task {
            let outcome = await WFProviderClient.testKey(provider: provider, baseURL: base.isEmpty ? provider.defaultBaseURL : base,
                                                         apiKey: secret, http: workforce.engine.http)
            failed = !outcome.works
            result = outcome.message
            testing = false
        }
    }
}
