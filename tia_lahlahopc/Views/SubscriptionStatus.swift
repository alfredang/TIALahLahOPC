import SwiftUI

/// Whether Claude Code and Codex are signed in on this Mac, for Settings ▸ AI models and its tab's dot.
@MainActor @Observable
final class MacSubscriptions {
    static let shared = MacSubscriptions()
    private(set) var states: [WFRunnerKind: SubscriptionStatus] = [:]
    var signedIn: Set<WFRunnerKind> { Set(states.filter { $0.value.signedIn }.keys) }

    func check() async {
        async let claude = SubscriptionStatus.read(.claudeCode), codex = SubscriptionStatus.read(.codex)
        states = [.claudeCode: await claude, .codex: await codex]
    }
}

extension WFAISetup {
    /// What this Mac has now.
    @MainActor init(_ store: WorkforceStore) {
        self.init(runner: store.settings.defaultRunner, model: store.settings.newAgentModel,
                  keys: Set(WFProvider.allCases.filter { !store.secrets.secret(WFSecretKey.provider($0)).isEmpty }),
                  signedIn: MacSubscriptions.shared.signedIn)
    }
}

/// What `claude auth status` or `codex login status` says.
struct SubscriptionStatus: Equatable {
    var signedIn: Bool
    var text: String
    /// The program is not on this Mac.
    var missing = false

    static func read(_ kind: WFRunnerKind) async -> SubscriptionStatus {
        let claude = kind == .claudeCode
        do {
            let result = try await WFCommandLine.run(claude ? "claude" : "codex", arguments: claude ? ["auth", "status"] : ["login", "status"], input: "")
            return claude ? self.claude(result.stdout) : codex(String(decoding: result.stdout, as: UTF8.self) + result.stderr)
        } catch {
            return SubscriptionStatus(signedIn: false, text: "Not installed", missing: true)
        }
    }

    static func claude(_ output: Data) -> SubscriptionStatus {
        let json = (try? JSONSerialization.jsonObject(with: output)) as? [String: Any]
        guard json?["loggedIn"] as? Bool == true else {
            return SubscriptionStatus(signedIn: false, text: "Not signed in")
        }
        guard let plan = json?["subscriptionType"] as? String, !plan.isEmpty else {
            return SubscriptionStatus(signedIn: true, text: "Signed in, without a subscription")
        }
        return SubscriptionStatus(signedIn: true, text: "Signed in, \(plan.capitalized) plan")
    }

    static func codex(_ output: String) -> SubscriptionStatus {
        if output.contains("Logged in using ChatGPT") { return SubscriptionStatus(signedIn: true, text: "Signed in with ChatGPT") }
        if output.contains("Logged in") { return SubscriptionStatus(signedIn: true, text: "Signed in with an API key, not a subscription") }
        return SubscriptionStatus(signedIn: false, text: "Not signed in")
    }
}
