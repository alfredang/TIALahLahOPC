import SwiftUI

/// Opens the assistant panel from a page: Chat on an agent's card or row, and on a team (spec section 44).
@MainActor
enum WFAssistantPanel {
    static let choiceKey = "assistant.member", visibleKey = "hermesPanelVisible"
    static let turnsKey = "assistant.turns", whoKey = "assistant.turnsOf"
    /// An answer is being made in the panel's chat with an agent or a team.
    static var busy = false

    /// `choice` is an agent's id or `team:<team id>`. With someone else in the panel this starts a new chat.
    static func open(_ choice: String) {
        let defaults = UserDefaults.standard
        let next = WFAssistant.opened(choice, from: defaults.string(forKey: choiceKey) ?? "", busy: busy)
        if next.fresh {
            if defaults.data(forKey: turnsKey).flatMap({ try? JSONDecoder().decode([WFAssistant.Turn].self, from: $0) })?.isEmpty == false { ChatFiles.shared.clear() }
            defaults.removeObject(forKey: whoKey)
            defaults.removeObject(forKey: turnsKey)
            defaults.set(next.choice, forKey: choiceKey)
        }
        defaults.set(true, forKey: visibleKey)
    }
}

/// The AI assistant panel's chat with one of the company's agents, or with a team: the same panel as LahLah
/// OPC's (spec sections 38 and 44). The rules are in the shared, tested `WFAssistant`; the turns stay on this Mac.
struct WFAssistantChatView: View {
    @Environment(Workforce.self) private var workforce
    /// One agent, or a team whose lead answers.
    let who: WFAssistant.Who
    /// Bumped by the header's New chat button.
    var fresh: Int

    @State private var turns: [WFAssistant.Turn] = []
    @State private var text = ""
    @State private var runID: String?
    @State private var showingConsent = false
    @State private var dropping = false
    /// The hand-off answers that are shown whole (spec section 60).
    @State private var whole = Set<Int>()
    @FocusState private var focused: Bool
    private var files: ChatFiles { .shared }
    @ObservedObject private var voice = LahLahVoiceLink.shared

    private static let turnsKey = WFAssistantPanel.turnsKey, whoKey = WFAssistantPanel.whoKey

    private var member: WFMember { who.member }
    private var team: WFTeam? { if case .team(let team, _) = who { team } else { nil } }

