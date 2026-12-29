import SwiftUI

/// The AI assistant panel's chat with one of the company's agents: the same panel as LahLah OPC's
/// (spec section 38). The rules are in the shared, tested `WFAssistant`; the turns stay on this Mac.
struct WFAssistantChatView: View {
    @Environment(Workforce.self) private var workforce
    let member: WFMember
    /// Bumped by the header's New chat button.
    var fresh: Int

    @State private var turns: [WFAssistant.Turn] = []
    @State private var text = ""
    @State private var runID: String?
    @State private var showingConsent = false
    @FocusState private var focused: Bool

    private static let turnsKey = "assistant.turns", whoKey = "assistant.turnsOf"

    private var run: WFRun? { runID.flatMap { id in workforce.store.runs.first { $0.id == id } } }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if turns.isEmpty { empty } else { ForEach(Array(turns.enumerated()), id: \.offset) { turn($0.element) } }
                        if runID != nil { working }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: turns.count) { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
                .onChange(of: runID) { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            }
            LL.hairline.frame(height: 1)
            box
        }
        .background(LL.panel)
        .sheet(isPresented: $showingConsent) { WFConsentSheet { send() } }
        .onAppear(perform: load)
        .onChange(of: fresh) { newChat() }
        // The run ended: its answer becomes a turn.
        .onChange(of: run?.status) { finish() }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(WFAssistant.title).font(.ll(.title3, .bold)).foregroundStyle(LL.ink)
            Text(WFAssistant.intro(member.name)).font(.ll(.body)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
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

    @ViewBuilder private func turn(_ turn: WFAssistant.Turn) -> some View {
        if turn.owner {
            Text(turn.text).font(.ll(.body)).foregroundStyle(LL.ink).textSelection(.enabled)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(LL.ember.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            Text(Self.rich(turn.text)).font(.ll(.body)).foregroundStyle(turn.failed ? SwiftUI.Color(red: 0.6, green: 0.1, blue: 0.1) : LL.ink)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var working: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(run?.steps.last?.title.isEmpty == false ? run!.steps.last!.title : "\(member.name) is working…")
                .font(.ll(.footnote)).foregroundStyle(LL.muted).lineLimit(2)
            Spacer(minLength: 0)
            Button("Stop") { if let runID { workforce.engine.stop(runID) } }.llButton().controlSize(.small)
        }
    }

    private var box: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask \(member.name). Enter sends, Shift+Enter makes a new line.", text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(.ll(.body)).lineLimit(1...6).focused($focused)
                .padding(10)
                .background(LL.card, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(LL.hairlineStrong))
                .onSubmit(send)
                .accessibilityIdentifier("assistant.box")
            Button(action: send) {
                Image(systemName: "paperplane.fill").font(.system(size: 14)).foregroundStyle(.white)
                    .frame(width: 36, height: 36).background(canSend ? LL.ink : LL.muted.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain).disabled(!canSend).help("Send").accessibilityLabel("Send")
        }
        .padding(10)
    }

    private var canSend: Bool { runID == nil && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func send() {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard runID == nil, !typed.isEmpty else { return }
        // Nothing is sent before the AI data notice is accepted; agreeing there sends it.
        guard workforce.store.settings.consented else { showingConsent = true; return }
        let input = WFAssistant.input(typed, earlier: turns)
        turns = WFAssistant.keep(turns + [WFAssistant.Turn(owner: true, text: typed)])
        text = ""
        save()
        runID = workforce.engine.start(member, input: input, origin: WFAssistant.origin)
    }

    private func finish() {
        guard let run, run.status != .running else { return }
        let ok = run.status == .succeeded
        let said = ok ? run.output : (run.error.isEmpty ? "The task did not finish." : run.error)
        turns = WFAssistant.keep(turns + [WFAssistant.Turn(owner: false, text: said, failed: !ok)])
        runID = nil
        save()
    }

    private func newChat() {
        if let runID { workforce.engine.stop(runID) }
        (turns, runID, text) = ([], nil, "")
        save()
        focused = true
    }

    /// The chat is the present agent's: another agent starts a new one.
    private func load() {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: Self.whoKey) == member.id, let data = defaults.data(forKey: Self.turnsKey),
           let saved = try? JSONDecoder().decode([WFAssistant.Turn].self, from: data) { turns = saved } else { turns = []; save() }
        focused = true
    }

    private func save() {
        UserDefaults.standard.set(member.id, forKey: Self.whoKey)
        UserDefaults.standard.set(try? JSONEncoder().encode(turns), forKey: Self.turnsKey)
    }

    /// Headings, lists, bold, code and links, with the line breaks kept.
    private static func rich(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
