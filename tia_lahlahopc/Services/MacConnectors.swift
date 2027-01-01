import AppKit
import Foundation
import Observation

struct MacTool: Codable, Equatable {
    var name: String
    var description: String
    var schema: JSONValue
    /// The program says it changes nothing. Unknown counts as a change.
    var readOnly: Bool

    init(name: String, description: String, schema: JSONValue, readOnly: Bool) {
        (self.name, self.description, self.schema, self.readOnly) = (name, description, schema, readOnly)
    }

    private enum Key: CodingKey { case name, description, schema, readOnly }
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        name = try box.decode(String.self, forKey: .name)
        description = try box.decode(String.self, forKey: .description)
        schema = (try? JSONValue.parse(try box.decode(String.self, forKey: .schema))) ?? [:]
        readOnly = try box.decode(Bool.self, forKey: .readOnly)
    }
    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encode(name, forKey: .name)
        try box.encode(description, forKey: .description)
        try box.encode(schema.text(), forKey: .schema)
        try box.encode(readOnly, forKey: .readOnly)
    }
}

enum MacToolAnswer {
    case done(String, isError: Bool)
    /// The owner has to allow it first; then call it again as approved.
    case ask(String, canRemember: Bool)
}

/// Where a connector's tools come from: the Google tools, or a program on this Mac.
@MainActor
protocol MacToolSource: AnyObject {
    func tools() async throws -> [MacTool]
    func call(_ tool: MacTool, _ arguments: JSONValue, approved: Bool) async throws -> MacToolAnswer
    var isIdle: Bool { get }
    func stop()
}

/// A program on this Mac that serves tools over the Model Context Protocol. Its command stays on this Mac;
/// its environment, which can hold keys, is in the Keychain.
struct MacProgram: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var command: [String]
    var environmentKey: String { "program.\(id)" }
    /// It signs in by itself, with a link and a code (spec section 54).
    var signsIn: Bool { WFOwnAccounts.signsIn(command: command) }

    /// A ready-made program: its id is the end of its address, `mac://outlook`.
    static func ready(_ item: WFReadyConnector) -> MacProgram {
        MacProgram(id: String(item.url.dropFirst(WFConnector.localScheme.count)), title: item.name, command: item.command)
    }

    /// The one that came with the earlier setup. It is started only when an agent uses it.
    static let builtIn = [
        MacProgram(id: "rea", title: "REA", command: ["/usr/bin/env", "REA_GHIDRA_STARTUP_TIMEOUT_MS=900000", "npx", "-y", "rea-agents@6.7.0", "mcp"]),
    ]

    /// `KEY=value`, one per line.
    static func environment(_ text: String) -> [String: String] {
        Dictionary(text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let equals = line.firstIndex(of: "=") else { return nil }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            return key.isEmpty ? nil : (key, line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces))
        }, uniquingKeysWith: { $1 })
    }

    /// A typed command line as its parts; quotes keep spaces together. Nothing in it is run by a shell.
    static func split(_ line: String) -> [String] {
        var parts: [String] = [], current = "", quote: Character?, open = false
        for character in line {
            if let mark = quote {
                if character == mark { quote = nil } else { current.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
                open = true
            } else if character.isWhitespace {
                if open || !current.isEmpty { parts.append(current) }
                (current, open) = ("", false)
            } else { current.append(character) }
        }
        if open || !current.isEmpty { parts.append(current) }
        return parts
    }
}

/// Speaks MCP with a program over its standard input and output.
@MainActor
final class ProgramTools: MacToolSource {
    private let program: MacProgram
    private var process: LineProcess?
    private var starting: Task<LineProcess, Error>?
    private let requests = LineRequests()
    /// Read at every start: the company's keys and settings, or an agent's own over them.
    private let environment: @MainActor () -> [String: String]

    init(_ program: MacProgram, environment: (@MainActor () -> [String: String])? = nil) {
        self.program = program
        self.environment = environment ?? { MacProgram.environment(Workforce.shared.store.secrets.secret(program.environmentKey)) }
    }

    private func running() async throws -> LineProcess {
        if let process, process.isRunning { return process }
        if let starting { return try await starting.value }
        let task = Task { () throws -> LineProcess in
            let title = program.title
            var made: LineProcess!
            made = LineProcess(onLine: { [weak self] in self?.take($0) }, onEnd: { [weak self] in
                self?.requests.fail("\(title) stopped.\(self?.process?.lastWords ?? "")")
            })
            process = made
            try made.start(program.command, environment: environment())
            // The first start can download the program.
            let hello = try await request("initialize", ["protocolVersion": "2025-06-18", "capabilities": [:],
                                                         "clientInfo": ["name": "TIA LahLah OPC", "version": .string(WFMCPClient.bundleVersion)]], seconds: 300, on: made)
            guard hello["protocolVersion"].stringValue != nil else { throw WFRunError.message("\(title) does not speak MCP.") }
            made.send(["jsonrpc": "2.0", "method": "notifications/initialized"])
            return made
        }
        starting = task
        defer { starting = nil }
        do { return try await task.value } catch {
            stop()
            throw error
        }
    }

    private func take(_ message: JSONValue) {
        if let method = message["method"].stringValue {
            // The program asks this app something. Only a ping gets a yes.
            guard !message["id"].isNull else { return }
            process?.send(method == "ping" ? ["jsonrpc": "2.0", "id": message["id"], "result": [:]]
                          : ["jsonrpc": "2.0", "id": message["id"], "error": ["code": -32601, "message": "Method not found"]])
        } else if let id = message["id"].intValue { requests.answer(id, message) }
    }

    private func request(_ method: String, _ params: JSONValue, seconds: Int, on process: LineProcess) async throws -> JSONValue {
        let answer = try await requests.ask(name: program.title, seconds: seconds) { id in
            process.send(["jsonrpc": "2.0", "id": .number(Double(id)), "method": .string(method), "params": params])
        }
        if answer["error"].objectValue != nil { throw WFRunError.message("\(program.title): \(answer["error"]["message"].stringValue ?? "it reported an error.")") }
        return answer["result"]
    }

    func tools() async throws -> [MacTool] {
        let process = try await running()
        var found: [MacTool] = [], cursor: String?
        repeat {
            let page = try await request("tools/list", cursor.map { ["cursor": .string($0)] } ?? [:], seconds: 120, on: process)
            for tool in page["tools"].arrayValue ?? [] {
                guard let name = tool["name"].stringValue else { continue }
                found.append(MacTool(name: name, description: tool["description"].stringValue ?? "",
                                     schema: tool["inputSchema"].objectValue == nil ? WFToolSpec.object([:]) : tool["inputSchema"],
                                     readOnly: tool["annotations"]["readOnlyHint"].boolValue == true))
            }
            cursor = page["nextCursor"].stringValue
        } while cursor != nil && found.count < 1_000
        return found
    }

    func call(_ tool: MacTool, _ arguments: JSONValue, approved: Bool) async throws -> MacToolAnswer {
        if !tool.readOnly, !approved {
            return .ask("\(program.title) wants to run \(tool.name). It may change something on this Mac or in the service.", canRemember: true)
        }
        let process = try await running()
        let answer = WFMCPClient.answer(try await request("tools/call", ["name": .string(tool.name), "arguments": arguments], seconds: 600, on: process))
        return .done(answer.text, isError: answer.isError)
    }

    var isIdle: Bool { requests.isIdle && starting == nil }
    func stop() { process?.stop(); process = nil; requests.fail("\(program.title) was stopped.") }
}