    private var run: WFRun? { runID.flatMap { id in workforce.store.runs.first { $0.id == id } } }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if turns.isEmpty { empty } else { ForEach(Array(turns.enumerated()), id: \.offset) { turn($0.element, at: $0.offset) } }
                        if runID != nil { working }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: turns.count) { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
                .onChange(of: runID) { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            }
            box
        }
        .background(LL.panel)
        .dropDestination(for: URL.self) { urls, _ in
            files.add(urls.filter(\.isFileURL))
            return true
        } isTargeted: { dropping = $0 }
        .background(PicturePaste(active: focused) { files.paste() })
        .sheet(isPresented: $showingConsent) { WFConsentSheet { send() } }
        .onAppear {
            load()
            #if DEBUG
            // `-debugAttach <file or folder>` on sample data: a short chat with it, for pictures.
            if HermesBridge.isSampleRun, let path = UserDefaults.standard.string(forKey: "debugAttach"), files.attached.isEmpty {
                files.add([URL(fileURLWithPath: path)])
                let name = files.attached.first?.name ?? "folder"
                turns = [.init(owner: true, text: "Build the one-page website from website-brief.md.", files: [name]),
                         .init(owner: false, text: "The page is built and saved. Every price matches the menu file.", files: ["\(name)/outputs/website/index.html"])]
            }
            #endif
        }
        .onDisappear { WFAssistantPanel.busy = false }
        .onChange(of: runID) { WFAssistantPanel.busy = runID != nil }
        .onChange(of: fresh) { newChat() }
        // The run ended: its answer becomes a turn.
        .onChange(of: run?.status) { finish() }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(WFAssistant.title).font(.ll(.title3, .bold)).foregroundStyle(LL.ink)
            Text(team.map { WFAssistant.teamIntro($0.name, lead: member.name) } ?? WFAssistant.intro(member.name)).font(.ll(.body)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            ForEach(WFAssistant.starters, id: \.group) { group in
                Text(group.group).font(.ll(size: 11, weight: .bold)).kerning(0.8).foregroundStyle(LL.muted).padding(.top, 8)
                ForEach(group.lines, id: \.self) { line in
                    Button { text = line; focused = true } label: {
                        Text(line).font(.ll(.body)).foregroundStyle(LL.ink).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(LL.select, in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(LL.hairline))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private func turn(_ turn: WFAssistant.Turn, at index: Int) -> some View {
        if turn.owner {
            if let names = turn.files, !names.isEmpty {
                FileChips(chips: names.map { .init(id: $0, name: $0, icon: "paperclip") }, trailing: true)
            }
            Text(turn.text).font(.ll(.body)).foregroundStyle(LL.ink).textSelection(.enabled)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(LL.ember.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            // Who said it, when more than one agent answered (spec section 60).
            if let name = turn.name {
                HStack(spacing: 6) {
                    WFAvatar(member: turn.memberId.flatMap { workforce.store.doc.member($0) } ?? member, size: 20)
                    Text(name).font(.ll(size: 12, weight: .semibold)).foregroundStyle(LL.ink)
                }
                .accessibilityElement(children: .combine)
            }
            if turn.part == true {
                let shown = WFAssistant.bubbleText(turn.text, whole: whole.contains(index))
                VStack(alignment: .leading, spacing: 4) {
                    Text(Self.rich(shown.text)).font(.ll(.callout)).foregroundStyle(LL.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if shown.more {
                        Button(whole.contains(index) ? WFAssistant.showLess : WFAssistant.showMore) {
                            if whole.contains(index) { whole.remove(index) } else { whole.insert(index) }
                        }
                        .buttonStyle(.plain).font(.ll(size: 12, weight: .semibold)).foregroundStyle(LL.emberInk)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LL.card, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
            } else {
                Text(Self.rich(turn.text)).font(.ll(.body)).foregroundStyle(turn.failed ? SwiftUI.Color(red: 0.6, green: 0.1, blue: 0.1) : LL.ink)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let names = turn.files, !names.isEmpty {
                // A saved picture is shown as itself; a press opens it (spec section 58).
                let pictures = names.filter { WFFiles.extensionOf($0) == "png" && files.location($0) != nil }
                ForEach(pictures, id: \.self) { name in
                    if let url = files.location(name), let image = NSImage(contentsOf: url) {
                        Button { files.open(name) } label: {
                            Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 96)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(LL.hairlineStrong))
                        }
                        .buttonStyle(.plain).help("Open \(name)").accessibilityLabel("Open \(name)")
                    }
                }
                let others = names.filter { !pictures.contains($0) }
                if !others.isEmpty { FileChips(chips: others.map { .init(id: $0, name: $0, icon: "doc.text") }, open: { files.open($0.name) }) }
            }
        }
    }

    private var working: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(WFAssistant.workingLine(workforce.store.runs, run, lead: member.name) { workforce.store.doc.member($0)?.name })
                .font(.ll(.footnote)).foregroundStyle(LL.muted).lineLimit(2)
            Spacer(minLength: 0)
            Button("Stop") { if let runID { workforce.engine.stop(runID) } }.llButton().controlSize(.small)
        }
    }

    /// The same box as the Claude Code and Codex chat: the text on top, then the mic and Send (spec section 44).
    private var box: some View {
        let lit = focused || dropping || voice.state == .listening
        return VStack(spacing: 4) {
            if !files.attached.isEmpty {
                FileChips(chips: files.attached.map { .init(id: $0.id, name: $0.name, icon: $0.kind == .folder ? "folder" : "doc") }, remove: { files.remove($0.id) })
                    .accessibilityIdentifier("assistant.attached")
            }
            if let problem = files.problem {
                Text(problem).font(.ll(size: 12)).foregroundStyle(LL.danger).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            TextField((team.map { WFAssistant.teamHint($0.name) } ?? "Ask \(member.name). Enter sends, Shift+Enter makes a new line.") + " " + WFSkillShop.chatHint, text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(.ll(size: 13.5)).lineLimit(2...7).focused($focused)
                .padding(.horizontal, 4)
                .onSubmit(send)
                .accessibilityIdentifier("assistant.box")
            // A skill pasted as the line skills.sh shows is added by the app itself (spec section 71).
            if let line = WFSkillShop.chatBoxLine(text, agent: member.name) {
                Text(line).font(.ll(size: 12)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                    .accessibilityIdentifier("assistant.skillLine")
            }
            HStack(spacing: 6) {
                AttachMenu(sample: WFSampleFolder.of(workforce.store.doc.sample)?.folder, chooseSample: { SampleFolders.attach(workforce.store.doc.sample, to: files) }) { files.choose(folder: $0) }
                // A template from the Prompt Library: its blanks are filled in, and the finished prompt is put in the box (spec section 75).
                WFPromptChatButton(chatWith: who.choice) { text = $0; focused = true }.disabled(runID != nil)
                modelMenu
                Spacer(minLength: 0)
                WFVoiceButton { focused = true }
                Button(action: send) {
                    Text("Send").lineLimit(1).fixedSize().font(.ll(size: 13, weight: .bold)).foregroundStyle(LL.onEmber)
                        .padding(.horizontal, 16).frame(height: 32)
                        .background(LL.ember, in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(canSend ? "Send (Return)" : "Type a message first").accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(LL.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(lit ? LL.ember : LL.hairlineStrong, lineWidth: lit ? 1.5 : 1))
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    /// The model of the agent that answers. A pick is saved on the agent (spec section 44).
    private var modelMenu: some View {
        let agent = workforce.store.doc.member(member.id) ?? member
        return Picker("Model", selection: Binding(get: { agent.model.model }, set: { model in
            if let changed = WFAssistant.picking(model, for: agent) { try? workforce.store.save(changed) }
        })) {
            ForEach(WFAssistant.modelChoices(agent), id: \.id) { Text($0.label).tag($0.id) }
        }
        .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).controlSize(.small).fixedSize().tint(LL.muted)
        .disabled(runID != nil)
        .help("The model \(agent.name) uses, here and in its other work")
        .accessibilityIdentifier("assistant.model")
    }

    private var canSend: Bool { runID == nil && WFAssistant.message(text, attached: !files.attached.isEmpty) != nil }

    private func send() {
        guard runID == nil, let typed = WFAssistant.message(text, attached: !files.attached.isEmpty) else { return }
        // A skill pasted into the box: the app adds it itself. No model is called, so it waits for no agreement (spec section 71).
        if let skill = workforce.engine.chatSkill(typed, with: member, team: team) {
            turns = WFAssistant.keep(turns + [WFAssistant.Turn(owner: true, text: typed)])
            (text, files.problem) = ("", nil)
            save()
            runID = skill
            return
        }
        // Nothing is sent before the AI data notice is accepted; agreeing there sends it.
        guard workforce.store.settings.consented else { showingConsent = true; return }
        let input = WFAssistant.input(typed, earlier: turns)
        let new = WFAssistant.newlyAttached(files.attached, turns)
        turns = WFAssistant.keep(turns + [WFAssistant.Turn(owner: true, text: typed, files: new.isEmpty ? nil : new)])
        (text, files.problem) = ("", nil)
        let shell = workforce.store.settings.claudeCodeFullAccess
        save()
        // A team: its lead's run, with the team and its structure (spec section 44).
        runID = team.flatMap { workforce.engine.chat(input, with: $0, files: files, shell: shell) }
            ?? workforce.engine.start(member, input: input, origin: WFAssistant.origin, files: files, shell: shell)
    }

    private func finish() {
        guard let run, run.status != .running else { return }
        // Every agent that was handed a part and answered, then the answer itself (spec section 60).
        turns = WFAssistant.keep(turns + WFAssistant.answerTurns(workforce.store.runs, run) { workforce.store.doc.member($0)?.name })
        runID = nil
        save()
    }

    private func newChat() {
        if let runID { workforce.engine.stop(runID) }
        (turns, runID, text, whole) = ([], nil, "", [])
        files.clear()
        save()
        focused = true
    }

    /// The chat is the present agent's: another agent starts a new one.
    private func load() {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: Self.whoKey) == who.choice, let data = defaults.data(forKey: Self.turnsKey),
           let saved = try? JSONDecoder().decode([WFAssistant.Turn].self, from: data) { turns = saved } else {
            // What is attached goes with the chat it was attached to, unless nothing was said there yet.
            if let data = defaults.data(forKey: Self.turnsKey), (try? JSONDecoder().decode([WFAssistant.Turn].self, from: data))?.isEmpty == false { files.clear() }
            turns = []
            save()
        }
        #if DEBUG
        // `-debugAssistantText <words>` puts words in the box, for a picture.
        if let typed = UserDefaults.standard.string(forKey: "debugAssistantText") { text = typed }
        #endif
        focused = true
    }

    private func save() {
        UserDefaults.standard.set(who.choice, forKey: Self.whoKey)
        UserDefaults.standard.set(try? JSONEncoder().encode(turns), forKey: Self.turnsKey)
    }

    /// Headings, lists, bold, code and links, with the line breaks kept. Only an https link opens, in the default browser.
    private static func rich(_ text: String) -> AttributedString { WFLinks.answer(text) }
}

/// The microphone of a chat box (spec section 44): LahLah Voice. `focus` puts the keyboard in the box, where
/// LahLah Voice pastes the words; a second press ends the dictation. Nothing is sent by speaking.
struct WFVoiceButton: View {
    var size: CGFloat = 32
    var focus: () -> Void
    @ObservedObject private var voice = LahLahVoiceLink.shared

    var body: some View {
        let listening = voice.state == .listening
        Button {
            focus()
            voice.toggleDictation()
        } label: {
            Image(systemName: listening ? "mic.fill" : voice.state == .working ? "ellipsis" : "mic")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(listening ? Color(red: 0.1, green: 0.1, blue: 0.12) : LL.ink)
                .frame(width: size, height: size)
                .background(listening ? LL.ember : LL.card, in: Circle())
                .overlay(Circle().strokeBorder(LL.ember, lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(!voice.isInstalled ? "Speak: get LahLah Voice" : listening ? "Listening. Click to finish; your words are typed in the box" : "Speak with LahLah Voice. Click, talk, click again.")
        .accessibilityLabel("Speak")
        .accessibilityIdentifier("chat.speak")
    }
}
