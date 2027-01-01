import SwiftUI

/// What a sign-in or a check answered: words for the CEO, and the link and code a program gave.
struct WFAccountAnswer: Equatable {
    var text = ""
    var link = ""
    var code = ""
    var works = true
}

/// One skill of the library on this device.
struct WFLibrarySkill: Identifiable, Equatable {
    var id: String
    var name: String
    var description: String
}

/// What only the device can do for an account (spec section 54): the Mac starts programs, opens the browser and
/// has the skill library. The iPhone and iPad have none of it; there a key can be typed.
@MainActor
protocol WFAccountDesk: AnyObject {
    func add(_ item: WFReadyConnector) -> WFConnector?
    func takes(_ connector: WFConnector) -> WFOwnAccounts.Takes?
    func state(_ connector: WFConnector, own: WFOwnAccounts.Use) -> String
    func signedIn(_ connector: WFConnector, own: WFOwnAccounts.Use?) -> String
    func signIn(_ connector: WFConnector, own: WFOwnAccounts.Use?) async -> WFAccountAnswer
    func check(_ connector: WFConnector, own: WFOwnAccounts.Use?) async -> WFAccountAnswer
    func signOut(_ connector: WFConnector, own: WFOwnAccounts.Use?) async
    func settingsChanged(_ connector: WFConnector, own: WFOwnAccounts.Use)
    var librarySkills: [WFLibrarySkill] { get }
    func addSkill(_ id: String) -> WFSkill?
}

@MainActor
enum WFAccountPlace {
    static weak var desk: WFAccountDesk?

    static func takes(_ connector: WFConnector) -> WFOwnAccounts.Takes? {
        if let desk { return desk.takes(connector) }
        if connector.isAccountOnly || connector.isClaude { return nil }
        return connector.isLocal ? .onTheMac : .key
    }

    static func state(_ connector: WFConnector, own: WFOwnAccounts.Use, store: WorkforceStore) -> String {
        if let desk { return desk.state(connector, own: own) }
        guard !connector.isLocal else { return WFOwnAccounts.notHere }
        return store.secrets.secret(WFSecretKey.account(own.memberId, connector.id)).isEmpty ? WFOwnAccounts.notHere : WFOwnAccounts.keySet
    }

    /// Adds a ready-made connector to the company's connectors.
    static func add(_ item: WFReadyConnector, to store: WorkforceStore) -> WFConnector? {
        if let desk { return desk.add(item) }
        if let have = store.doc.connectors.first(where: { $0.url == item.url }) { return have }
        var connector = WFConnector()
        // A program on the Mac has the id the Mac gives it, so both devices mean the same connector.
        if item.isProgram { connector.id = "mac-" + item.url.dropFirst(WFConnector.localScheme.count) }
        connector.name = item.name
        connector.url = item.url
        store.save(connector)
        return store.doc.connectors.first { $0.url == item.url }
    }
}

/// One entry of an agent's allow list (spec section 56): a switch, and Remove to take it off the list.
struct WFAllowRow: View {
    var name: String
    var hint = ""
    @Binding var isOn: Bool
    /// Nil for what cannot be taken off, such as a skill the agent learned itself.
    var remove: (() -> Void)?
    /// Said in the place of Remove, such as "Company default".
    var tag = ""

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading) {
                Text(name).foregroundStyle(isOn ? .primary : Theme.secondaryText)
                if !hint.isEmpty { Text(hint).font(.ll(.caption)).foregroundStyle(Theme.secondaryText).lineLimit(3) }
            }
            .accessibilityHidden(true)
            Spacer(minLength: 8)
            Toggle(name, isOn: $isOn).labelsHidden()
                .help(isOn ? "Switched on" : "On the list, and switched off")
                .accessibilityHint(hint)
                .accessibilityIdentifier("workforce.member.allowed.\(name)")
            if let remove {
                Button(action: remove) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).foregroundStyle(Theme.secondaryText)
                    .help("Take it off the list").accessibilityLabel("Remove \(name) from the list")
            } else if !tag.isEmpty {
                Text(tag).font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
            }
        }
    }
}