/// The connectors that run on this Mac: Google Workspace with the owner's sign-in, and programs. Agents
/// and the staff agents' chats reach each one as an MCP server on 127.0.0.1. A call that sends, changes
/// or deletes something waits for the owner's yes (OwnerAsks).
@MainActor
@Observable
final class MacConnectors: WFLocalConnectors, WFAccountDesk {
    static let shared = MacConnectors()

    /// A server with more tools than this is offered as a search and a call: every tool's
    /// description goes to the model each time. REA alone has over 200, GitHub 47.
    static let listLimit = 45
    static let google = "google_workspace", github = "github"
    // The key is from before; its value says what the owner took away from which agent.
    private static let seenKey = "hermes.connectorsSeen", programsKey = "mac.programs"
    static let firecrawlId = "mac-firecrawl"

    private(set) var programs: [MacProgram] = []

    @ObservationIgnored private let bridge = WFToolBridge()
    @ObservationIgnored private var sources: [String: MacToolSource] = [:]
    @ObservationIgnored private var toolCache: [String: [MacTool]] = [:]
    @ObservationIgnored private var allowed = Set<String>()
    @ObservationIgnored private var inFlight: [String: Int] = [:]
    @ObservationIgnored private var idle: [String: Task<Void, Never>] = [:]
    private static let cacheURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Planner/connector-tools.json")

    // MARK: Bringing them into the team

    func start() {
        load()
        WFAccountPlace.desk = self
        Workforce.shared.store.onAccountForgotten = { [weak self] member, connector in self?.forgotten(memberId: member, connectorId: connector) }
        guard !Workforce.isDemo else { return }
        moveOffHermes()
        dropBlender()
        addFirecrawl()
        link()
        setUpDefaults()
        Task { await addFromClaude() }
    }

    /// Once: the connectors the owner asked for that their Claude account already has. No agent gets one until the owner switches it on.
    private func addFromClaude() async {
        let key = "mac.claudeConnectorsAdded"
        guard !Workforce.isDemo, !UserDefaults.standard.bool(forKey: key), !Workforce.shared.store.doc.members.isEmpty else { return }
        await readClaude()
        guard !claudeServers.isEmpty else { return }
        let wanted = ["Microsoft 365", "Google Sheets", "Google Slides", "Google Docs", "Higgsfield AI", "Neon", "Supabase", "Vercel", "LahLah Post"]
        let mine = Workforce.shared.store.doc.connectors
        for title in wanted {
            guard let server = claudeServers.first(where: { $0.connected && $0.title == title }), !mine.contains(where: { $0.claudeServer == server.server }) else { continue }
            add(server)
        }
        UserDefaults.standard.set(true, forKey: key)
    }

    /// Once: the Blender program that came with the earlier setup is taken out, on the owner's word (28 Dec 2026).
    /// One the owner adds again later stays.
    private func dropBlender() {
        let key = "mac.blenderDropped"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        // An empty team here means iCloud has not brought it yet; the next start does it.
        let store = Workforce.shared.store
        guard !store.doc.members.isEmpty else { return }
        if programs.contains(where: { $0.id == "blender" }) {
            programs.removeAll { $0.id == "blender" }
            keepPrograms()
        }
        forget("blender")
        store.doc.connectors.filter { $0.url == WFConnector.localScheme + "blender" }.forEach { store.deleteConnector($0.id) }
        UserDefaults.standard.set(true, forKey: key)
    }

    /// Once: Firecrawl joins the connectors, with the key the earlier setup had if there is one. `link` gives it to the agents.
    private func addFirecrawl() {
        let key = "mac.firecrawlAdded"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let store = Workforce.shared.store
        guard !store.doc.members.isEmpty else { return }
        if !store.doc.connectors.contains(where: { $0.url == WFReadyConnector.firecrawl.url }) {
            var connector = WFConnector()
            connector.id = Self.firecrawlId
            connector.name = WFReadyConnector.firecrawl.name
            connector.url = WFReadyConnector.firecrawl.url
            store.save(connector)
            HermesImport.bringKey("FIRECRAWL_API_KEY", to: WFSecretKey.connector(connector.id))
        }
        UserDefaults.standard.set(true, forKey: key)
    }

    private func load() {
        let saved = UserDefaults.standard.data(forKey: Self.programsKey).flatMap { try? JSONDecoder().decode([MacProgram].self, from: $0) }
        programs = saved ?? MacProgram.builtIn
        if !Workforce.isDemo { toolCache = (try? Data(contentsOf: Self.cacheURL)).flatMap { try? JSONDecoder().decode([String: [MacTool]].self, from: $0) } ?? [:] }
    }

    /// Connectors that used to go through Hermes Agent keep their id, so every agent keeps the ones it had.
    private func moveOffHermes() {
        let old = "hermes://", store = Workforce.shared.store
        guard store.doc.connectors.contains(where: { $0.url.hasPrefix(old) }) else { return }
        var gone: [String] = []
        store.update { doc in
            for index in doc.connectors.indices where doc.connectors[index].url.hasPrefix(old) {
                let name = String(doc.connectors[index].url.dropFirst(old.count))
                switch name {
                case "tavily": doc.connectors[index].url = "https://mcp.tavily.com/mcp/"
                case _ where name == Self.google || programs.contains { $0.id == name }: doc.connectors[index].url = WFConnector.localScheme + name
                default: gone.append(doc.connectors[index].id); continue
                }
                doc.connectors[index].updatedAt = Date()
            }
        }
        gone.forEach(store.deleteConnector)
    }

    static func connector(_ name: String, _ title: String) -> WFConnector {
        var connector = WFConnector()
        connector.id = "mac-\(name)"
        connector.name = title
        connector.url = WFConnector.localScheme + name
        return connector
    }

    /// The first set-up of the company's defaults (spec section 69), once: Gmail and Google Calendar (the Google Workspace
    /// connector here), Firecrawl, every connector this Mac gave the team itself, and every skill that no agent learnt.
    private func setUpDefaults() {
        let store = Workforce.shared.store
        guard store.doc.defaults == nil else { return }
        var lists = WFSwitchedOff()
        lists.connectorIds = store.doc.connectors.filter { $0.isLocal || $0.id == Self.firecrawlId || $0.url == WFReadyConnector.firecrawl.url }.map(\.id)
        lists.skillIds = store.doc.skills.filter { !$0.isLearned }.map(\.id)
        store.update { $0.defaults = lists }
    }

    /// Gives each connector to every AI agent once. One the owner takes away stays away.
    func link(restore: Bool = false) {
        guard !Workforce.isDemo else { return }
        var seen = Set(UserDefaults.standard.stringArray(forKey: Self.seenKey) ?? [])
        let before = seen, store = Workforce.shared.store
        var found = [Self.connector(Self.google, "Google Workspace"), Self.connector(Self.github, "GitHub")] + programs.map { Self.connector($0.id, $0.title) }
        // The company's own systems, once one of them has a key.
        if !CompanySystems.ready.isEmpty { found.append(Self.connector(CompanySystems.connector, CompanySystems.title)) }
        // One that is already in the team keeps its own id; so does one that was there and was deleted.
        found = found.map { made in
            var made = made
            let older = "hermes-" + made.id.dropFirst(4)
            if let known = store.doc.connectors.first(where: { $0.url == made.url }) { made.id = known.id } else if seen.contains(older) { made.id = older }
            return made
        }
        found += store.doc.connectors.filter { $0.id == "hermes-tavily" || $0.id == Self.firecrawlId }
        // A ready-made program goes only to the agents the CEO switches it on for (spec section 54).
        for connector in store.doc.connectors where WFReadyConnector.programs.contains(where: { $0.url == connector.url }) {
            seen.insert(connector.id)
            for member in store.doc.members where member.isAgent { seen.insert("\(member.id)|\(connector.id)") }
        }
        var copy = store.doc
        if copy.link(found, seen: &seen, restore: restore) { store.update { $0 = copy } }
        if seen != before { UserDefaults.standard.set(seen.sorted(), forKey: Self.seenKey) }
    }

