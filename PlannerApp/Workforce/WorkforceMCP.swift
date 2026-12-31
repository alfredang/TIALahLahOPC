import Foundation

/// A tool an MCP server offers.
struct WFMCPTool: Hashable, Sendable {
    var name: String
    var description: String
    var schema: JSONValue
    /// The server says it changes nothing. Unknown counts as a change.
    var readOnly = false
}

/// A client for one remote MCP server over Streamable HTTP: JSON-RPC posted to the connector's
/// URL, answered either as JSON or as a server-sent event stream.
final class WFMCPClient {
    private let url: URL
    private let token: String
    private let http: WFHTTP
    private let appVersion: String
    private var sessionID: String?
    private var protocolVersion: String?
    private var nextID = 1
    private var initialized = false

    init(url: URL, token: String, http: WFHTTP, appVersion: String = WFMCPClient.bundleVersion) {
        self.url = url
        self.token = token
        self.http = http
        self.appVersion = appVersion
    }

    static var bundleVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    static func make(connector: WFConnector, token: String, http: WFHTTP) throws -> WFMCPClient {
        guard let url = URL(string: connector.url.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", url.host != nil else {
            throw WFRunError.message("\(connector.name): the connector URL is not valid.")
        }
        return WFMCPClient(url: url, token: token, http: http)
    }

    private func post(_ message: JSONValue, timeout: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let sessionID { request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
        if let protocolVersion { request.setValue(protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version") }
        request.httpBody = message.data()
        return try await http.send(request)
    }

    /// Sends one request and returns its `result`. A stream answer is searched for the matching id.
    private func call(_ method: String, _ params: JSONValue, timeout: TimeInterval = 120, retrying: Bool = false) async throws -> JSONValue {
        let id = nextID
        nextID += 1
        let (data, response) = try await post(["jsonrpc": "2.0", "id": .number(Double(id)), "method": .string(method), "params": params],
                                              timeout: timeout)
        if response.statusCode == 404, sessionID != nil, !retrying, method != "initialize" {
            // The server ended the session: start a new one and try once more.
            sessionID = nil
            protocolVersion = nil
            initialized = false
            try await initialize()
            return try await call(method, params, timeout: timeout, retrying: true)
        }
        guard (200..<300).contains(response.statusCode) else {
            let detail = String(decoding: data.prefix(200), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let hint = response.statusCode == 401 || response.statusCode == 403 ? " Check the connector's token." : ""
            throw WFRunError.message("MCP server answered \(response.statusCode)\(detail.isEmpty ? "" : ": \(detail)").\(hint)")
        }
        if method == "initialize", let session = response.value(forHTTPHeaderField: "Mcp-Session-Id"), !session.isEmpty {
            sessionID = session
        }
        let contentType = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let messages = contentType.contains("text/event-stream") ? WFMCPClient.events(in: data) : [(try? JSONValue.parse(data)) ?? .null]
        guard let answer = messages.first(where: { $0["id"].intValue == id }) else {
            throw WFRunError.message("The MCP server did not answer the request.")
        }
        if answer["error"].objectValue != nil {
            throw WFRunError.message(answer["error"]["message"].stringValue ?? "The MCP server reported an error.")
        }
        return answer["result"]
    }

    /// The JSON-RPC messages in a server-sent event stream. Multi-line `data:` is joined with newlines.
    static func events(in data: Data) -> [JSONValue] {
        var out: [JSONValue] = []
        var lines: [String] = []
        func flush() {
            if !lines.isEmpty, let value = try? JSONValue.parse(lines.joined(separator: "\n")) { out.append(value) }
            lines = []
        }
        let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.isEmpty { flush(); continue }
            guard line.hasPrefix("data:") else { continue }
            var payload = line.dropFirst(5)
            if payload.first == " " { payload = payload.dropFirst() }
            lines.append(String(payload))
        }
        flush()
        return out
    }

    private func initialize() async throws {
        guard !initialized else { return }
        let result = try await call("initialize", [
            "protocolVersion": "2025-06-18",
            "capabilities": [:],
            "clientInfo": ["name": "LahLah OPC", "version": .string(appVersion)],
        ], timeout: 30)
        protocolVersion = result["protocolVersion"].stringValue ?? "2025-06-18"
        initialized = true
        // A notification has no id and no answer worth reading.
        _ = try? await post(["jsonrpc": "2.0", "method": "notifications/initialized"], timeout: 30)
    }

    func listTools() async throws -> [WFMCPTool] {
        try await initialize()
        var tools: [WFMCPTool] = []
        var cursor: String?
        repeat {
            let result = try await call("tools/list", cursor.map { ["cursor": .string($0)] } ?? [:])
            for tool in result["tools"].arrayValue ?? [] {
                guard let name = tool["name"].stringValue else { continue }
                let schema = tool["inputSchema"].objectValue == nil ? WFToolSpec.object([:]) : tool["inputSchema"]
                tools.append(WFMCPTool(name: name, description: tool["description"].stringValue ?? "", schema: schema,
                                         readOnly: tool["annotations"]["readOnlyHint"].boolValue == true))
            }
            cursor = result["nextCursor"].stringValue
        } while cursor != nil && tools.count < 200
        return Array(tools.prefix(200))
    }

    /// Runs a tool. Returns its text and whether the server marked it as an error.
    func callTool(_ name: String, arguments: JSONValue) async throws -> (text: String, isError: Bool) {
        try await initialize()
        // On this device the answer may wait for the owner to allow it.
        let result = try await call("tools/call", ["name": .string(name), "arguments": arguments], timeout: url.host == "127.0.0.1" ? 900 : 120)
        return WFMCPClient.answer(result)
    }

    /// The text of a `tools/call` result, and whether the server marked it as an error.
    static func answer(_ result: JSONValue) -> (text: String, isError: Bool) {
        let parts = (result["content"].arrayValue ?? []).map { item -> String in
            if item["type"].stringValue == "text" { return item["text"].stringValue ?? "" }
            return "[\(item["type"].stringValue ?? "other") content]"
        }
        return (parts.joined(separator: "\n"), result["isError"].boolValue ?? false)
    }
}

// MARK: Connectors in groups (spec section 63)

/// The groups under "Ready to connect", in order.
enum WFConnectorGroup: String, CaseIterable, Identifiable, Sendable {
    case google, microsoft, communication, productivity, documents, design, payments, research, developer, other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .google: "Google"
        case .microsoft: "Microsoft"
        case .communication: "Communication"
        case .productivity: "Productivity"
        case .documents: "Documents and files"
        case .design: "Design"
        case .payments: "Payments"
        case .research: "Research and web"
        case .developer: "Developer and data"
        case .other: "Other"
        }
    }

    /// Its cards by name, in the order they are shown.
    var names: [String] {
        switch self {
        case .google: ["Google Workspace", "Gmail", "Google Calendar", "Google Drive"]
        case .microsoft: ["Microsoft 365"]
        case .communication: ["Resend", "LahLah Post", "LahLah Voice"]
        case .productivity: ["Linear", "Jira", "ClickUp", "Asana", "Todoist"]
        case .documents: ["Notion", "Airtable", "Confluence", "Box", "Dropbox", "PandaDoc"]
        case .design: ["Canva", "Higgsfield", "LahLah Drama", "LahLah Video"]
        case .payments: ["Stripe", "Shopify", "Plaid"]
        case .research: ["Firecrawl", "Exa", "Tavily", "Apify", "Context7", "Hugging Face"]
        case .developer: ["GitHub", "Neon", "Supabase"]
        case .other: []
        }
    }
}

/// The cards section 63 adds, and where every card goes.
enum WFCatalog {
    enum Way: String, Sendable { case key, none, browser, app }

