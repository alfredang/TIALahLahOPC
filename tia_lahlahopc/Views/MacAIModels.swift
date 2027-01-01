import SwiftUI

/// Company ▸ AI Providers (spec sections 50 and 65): choose what powers the agents (a subscription or an API key), connect it,
/// and pick its model. Picking a choice opens its own steps and its models; picking a model puts it in use.
struct MacAIModels: View {
    @Environment(Workforce.self) private var workforce
    @State private var openId = ""
    @State private var loaded: [WFProvider: [String]] = [:]
    @State private var loading: WFProvider?
    @State private var note = ""
    @State private var asking = false
    @State private var width: CGFloat = 900

    private var setup: WFAISetup { WFAISetup(workforce.store) }

    var body: some View {
        let setup = setup, choice = openId.isEmpty ? setup.toOpen : WFAIChoice.named(openId)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                inUse(setup, open: choice)
                if !note.isEmpty { Text(note).font(.ll(size: 13, weight: .medium)).foregroundStyle(LL.ink).accessibilityIdentifier("ai.note") }
                Text("What powers your agents?").font(.ll(size: 15, weight: .bold)).foregroundStyle(LL.ink).padding(.top, 6).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: width > 860 ? 4 : 2), spacing: 10) {
                    ForEach(WFAIChoice.all) { card($0, setup, open: choice) }
                }
                steps(choice, setup)
            }
            .buttonStyle(LLButtonStyle())
            .textFieldStyle(LLFieldStyle())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .font(.ll(.body))
        // A key that is set brings its models by itself, once for each time the page is open.
        .task(id: choice.runner == .api && setup.isReady(choice) ? choice.id : "") {
            guard choice.runner == .api, setup.isReady(choice), loaded[choice.provider] == nil else { return }
            loading = choice.provider
            loaded[choice.provider] = (try? await models(of: choice.provider)) ?? []
            loading = nil
        }
    }

    private func models(of provider: WFProvider) async throws -> [String] {
        let store = workforce.store
        return try await WFProviderClient.models(provider: provider, baseURL: store.settings.baseURL(provider),
                                                 apiKey: store.secrets.secret(WFSecretKey.provider(provider)), http: workforce.engine.http)
    }

    // MARK: What new agents run on

    private func inUse(_ setup: WFAISetup, open: WFAIChoice) -> some View {
        let works = setup.isReady(setup.inUse)
        let agents = workforce.store.doc.members.filter(\.isAgent).count
        let moving = workforce.store.doc.agents(notOn: setup.model, runner: setup.runner).count
        return HStack(spacing: 16) {
            Circle().fill(works ? LL.ok : LL.ember).frame(width: 11, height: 11)
                .background(Circle().fill((works ? LL.ok : LL.ember).opacity(0.2)).frame(width: 19, height: 19)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("New agents run on").font(.ll(size: 12.5)).foregroundStyle(LL.muted)
                Text(setup.label).font(.ll(size: 17, weight: .bold)).foregroundStyle(LL.ink).accessibilityIdentifier("ai.inUse")
                Text(works ? "Ready to work." : setup.isReady(open) && open != setup.inUse
                     ? "Not connected yet. \(open.title) is ready on this Mac: choose its model below." : "Not connected yet. Choose one below and connect it.")
                    .font(.ll(size: 13)).foregroundStyle(LL.muted)
            }
            Spacer(minLength: 0)
            if works, moving > 0 {
                Button("Use for all \(count(agents))…") { asking = true }
                    .confirmationDialog("Use this for all AI agents?", isPresented: $asking, titleVisibility: .visible) {
                        Button("Change \(count(moving))") {
                            let done = workforce.store.useForAllAgents(setup.model, runner: setup.runner)
                            note = "\(count(done)) now \(done == 1 ? "uses" : "use") \(setup.label)."
                        }
                    } message: {
                        Text("This changes \(count(moving)) to \(setup.label), switched-off agents included. Each changed agent's effort goes back to the default. People are not changed. The team changes on all your Apple devices.")
                    }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(works ? LL.hairline : LL.ember))
    }

    private func count(_ n: Int) -> String { "\(n) AI agent\(n == 1 ? "" : "s")" }

    // MARK: The choices

    private func state(_ choice: WFAIChoice, _ setup: WFAISetup) -> String {
        if setup.isReady(choice), choice == setup.inUse { return "In use" }
        guard choice.runner != .api else { return setup.isReady(choice) ? "Key set" : "No key" }
        return MacSubscriptions.shared.states[choice.runner]?.text ?? "Checking…"
    }

    private func card(_ choice: WFAIChoice, _ setup: WFAISetup, open: WFAIChoice) -> some View {
        let ready = setup.isReady(choice), on = choice == open
        return Button { openId = choice.id; note = "" } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 11) {
                    Text(choice.mark).font(.ll(size: 15, weight: .bold)).foregroundStyle(LL.ink)
                        .frame(width: 34, height: 34).background(LL.select, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: choice.runner == .api ? "key.fill" : "checkmark.seal.fill").font(.system(size: 8.5)).foregroundStyle(LL.emberInk)
                                .frame(width: 17, height: 17).background(LL.panel, in: Circle()).overlay(Circle().strokeBorder(LL.hairlineStrong)).offset(x: 5, y: 5)
                        }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(choice.title).font(.ll(size: 13.5, weight: .bold)).foregroundStyle(LL.ink)
                        Text(choice.about).font(.ll(size: 12)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Circle().fill(ready ? LL.ok : .clear).overlay(Circle().strokeBorder(ready ? LL.ok : LL.muted, lineWidth: 1.5)).frame(width: 7, height: 7)
                    Text(state(choice, setup)).font(.ll(size: 12, weight: .semibold)).foregroundStyle(ready ? LL.ok : LL.muted).lineLimit(2)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: width > 860 ? 108 : 84, alignment: .topLeading)
            .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? LL.ember : LL.hairline, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("ai.choice.\(choice.id)")
    }

    // MARK: Connect, then choose a model

    private func steps(_ choice: WFAIChoice, _ setup: WFAISetup) -> some View {
        let wide = width > 720, layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        let ready = setup.isReady(choice)
        return layout {
            VStack(alignment: .leading, spacing: 12) {
                stepTitle(1, "Connect your \(choice.title)", done: ready)
                if choice.runner == .api {
                    WFKeyConnect(choice: choice, isSet: ready, models: { loaded[choice.provider] = $0 }, load: { try await models(of: choice.provider) }, connected: { connected(choice) })
                } else {
                    WFSubscriptionConnect(choice: choice, connected: { connected(choice) })
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            Rectangle().fill(LL.hairline).frame(width: wide ? 1 : nil, height: wide ? nil : 1)
            VStack(alignment: .leading, spacing: 12) {
                stepTitle(2, "Choose a model", done: ready && choice == setup.inUse)
                Text(ready ? "Press a model to use it for new agents. Each agent can have its own in its editor." : "Connect your \(choice.title) first, then press the model you want.")
                    .font(.ll(size: 13)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                WFModelPicker(provider: choice.provider, ready: ready, loaded: loaded[choice.provider] ?? [], loading: loading == choice.provider,
                              current: choice == setup.inUse ? setup.modelInUse : "") { use(choice, model: $0) }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .id(choice.id)
        .fixedSize(horizontal: false, vertical: true)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
    }

    private func stepTitle(_ number: Int, _ title: String, done: Bool) -> some View {
        HStack(spacing: 8) {
            Group { if done { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) } else { Text("\(number)").font(.ll(size: 12, weight: .bold)) } }
                .foregroundStyle(done ? LL.panel : LL.emberInk).frame(width: 22, height: 22).background(done ? LL.ok : LL.emberSoft, in: Circle()).accessibilityHidden(true)
            Text(title).font(.ll(size: 14, weight: .bold)).foregroundStyle(LL.ink).accessibilityAddTraits(.isHeader)
        }
    }

    private func use(_ choice: WFAIChoice, model: String) {
        var settings = workforce.store.settings
        settings.defaultRunner = choice.runner
        settings.defaultProvider = choice.provider.rawValue
        settings.defaultModel = model
        workforce.store.settings = settings
        note = "New agents now run on \(setup.label)."
    }

    private func connected(_ choice: WFAIChoice) {
        // Asked with what was there before this choice was connected.
        var before = setup
        before.keys.remove(choice.provider)
        before.signedIn.remove(choice.runner)
        if let first = before.modelOnConnect(choice) { use(choice, model: first.model) }
    }
}

/// Step 1 of a subscription: is the program there and signed in, and if not, the lines to run.
private struct WFSubscriptionConnect: View {
    var choice: WFAIChoice
    var connected: () -> Void
    @State private var busy = false
    @State private var note = ""
    @State private var signing: MacSignIn?

    private var claude: Bool { choice.runner == .claudeCode }
    private var status: SubscriptionStatus? { MacSubscriptions.shared.states[choice.runner] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if status?.signedIn == true {
                WFReadyLine(text: "\(status?.text ?? ""), through \(choice.runner.app) on this Mac. No API key is needed.")
            } else {
                Text(status.map { "\($0.text) on this Mac." } ?? "Checking…").foregroundStyle(LL.ink)
                VStack(alignment: .leading, spacing: 8) {
                    if status?.missing == true { line("Install \(choice.runner.app). In Terminal, run:", claude ? "curl -fsSL https://claude.ai/install.sh | bash" : "npm install -g @openai/codex") }
                    line("Sign in with the account that has your \(claude ? "Claude" : "ChatGPT") plan. In Terminal, run:", claude ? "claude auth login" : "codex login")
                    Text("Then press Check again.")
                }
                .font(.ll(size: 13)).foregroundStyle(LL.ink)
            }
            HStack(spacing: 12) {
                if let status, !status.missing {
                    // A sign-in with an API key, or one without a plan, is not a subscription yet.
                    let subscribed = status.signedIn && !status.text.contains("not a subscription") && !status.text.contains("without")
                    Button(subscribed ? "Sign in again" : "Sign in with \(claude ? "Claude" : "ChatGPT")") {
                        let new = MacSignIn(choice.runner)
                        signing = new
                        new.start()
                    }
                    .buttonStyle(LLButtonStyle(kind: subscribed ? .standard : .primary))
                    .accessibilityIdentifier("ai.signIn")
                }
                Button(busy ? "Checking…" : "Check again") { check() }.disabled(busy)
                Link("About \(choice.runner.app)", destination: URL(string: claude ? "https://claude.com/product/claude-code" : "https://developers.openai.com/codex/cli")!).font(.ll(size: 13))
            }
            if !note.isEmpty { Text(note).font(.ll(size: 13)).foregroundStyle(LL.muted) }
            Text("The agents' work counts towards the plan's usage limits. LahLah OPC only starts \(choice.runner.app): it never reads, stores or shows your sign-in. The iPhone runs the same agents with an API key.")
                .font(.ll(size: 12.5)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
        }
        .sheet(item: $signing) { signIn in
            WFSignInSheet(signIn: signIn) {
                signing = nil
                if signIn.done {
                    note = "Signed in."
                    connected()
                }
            }
        }
    }

    private func line(_ text: String, _ command: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text).fixedSize(horizontal: false, vertical: true)
            Text(command).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                .padding(.horizontal, 8).padding(.vertical, 5).background(LL.select, in: RoundedRectangle(cornerRadius: 7))
        }
    }

    private func check() {
        let was = status?.signedIn == true
        busy = true
        Task {
            await MacSubscriptions.shared.check()
            busy = false
            note = "Checked at \(Date().formatted(date: .omitted, time: .shortened))."
            if !was, status?.signedIn == true { connected() }
        }
    }
}

extension MacSignIn: Identifiable {}

/// The window of one sign-in: Codex's one-time code, or a box for the code of Claude's page.
private struct WFSignInSheet: View {
    var signIn: MacSignIn
    var close: () -> Void
    @State private var pasted = ""
    @State private var note = ""

    private var claude: Bool { signIn.kind == .claudeCode }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sign in with \(signIn.kind.title)").font(.ll(size: 16, weight: .bold)).foregroundStyle(LL.ink).accessibilityAddTraits(.isHeader)
            if !signIn.error.isEmpty {
                Text(signIn.error).foregroundStyle(LL.danger).fixedSize(horizontal: false, vertical: true)
            } else {
                if claude {
                    Text(signIn.url.isEmpty ? "Opening the sign-in page…" : "Sign in in the browser window that opened.")
                } else {
                    Text("Open the page and enter this code:")
                    if signIn.code.isEmpty { Text("Asking for a code…").foregroundStyle(LL.muted) } else { boxes(signIn.code) }
                }
                HStack(spacing: 8) {
                    Button("Open the sign-in page") { if let url = URL(string: signIn.url) { NSWorkspace.shared.open(url) } }.disabled(signIn.url.isEmpty)
                    if !claude {
                        Button("Copy code") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(signIn.code, forType: .string)
                            note = "Code copied."
                        }
                        .disabled(signIn.code.isEmpty)
                    }
                }
                if claude, !signIn.url.isEmpty {
                    Text("Paste the code, if the page shows one").font(.ll(size: 13, weight: .semibold))
                    HStack(spacing: 8) {
                        TextField("Code", text: $pasted).onSubmit(submit)
                        Button("Submit", action: submit).buttonStyle(LLButtonStyle(kind: .primary))
                            .disabled(signIn.sent || pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                if !note.isEmpty { Text(note).foregroundStyle(LL.muted) }
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Waiting for you to authorize…").foregroundStyle(LL.muted) }
            }
            if !claude {
                Text("If ChatGPT refuses the code, switch on device code sign-in in ChatGPT ▸ Settings ▸ Security, then try again.")
                    .font(.ll(size: 12.5)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer()
                Button(signIn.error.isEmpty ? "Cancel" : "Close", action: end).keyboardShortcut(.cancelAction)
                if !signIn.error.isEmpty { Button("Try again") { pasted = ""; note = ""; signIn.start() }.buttonStyle(LLButtonStyle(kind: .primary)) }
            }
        }
        .font(.ll(size: 13))
        .foregroundStyle(LL.ink)
        .buttonStyle(LLButtonStyle())
        .textFieldStyle(LLFieldStyle())
        .padding(22)
        .frame(width: 460)
        .onChange(of: signIn.done) { _, done in if done { end() } }
        .onDisappear { signIn.stop() }
    }

    private func end() {
        signIn.stop()
        close()
    }

    private func submit() { note = signIn.submit(pasted) }

    private func boxes(_ code: String) -> some View {
        HStack(spacing: 5) {
            ForEach(Array(code.enumerated()), id: \.offset) { _, letter in
                if letter == "-" {
                    Text("–").foregroundStyle(LL.muted)
                } else {
                    Text(String(letter)).font(.system(size: 19, weight: .bold, design: .monospaced))
                        .frame(width: 34, height: 42).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(LL.hairlineStrong))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Code \(code.map(String.init).joined(separator: " "))")
    }
}

private struct WFReadyLine: View {
    var text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(LL.ok).accessibilityHidden(true)
            Text(text).font(.ll(size: 13, weight: .medium)).foregroundStyle(LL.ink).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Step 1 of an API key: paste it and press Connect, which saves it and tries it in one go.
private struct WFKeyConnect: View {
    @Environment(Workforce.self) private var workforce
    var choice: WFAIChoice
    var isSet: Bool
    var models: ([String]) -> Void
    var load: () async throws -> [String]
    var connected: () -> Void
    @State private var key = ""
    @State private var changing = false
    @State private var removing = false
    @State private var address = ""
    @State private var busy = false
    @State private var note = ""
    @State private var bad = false

    private var provider: WFProvider { choice.provider }
    private var savedAddress: String { workforce.store.settings.baseURLs[provider.rawValue] ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isSet, !changing {
                WFReadyLine(text: "Key set. It is in this Mac's Keychain.")
                HStack(spacing: 8) {
                    Button(busy ? "Testing…" : "Test key") { Task { await test() } }.disabled(busy)
                    Button("Change key") { changing = true }
                    LLDeleteButton(title: "Remove key", label: "Remove the \(provider.title) API key") { removing = true }
                        .confirmationDialog("Remove the \(provider.title) API key?", isPresented: $removing, titleVisibility: .visible) {
                            Button("Remove key", role: .destructive) {
                                workforce.store.secrets.setSecret("", for: WFSecretKey.provider(provider))
                                models([])
                                refresh()
                                say("Key removed.")
                            }
                        } message: { Text("The key is deleted from this Mac's Keychain. Agents on \(provider.title) stop working on this Mac until you enter a key again.") }
                }
            } else {
                HStack(spacing: 8) {
                    SecureField("\(provider.title) API key", text: $key, prompt: Text("Paste your \(provider.title) key")).onSubmit(connect)
                    Button(busy ? "Connecting…" : "Connect", action: connect).buttonStyle(LLButtonStyle(kind: .primary))
                        .disabled(busy || trimmed.isEmpty).accessibilityIdentifier("ai.connect")
                    if changing { Button("Cancel") { changing = false; key = "" } }
                }
                if let url = provider.keyURL { Link("Get a key", destination: url).font(.ll(size: 13)) }
                Text("The key is kept in this Mac's Keychain and sent only to \(provider.title). It is never exported or put in the team file.")
                    .font(.ll(size: 12.5)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            }
            if !note.isEmpty { Text(note).font(.ll(size: 13)).foregroundStyle(bad ? LL.danger : LL.muted).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            DisclosureGroup("Advanced: address of the API\(savedAddress.isEmpty ? "" : " (changed)")") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Base URL", text: $address, prompt: Text(provider.defaultBaseURL))
                    HStack(spacing: 8) {
                        Button("Save address") { save(address: address) }.disabled(address.trimmingCharacters(in: .whitespaces) == savedAddress)
                        if let china = provider.chinaBaseURL { Button("Use China") { save(address: china) } }
                        if !savedAddress.isEmpty { Button("Default") { save(address: "") } }
                    }
                    Text("Leave empty for \(provider.defaultBaseURL).").font(.ll(size: 12.5)).foregroundStyle(LL.muted)
                }
                .padding(.top, 8)
            }
            .font(.ll(size: 12.5, weight: .medium)).foregroundStyle(LL.muted)
        }
        .onAppear { address = savedAddress }
    }

    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func say(_ text: String, bad: Bool = false) { (note, self.bad) = (text, bad) }
    /// The Keychain is not observed: touching the settings redraws the page.
    private func refresh() { let settings = workforce.store.settings; workforce.store.settings = settings }

    private func save(address new: String) {
        address = new.trimmingCharacters(in: .whitespacesAndNewlines)
        workforce.store.settings.baseURLs[provider.rawValue] = address
        say(address.isEmpty ? "Using the default address." : "Address saved.")
    }

    private func connect() {
        guard !trimmed.isEmpty, !busy else { return }
        if address.trimmingCharacters(in: .whitespacesAndNewlines) != savedAddress { save(address: address) }
        workforce.store.secrets.setSecret(trimmed, for: WFSecretKey.provider(provider))
        key = ""
        changing = false
        refresh()
        Task { if await test() { connected() } }
    }

    @discardableResult private func test() async -> Bool {
        busy = true
        say("Testing the key…")
        defer { busy = false }
        do {
            let found = try await load()
            models(found)
            say("It works: \(found.count) model\(found.count == 1 ? "" : "s") available.")
            return true
        } catch {
            say(WorkforceEngine.text(of: error), bad: true)
            return false
        }
    }
}

/// Step 2: the models of the open choice. The built-in ones are cards; the rest are searched, or an id is typed.
private struct WFModelPicker: View {
    var provider: WFProvider
    var ready: Bool
    var loaded: [String]
    var loading: Bool
    var current: String
    var pick: (String) -> Void
    @State private var typed = ""
    @State private var showsMore = false

    var body: some View {
        let found = provider.models(loaded: loaded, typed: typed)
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 8)], spacing: 8) {
                ForEach(provider.modelChoices, id: \.id) { card($0.id, $0.label) }
                if !current.isEmpty, !provider.builtInModels.contains(current) { card(current, current) }
            }
            if ready {
                DisclosureGroup(isExpanded: Binding(get: { showsMore || provider.modelChoices.isEmpty }, set: { showsMore = $0 })) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Model", text: $typed, prompt: Text("Search, or type a model id")).onSubmit { if !found.own.isEmpty { take(found.own) } }
                        if loading { Text("Loading the models…").font(.ll(size: 13)).foregroundStyle(LL.muted) }
                        if !found.own.isEmpty { Button("Use “\(found.own)”") { take(found.own) } }
                        let list = found.more.filter { $0 != current }
                        if !list.isEmpty {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    ForEach(list.prefix(60), id: \.self) { id in
                                        Button { take(id) } label: { Text(id).font(.ll(size: 13)).foregroundStyle(LL.ink).padding(.horizontal, 10).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                                            .buttonStyle(.plain)
                                        Divider()
                                    }
                                }
                            }
                            .frame(height: min(240, CGFloat(min(list.count, 60)) * 31))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(LL.hairline))
                            if list.count > 60 { Text("Showing 60 of \(list.count). Type a part of the name to find the others.").font(.ll(size: 12.5)).foregroundStyle(LL.muted) }
                        }
                    }
                    .padding(.top, 8)
                } label: { Text("\(provider.modelChoices.isEmpty ? "Models" : "Another model")\(loaded.isEmpty ? "" : " (\(provider.models(loaded: loaded, typed: "").more.count) more)")") }
                .font(.ll(size: 12.5, weight: .medium)).foregroundStyle(LL.muted)
            }
        }
    }

    private func take(_ id: String) { pick(id); typed = "" }

    private func card(_ id: String, _ label: String) -> some View {
        let on = id == current
        return Button { pick(id) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.ll(size: 13.5, weight: .bold)).foregroundStyle(LL.ink)
                if label != id { Text(id).font(.ll(size: 11.5)).foregroundStyle(LL.muted) }
                if on { Label(ready ? "In use" : "Chosen", systemImage: "checkmark").font(.ll(size: 12, weight: .semibold)).foregroundStyle(LL.emberInk) }
                Spacer(minLength: 0)
            }
            .lineLimit(2).multilineTextAlignment(.leading)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
            .background(on ? LL.emberSoft : LL.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? LL.ember : LL.hairline, lineWidth: 1.5))
            .contentShape(Rectangle())
            .opacity(ready ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!ready)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("ai.model.\(id)")
    }
}