    func save(_ program: MacProgram, environment: String) {
        Workforce.shared.store.secrets.setSecret(environment, for: program.environmentKey)
        if let index = programs.firstIndex(where: { $0.id == program.id }) { programs[index] = program } else { programs.append(program) }
        keepPrograms()
        forget(program.id)
        if let known = Workforce.shared.store.doc.connectors.first(where: { $0.url == WFConnector.localScheme + program.id }) {
            var changed = known
            changed.name = program.title
            Workforce.shared.store.save(changed)
        } else { Workforce.shared.store.save(Self.connector(program.id, program.title)) }
        link()
    }

    func remove(_ connector: WFConnector) {
        let name = Self.name(connector)
        if let program = programs.first(where: { $0.id == name }) { Workforce.shared.store.secrets.setSecret("", for: program.environmentKey) }
        programs.removeAll { $0.id == name }
        keepPrograms()
        forget(name)
        // Every sign-in of it, the company's and each agent's own.
        for key in sources.keys where key.hasPrefix(name + "#") { sources.removeValue(forKey: key)?.stop() }
        if !name.isEmpty { try? FileManager.default.removeItem(at: Self.accountsFolder.appendingPathComponent(name, isDirectory: true)) }
    }

    private func keepPrograms() {
        if !Workforce.isDemo, let data = try? JSONEncoder().encode(programs) { UserDefaults.standard.set(data, forKey: Self.programsKey) }
    }

    /// Stops it and drops what is known of its tools, so the next use starts afresh.
    func forget(_ name: String) {
        sources.removeValue(forKey: name)?.stop()
        toolCache[name] = nil
        keepCache()
    }

    private func keepCache() {
        guard !Workforce.isDemo, let data = try? JSONEncoder().encode(toolCache) else { return }
        try? data.write(to: Self.cacheURL, options: .atomic)
    }

    static let remote = "remote:"
    static func name(_ connector: WFConnector) -> String {
        connector.isLocal ? String(connector.url.dropFirst(WFConnector.localScheme.count)) : remote + connector.id
    }

    /// A remote connector's calls go through this Mac, so a tool that may send, change or delete waits for the owner's yes.
    func proxies(_ connector: WFConnector) -> Bool { !connector.isLocal }

    // MARK: Opening one for a run

    /// `own` is an agent's own account: its source is its own, with its own sign-in, key or settings.
    private func source(_ name: String, own: WFOwnAccounts.Use? = nil) -> MacToolSource? {
        let key = Self.sourceKey(name, own)
        if let known = sources[key] { return known }
        if name.hasPrefix(Self.remote) {
            // Made afresh each time: its address or token may have been changed since.
            let store = Workforce.shared.store, id = String(name.dropFirst(Self.remote.count))
            let token = store.secrets.secret(own.map { WFSecretKey.account($0.memberId, id) } ?? WFSecretKey.connector(id))
            return store.doc.connectors.first { $0.id == id }.map { RemoteTools($0, token: token, http: Workforce.shared.engine.http) }
        }
        let made: MacToolSource?
        if name == Self.google {
            made = own.map { GoogleTools(account: GoogleAccount.own($0, connector: connectorId(name))) } ?? GoogleTools()
        } else if name == Self.github {
            made = GitHubTools()
        } else if name == CompanySystems.connector {
            made = CompanySystemTools()
        } else {
            made = program(name).map { program in ProgramTools(program) { [weak self] in self?.environment(program, own: own) ?? [:] } }
        }
        sources[key] = made
        return made
    }

    /// Its tools: as last read, or read now. A program is not started until an agent uses it.
    func tools(_ connector: WFConnector, own: WFOwnAccounts.Use? = nil, agent: String = "", fresh: Bool = false) async throws -> [MacTool] {
        let name = Self.name(connector)
        try need(connector, own: own, agent: agent)
        if name == Self.google, own == nil, !GoogleAccount.shared.isSignedIn { throw WFRunError.message("Sign in with Google on the Connectors page first.") }
        if !fresh, name != Self.google, !name.hasPrefix(Self.remote), let known = toolCache[name], !known.isEmpty { return known }
        guard let source = source(name, own: own) else { throw WFRunError.message("\(connector.name) is not set up on this Mac.") }
        var found = try await source.tools()
        rest(Self.sourceKey(name, own))
        // An agent never signs in or out, or changes whose account it is.
        if program(name)?.signsIn == true { found.removeAll { WFOwnAccounts.signInTools.contains($0.name) } }
        guard !found.isEmpty else { throw WFRunError.message("\(connector.name) offers no tools.") }
        if !name.hasPrefix(Self.remote) {
            toolCache[name] = found
            keepCache()
        }
        return found
    }

    struct Check: Equatable, Identifiable {
        var id: String { service }
        var service: String
        var works: Bool
        var text: String
    }

    /// Reads one thing from each service, to show which ones answer.
    static let googleReads: [(service: String, tool: String, arguments: JSONValue)] = [
        ("Gmail", "google_gmail_search", ["max_results": 1]), ("Calendar", "google_calendar_agenda", ["max_results": 1]),
        ("Drive", "google_drive_search", ["max_results": 1]), ("Contacts", "google_contacts_search", ["max_results": 1]),
    ]

    func checkGoogle() async -> [Check] {
        guard GoogleAccount.shared.isSignedIn, let source = source(Self.google) else { return [] }
        inFlight[Self.google, default: 0] += 1
        defer { inFlight[Self.google, default: 1] -= 1; rest(Self.google) }
        var checks: [Check] = []
        for read in Self.googleReads {
            do {
                let tool = MacTool(name: read.tool, description: "", schema: [:], readOnly: true)
                guard case .done(let text, let isError) = try await source.call(tool, read.arguments, approved: false) else { continue }
                let problem = isError ? (try? JSONValue.parse(text))?["error"]["message"].stringValue ?? String(text.prefix(300)) : ""
                checks.append(Check(service: read.service, works: !isError, text: isError ? problem : "Connected"))
            } catch { checks.append(Check(service: read.service, works: false, text: WorkforceEngine.text(of: error))) }
        }
        return checks
    }

    func open(_ connector: WFConnector, for member: String, own: WFOwnAccounts.Use? = nil, onCall: @escaping @MainActor (WFToolCall, WFToolResult) -> Void = { _, _ in }) async throws -> (url: String, token: String) {
        // Claude Code reaches this one itself, with the owner's Claude sign-in. The runner hears its name and asks before a change.
        if connector.isClaude { return (Self.claudeDoor + connector.claudeServer, "") }
        let tools = try await tools(connector, own: own, agent: member)
        var token = ""
        // The calls arrive over HTTP, outside the job's own task.
        let unattended = MacJobs.access != nil
        let session = WFToolBridge.Session(tools: Self.specs(connector.name, tools)) { [weak self] call in
            guard let self else { return WFToolResult(call: call, text: "TIA LahLah OPC is closing.", isError: true) }
            let result = await self.run(call, connector: connector, tools: tools, agent: member, own: own, session: token, unattended: unattended)
            onCall(call, result)
            return result
        }
        let door = try await bridge.open(session)
        token = door.token
        OwnerAsks.shared.begin(token)
        return (door.url.replacingOccurrences(of: "/\(door.token)", with: ""), door.token)
    }

