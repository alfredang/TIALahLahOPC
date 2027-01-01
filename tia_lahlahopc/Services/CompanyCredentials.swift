import SwiftUI

/// Company Setting ▸ Credentials (this edition only): the keys of the company's other systems, kept in this Mac's
/// Keychain. A value is never shown again after it is saved, never shown to an agent, and never put in the team file,
/// a backup or a log. Only the names of the owner's own slots are kept outside the Keychain (UserDefaults).
struct CompanyCredential: Identifiable, Hashable {
    let id: String, group: String, title: String, hint: String

    var keyName: String { "credential.\(id)" }

    /// The slots the app starts with. Nothing in them is sent anywhere by the app itself yet, except where the hint says so.
    static let ready: [CompanyCredential] = [
        CompanyCredential(id: "quickbooks.client_id", group: "QuickBooks", title: "Client ID", hint: "Intuit Developer ▸ your app ▸ Keys & credentials."),
        CompanyCredential(id: "quickbooks.client_secret", group: "QuickBooks", title: "Client secret", hint: "From the same page as the client ID."),
        CompanyCredential(id: "quickbooks.refresh_token", group: "QuickBooks", title: "Refresh token", hint: "From the OAuth sign-in of the company's QuickBooks."),
        CompanyCredential(id: "quickbooks.realm_id", group: "QuickBooks", title: "Company (realm) ID", hint: "The number of the QuickBooks company."),
        CompanyCredential(id: "google_oauth.client_id", group: "Google OAuth client", title: "Client ID", hint: "Google Cloud ▸ APIs & Services ▸ Credentials."),
        CompanyCredential(id: "google_oauth.client_secret", group: "Google OAuth client", title: "Client secret", hint: "From the same OAuth client."),
        CompanyCredential(id: "microsoft_oauth.client_id", group: "Microsoft 365 app", title: "Application (client) ID", hint: "Microsoft Entra ▸ App registrations."),
        CompanyCredential(id: "microsoft_oauth.client_secret", group: "Microsoft 365 app", title: "Client secret", hint: "Certificates & secrets of that app."),
    ]

    private static let ownKey = "credentials.own"

    /// The owner's own slots, by the name they gave.
    static var own: [CompanyCredential] {
        (UserDefaults.standard.stringArray(forKey: ownKey) ?? []).map { CompanyCredential(id: "own." + slug($0), group: "Your own", title: $0, hint: "") }
    }

    /// Letters, digits and dashes of a name, for the Keychain. Empty when the name has none.
    static func slug(_ name: String) -> String {
        let low = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = low.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
        return parts.joined(separator: "-")
    }

    /// Adds a slot of the owner's own. Nil when it was added, or why not.
    static func add(_ name: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let made = slug(name)
        guard !made.isEmpty, name.count <= 60 else { return "Give it a name of up to 60 letters, such as SSG API key." }
        var names = UserDefaults.standard.stringArray(forKey: ownKey) ?? []
        guard !names.contains(where: { slug($0) == made }) else { return "There is one with that name already." }
        names.append(name)
        UserDefaults.standard.set(names, forKey: ownKey)
        return nil
    }

    static func removeOwn(_ credential: CompanyCredential) {
        let names = (UserDefaults.standard.stringArray(forKey: ownKey) ?? []).filter { "own." + slug($0) != credential.id }
        UserDefaults.standard.set(names, forKey: ownKey)
    }

    @MainActor var isSet: Bool { !Workforce.shared.store.secrets.secret(keyName).isEmpty }
    @MainActor func save(_ value: String) { Workforce.shared.store.secrets.setSecret(value.trimmingCharacters(in: .whitespacesAndNewlines), for: keyName) }
}

/// Company Setting ▸ Credentials ▸ Other keys.
struct CompanyCredentialsSection: View {
    @State private var changed = 0
    @State private var name = ""
    @State private var problem = ""

    var body: some View {
        let groups = ["QuickBooks", "Google OAuth client", "Microsoft 365 app"]
        ForEach(groups, id: \.self) { group in
            Section(group) {
                ForEach(CompanyCredential.ready.filter { $0.group == group }) { CompanyCredentialRow(credential: $0, changed: $changed) }
            }
        }
        Section {
            ForEach(CompanyCredential.own) { credential in
                CompanyCredentialRow(credential: credential, changed: $changed) {
                    credential.save("")
                    CompanyCredential.removeOwn(credential)
                    changed += 1
                }
            }
            HStack {
                TextField("Name", text: $name, prompt: Text("For example SSG API key"))
                    .accessibilityIdentifier("credential.new.name")
                Button("Add a credential") {
                    problem = CompanyCredential.add(name) ?? ""
                    if problem.isEmpty { name = ""; changed += 1 }
                }
                .llButton()
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("credential.new.add")
            }
            if !problem.isEmpty { Text(problem).font(.ll(.footnote)).foregroundStyle(LL.danger) }
        } header: {
            Text("Your own")
        } footer: {
            Text("These are kept in this Mac's Keychain. A saved value is not shown again, and it is never shown to an agent or put in the team file, a backup or a log. The app keeps them for you: so far only Company systems above are read by a connector.")
                .font(.ll(.footnote)).foregroundStyle(LL.muted)
        }
        .id(changed)
    }
}

private struct CompanyCredentialRow: View {
    let credential: CompanyCredential
    @Binding var changed: Int
    var remove: (() -> Void)?
    @State private var value = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(credential.title).font(.ll(.headline))
                Text(credential.isSet ? "Saved" : "Not set").font(.ll(.footnote)).foregroundStyle(credential.isSet ? .green : LL.muted)
                    .accessibilityIdentifier("credential.\(credential.id).state")
                Spacer(minLength: 0)
            }
            if !credential.hint.isEmpty { Text(credential.hint).font(.ll(.footnote)).foregroundStyle(LL.muted) }
            HStack {
                SecureField(credential.isSet ? "Replace the saved value" : "Value", text: $value)
                    .accessibilityIdentifier("credential.\(credential.id).value")
                Button("Save") { credential.save(value); value = ""; changed += 1 }
                    .llButton()
                    .disabled(value.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("credential.\(credential.id).save")
                if credential.isSet, remove == nil { Button("Clear") { credential.save(""); changed += 1 }.llButton() }
                if let remove { Button("Remove", role: .destructive, action: remove).llButton() }
            }
        }
        .padding(.vertical, 3)
    }
}

/// Where the sign-ins are that have a page of their own, so the owner finds every key from one place.
struct CredentialPlacesSection: View {
    var body: some View {
        Section {
            place("AI models (Claude, OpenAI, Gemini, OpenRouter and others)", "Company ▸ AI Providers")
            place("Google Workspace, GitHub, Firecrawl, Microsoft 365 and the other connectors", "Plugins ▸ Connectors")
            place("An agent's own account for a connector", "The agent's page ▸ Tools & Skills")
            place("Telegram and WhatsApp", "The agent's page ▸ Channels")
            place("The webhook's secret", "Company Setting ▸ Agents")
        } header: {
            Text("Kept on their own pages")
        }
    }

    private func place(_ what: String, _ page: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(what).font(.ll(.body))
            Spacer(minLength: 12)
            Text(page).font(.ll(.footnote)).foregroundStyle(LL.muted)
        }
    }
}
