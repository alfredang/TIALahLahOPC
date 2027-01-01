import SwiftUI
import AppKit

/// CEO ▸ Prompt Library (spec section 75): the CEO's prompt templates with {{blanks}}, as cards in their groups.
/// The rules are in the shared, tested `WFPrompts`; this page only draws, and gives a finished prompt to an agent
/// or a team the way the task box on Tasks does.
struct WFPromptsView: View {
    @Environment(Workforce.self) private var workforce
    @State private var search = ""
    @State private var editing: WFPrompt?
    @State private var using: WFPrompt?
    @State private var deleting: WFPrompt?
    @State private var bringingIn = false
    /// What the last action did, under the title.
    @State private var said = ""

    private var store: WorkforceStore { workforce.store }

    var body: some View {
        let all = store.doc.prompts, groups = WFPrompts.grouped(all, search: search)
        VStack(spacing: 0) {
            LLPageHeader(title: WFPrompts.pageTitle, subtitle: "\(all.count) template\(all.count == 1 ? "" : "s")") {
                LLSearchField(prompt: "Search templates", text: $search).accessibilityIdentifier("prompts.search")
                Menu("More") {
                    Button("Add the Starter Templates Again") { said = WFPrompts.startersLine(store.addPromptStarters(again: true)) }
                    Button("Bring In From Scheduled Jobs…") { bringingIn = true }
                }
                .fixedSize().accessibilityIdentifier("prompts.more")
                Button { editing = WFPrompt() } label: { Label("Add Template", systemImage: "plus") }
                    .llButton(prominent: true).fixedSize().disabled(all.count >= WFPrompt.limit).accessibilityIdentifier("prompts.add")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(WFPrompts.intro).font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                    if !said.isEmpty { Text(said).font(.ll(size: 12.5)).foregroundStyle(LL.emberInk).accessibilityIdentifier("prompts.said") }
                    if all.isEmpty {
                        WFPageCard { Text(WFPrompts.empty).foregroundStyle(LL.muted) }
                    } else if groups.isEmpty {
                        WFPageCard { Text(WFPrompts.nothingFound).foregroundStyle(LL.muted) }
                    }
                    ForEach(groups, id: \.group) { group in
                        HStack(spacing: 6) {
                            Text(group.group).font(.ll(size: 13, weight: .semibold)).foregroundStyle(LL.ink).accessibilityAddTraits(.isHeader)
                            Text("\(group.prompts.count)").font(.ll(size: 12)).foregroundStyle(LL.muted)
                        }
                        .padding(.top, 6)
                        // A template is a card, three in a row, like a skill.
                        LazyVGrid(columns: WFLayoutSwitch.threeCards, alignment: .leading, spacing: 10) {
                            ForEach(group.prompts) { card($0) }
                        }
                    }
                }
                .padding(.init(top: 0, leading: 20, bottom: 16, trailing: 20))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Theme.bg)
        .sheet(item: $editing) { WFPromptEditor(prompt: $0).environment(workforce) }
        .sheet(item: $using) { WFPromptUseSheet(prompt: $0, put: nil).environment(workforce) }
        .confirmationDialog("Delete \(deleting?.title ?? "this template")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete Template", role: .destructive) {
                if let deleting { store.deletePrompt(deleting.id) }
                deleting = nil
            }
        } message: { Text("It is taken out of the library on all your devices.") }
        .confirmationDialog(WFPrompts.bringInQuestion, isPresented: $bringingIn, titleVisibility: .visible) {
            Button("Bring In") { bringIn() }
        } message: { Text(WFPrompts.bringInNote) }
        .onAppear {
            // The starter templates, once for a library that never had them.
            store.addPromptStarters()
            #if DEBUG
            // `-debugPromptUse <template id>` and `-debugPromptEdit <template id>` open a form, for pictures.
            if let id = UserDefaults.standard.string(forKey: "debugPromptUse") { using = store.doc.prompts.first { $0.id == id } }
            if let id = UserDefaults.standard.string(forKey: "debugPromptEdit") { editing = store.doc.prompts.first { $0.id == id } }
            if UserDefaults.standard.bool(forKey: "debugPromptJobs") { bringIn() }
            #endif
        }
        .accessibilityIdentifier("prompts.page")
    }

    private func card(_ prompt: WFPrompt) -> some View {
        let blanks = prompt.blanks.count, receiver = WFPrompts.receiverName(prompt.to, in: store.doc)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                LLIcon("library", size: 18).foregroundStyle(LL.emberInk)
                Text(prompt.title.isEmpty ? "Template" : prompt.title).font(.ll(.body, .semibold)).foregroundStyle(LL.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                WFTag(blanks == 0 ? "No blanks" : "\(blanks) blank\(blanks == 1 ? "" : "s")")
                if let receiver { WFTag(receiver.hasPrefix("the ") ? String(receiver.dropFirst(4)) : receiver) }
            }
            Text(prompt.about.isEmpty ? prompt.text : prompt.about).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true).help(prompt.text)
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                Button("Use") { using = prompt }.llButton(prominent: true).controlSize(.small).accessibilityIdentifier("prompts.use")
                Spacer(minLength: 0)
                LLIconButton("pencil", "Edit \(prompt.title)") { editing = prompt }
                LLIconButton("copy", "Duplicate \(prompt.title)") { store.duplicatePrompt(prompt.id) }.disabled(store.doc.prompts.count >= WFPrompt.limit)
                LLDeleteButton(label: "Delete \(prompt.title)") { deleting = prompt }
            }
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("prompts.card.\(prompt.title)")
    }

    /// One template from each scheduled job of this Mac that an agent does. The jobs are only read.
    private func bringIn() {
        let jobs = MacJobs.shared
        var cut = 0
        let made = jobs.jobs.compactMap { job -> WFPrompt? in
            let text = jobs.instructions(job)
            guard let prompt = WFPrompts.fromJob(id: job.id, name: jobs.title(job), instructions: text, memberId: job.memberId) else { return nil }
            if !store.doc.prompts.contains(where: { $0.id == prompt.id }), text.trimmingCharacters(in: .whitespacesAndNewlines).count > WFPrompt.textLimit { cut += 1 }
            return prompt
        }
        let result = store.bringIn(jobPrompts: made)
        said = WFPrompts.broughtLine(added: result.added, already: result.already, cut: cut)
    }
}