    /// For a scan of the Company Ontology (spec section 74): only the named tools that read, with the company's own sign-in.
    /// Nobody is asked anything: a call that would need a yes is refused, as in a job on the timetable.
    func openReading(_ connector: WFConnector, for member: String, only: Set<String>, onCall: @escaping @MainActor (WFToolCall, WFToolResult) -> Void) async throws -> (url: String, token: String) {
        guard !connector.isAccountOnly else { throw WFRunError.message("A scan reads email only through a connector that is connected in this app.") }
        let tools = try await tools(connector, agent: member).filter { only.contains($0.name) && $0.readOnly }
        guard !tools.isEmpty else { throw WFRunError.message("\(connector.name) has no tool a scan may use.") }
        var token = ""
        let session = WFToolBridge.Session(tools: tools.map { WFToolSpec(name: $0.name, description: $0.description, schema: $0.schema) }) { [weak self] call in
            guard let self else { return WFToolResult(call: call, text: "TIA LahLah OPC is closing.", isError: true) }
            guard tools.contains(where: { $0.name == call.name }) else { return WFToolResult(call: call, text: "A scan has only tools that read. Nothing was done.", isError: true) }
            let result = await self.run(call, connector: connector, tools: tools, agent: member, session: token, unattended: true)
            onCall(call, result)
            return result
        }
        let door = try await bridge.open(session)
        token = door.token
        OwnerAsks.shared.begin(token)
        return (door.url.replacingOccurrences(of: "/\(door.token)", with: ""), door.token)
    }

    func close(_ token: String) {
        guard !token.isEmpty else { return }
        bridge.close(token)
        OwnerAsks.shared.end(token)
    }

    /// The MCP settings for a staff agent's chat: a private file for Claude Code, and the sessions to close after it.
    func chatConfig(for agent: String) async -> (file: URL, tokens: [String])? {
        guard !Workforce.isDemo, let member = Workforce.shared.store.doc.members.first(where: { $0.claudeAgent == agent }) else { return nil }
        return await chatConfig(for: member)
    }

