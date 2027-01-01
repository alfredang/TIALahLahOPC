import AppKit
import SwiftUI

/// Company Setting ▸ Agents ▸ A2A (spec section 76): the switch that lets other agents on this Mac reach the agents of
/// the A2A teams, their access token, and the address of each card.
struct WFA2ASection: View {
    @Environment(Workforce.self) private var workforce
    /// A token just made. It is shown once, and never read back from the Keychain for the page.
    @State private var token = ""
    @State private var hasToken = false
    @State private var copied = ""

    private var on: Bool { workforce.store.settings.a2aServerOn }

    var body: some View {
        let agents = on ? WFA2A.reachable(workforce.store.doc) : []
        return Section("A2A") {
            Toggle("Let other A2A agents on this computer reach your A2A teams", isOn: Binding(get: { on }, set: turn))
                .accessibilityIdentifier("settings.a2a")
            note("Programs on this Mac that speak the A2A protocol 1.0 can give work to the agents below, with the access token. Nothing outside this Mac can reach them. It uses the port of the incoming webhooks.")
            if on || hasToken {
                LLRow("Access token") {
                    HStack {
                        if !token.isEmpty {
                            Text(token).font(.system(.caption, design: .monospaced)).lineLimit(1).truncationMode(.middle).textSelection(.enabled).frame(maxWidth: 220)
                            Button("Copy") { copy(token, "The token is") }
                        }
                        Button("Make a New Token") { make() }
                    }
                }
                note(token.isEmpty ? "The token is saved and cannot be shown. Make a new one if you lost it; the old one then stops working." : "Copy this token now. It cannot be shown again.")
            }
            if on, agents.isEmpty { note("No agent can be reached yet: give a team the type A2A on the Teams page.") }
            ForEach(agents, id: \.member.id) { agent in
                let address = "http://127.0.0.1:\(workforce.store.settings.webhookPort)/a2a/\(agent.member.id)\(WFA2A.wellKnown)"
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(agent.member.displayName)
                        Text("\(agent.team.name) · \(address)").font(.ll(.caption)).foregroundStyle(Theme.secondaryText).textSelection(.enabled).lineLimit(2)
                    }
                    Spacer()
                    Button("Copy") { copy(address, "The card address is") }.accessibilityLabel("Copy the card address of \(agent.member.displayName)")
                }
            }
            if on, case .failed(let why) = WorkforceMacSupport.shared.listener { Text(why).font(.ll(.caption)).foregroundStyle(.orange) }
            if !copied.isEmpty { note(copied) }
        }
        .onAppear { hasToken = !workforce.store.secrets.secret(WFSecretKey.a2a("server")).isEmpty }
    }

    private func turn(_ to: Bool) {
        if to, !hasToken { make() }
        workforce.store.settings.a2aServerOn = to
    }

    private func make() {
        token = WFA2A.newToken()
        workforce.store.secrets.setSecret(token, for: WFSecretKey.a2a("server"))
        (hasToken, copied) = (true, "")
    }

    private func copy(_ text: String, _ what: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = "\(what) copied."
    }

    private func note(_ text: String) -> some View { Text(text).font(.ll(.caption)).foregroundStyle(Theme.secondaryText) }
}
