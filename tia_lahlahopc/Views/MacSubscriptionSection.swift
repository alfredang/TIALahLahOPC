import SwiftUI

/// Settings ▸ AI subscriptions: whether Claude Code and Codex are signed in on this Mac, and what
/// new agents are powered by. An agent on a subscription needs no API key.
struct MacSubscriptionSection: View {
    @Environment(Workforce.self) private var workforce
    @State private var states: [WFRunnerKind: SubscriptionStatus] = [:]
    @State private var asking = false
    @State private var note = ""

    var body: some View {
        @Bindable var store = workforce.store
        let runner = store.settings.defaultRunner
        let changing = store.doc.members.filter { $0.isAgent && $0.runnerKind != runner }
        Section {
            ForEach([WFRunnerKind.claudeCode, .codex]) { kind in
                let state = states[kind]
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title).font(.ll(.body, .semibold))
                        Text("Through \(kind.app) on this Mac").font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    Text(state?.text ?? "Checking…")
                        .font(.ll(.caption))
                        .foregroundStyle(state?.signedIn == true ? Theme.accent : Theme.secondaryText)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
            }
            LLRow("New agents are powered by") {
                Picker("New agents are powered by", selection: $store.settings.defaultRunner) {
                    ForEach(WFRunnerKind.allCases) { Text($0.title).tag($0) }
                }
            }
            .onChange(of: runner) { note = "" }
            .accessibilityIdentifier("workforce.settings.defaultRunner")
            Button("Use this for all AI agents…") { asking = true }
                .disabled(changing.isEmpty)
                .confirmationDialog("Move \(count(changing.count)) to \(phrase(runner))?", isPresented: $asking, titleVisibility: .visible) {
                    Button("Move \(count(changing.count))") {
                        let moved = store.useRunnerForAllAgents(runner)
                        note = "\(count(moved)) moved to \(phrase(runner))."
                    }
                } message: {
                    Text("An agent whose model the new choice cannot run goes to its default model. People are not changed. The team changes on all your Apple devices.")
                }
            if !note.isEmpty { Text(note).font(.ll(.caption)).foregroundStyle(Theme.secondaryText) }
        } header: { Text("AI subscriptions") } footer: {
            Text("Agents can work on the subscriptions you already pay for, with no API key. Their work counts towards the plan's usage limits. Subscriptions work on this Mac only; the iPhone runs the same agents with an API key. Each agent's own choice is under “Powered by” in its editor.")
        }
        .task {
            async let claude = SubscriptionStatus.read(.claudeCode), codex = SubscriptionStatus.read(.codex)
            states = [.claudeCode: await claude, .codex: await codex]
        }
    }

    private func count(_ n: Int) -> String { "\(n) AI agent\(n == 1 ? "" : "s")" }
    private func phrase(_ runner: WFRunnerKind) -> String { runner == .api ? "an API key" : "the \(runner.title)" }
}

/// What `claude auth status` or `codex login status` says.
struct SubscriptionStatus: Equatable {
    var signedIn: Bool
    var text: String

    static func read(_ kind: WFRunnerKind) async -> SubscriptionStatus {
        let claude = kind == .claudeCode
        do {
            let result = try await WFCommandLine.run(claude ? "claude" : "codex", arguments: claude ? ["auth", "status"] : ["login", "status"], input: "")
            return claude ? self.claude(result.stdout) : codex(String(decoding: result.stdout, as: UTF8.self) + result.stderr)
        } catch {
            return SubscriptionStatus(signedIn: false, text: "\(kind.app) is not installed")
        }
    }

    static func claude(_ output: Data) -> SubscriptionStatus {
        let json = (try? JSONSerialization.jsonObject(with: output)) as? [String: Any]
        guard json?["loggedIn"] as? Bool == true else {
            return SubscriptionStatus(signedIn: false, text: "Not signed in. In Terminal: claude auth login")
        }
        guard let plan = json?["subscriptionType"] as? String, !plan.isEmpty else {
            return SubscriptionStatus(signedIn: true, text: "Signed in, without a subscription")
        }
        return SubscriptionStatus(signedIn: true, text: "Signed in, \(plan.capitalized) plan")
    }

    static func codex(_ output: String) -> SubscriptionStatus {
        if output.contains("Logged in using ChatGPT") { return SubscriptionStatus(signedIn: true, text: "Signed in with ChatGPT") }
        if output.contains("Logged in") { return SubscriptionStatus(signedIn: true, text: "Signed in with an API key, not a subscription") }
        return SubscriptionStatus(signedIn: false, text: "Not signed in. In Terminal: codex login")
    }
}