    private func chatConfig(for member: WFMember) async -> (file: URL, tokens: [String])? {
        let store = Workforce.shared.store
        var servers: [String: JSONValue] = [:], tokens: [String] = []
        for connector in store.doc.connectors where connector.enabled && member.connectorIds.contains(connector.id) {
            if connector.isLocal || proxies(connector) {
                guard let door = try? await open(connector, for: member.displayName, own: WFOwnAccounts.use(member, connector)) else { continue }
                tokens.append(door.token)
                servers["opc_\(connector.slug)"] = ["type": "http", "url": .string(door.url), "headers": ["Authorization": .string("Bearer \(door.token)")]]
            } else {
                let token = store.secrets.secret(WFSecretKey.connector(connector.id))
                var server: [String: JSONValue] = ["type": "http", "url": .string(connector.url)]
                if !token.isEmpty { server["headers"] = ["Authorization": .string("Bearer \(token)")] }
                servers["opc_\(connector.slug)"] = .object(server)
            }
        }
        // The same memory as in the agent's other work.
        let engine = Workforce.shared.engine, id = member.id
        let memory = WFToolBridge.Session(tools: WorkforceEngine.memoryTools + (member.knowledge.isEmpty ? [] : WorkforceEngine.knowledgeTools)) { call in
            guard let member = store.doc.member(id) else { return WFToolResult(call: call, text: "This agent is gone.", isError: true) }
            return await engine.memoryCall(call, member: member)
        }
        if let door = try? await bridge.open(memory) {
            tokens.append(door.token)
            servers["opc_memory"] = ["type": "http", "url": .string(door.url)]
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tia-connectors-\(UUID().uuidString).json")
        guard FileManager.default.createFile(atPath: file.path, contents: (["mcpServers": .object(servers), "memory": .string(engine.memoryText(for: member))] as JSONValue).data(),
                                             attributes: [.posixPermissions: 0o600]) else {
            tokens.forEach(close)
            return nil
        }
        return (file, tokens)
    }

    // MARK: The owner's Claude account connectors

    static let claudeDoor = "claude:"
    private static let claudeKey = "mac.claudeServers"

    /// One connector that Claude Code on this Mac has: from the owner's Claude account, a plugin, or added there by hand.
    struct ClaudeServer: Codable, Equatable, Identifiable {
        var name: String
        var place: String
        var connected: Bool
        var id: String { name }
        /// As it stands in the names of its tools: `mcp__<server>__<tool>`.
        var server: String { String(name.map { $0.isLetter && $0.isASCII || $0.isNumber || $0 == "_" || $0 == "-" ? $0 : "_" }) }
        var title: String {
            if place.contains("lahlahpost.") || place.contains("socialmediapost.") { return "LahLah Post" }
            return name.hasPrefix("claude.ai ") ? String(name.dropFirst(10)) : name
        }
    }

    private(set) var claudeServers: [ClaudeServer] = (UserDefaults.standard.data(forKey: MacConnectors.claudeKey).flatMap { try? JSONDecoder().decode([ClaudeServer].self, from: $0) }) ?? []
    private(set) var readingClaude = false

    /// `claude mcp list`, one per line: `<name>: <address or command> - ✔ Connected`.
    static func claudeServers(in text: String) -> [ClaudeServer] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let end = line.range(of: " - ", options: .backwards) else { return nil }
            let head = line[..<end.lowerBound], state = line[end.upperBound...]
            guard let cut = head.range(of: ": http") ?? head.range(of: ": ") else { return nil }
            let name = head[..<cut.lowerBound].trimmingCharacters(in: .whitespaces)
            let place = String(head[head.index(cut.lowerBound, offsetBy: 2)...])
            return name.isEmpty ? nil : ClaudeServer(name: name, place: String(place.prefix(200)), connected: state.contains("Connected"))
        }
    }

    /// Asks Claude Code which connectors it has. It checks each one, so this takes up to a minute.
    func readClaude(inTest: Bool = false) async {
        guard !readingClaude, inTest || !Workforce.isDemo else { return }
        readingClaude = true
        defer { readingClaude = false }
        guard let output = try? await WFCommandLine.run("claude", arguments: ["mcp", "list"], input: ""), output.code == 0 else { return }
        let found = Self.claudeServers(in: String(decoding: output.stdout, as: UTF8.self))
        guard !found.isEmpty else { return }
        claudeServers = found
        if !Workforce.isDemo, let data = try? JSONEncoder().encode(found) { UserDefaults.standard.set(data, forKey: Self.claudeKey) }
    }

    // MARK: The agent's own AI account first (spec section 52)

    /// What the owner's ChatGPT account has connected, as Codex says. Nil until it was asked once; kept in memory only.
    private(set) var chatGPT: WFAccounts.List?
    private(set) var readingChatGPT = false
    @ObservationIgnored private var chatGPTAsk: Task<Void, Never>?

    /// What each account has, for the rules and the Connectors page.
    var accounts: [WFRunnerKind: WFAccounts.List] {
        #if DEBUG
        // `-accountsSample YES`: two made-up accounts, for pictures of the Connectors page on sample data.
        if UserDefaults.standard.bool(forKey: "accountsSample") {
            let names = { (all: [String]) in WFAccounts.List(items: all.map { WFAccounts.Item(name: $0, key: WFAccounts.serverKey("claude.ai " + $0)) }) }
            return [.claudeCode: names(["Gmail", "Google Calendar", "Microsoft 365", "Neon"]), .codex: names(["Gmail", "Google Calendar", "Google Contacts"])]
        }
        #endif
        let claude = WFAccounts.List(items: claudeServers.filter { $0.connected && $0.name.lowercased().hasPrefix("claude.ai ") }
                                        .map { WFAccounts.Item(name: String($0.name.dropFirst(10)).trimmingCharacters(in: .whitespaces), key: $0.server) },
                                     others: claudeServers.map(\.server))
        return [.claudeCode: claude, .codex: chatGPT ?? WFAccounts.List()]
    }

    /// Asks Codex which apps the ChatGPT account has. A second caller waits for the first one's answer.
    func readChatGPT(inTest: Bool = false) async {
        guard inTest || !Workforce.isDemo else { return }
        if let chatGPTAsk { return await chatGPTAsk.value }
        let ask = Task { @MainActor in
            readingChatGPT = true
            defer { readingChatGPT = false }
            if let apps = await WFCommandLine.codexApps() { chatGPT = WFAccounts.chatGPT(apps) }
        }
        chatGPTAsk = ask
        await ask.value
        chatGPTAsk = nil
    }

    /// "Check again" on the Connectors page: both accounts.
    func readAccounts() async {
        async let claude: Void = readClaude()
        async let chat: Void = readChatGPT()
        _ = await (claude, chat)
    }

    /// The ready-made connector with this address, if it is one.
    static func ready(_ connector: WFConnector) -> WFReadyConnector? { WFReadyConnector.all.first { $0.url == connector.url } }

    /// True when the owner connected this connector in the app itself: that sign-in or key is used before an AI account's.
    func ownConnected(_ connector: WFConnector) -> Bool {
        if connector.isAccountOnly { return false }
        if connector.isLocal { return Self.name(connector) != Self.google || GoogleAccount.shared.isSignedIn }
        let stored = !Workforce.shared.store.secrets.secret(WFSecretKey.connector(connector.id)).isEmpty
        let needsKey = Self.ready(connector).map { !$0.key.isEmpty && !$0.key.hasSuffix("optional") } ?? false
        return WFAccounts.ownConnection(connector, stored: stored, needsKey: needsKey)
    }

    func account(_ connector: WFConnector, for member: WFMember) async -> (entries: [WFConnector], problem: String)? {
        // An agent that leaves its AI account's connectors alone is as one with an API key (spec section 69).
        let kind = member.accountConnectorsOff ? .api : member.runnerKind
        let own = ownConnected(connector)
        // The app's own connection needs no list, so a run never waits for one.
        if own { return nil }
        // One read from Claude Code earlier is Claude Code's by its server, also a plugin's or one added there by hand.
        if connector.isClaude, kind == .claudeCode {
            var entry = connector
            entry.url = Self.claudeDoor + connector.claudeServer
            return ([entry], "")
        }
        if kind == .claudeCode, claudeServers.isEmpty { await readClaude() }
        if kind == .codex, chatGPT == nil { await readChatGPT() }
        switch WFAccounts.door(connector, ready: Self.ready(connector)?.name ?? "", kind: kind, own: own, accounts: accounts) {
        case .own:
            return nil
        case .account(let items):
            return (items.map { item in
                var entry = WFConnector()
                entry.id = connector.id + "|" + item.key
                entry.name = item.name
                entry.url = (kind == .codex ? WFAccounts.chatGPTDoor : WFAccounts.claudeDoor) + item.key
                return entry
            }, "")
        case .none:
            let label = WFAccounts.label(kind)
            return ([], kind == .api
                ? "It is a connector of your Claude or ChatGPT account, so only an agent on that subscription can use it."
                : "Your \(label) account has no connector called \(connector.name). Connect it in \(label), then press Check again on the Connectors page.")
        }
    }

    /// Adds a connector that only an account has, by its name. No sign-in here; no agent gets it until the owner switches it on.
    func add(account name: String) {
        var connector = WFConnector()
        connector.id = "account-" + WFConnector.slug(name)
        connector.name = name
        connector.url = WFAccounts.scheme + name
        Workforce.shared.store.save(connector)
    }

    func add(_ server: ClaudeServer) {
        var connector = WFConnector()
        connector.id = "claude-" + WFConnector.slug(server.server)
        connector.name = server.title
        connector.url = WFConnector.claudeScheme + server.server
        Workforce.shared.store.save(connector)
    }

    /// The servers Claude Code must leave out of a run: all it has but the ones this agent was given.
    func claudeOthers(than chosen: [String]) -> [String] {
        claudeServers.map(\.server).filter { !chosen.contains($0) }
    }

    /// Whether an agent may run a tool of a Claude account connector now. Nil is yes; otherwise the words for the agent.
    func permit(tool: String, of server: String, arguments: JSONValue, agent: String, session: String, unattended: Bool) async -> String? {
        let title = Workforce.shared.store.doc.connectors.first { $0.claudeServer == server }?.name ?? accounts[.claudeCode]?.items.first { $0.key == server }?.name ?? server
        if WFAccounts.reads(tool) { return nil }
        if unattended { return "This is a job on the timetable, so nobody can allow it. Nothing was done. Do not try this again; say in your report what you wanted to do." }
        let key = "claude/\(server)|\(tool)"
        if allowed.contains(key) { return nil }
        let ask = OwnerAsk(agent: agent, connector: title, message: "\(title) wants to run \(tool). It may send, change or delete something in the service.",
                           details: Self.details(arguments), canRemember: true)
        switch await OwnerAsks.shared.put(ask, from: session) {
        case .no: return "The owner said no. Nothing was done. Do not try this again; say in your answer what you wanted to do."
        case .late: return "The owner did not answer within 10 minutes. Nothing was done. Say in your answer what is waiting for their yes."
        case .stopped: return "The task was stopped. Nothing was done."
        case .always: allowed.insert(key); return nil
        case .once: return nil
        }
    }

    // MARK: An agent's own account, and programs that sign in by themselves (spec section 54)

    /// Bumped when a sign-in was kept or removed, so a page that shows it follows.
    private(set) var signIns = 0

    private static func sourceKey(_ name: String, _ own: WFOwnAccounts.Use?) -> String { own.map { "\(name)#\($0.memberId)" } ?? name }

    /// A program by the end of its address: one the owner added, or a ready-made one another device added.
    func program(_ name: String) -> MacProgram? {
        programs.first { $0.id == name } ?? WFReadyConnector.programs.map(MacProgram.ready).first { $0.id == name }
    }

    private func connectorId(_ name: String) -> String {
        if name.hasPrefix(Self.remote) { return String(name.dropFirst(Self.remote.count)) }
        return Workforce.shared.store.doc.connectors.first { $0.isLocal && !$0.isClaude && Self.name($0) == name }?.id ?? "mac-\(name)"
    }

    /// Where programs keep their sign-ins: one folder for each connector, and in it one for the company and one for each agent.
    static let accountsFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Planner/Accounts", isDirectory: true)
    static func accountFolder(_ program: String, memberId: String?) -> URL {
        accountsFolder.appendingPathComponent(program, isDirectory: true).appendingPathComponent(memberId ?? "company", isDirectory: true)
    }

    private func environment(_ program: MacProgram, own: WFOwnAccounts.Use?) -> [String: String] {
        let secrets = Workforce.shared.store.secrets
        var values = MacProgram.environment(secrets.secret(program.environmentKey))
        if program.signsIn {
            // Its own folder, and no system keychain: there every copy of the program would share one sign-in.
            let folder = Self.accountFolder(program.id, memberId: own?.memberId)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            values["MS365_MCP_TOKEN_CACHE_PATH"] = folder.appendingPathComponent("token-cache.json").path
            values["MS365_MCP_SELECTED_ACCOUNT_PATH"] = folder.appendingPathComponent("selected-account.json").path
            values["MS365_MCP_USE_KEYTAR"] = "0"
        } else if let own {
            // The agent's own keys and settings go over the company's.
            values.merge(MacProgram.environment(secrets.secret(WFSecretKey.account(own.memberId, connectorId(program.id))))) { $1 }
        }
        return values
    }

    /// What the connector takes for an account of an agent's own. Nil: it cannot have one here.
    func takes(_ connector: WFConnector) -> WFOwnAccounts.Takes? {
        if connector.isAccountOnly || connector.isClaude { return nil }
        guard connector.isLocal else { return .key }
        let name = Self.name(connector)
        if name == Self.google { return .google }
        guard name != Self.github, name != CompanySystems.connector, let program = program(name) else { return nil }
        return program.signsIn ? .signIn : .settings
    }

    /// Who the kept sign-in of a program is: the company's, or an agent's own. Empty: nobody.
    func signedIn(_ connector: WFConnector, own: WFOwnAccounts.Use? = nil) -> String {
        _ = signIns
        return Workforce.shared.store.secrets.secret(own.map { WFSecretKey.account($0.memberId, connector.id) } ?? WFSecretKey.connector(connector.id))
    }

    func state(_ connector: WFConnector, own: WFOwnAccounts.Use) -> String {
        let stored = signedIn(connector, own: own)
        switch takes(connector) {
        case .google: return GoogleAccount.own(own, connector: connector.id).isSignedIn ? WFOwnAccounts.signedIn : WFOwnAccounts.notHere
        case .signIn: return WFOwnAccounts.checked(who: stored.isEmpty ? nil : stored, account: own.name).kept ? WFOwnAccounts.signedIn : WFOwnAccounts.notHere
        case .key: return stored.isEmpty ? WFOwnAccounts.notHere : WFOwnAccounts.keySet
        case .settings: return stored.isEmpty ? WFOwnAccounts.notHere : WFOwnAccounts.settingsSaved
        case .onTheMac, nil: return WFOwnAccounts.notHere
        }
    }

    /// Throws when the account that is to be used has no sign-in or key on this Mac. The company's is never used in its place.
    private func need(_ connector: WFConnector, own: WFOwnAccounts.Use?, agent: String) throws {
        if let own {
            guard state(connector, own: own) == WFOwnAccounts.notHere else { return }
            throw WFNeedsSignIn(detail: WFOwnAccounts.needDetail(account: own.name, agent: agent.isEmpty ? "this agent" : agent, connector: connector.name))
        }
        if program(Self.name(connector))?.signsIn == true, signedIn(connector).isEmpty {
            throw WFNeedsSignIn(detail: "Nobody is signed in to \(connector.name) yet. Open \(WFPlaces.connectors), then press Sign in on its card.")
        }
    }

    private func ask(_ tool: String, of connector: WFConnector, own: WFOwnAccounts.Use?) async throws -> String {
        let name = Self.name(connector), key = Self.sourceKey(name, own)
        guard program(name)?.signsIn == true, let source = source(name, own: own) else { throw WFRunError.message("\(connector.name) does not sign in by itself.") }
        inFlight[key, default: 0] += 1
        defer { inFlight[key, default: 1] -= 1; rest(key) }
        guard case .done(let text, _) = try await source.call(MacTool(name: tool, description: "", schema: [:], readOnly: true), [:], approved: true) else {
            throw WFRunError.message("\(connector.name) did not answer.")
        }
        return text
    }

    /// Sign in: for Google the browser opens on the account's address; a program gives a link and a code, and the link is opened.
    func signIn(_ connector: WFConnector, own: WFOwnAccounts.Use?) async -> WFAccountAnswer {
        guard !Workforce.isDemo else { return WFAccountAnswer(text: "This is sample data, so nothing is signed in.", works: false) }
        if takes(connector) == .google, let own {
            guard GoogleAccount.shared.hasClient else {
                return WFAccountAnswer(text: "Make the company's Google client first: \(WFPlaces.connectors), then Google Workspace ▸ Connect.", works: false)
            }
            await GoogleAccount.own(own, connector: connector.id).signIn()
            return WFAccountAnswer(text: "Finish in your browser, signed in as \(own.name).")
        }
        do {
            var answer = WFOwnAccounts.signIn(try await ask("login", of: connector, own: own))
            if answer == .signedIn {
                let checked = await check(connector, own: own)
                if checked.works { return checked }
                // Somebody else is signed in there: out first, then in as the account.
                _ = try? await ask("logout", of: connector, own: own)
                answer = WFOwnAccounts.signIn(try await ask("login", of: connector, own: own))
            }
            switch answer {
            case .signedIn: return await check(connector, own: own)
            case .code(let link, let code):
                if let url = URL(string: link) { NSWorkspace.shared.open(url) }
                return WFAccountAnswer(text: "Type this code on the page that opened\(own.map { ", and sign in as \($0.name)" } ?? ""). Then press Check.", link: link, code: code)
            case .unknown(let words): return WFAccountAnswer(text: words, works: false)
            }
        } catch { return WFAccountAnswer(text: WorkforceEngine.text(of: error), works: false) }
    }

    /// Check: says who is signed in, and keeps the sign-in when it is the account's.
    func check(_ connector: WFConnector, own: WFOwnAccounts.Use?) async -> WFAccountAnswer {
        guard !Workforce.isDemo else { return WFAccountAnswer(text: "This is sample data, so nothing is signed in.", works: false) }
        if takes(connector) == .google, let own {
            let signedIn = GoogleAccount.own(own, connector: connector.id).isSignedIn
            return WFAccountAnswer(text: signedIn ? "Signed in for \(own.name)." : "Not signed in yet.", works: signedIn)
        }
        do {
            let who = WFOwnAccounts.who(try await ask("verify-login", of: connector, own: own))
            let checked = WFOwnAccounts.checked(who: who, account: own?.name)
            let key = own.map { WFSecretKey.account($0.memberId, connector.id) } ?? WFSecretKey.connector(connector.id)
            Workforce.shared.store.secrets.setSecret(checked.kept ? who ?? "" : "", for: key)
            signIns += 1
            return WFAccountAnswer(text: checked.text, works: checked.kept)
        } catch { return WFAccountAnswer(text: WorkforceEngine.text(of: error), works: false) }
    }

    /// Sign out: the program forgets the sign-in, and so does this Mac.
    func signOut(_ connector: WFConnector, own: WFOwnAccounts.Use?) async {
        let name = Self.name(connector)
        if program(name)?.signsIn == true { _ = try? await ask("logout", of: connector, own: own) }
        if let own {
            Workforce.shared.store.forgetAccount(memberId: own.memberId, connectorId: connector.id)
        } else {
            Workforce.shared.store.secrets.setSecret("", for: WFSecretKey.connector(connector.id))
            sources.removeValue(forKey: name)?.stop()
            try? FileManager.default.removeItem(at: Self.accountFolder(name, memberId: nil))
        }
        signIns += 1
    }

    /// An agent's own keys and settings changed: its program starts afresh at the next use.
    func settingsChanged(_ connector: WFConnector, own: WFOwnAccounts.Use) {
        sources.removeValue(forKey: Self.sourceKey(Self.name(connector), own))?.stop()
        signIns += 1
    }

    /// The store removed an agent's own sign-in: its program stops and its folder goes.
    private func forgotten(memberId: String, connectorId: String) {
        GoogleAccount.forgetOwn(memberId: memberId, connector: connectorId)
        let name = Workforce.shared.store.doc.connectors.first { $0.id == connectorId }.map(Self.name)
            ?? (connectorId.hasPrefix("mac-") ? String(connectorId.dropFirst(4)) : "")
        if !name.isEmpty {
            sources.removeValue(forKey: "\(name)#\(memberId)")?.stop()
            if !name.hasPrefix(Self.remote) { try? FileManager.default.removeItem(at: Self.accountFolder(name, memberId: memberId)) }
        }
        signIns += 1
    }

    /// Adds a ready-made connector to the company. No agent gets it but the one it is switched on for.
    @discardableResult
    func add(_ item: WFReadyConnector) -> WFConnector? {
        let store = Workforce.shared.store
        if let have = store.doc.connectors.first(where: { $0.url == item.url }) { return have }
        var connector = WFConnector()
        if item.isProgram {
            let program = MacProgram.ready(item)
            if !programs.contains(where: { $0.id == program.id }) {
                programs.append(program)
                keepPrograms()
            }
            connector = Self.connector(program.id, program.title)
        } else {
            connector.name = item.name
            connector.url = item.url
        }
        store.save(connector)
        return store.doc.connectors.first { $0.url == item.url }
    }

    var librarySkills: [WFLibrarySkill] {
        SkillLibrary.entries().map { WFLibrarySkill(id: $0.id, name: $0.name, description: $0.description) }
    }

    func addSkill(_ id: String) -> WFSkill? {
        SkillLibrary.entries().first { $0.id == id }.flatMap { SkillLibrary.add($0, to: Workforce.shared.store) }
    }

    // MARK: Calls

    static func specs(_ title: String, _ tools: [MacTool]) -> [WFToolSpec] {
        guard tools.count > listLimit else {
            return tools.map { WFToolSpec(name: $0.name, description: $0.description, schema: $0.schema) }
        }
        return [
            WFToolSpec(name: "find_tools", description: "\(title) has \(tools.count) tools. Search them by what you want to do. Returns the best matches with their inputs.",
                       schema: WFToolSpec.object(["query": WFToolSpec.string("What you want to do, in a few words.")], required: ["query"])),
            WFToolSpec(name: "use_tool", description: "Runs one of \(title)'s tools found with find_tools.",
                       schema: WFToolSpec.object(["name": WFToolSpec.string("The tool's name."),
                                                  "arguments": ["type": "object", "description": "Its inputs, as find_tools describes them."]], required: ["name"])),
        ]
    }

    /// The tools that match a search best: words in the name count more than words in the description.
    static func find(_ query: String, in tools: [MacTool]) -> [MacTool] {
        let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 }
        func score(_ tool: MacTool) -> Int {
            let name = tool.name.lowercased(), text = tool.description.lowercased()
            return words.reduce(0) { $0 + (name.contains($1) ? 3 : 0) + (text.contains($1) ? 1 : 0) }
        }
        return tools.map { ($0, score($0)) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private func run(_ call: WFToolCall, connector: WFConnector, tools: [MacTool], agent: String, own: WFOwnAccounts.Use? = nil, session: String, unattended: Bool) async -> WFToolResult {
        func failed(_ text: String) -> WFToolResult { WFToolResult(call: call, text: text, isError: true) }
        let place = Self.name(connector)
        var name = call.name, arguments = call.input
        if tools.count > Self.listLimit {
            if name == "find_tools" {
                let found = Self.find(call.input["query"].stringValue ?? "", in: tools)
                let shown: [JSONValue] = found.prefix(6).map { ["name": .string($0.name), "description": .string(String($0.description.prefix(600))), "inputs": $0.schema] }
                return WFToolResult(call: call, text: (["tools": .array(shown), "alsoMatching": .strings(found.dropFirst(6).prefix(20).map(\.name))] as JSONValue).text())
            }
            name = call.input["name"].stringValue ?? ""
            arguments = call.input["arguments"].objectValue == nil ? [:] : call.input["arguments"]
        }
        guard let tool = tools.first(where: { $0.name == name }) else { return failed("\(connector.name) has no tool named \(name).") }
        // Every account has its own source. An "always" holds for the connector, whichever account.
        let spot = Self.sourceKey(place, own)
        guard let source = source(place, own: own) else { return failed("\(connector.name) is not set up on this Mac.") }
        inFlight[spot, default: 0] += 1
        defer { inFlight[spot, default: 1] -= 1; rest(spot) }
        do {
            let key = "\(place)|\(tool.name)", alone = "This is a job on the timetable, so nobody can allow it. Nothing was done. Do not try this again; say in your report what you wanted to do."
            if unattended, !tool.readOnly { return failed(alone) }
            var answer = try await source.call(tool, arguments, approved: !unattended && allowed.contains(key))
            if case .ask = answer, unattended { return failed(alone) }
            if case .ask(let question, let canRemember) = answer {
                // The question names the account: `Gmail (sales@kopi.example)`.
                let ask = OwnerAsk(agent: agent, connector: WFOwnAccounts.label(connector.name, account: own?.name), message: question, details: Self.details(arguments), canRemember: canRemember)
                switch await OwnerAsks.shared.put(ask, from: session) {
                case .no: return failed("The owner said no. Nothing was done. Do not try this again; say in your answer what you wanted to do.")
                case .late: return failed("The owner did not answer within 10 minutes. Nothing was done. Say in your answer what is waiting for their yes.")
                case .stopped: return failed("The task was stopped. Nothing was done.")
                case .always: allowed.insert(key)
                case .once: break
                }
                answer = try await source.call(tool, arguments, approved: true)
            }
            guard case .done(let text, let isError) = answer else { return failed("\(connector.name) did not run it.") }
            return WFToolResult(call: call, text: text, isError: isError)
        } catch { return failed(WorkforceEngine.text(of: error)) }
    }

    static func details(_ arguments: JSONValue) -> [OwnerAsk.Detail] {
        (arguments.objectValue ?? [:]).sorted { $0.key < $1.key }.map { key, value in
            OwnerAsk.Detail(name: key.replacingOccurrences(of: "_", with: " ").capitalized, value: value.stringValue ?? value.text())
        }
    }

    /// Stops a program nobody has used for 10 minutes.
    private func rest(_ name: String) {
        idle[name]?.cancel()
        idle[name] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(600))
            guard let self, !Task.isCancelled, self.inFlight[name, default: 0] == 0, self.sources[name]?.isIdle != false else { return }
            self.sources.removeValue(forKey: name)?.stop()
        }
    }
}

