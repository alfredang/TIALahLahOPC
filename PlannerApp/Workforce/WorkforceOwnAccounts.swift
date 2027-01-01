import Foundation

/// An agent's own account for a connector (spec section 54). The CEO decides, agent by agent, which account it works
/// with: the sales agent writes from the sales mailbox, the finance agent from the finance one. The name is in the
/// team file (`member.accounts`); the sign-in or key is on the device, for this agent and this connector only.
enum WFOwnAccounts {
    /// The longest name of an account.
    static let limit = 120

    /// One agent's own account for a connector, as a run and a sign-in need it.
    struct Use: Equatable, Sendable {
        var memberId: String
        var name: String
    }

    // MARK: The names in the team file

    /// A name as the CEO typed it: trimmed, and cut to the limit.
    static func clean(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `member.accounts` as it stands in a team file: only names that are text and not empty.
    static func read(_ json: JSONValue) -> [String: String] {
        var found: [String: String] = [:]
        for (id, value) in json.objectValue ?? [:] {
            guard let text = value.stringValue else { continue }
            let name = clean(text)
            if !name.isEmpty { found[id] = name }
        }
        return found
    }

    /// The accounts a member may have: only an agent has one, and only for a connector it has.
    static func kept(_ accounts: [String: String], isAgent: Bool, connectorIds: [String]) -> [String: String] {
        guard isAgent, !accounts.isEmpty else { return [:] }
        var kept: [String: String] = [:]
        for (id, text) in accounts where connectorIds.contains(id) {
            let name = clean(text)
            if !name.isEmpty { kept[id] = name }
        }
        return kept
    }

    /// The agent's own account for this connector, if it has one.
    static func use(_ member: WFMember, _ connector: WFConnector) -> Use? {
        guard member.isAgent, !connector.isAccountOnly, member.connectorIds.contains(connector.id),
              let name = member.accounts[connector.id].map(clean), !name.isEmpty else { return nil }
        return Use(memberId: member.id, name: name)
    }

    // MARK: In a run

    static let promptLine = "These accounts are your own. Work from them as yourself: send from this address, and never from a colleague's."

    /// The part of the system prompt that names the agent's own accounts. Empty when it has none that is on.
    static func prompt(_ member: WFMember, connectors: [WFConnector]) -> String {
        let lines = member.connectorIds.compactMap { id -> String? in
            guard let connector = connectors.first(where: { $0.id == id && $0.enabled }), let own = use(member, connector) else { return nil }
            return "- \(connector.name): \(own.name)"
        }
        return lines.isEmpty ? "" : "## Your accounts\n\(promptLine)\n" + lines.joined(separator: "\n")
    }

    /// How the question to the CEO names the connector: `Gmail (sales@kopi.example)`.
    static func label(_ connector: String, account: String?) -> String {
        guard let account, !account.isEmpty else { return connector }
        return "\(connector) (\(account))"
    }

    /// The step of a run whose agent has no sign-in for the connector on this device.
    static func needTitle(_ connector: String) -> String { "Connector \"\(connector)\" needs a sign-in" }
    static func needDetail(account: String, agent: String, connector: String) -> String {
        "Sign in as \(account) for \(agent): open the agent, then Tools ▸ \(connector)."
    }

    /// How a connection is told apart in one task: every account has its own.
    static func connection(_ connectorId: String, own: Use?) -> String {
        own.map { "\(connectorId)|\($0.memberId)" } ?? connectorId
    }

    // MARK: A program that signs in by itself

    /// The tools of such a program that an agent never gets.
    static let signInTools: Set<String> = ["login", "logout", "verify-login", "list-accounts", "select-account", "remove-account"]

    /// The Microsoft 365 program signs in by itself, with a link and a code.
    static func signsIn(command: [String]) -> Bool {
        command.contains { $0.hasPrefix("@softeria/ms-365-mcp-server") }
    }

    enum SignIn: Equatable, Sendable {
        /// Somebody is signed in already.
        case signedIn
        /// Open the link and type the code.
        case code(link: String, code: String)
        /// The program said something else.
        case unknown(String)
    }

    /// Reads the answer of the program's tool `login`.
    static func signIn(_ answer: String) -> SignIn {
        let json = try? JSONValue.parse(Data(answer.utf8))
        if json?["success"].boolValue == true { return .signedIn }
        let text = json?["message"].stringValue ?? answer
        var link = ""
        if let start = text.range(of: "https://") {
            link = String(text[start.lowerBound...].prefix { !$0.isWhitespace && $0 != "\"" && $0 != "'" && $0 != "<" && $0 != ">" })
            while let last = link.last, ".,;:)".contains(last) { link.removeLast() }
        }
        // The word of 6 to 12 capital letters and digits after the word "code".
        let words = text.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init)
        var code = ""
        if let at = words.firstIndex(where: { $0.lowercased() == "code" }) {
            code = words[(at + 1)...].first { word in
                (6...12).contains(word.count) && word.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) || ("0"..."9").contains($0) }
            } ?? ""
        }
        if link.isEmpty || code.isEmpty { return .unknown(String(text.prefix(400))) }
        return .code(link: link, code: code)
    }

    /// Reads the answer of the program's tool `verify-login`: who is signed in, or nil when nobody is.
    static func who(_ answer: String) -> String? {
        guard let json = try? JSONValue.parse(Data(answer.utf8)), json["success"].boolValue == true else { return nil }
        let name = json["userData"]["userPrincipalName"].stringValue ?? ""
        if !name.isEmpty { return name }
        let shown = json["userData"]["displayName"].stringValue ?? ""
        return shown.isEmpty ? "somebody" : shown
    }

    static func isAddress(_ name: String) -> Bool {
        let parts = name.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !name.contains(where: \.isWhitespace)
    }

    /// Check: whether the sign-in is kept, and what is said. `account` is nil for the company's own sign-in.
    /// An account of its own whose name is an email address must be that address, whatever the case of its letters.
    static func checked(who: String?, account: String?) -> (kept: Bool, text: String) {
        guard let who else { return (false, "Nobody is signed in yet. Press Sign in, finish in the browser, then press Check.") }
        if let account, isAddress(account), who.lowercased() != account.lowercased() {
            return (false, "Signed in as \(who), but this account is \(account). Sign in again as \(account), or change the account's name.")
        }
        return (true, "Signed in as \(who).")
    }

    // MARK: The member editor

    /// What a connector takes for an account of an agent's own.
    enum Takes: Equatable, Sendable {
        /// A key, typed in.
        case key
        /// A Google sign-in, with the company's Google client.
        case google
        /// A program that signs in by itself: a link and a code.
        case signIn
        /// Any other program: its keys and settings as `NAME=value` lines.
        case settings
        /// It runs on the Mac, and this is not the Mac.
        case onTheMac
    }

    static let signedIn = "Signed in", keySet = "Key set", settingsSaved = "Settings saved", notHere = "Not signed in on this computer"

    /// Email first, the others in their usual order.
    static let emailFirst = ["Gmail", "Resend", "Microsoft Outlook"]

    /// The ready-made connectors the company does not have yet, in the order of "Ready to add".
    static func readyToAdd(_ all: [WFReadyConnector], have: [WFConnector]) -> [WFReadyConnector] {
        let names = Set(have.map { WFAccounts.nameKey($0.name) }), places = Set(have.map(\.url))
        let missing = all.filter { !places.contains($0.url) && !names.contains(WFAccounts.nameKey($0.name)) }
        let first = emailFirst.compactMap { name in missing.first { $0.name == name } }
        return first + missing.filter { !emailFirst.contains($0.name) }
    }
}