/// One thing that is not on the list.
struct WFAddRow: View {
    var name: String
    var hint = ""
    var add: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading) {
                Text(name)
                if !hint.isEmpty { Text(hint).font(.ll(.caption)).foregroundStyle(Theme.secondaryText).lineLimit(2) }
            }
            Spacer(minLength: 8)
            Button("Add", action: add).llButton()
                .accessibilityLabel("Add \(name)").accessibilityIdentifier("workforce.member.add.\(name)")
        }
    }
}

/// "Ready to add" under Add to the list: each ready-made connector the company does not have yet, email first.
/// Adding one gives it to the company at once, and to this agent.
struct WFReadyToAddRows: View {
    @Environment(Workforce.self) private var workforce
    @Binding var member: WFMember

    var body: some View {
        let ready = WFOwnAccounts.readyToAdd(WFReadyConnector.all + WFReadyConnector.programs, have: workforce.store.doc.connectors)
        if !ready.isEmpty {
            WFAddNote(title: "Ready to add", text: "Adding one gives it to the company at once, and to this agent.")
            ForEach(ready) { item in
                WFAddRow(name: item.name, hint: item.about) {
                    guard let connector = WFAccountPlace.add(item, to: workforce.store) else { return }
                    member.put(connector.id, in: .connectors, .on)
                }
            }
        }
    }
}

/// "From the library" under Add to the list: each skill of the library the company does not have yet.
struct WFLibrarySkillRows: View {
    @Environment(Workforce.self) private var workforce
    @Binding var member: WFMember

    var body: some View {
        let have = Set(workforce.store.doc.skills.map { $0.name.lowercased() })
        let fresh = (WFAccountPlace.desk?.librarySkills ?? []).filter { !have.contains($0.name.lowercased()) }
        if !fresh.isEmpty {
            WFAddNote(title: "From the library", text: "Adding one gives it to the company at once, and to this agent.")
            ForEach(fresh) { entry in
                WFAddRow(name: entry.name, hint: entry.description) {
                    guard let skill = WFAccountPlace.desk?.addSkill(entry.id) else { return }
                    member.put(skill.id, in: .skills, .on)
                }
            }
        }
    }
}

struct WFAddNote: View {
    var title: String
    var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).fontWeight(.semibold)
            Text(text).font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
        }
    }
}

/// Under a connector that is switched on in the member editor: Account, with The company's and Its own.
struct WFAccountRow: View {
    @Environment(Workforce.self) private var workforce
    @Binding var member: WFMember
    var connector: WFConnector
    /// A new agent is saved first.
    var isNew: Bool

    @State private var own = false
    @State private var secret = ""
    @State private var changes = 0

    private var name: String { WFOwnAccounts.clean(member.accounts[connector.id] ?? "") }
    private var use: WFOwnAccounts.Use { WFOwnAccounts.Use(memberId: member.id, name: name) }
    private var key: String { WFSecretKey.account(member.id, connector.id) }