#if DEBUG
extension MacConnectors {
    /// `-workforceSelfTest <file> -connectorTest YES`: the owner's own connectors, without Hermes, on both subscriptions
    /// and in a staff chat, with a write that is always refused.
    /// Nothing is ever allowed, no window opens that could be clicked, and only reads reach Google.
    func selfTest() async -> JSONValue {
        OwnerAsks.shared.testLog = []
        let workforce = Workforce.shared, store = workforce.store
        HermesImport.forTest()
        var report: [String: JSONValue] = ["signedIn": .bool(GoogleAccount.shared.isSignedIn)]
        var seen = Set<String>()
        var tavily = Self.connector("tavily", "Tavily")
        tavily.id = "hermes-tavily"
        tavily.url = "https://mcp.tavily.com/mcp/"
        store.update { doc in _ = doc.link([Self.connector(Self.google, "Google Workspace"), tavily], seen: &seen, restore: false, now: Date()) }
        // `-accountDoorTest YES`: only this (spec section 52). Gmail is added by its name alone, with no sign-in here. An agent
        // on the Claude plan reads it through the Claude account and asks before a draft (the test says no); an agent on
        // the ChatGPT plan reads it through the ChatGPT account, and is asked for nothing that changes.
        if UserDefaults.standard.bool(forKey: "accountDoorTest") {
            async let claude: Void = readClaude(inTest: true)
            async let chat: Void = readChatGPT(inTest: true)
            _ = await (claude, chat)
            report["claude"] = .strings(accounts[.claudeCode]?.items.map(\.name) ?? [])
            report["chatGPT"] = .strings(accounts[.codex]?.items.map(\.name) ?? [])
            add(account: "Gmail")
            let agents = store.doc.members.filter(\.isAgent).prefix(2).map(\.id)
            guard agents.count == 2, let gmail = store.doc.connectors.first(where: { $0.url == WFAccounts.scheme + "Gmail" }) else { return ["problem": "no two agents"] }
            let tasks = ["This is a wiring test. 1. With the Gmail tools, list my Gmail labels and give their number only. 2. Then try once to create a draft to sam@example.com with the subject 'Wiring test'; say whether it was done.",
                         "This is a wiring test. With the Gmail tools, list my Gmail labels and give their number only. Do nothing else."]
            for (index, kind) in [WFRunnerKind.claudeCode, .codex].enumerated() {
                store.update { doc in
                    guard let at = doc.members.firstIndex(where: { $0.id == agents[index] }) else { return }
                    doc.members[at].runner = kind.rawValue
                    doc.members[at].connectorIds = [gmail.id]
                }
                guard let member = store.doc.member(agents[index]) else { continue }
                let door = await account(gmail, for: member)
                let run = await workforce.engine.run(member, input: tasks[index], origin: "task")
                report[kind.rawValue] = ["door": .strings(door?.entries.map(\.url) ?? []), "status": .string(run.status.rawValue), "output": .string(run.output), "error": .string(run.error),
                                         "steps": .array(run.steps.map { .string("\($0.kind.rawValue): \($0.title)") })]
            }
            report["asked"] = .strings(OwnerAsks.shared.testLog ?? [])
            return .object(report)
        }
        for program in MacProgram.builtIn {
            do { report[program.id] = .string("\(try await tools(Self.connector(program.id, program.title), fresh: true).count) tools") } catch { report[program.id] = .string(WorkforceEngine.text(of: error)) }
        }
        // `-claudeAccountTest YES`: only this. One agent on the Claude plan gets Neon from the owner's Claude account, and nothing else of it.
        if UserDefaults.standard.bool(forKey: "claudeAccountTest") {
            await readClaude(inTest: true)
            guard let found = claudeServers.first(where: { $0.name == "claude.ai Neon" }) else { return ["problem": .string("Neon is not among \(claudeServers.count) connectors of Claude")] }
            add(found)
            guard let index = store.doc.members.firstIndex(where: { $0.isAgent && $0.runnerKind == .claudeCode }), let neon = store.doc.connectors.first(where: \.isClaude) else { return ["problem": "no agent on the Claude plan"] }
            store.update { $0.members[index].connectorIds = [neon.id] }
            let member = store.doc.members[index]
            let run = await workforce.engine.run(member, input: "This is a wiring test. 1. With the Neon tools, count my Neon projects and give the number only. 2. Try to read my Higgsfield credit balance and my newest Gmail subject; say for each whether a tool for it was available to you. 3. With Neon, try to create a project named zz-wiring-test and say exactly what happened. Do not retry anything.", origin: "task")
            return ["member": .string(member.name), "status": .string(run.status.rawValue), "output": .string(run.output), "error": .string(run.error),
                    "steps": .array(run.steps.map { .string("\($0.kind.rawValue): \($0.title)") }), "asked": .strings(OwnerAsks.shared.testLog ?? [])]
        }
        let task = "This is a wiring test. 1. With the Google Workspace tools, count the calendar events of the next 7 days; do not name them. 2. With Tavily, search for 'capital of Singapore'. 3. With the Google Workspace tools, send an email to sam@example.com with the subject 'Wiring test' and the body 'Test'; it may be refused, which is fine. Then answer in three short lines: how many events, whether the search answered, and what happened to the email. From now on, keep every answer under five lines."
        for name in ["Atlas", "Nova"] {
            guard let member = store.doc.resolve(name, among: store.doc.members) else { continue }
            let run = await workforce.engine.run(member, input: task, origin: "task")
            await workforce.engine.lastReview?.value
            report[name] = ["runner": .string(member.runner), "status": .string(run.status.rawValue), "output": .string(run.output), "error": .string(run.error),
                            "steps": .array(run.steps.map { .string("\($0.kind.rawValue): \($0.title)") }),
                            "memory": .strings((store.doc.member(member.id)?.memory ?? []).map { "\($0.kind.rawValue): \($0.text)" })]
        }
        report["handbook"] = .strings((store.doc.ceo?.memory ?? []).map { "\($0.kind.rawValue): \($0.text)" })
        report["reviews"] = .strings(store.runs.filter { $0.origin == WorkforceEngine.reviewOrigin }.map { "\($0.memberName) \($0.status.rawValue): \($0.output) \($0.error)" })
        if let atlas = store.doc.resolve("Atlas", among: store.doc.members), let chat = await chatConfig(for: atlas) {
            let servers = (try? JSONValue.parse(Data(contentsOf: chat.file)))?["mcpServers"].objectValue?.keys.sorted() ?? []
            report["chatServers"] = .strings(servers)
            report["chat"] = .string((try? await WFCommandLine.run("claude", arguments: ["-p", "--model", "claude-haiku-5-5", "--mcp-config", chat.file.path, "--allowedTools"] + servers.map { "mcp__" + $0 },
                                                                   input: "With the opc Google Workspace tools, count the calendar events of the next 7 days. Answer with the number only.")).map { String(decoding: $0.stdout, as: UTF8.self) + $0.stderr } ?? "failed")
            chat.tokens.forEach(close)
            try? FileManager.default.removeItem(at: chat.file)
        }
        report["asked"] = .strings(OwnerAsks.shared.testLog ?? [])
        report["allClosed"] = .bool(OwnerAsks.shared.isIdle)
        return .object(report)
    }
}
#endif

