import Foundation

/// Once, at the first start without Hermes Agent: brings over what the agents used through it, so they go
/// on as before. Keys and sign-ins go into the Keychain, the memory notes into the CEO handbook. It only
/// fills what is empty here, and changes nothing in Hermes.
@MainActor
enum HermesImport {
    private static let doneKey = "hermes.imported"
    private static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".hermes")

    static func runOnce() {
        if !Workforce.isDemo { bringNotes() }
        guard !Workforce.isDemo, !UserDefaults.standard.bool(forKey: doneKey) else { return }
        guard let env = try? String(contentsOf: home.appendingPathComponent(".env"), encoding: .utf8) else {
            UserDefaults.standard.set(true, forKey: doneKey)
            return
        }
        // An empty team here means iCloud has not brought it yet; the next start does it.
        let store = Workforce.shared.store
        guard !store.doc.members.isEmpty else { return }
        let values = parse(env)
        bringSecrets(values)
        // Hermes listens to this bot, so here it only sends the reminders.
        if let token = values["TELEGRAM_BOT_TOKEN"], !token.isEmpty, let chat = values["TELEGRAM_HOME_CHANNEL"].flatMap({ Int64($0) }) {
            AgentChannels.shared.setAlertBot(token: token, chatId: chat)
        }
        let ceo = store.doc.ceo?.id, coordinator = store.doc.coordinator?.id
        for note in notes("USER.md") { if let ceo { store.remember(note, kind: isRule(note) ? .instruction : .note, memberId: ceo) } }
        for note in notes("MEMORY.md") { if let coordinator { store.remember(note, memberId: coordinator) } }
        UserDefaults.standard.set(true, forKey: doneKey)
    }

    /// Notes put ready in Application Support/Planner/memory-import.json, a list of {"member", "kind", "text", "why"}.
    /// "ceo" and "coordinator" name those two; anyone else goes by name. Read once, then set aside.
    static func bringNotes(from file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Planner/memory-import.json"),
                           into store: WorkforceStore? = nil) {
        let store = store ?? Workforce.shared.store
        guard let data = try? Data(contentsOf: file), let notes = (try? JSONValue.parse(data))?.arrayValue, !store.doc.members.isEmpty else { return }
        for note in notes {
            let name = note["member"].stringValue ?? "ceo"
            let member = name == "ceo" ? store.doc.ceo : name == "coordinator" ? store.doc.coordinator : store.doc.members.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
            guard let member, let text = note["text"].stringValue else { continue }
            store.remember(text, kind: note["kind"].stringValue == "instruction" ? .instruction : .note, why: note["why"].stringValue ?? "", memberId: member.id)
        }
        let done = file.deletingPathExtension().appendingPathExtension("done.json")
        try? FileManager.default.removeItem(at: done)
        try? FileManager.default.moveItem(at: file, to: done)
    }

    private static func bringSecrets(_ values: [String: String]) {
        let store = Workforce.shared.store
        func fill(_ key: String, _ name: String) {
            if let value = values[name], !value.isEmpty, store.secrets.secret(key).isEmpty { store.secrets.setSecret(value, for: key) }
        }
        fill(WFSecretKey.provider(.anthropic), "ANTHROPIC_API_KEY")
        fill(WFSecretKey.provider(.openrouter), "OPENROUTER_API_KEY")
        fill(WFSecretKey.provider(.minimax), "MINIMAX_API_KEY")
        fill(WFSecretKey.connector("hermes-tavily"), "TAVILY_API_KEY")
        if !GoogleAccount.shared.isSignedIn {
            if let id = values["GOOGLE_WORKSPACE_CLIENT_ID"], let secret = values["GOOGLE_WORKSPACE_CLIENT_SECRET"], !GoogleAccount.shared.hasClient {
                GoogleAccount.shared.setClient(id: id, secret: secret)
            }
            let auth = (try? Data(contentsOf: home.appendingPathComponent("auth.json"))).flatMap { try? JSONValue.parse($0) } ?? .null
            if let refresh = auth["plugin_oauth"]["google-workspace:google"]["refresh_token"].stringValue, !refresh.isEmpty { GoogleAccount.shared.setGrant(refresh) }
        }
    }

    /// One key from the earlier setup, for a connector added after the first import. Only fills what is empty.
    static func bringKey(_ name: String, to key: String) {
        let store = Workforce.shared.store
        guard !Workforce.isDemo, store.secrets.secret(key).isEmpty,
              let env = try? String(contentsOf: home.appendingPathComponent(".env"), encoding: .utf8),
              let value = parse(env)[name], !value.isEmpty else { return }
        store.secrets.setSecret(value, for: key)
    }

    #if DEBUG
    /// The sign-ins only, for a test run: that keeps them in memory, not in the Keychain.
    static func forTest() {
        guard Workforce.isDemo, let env = try? String(contentsOf: home.appendingPathComponent(".env"), encoding: .utf8) else { return }
        bringSecrets(parse(env))
    }
    #endif

    /// `NAME=value` lines, with or without quotes.
    static func parse(_ text: String) -> [String: String] {
        MacProgram.environment(text).reduce(into: [:]) { found, entry in
            let name = entry.key.replacingOccurrences(of: "export ", with: ""), value = entry.value
            guard !name.hasPrefix("#") else { return }
            let isQuoted = value.count > 1 && (value.hasPrefix("\"") && value.hasSuffix("\"") || value.hasPrefix("'") && value.hasSuffix("'"))
            found[name] = isQuoted ? String(value.dropFirst().dropLast()) : value
        }
    }

    /// One memory file's entries, without those about Hermes itself or about passwords and logins.
    static func notes(_ file: String) -> [String] {
        let text = (try? String(contentsOf: home.appendingPathComponent("memories/\(file)"), encoding: .utf8)) ?? ""
        return text.components(separatedBy: "\n§\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { note in
            !note.isEmpty && !["hermes", "this assistant", "password", "token", "ssh "].contains { note.lowercased().contains($0) }
        }
    }

    static func isRule(_ note: String) -> Bool {
        [" wants ", " prefers ", " expects ", " must ", "never "].contains { note.lowercased().contains($0) }
    }
}