    struct Card: Identifiable, Sendable {
        var name: String
        var way: Way
        var url = ""
        var about: String
        /// What goes in the key field, in a few words.
        var key = ""
        /// An app: where it is downloaded, and what it is on a Mac.
        var download = ""
        var bundleId = ""
        var id: String { name }
        var group: WFConnectorGroup { WFCatalog.group(name) }
    }

    static let claudeFirst = "Sign in to it in Claude first."

    static let added: [Card] = [
        Card(name: "Microsoft 365", way: .browser, url: "https://workiq.svc.cloud.microsoft/mcp", about: "Outlook mail and calendar, Teams and SharePoint. Your Microsoft 365 administrator must allow it first."),
        Card(name: "Resend", way: .key, url: "https://mcp.resend.com/mcp", about: "Sends email from your own domain, and reads what came back. Needs a Resend API key.", key: "A Resend API key"),
        Card(name: "Jira", way: .browser, url: "https://mcp.atlassian.com/v2/mcp", about: "Finds, creates and updates your Jira issues."),
        Card(name: "ClickUp", way: .browser, url: "https://mcp.clickup.com/mcp", about: "Works with your ClickUp tasks, lists and docs."),
        Card(name: "Asana", way: .browser, url: "https://mcp.asana.com/v2/mcp", about: "Works with your Asana tasks and projects. Asana must know the app first: an app registered in its developer console."),
        Card(name: "Todoist", way: .browser, url: "https://ai.todoist.net/mcp", about: "Reads and adds your Todoist tasks."),
        Card(name: "Confluence", way: .browser, url: "https://mcp.atlassian.com/v2/mcp", about: "Finds, reads and writes your Confluence pages."),
        Card(name: "Box", way: .browser, url: "https://mcp.box.com", about: "Finds and reads the files in your Box. Your Box administrator must allow it first."),
        Card(name: "Dropbox", way: .browser, url: "https://mcp.dropbox.com/mcp", about: "Finds and reads the files in your Dropbox. Dropbox must know the app first."),
        Card(name: "PandaDoc", way: .browser, url: "https://mcp.pandadoc.com/v1/mcp", about: "Makes, sends and tracks documents for signing."),
        Card(name: "Higgsfield", way: .browser, url: "https://mcp.higgsfield.ai/mcp", about: "Makes pictures and videos with AI."),
        Card(name: "Shopify", way: .none, url: "https://mcp.shopify.com", about: "Sets up a new Shopify store. It does not open a store you already have."),
        Card(name: "Plaid", way: .browser, url: "https://api.dashboard.plaid.com/mcp/", about: "Checks how your Plaid integration is doing. It does not read bank accounts."),
        Card(name: "LahLah Voice", way: .app, about: "Speak instead of typing: your words are typed into the chat.",
             download: "https://alfredang.github.io/lahlahvoiceapp/", bundleId: "com.tertiaryinfotech.novavoice.mac"),
        Card(name: "LahLah Drama", way: .app, about: "Makes short drama videos on this computer.",
             download: "https://github.com/alfredang/LahLahDrama/releases/latest", bundleId: "com.tertiaryinfotech.lahlahdrama"),
        Card(name: "LahLah Video", way: .app, about: "Makes and edits videos on this computer.",
             download: "https://github.com/alfredang/LahLahVideo/releases/latest", bundleId: "com.tertiaryinfotech.lahlahvideo"),
    ]