/// The picker of who gets a prompt: nobody, a team or an agent. The tag is the `to` of the template.
private struct WFPromptReceiverPicker: View {
    var title: String
    var none: String
    @Binding var to: String
    var doc: WorkforceDoc

    var body: some View {
        let choices = WFPrompts.receivers(doc)
        Picker(title, selection: $to) {
            Text(none).tag("")
            if !choices.teams.isEmpty { Section("Teams") { ForEach(choices.teams) { Text($0.name).tag(WFPrompts.teamPrefix + $0.id) } } }
            if !choices.agents.isEmpty { Section("Agents") { ForEach(choices.agents) { Text($0.displayName).tag($0.id) } } }
        }
        .labelsHidden().fixedSize()
    }
}

/// Add or change a template. The blanks it finds are listed as you type.
struct WFPromptEditor: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    @State var prompt: WFPrompt
    @State private var problem = ""

    private var isNew: Bool { !workforce.store.doc.prompts.contains { $0.id == prompt.id } }

    var body: some View {
        let doc = workforce.store.doc, groups = WFPrompts.groupNames(doc.prompts)
        VStack(alignment: .leading, spacing: 12) {
            Text(isNew ? "New Template" : "Edit Template").font(.ll(.title3, .bold)).foregroundStyle(LL.ink)
            LLField("Title") {
                TextField("Such as Weekly Report", text: $prompt.title).textFieldStyle(LLFieldStyle()).accessibilityIdentifier("prompts.editor.title")
            }
            HStack(alignment: .top, spacing: 12) {
                LLField("Group") {
                    HStack(spacing: 6) {
                        TextField("Such as Sales", text: $prompt.group).textFieldStyle(LLFieldStyle()).accessibilityIdentifier("prompts.editor.group")
                        if !groups.isEmpty {
                            Menu("Choose") { ForEach(groups, id: \.self) { name in Button(name) { prompt.group = name } } }.fixedSize()
                        }
                    }
                }
                LLField("Usually Sent To") {
                    WFPromptReceiverPicker(title: "Usually sent to", none: "Nobody in particular", to: Binding(get: { WFPrompts.receiver(prompt.to, in: doc) == nil ? "" : prompt.to }, set: { prompt.to = $0 }), doc: doc)
                        .accessibilityIdentifier("prompts.editor.to")
                }
            }
            LLField("What It Is For") {
                TextField("One line, shown on the card", text: $prompt.about).textFieldStyle(LLFieldStyle()).accessibilityIdentifier("prompts.editor.about")
            }
            LLField("Prompt") {
                TextEditor(text: $prompt.text)
                    .font(.ll(size: 13)).scrollContentBackground(.hidden).padding(6)
                    .frame(minHeight: 200, maxHeight: .infinity)
                    .background(LL.panel, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(LL.hairlineStrong))
                    .accessibilityIdentifier("prompts.editor.text")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(WFPrompts.blanksLine(prompt.text)).font(.ll(size: 12.5, weight: .medium)).foregroundStyle(LL.ink).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("prompts.editor.blanks")
                Text(WFPrompts.blanksHint).font(.ll(size: 12)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if !problem.isEmpty { Text(problem).font(.ll(size: 12.5)).foregroundStyle(LL.danger) }
                Spacer(minLength: 0)
                Text("\(prompt.text.count) of 8,000 characters").font(.ll(size: 12)).foregroundStyle(prompt.text.count > WFPrompt.textLimit ? LL.danger : LL.muted)
                Button("Cancel") { dismiss() }.llButton().keyboardShortcut(.cancelAction)
                Button("Save") {
                    if let wrong = workforce.store.save(prompt: prompt) { problem = wrong.line } else { dismiss() }
                }
                .llButton(prominent: true).keyboardShortcut(.return, modifiers: .command).accessibilityIdentifier("prompts.editor.save")
            }
        }
        .padding(20)
        .frame(width: 640, height: 640)
        .background(Theme.bg)
    }
}