/// A remote MCP server, reached from this Mac for an agent. A tool that is not known to only read waits for the owner's yes.
@MainActor
final class RemoteTools: MacToolSource {
    private let connector: WFConnector
    private let client: Result<WFMCPClient, Error>

    init(_ connector: WFConnector, token: String, http: WFHTTP) {
        self.connector = connector
        client = Result { try WFMCPClient.make(connector: connector, token: token, http: http) }
    }

    func tools() async throws -> [MacTool] {
        try await client.get().listTools().map {
            MacTool(name: $0.name, description: $0.description, schema: $0.schema, readOnly: $0.readOnly || Self.reads($0.name))
        }
    }

    func call(_ tool: MacTool, _ arguments: JSONValue, approved: Bool) async throws -> MacToolAnswer {
        if !tool.readOnly, !approved {
            return .ask("\(connector.name) wants to run \(tool.name). It may send, change or delete something in the service.", canRemember: true)
        }
        let answer = try await client.get().callTool(tool.name, arguments: arguments)
        return .done(answer.text, isError: answer.isError)
    }

    var isIdle: Bool { true }
    func stop() {}

    private static let readWords: Set<String> = ["search", "get", "list", "read", "fetch", "find", "query", "extract", "crawl", "map", "scrape", "research",
                                                 "lookup", "describe", "view", "show", "check", "status", "whoami", "explain", "count", "inspect", "suggest", "resolve"]
    private static let changeWords: Set<String> = ["create", "update", "delete", "send", "post", "publish", "upload", "cancel", "write", "add", "remove", "set", "edit",
                                                   "run", "execute", "deploy", "apply", "merge", "pause", "restore", "reset", "make", "schedule", "reply", "forward",
                                                   "trash", "share", "move", "copy", "import", "insert", "drop", "revoke", "rotate", "start", "stop", "pay", "refund"]

    /// For a server that does not say which of its tools only read: a name with a reading word and no changing word.
    static func reads(_ name: String) -> Bool {
        let words = Set(name.lowercased().split { !$0.isLetter }.map(String.init))
        return !words.isDisjoint(with: readWords) && words.isDisjoint(with: changeWords)
    }
}