    /// The cards the apps had before section 63 that take a key, or work without one.
    static let ready: [Card] = [
        Card(name: "Firecrawl", way: .none, url: "https://mcp.firecrawl.dev/v2/mcp", about: "Searches the web and turns pages into clean text.", key: "A Firecrawl API key, optional"),
        Card(name: "Exa", way: .none, url: "https://mcp.exa.ai/mcp", about: "Searches the web by meaning, for research.", key: "An Exa API key, optional"),
        Card(name: "Context7", way: .none, url: "https://mcp.context7.com/mcp", about: "Up-to-date documentation for code libraries."),
        Card(name: "Hugging Face", way: .none, url: "https://huggingface.co/mcp", about: "Finds AI models, datasets and papers.", key: "A Hugging Face token, optional"),
        Card(name: "Stripe", way: .key, url: "https://mcp.stripe.com", about: "Customers, payments and invoices in your Stripe account.", key: "A Stripe restricted API key"),
        Card(name: "LahLah Post", way: .key, url: "https://lahlahpost.tertiaryinfotech.com/api/mcp", about: "Writes, schedules and publishes social media posts.", key: "A LahLah Post API key, from its API keys page"),
        Card(name: "Neon", way: .key, url: "https://mcp.neon.tech/mcp", about: "Postgres databases: projects, branches and queries.", key: "A Neon API key"),
        Card(name: "Supabase", way: .key, url: "https://mcp.supabase.com/mcp", about: "Databases, sign-in and storage for your apps.", key: "A Supabase access token"),
        Card(name: "Apify", way: .key, url: "https://mcp.apify.com", about: "Ready-made scrapers for websites and social media.", key: "An Apify API token"),
        Card(name: "Tavily", way: .key, url: "https://mcp.tavily.com/mcp/", about: "Searches the web and reads pages.", key: "A Tavily API key"),
        Card(name: "Linear", way: .key, url: "https://mcp.linear.app/mcp", about: "Works with your Linear issues, projects and comments.", key: "A Linear API key"),
        Card(name: "Airtable", way: .key, url: "https://mcp.airtable.com/mcp", about: "Reads and changes the records in your Airtable bases.", key: "An Airtable personal access token"),
    ]

    static func card(_ name: String) -> Card? { added.first { $0.name == name } }

    /// What Add tool… offers (spec section 61): the cards a dialog can connect that are not connected, by group, in the order of section 63.
    static func addable(connected urls: [String]) -> [(group: WFConnectorGroup, cards: [Card])] {
        let open = (ready + added).filter { ($0.way == .key || $0.way == .none) && !urls.contains($0.url) }
        return WFConnectorGroup.allCases.compactMap { group in
            let cards = open.filter { $0.group == group }.sorted { place($0.name) < place($1.name) }
            return cards.isEmpty ? nil : (group, cards)
        }
    }

    /// The group of a card by its name; one the table does not have is in Other.
    static func group(_ name: String) -> WFConnectorGroup {
        WFConnectorGroup.allCases.first { $0.names.contains(name) } ?? .other
    }

    /// Where a card stands in its group; a name the group does not list comes after the listed ones.
    static func place(_ name: String) -> Int {
        let names = group(name).names
        return names.firstIndex(of: name) ?? names.count
    }
}