/// Use a template: one field for each blank, who gets it, the finished prompt, and Send. With `put` it is the chat
/// box's form: the finished prompt goes into the box of the chat with `chatWith`.
struct WFPromptUseSheet: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    var prompt: WFPrompt
    /// The chat box's way: takes the finished prompt. Nil on the Prompt Library page, which sends it.
    var put: ((String) -> Void)?
    /// In a chat: the `to` of who the chat is with.
    var chatWith = ""

    @State private var values: [String: String] = [:]
    @State private var to = ""
    @State private var problem = ""
    @State private var showingConsent = false
    @State private var copied = false

    private var doc: WorkforceDoc { workforce.store.doc }
    private var receiver: String { put == nil ? to : chatWith }
    private var filled: WFPrompts.Filled {
        WFPrompts.fill(prompt.text, values: values, builtins: WFPrompts.builtinValues(doc: doc, to: receiver))
    }

    var body: some View {
        let blanks = prompt.blanks, filled = filled
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(prompt.title).font(.ll(.title3, .bold)).foregroundStyle(LL.ink).lineLimit(2)
                if !prompt.about.isEmpty { Text(prompt.about).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(2) }
            }
            HStack(alignment: .top, spacing: 16) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if blanks.isEmpty { Text("This template has no blanks.").font(.ll(size: 12.5)).foregroundStyle(LL.muted) }
                        ForEach(blanks) { blank in
                            LLField(blank.name.prefix(1).uppercased() + blank.name.dropFirst()) {
                                TextField(blank.fallback.isEmpty ? "Needed" : blank.fallback, text: Binding(get: { values[blank.key] ?? "" }, set: { values[blank.key] = $0; problem = "" }), axis: .vertical)
                                    .lineLimit(1...6).textFieldStyle(LLFieldStyle()).accessibilityIdentifier("prompts.blank.\(blank.key)")
                            }
                        }
                        if put == nil {
                            LLField("Send To") {
                                WFPromptReceiverPicker(title: "Send to", none: "Choose an agent or a team", to: $to, doc: doc).accessibilityIdentifier("prompts.use.to")
                            }
                        }
                    }
                    .padding(.trailing, 4)
                }
                .frame(width: 280)
                VStack(alignment: .leading, spacing: 5) {
                    Text("The Finished Prompt").font(.ll(size: 13, weight: .medium)).foregroundStyle(LL.ink)
                    ScrollView {
                        Text(filled.text).font(.ll(size: 13)).foregroundStyle(LL.ink).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading).padding(10)
                    }
                    .background(LL.panel, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(LL.hairline))
                    .accessibilityIdentifier("prompts.preview")
                }
            }
            HStack(spacing: 8) {
                if !problem.isEmpty { Text(problem).font(.ll(size: 12.5)).foregroundStyle(LL.danger).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("prompts.problem") }
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }.llButton().keyboardShortcut(.cancelAction)
                Button(copied ? "Copied" : "Copy") { if ready(filled) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(filled.text, forType: .string); copied = true } }.llButton()
                if let put {
                    Button("Put in the Chat Box") { if ready(filled) { put(filled.text); dismiss() } }
                        .llButton(prominent: true).keyboardShortcut(.return, modifiers: .command).accessibilityIdentifier("prompts.put")
                } else {
                    Button { send() } label: { Label("Send", systemImage: "paperplane.fill") }
                        .llButton(prominent: true).keyboardShortcut(.return, modifiers: .command).help("Send (⌘Return)").accessibilityIdentifier("prompts.send")
                }
            }
        }
        .padding(20)
        .frame(width: 820, height: 600)
        .background(Theme.bg)
        .sheet(isPresented: $showingConsent) { WFConsentSheet { send() }.environment(workforce) }
        .onAppear {
            // The ready answers stand in their fields, to change or to keep.
            for blank in prompt.blanks where values[blank.key] == nil && !blank.fallback.isEmpty { values[blank.key] = blank.fallback }
            if WFPrompts.receiver(prompt.to, in: doc) != nil { to = prompt.to }
        }
    }

    /// Whether every blank has an answer. If not, the form says which ones are missing.
    private func ready(_ filled: WFPrompts.Filled) -> Bool {
        problem = filled.missing.isEmpty ? (filled.isReady ? "" : WFPromptProblem.noText.line) : WFPrompts.missingLine(filled.missing)
        return problem.isEmpty
    }

    /// Gives the finished prompt as a task, the way the task box on Tasks does: to a team in the team's own
    /// structure, or to one agent alone. Then Tasks shows it.
    private func send() {
        let filled = filled
        guard ready(filled) else { return }
        guard let receiver = WFPrompts.receiver(to, in: doc) else { problem = "Choose who gets it."; return }
        // Nothing is sent before the AI data notice is accepted; agreeing there sends it.
        guard workforce.store.settings.consented else { showingConsent = true; return }
        let run: String?
        switch receiver {
        case .agent(let agent): run = workforce.engine.submit(filled.text, to: agent.id, team: WFTeam.everyoneID, mode: .a2a)
        case .team(let team): run = workforce.engine.submit(filled.text, team: team.id)
        }
        TasksLook.show(run == nil ? .board : .live)
        MacCommands.shared.page = .work
        dismiss()
    }
}

/// The chat box's button (spec section 75): pick a template, fill in its blanks, and the finished prompt is in the box.
struct WFPromptChatButton: View {
    @Environment(Workforce.self) private var workforce
    /// The `to` of who the chat is with: the agent's id, or `team:<team id>`.
    var chatWith: String
    var put: (String) -> Void
    @State private var using: WFPrompt?

    var body: some View {
        let groups = WFPrompts.grouped(workforce.store.doc.prompts)
        Menu {
            if groups.isEmpty { Text("No templates yet. Add them on CEO ▸ Prompt Library.") }
            ForEach(groups, id: \.group) { group in
                Section(group.group) { ForEach(group.prompts) { prompt in Button(prompt.title) { using = prompt } } }
            }
        } label: {
            LLIcon("library", size: 15).foregroundStyle(LL.ink)
                .frame(width: 32, height: 32)
                .background(LL.card, in: Circle())
                .overlay(Circle().strokeBorder(LL.hairlineStrong))
                .contentShape(Circle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Use a template from the Prompt Library").accessibilityLabel("Prompt Library")
        .accessibilityIdentifier("assistant.prompts")
        .sheet(item: $using) { WFPromptUseSheet(prompt: $0, put: put, chatWith: chatWith).environment(workforce) }
    }
}