/// The agent has an account of its own for a connector, and its sign-in or key is not on this device; or nobody
/// signed in to the connector yet. The run notes it and goes on without the connector.
struct WFNeedsSignIn: LocalizedError, Equatable {
    var detail: String
    var errorDescription: String? { detail }
}

/// Connectors that are ready to add: the address is filled in, and the owner adds a key where one is needed.
struct WFReadyConnector: Identifiable, Equatable, Sendable {
    var name: String
    var url: String
    /// What goes in the token field, in a few words. Empty when it works without one.
    var key: String
    var about: String
    /// For a program on the Mac: its command. Empty for a remote server.
    var command: [String] = []
    /// The page where the owner makes the key, when the connector's sheet links to it.
    var keyPage = ""
    var id: String { url }
    var isProgram: Bool { !command.isEmpty }

    static let firecrawl = WFReadyConnector(name: "Firecrawl", url: "https://mcp.firecrawl.dev/v2/mcp", key: "A Firecrawl API key, optional",
                                            about: "Searches the web and turns pages into clean text.")
    static let resend = WFReadyConnector(name: "Resend", url: "https://mcp.resend.com/mcp", key: "A Resend API key",
                                         about: "Sends email from a domain you verified at Resend.")
    /// The CEO's contacts and leads (spec section 77).
    static let lahlahCard = WFReadyConnector(name: "LahLah Card", url: "https://lahlahcard.tertiaryinfotech.com/api/mcp", key: "A LahLah Card API key",
                                             about: "Saves people to your LahLah Card contacts and leads, from an email, a signature or a business card.",
                                             keyPage: "https://lahlahcard.tertiaryinfotech.com/settings#api-keys")
    /// Remote servers.
    static let all = [
        firecrawl,
        WFReadyConnector(name: "Exa", url: "https://mcp.exa.ai/mcp", key: "An Exa API key, optional", about: "Searches the web by meaning, for research."),
        WFReadyConnector(name: "Context7", url: "https://mcp.context7.com/mcp", key: "", about: "Up-to-date documentation for code libraries."),
        WFReadyConnector(name: "Hugging Face", url: "https://huggingface.co/mcp", key: "A Hugging Face token, optional", about: "Finds AI models, datasets and papers."),
        WFReadyConnector(name: "Stripe", url: "https://mcp.stripe.com", key: "A Stripe restricted API key", about: "Customers, payments and invoices in your Stripe account."),
        WFReadyConnector(name: "LahLah Post", url: "https://lahlahpost.tertiaryinfotech.com/api/mcp", key: "A LahLah Post API key, from its API keys page",
                         about: "Writes, schedules and publishes social media posts."),
        lahlahCard,
        WFReadyConnector(name: "Neon", url: "https://mcp.neon.tech/mcp", key: "A Neon API key", about: "Postgres databases: projects, branches and queries."),
        WFReadyConnector(name: "Supabase", url: "https://mcp.supabase.com/mcp", key: "A Supabase access token", about: "Databases, sign-in and storage for your apps."),
        WFReadyConnector(name: "Apify", url: "https://mcp.apify.com", key: "An Apify API token", about: "Ready-made scrapers for websites and social media."),
        // LahLah OPC signs in to these in the browser; this app takes a key as the bearer token.
        WFReadyConnector(name: "Tavily", url: "https://mcp.tavily.com/mcp/", key: "A Tavily API key", about: "Searches the web and reads pages."),
        WFReadyConnector(name: "Linear", url: "https://mcp.linear.app/mcp", key: "A Linear API key", about: "Works with your Linear issues, projects and comments."),
        WFReadyConnector(name: "Airtable", url: "https://mcp.airtable.com/mcp", key: "An Airtable personal access token", about: "Reads and changes the records in your Airtable bases."),
        resend,
    ]

    private static let microsoft = ["npx", "-y", "@softeria/ms-365-mcp-server@0.209.1"]
    static let outlook = WFReadyConnector(name: "Microsoft Outlook", url: WFConnector.localScheme + "outlook", key: "",
                                          about: "Mail, calendar and contacts, with a Microsoft sign-in. Runs on the Mac and needs Node.js 20 or later.",
                                          command: microsoft + ["--preset", "outlook"])
    static let sharePoint = WFReadyConnector(name: "Microsoft SharePoint", url: WFConnector.localScheme + "sharepoint", key: "",
                                             about: "Sites, lists and pages, with a work or school account. Runs on the Mac and needs Node.js 20 or later.",
                                             command: microsoft + ["--org-mode", "--enabled-tools", "sharepoint|site|login|logout"])
    /// Programs that run on the Mac.
    static let programs = [outlook, sharePoint]
}