    var body: some View {
        if let takes = WFAccountPlace.takes(connector) {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Account", selection: Binding(get: { own }, set: choose)) {
                    Text("The company's").tag(false)
                    Text("Its own").tag(true)
                }
                .pickerStyle(.segmented).disabled(isNew)
                .accessibilityIdentifier("workforce.member.account.\(connector.name)")
                if isNew {
                    Text("Save the agent first. Then it can have an account of its own.").font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                } else if own {
                    TextField("Account", text: Binding(get: { member.accounts[connector.id] ?? "" }, set: { member.accounts[connector.id] = String($0.prefix(WFOwnAccounts.limit)) }),
                              prompt: Text("sales@kopi.example, or a name"))
                        .wfPlainInput()
                        .accessibilityIdentifier("workforce.member.accountName.\(connector.name)")
                    if name.isEmpty {
                        Text("Type the account's email address or a name first.").font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                    } else {
                        fields(takes)
                        Text(state).font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                            .accessibilityIdentifier("workforce.member.accountState.\(connector.name)")
                    }
                }
            }
            .padding(.leading, 12)
            .onAppear {
                own = member.accounts[connector.id] != nil
                if takes == .settings { secret = workforce.store.secrets.secret(key) }
            }
        } else if !name.isEmpty {
            // Set on another device, for a connector that has no account of an agent's own here.
            HStack {
                Text("Its own account, \(name), cannot be used on this device.").font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                Button("Use the company's") { choose(false) }.buttonStyle(.borderless)
            }
            .padding(.leading, 12)
        }
    }

    private var state: String {
        _ = changes
        return WFAccountPlace.state(connector, own: use, store: workforce.store)
    }

    @ViewBuilder
    private func fields(_ takes: WFOwnAccounts.Takes) -> some View {
        switch takes {
        case .key:
            SecureField("API key", text: $secret, prompt: Text("This account's own key or token"))
                .onChange(of: secret) { _, typed in keep(typed, clears: false) }
            Text("Kept on this device as soon as you type it. It is never in the team file.").font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
        case .settings:
            TextField("Keys and settings", text: $secret, prompt: Text("API_KEY=…"), axis: .vertical).lineLimit(2...6).wfPlainInput()
                .onChange(of: secret) { _, typed in keep(typed, clears: true) }
            Text("One NAME=value per line. They go over the company's, for this agent only.").font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
        case .google, .signIn:
            WFSignInButtons(connector: connector, own: use, checks: takes == .signIn) { changes += 1 }
        case .onTheMac:
            Text("\(connector.name) runs on the Mac. Sign in there: open this agent, then Tools ▸ \(connector.name).")
                .font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
        }
    }

    /// Kept as soon as it is typed. An empty key field removes nothing: the key that is set stays until another is typed.
    private func keep(_ typed: String, clears: Bool) {
        let value = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty || clears, value != workforce.store.secrets.secret(key) else { return }
        workforce.store.secrets.setSecret(value, for: key)
        WFAccountPlace.desk?.settingsChanged(connector, own: use)
        changes += 1
    }

    /// The company's takes the account away again: the entry, and its sign-in or key on this device.
    private func choose(_ its: Bool) {
        own = its
        if its {
            if member.accounts[connector.id] == nil { member.accounts[connector.id] = "" }
        } else {
            member.accounts[connector.id] = nil
            workforce.store.forgetAccount(memberId: member.id, connectorId: connector.id)
            secret = ""
            changes += 1
        }
    }
}

/// Sign in and Check for a connector that signs in on this device: the company's account (`own` nil), or an agent's own.
struct WFSignInButtons: View {
    var connector: WFConnector
    var own: WFOwnAccounts.Use?
    /// A program says who is signed in; Google needs no check.
    var checks = true
    var signsOut = false
    var changed: () -> Void = {}

    @State private var answer: WFAccountAnswer?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button(busy ? "Working…" : "Sign in") { act { await $0.signIn(connector, own: own) } }
                    .accessibilityIdentifier("workforce.signIn.\(connector.name)")
                if checks {
                    Button("Check") { act { await $0.check(connector, own: own) } }
                        .accessibilityIdentifier("workforce.checkSignIn.\(connector.name)")
                }
                if signsOut {
                    Button("Sign out") { act { desk in await desk.signOut(connector, own: own); return WFAccountAnswer(text: "Signed out.") } }
                }
            }
            .buttonStyle(.bordered).disabled(busy)
            if let answer {
                if !answer.code.isEmpty {
                    Text(answer.code).font(.system(.title3, design: .monospaced).weight(.semibold)).textSelection(.enabled)
                        .accessibilityIdentifier("workforce.signInCode")
                    if let url = URL(string: answer.link) { Link(answer.link, destination: url).font(.ll(.caption)) }
                }
                Text(answer.text).font(.ll(.caption)).foregroundStyle(answer.works ? Theme.secondaryText : Color.red)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }

    private func act(_ work: @escaping @MainActor (WFAccountDesk) async -> WFAccountAnswer) {
        guard let desk = WFAccountPlace.desk else {
            answer = WFAccountAnswer(text: "\(connector.name) signs in on the Mac.", works: false)
            return
        }
        busy = true
        Task {
            answer = await work(desk)
            busy = false
            changed()
        }
    }
}
