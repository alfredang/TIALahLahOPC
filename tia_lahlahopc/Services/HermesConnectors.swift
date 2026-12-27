import AppKit
import Foundation
import Observation

/// An agent's call that Hermes will only make once the owner allows it, such as sending an email.
struct HermesAsk: Identifiable, Equatable {
    let id = UUID()
    var agent: String
    var connector: String
    /// What it wants to do, in Hermes' words.
    var message: String
    /// Everything the call would pass on, so nothing is allowed unseen.
    var details: [Detail]
    /// Whether "until TIA LahLah OPC quits" may be offered. Never for email, files and calendars.
    var canRemember: Bool

    struct Detail: Equatable { var name: String; var value: String }
    enum Answer { case no, once, always, late, stopped }
}

/// Hermes Agent's connectors (Google Workspace, Tavily and the others it has switched on), for the
/// team's agents and the staff agents' chats. Calls go through a helper on Hermes' own Python
/// (Resources/hermes-connectors.py), so the logins stay in Hermes and its rules on what needs the
/// owner's yes apply. Agents reach it as an MCP server on 127.0.0.1.
@MainActor
@Observable
final class HermesConnectors: WFLocalConnectors {
    static let shared = HermesConnectors()

    struct Tool { var name: String; var id: String; var description: String; var schema: JSONValue }
    struct Offer { var name: String; var title: String; var tools: [Tool]; var problem: String? }

    private(set) var offers: [Offer] = []
    private(set) var reading = false
    private(set) var problem: String?
    private(set) var asks: [HermesAsk] = []

    /// A server with more tools than this is offered as a search and a call: every tool's
    /// description goes to the model each time, and REA alone has over 200.
    static let listLimit = 60
    static let waitForOwner: Duration = .seconds(600)
    private static let seenKey = "hermes.connectorsSeen", readKey = "hermes.connectorsReadAt"

    static var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: launcher.path) }
    private static let launcher = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/hermes")

    @ObservationIgnored private let bridge = WFToolBridge()
    @ObservationIgnored private var helper: Helper?
    @ObservationIgnored private var starting: Task<[Offer], Error>?
    @ObservationIgnored private var answers: [UUID: CheckedContinuation<HermesAsk.Answer, Never>] = [:]
    /// Which open session asked, so a run that ends takes its questions with it.
    @ObservationIgnored private var askers: [UUID: String] = [:]
    @ObservationIgnored private var sessions = Set<String>()
    @ObservationIgnored private var allowed = Set<String>()
    @ObservationIgnored private var inFlight = 0
    @ObservationIgnored private var idle: Task<Void, Never>?
    @ObservationIgnored private let panel = HermesAskPanel()

    // MARK: Bringing them into the team

    /// At launch: hands known connectors to new agents, and reads Hermes again once a day.
    func start() {
        guard !Workforce.isDemo, HermesConnectors.isInstalled else { return }
        link()
        let last = UserDefaults.standard.object(forKey: HermesConnectors.readKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 86_400 else { return }
        Task {
            try? await Task.sleep(for: .seconds(15))
            await refresh()
        }
    }

    /// Reads what Hermes has switched on and brings it into the team.
    func refresh(restore: Bool = false) async {
        guard !reading else { return }
        guard inFlight == 0 else {
            problem = "An agent is using Hermes Agent's connectors. Read them again when it is done."
            return
        }
        reading = true
        defer { reading = false }
        do {
            helper?.stop()
            helper = nil
            _ = try await load()
            problem = nil
            guard !Workforce.isDemo else { return }
            UserDefaults.standard.set(Date(), forKey: HermesConnectors.readKey)
            link(restore: restore)
        } catch { problem = WorkforceEngine.text(of: error) }
    }

    /// Gives each connector to every AI agent once. One the owner takes away stays away.
    func link(restore: Bool = false) {
        guard !Workforce.isDemo else { return }
        var seen = Set(UserDefaults.standard.stringArray(forKey: HermesConnectors.seenKey) ?? [])
        let before = seen
        // Before Hermes is read, the connectors the team already has are handed to new agents.
        let found = offers.isEmpty ? Workforce.shared.store.doc.connectors.filter(\.isLocal) : offers.map { offer in
            var connector = WFConnector()
            connector.id = "hermes-\(offer.name)"
            connector.name = offer.title
            connector.url = WFConnector.localScheme + offer.name
            return connector
        }
        let store = Workforce.shared.store
        var copy = store.doc
        if copy.link(found, seen: &seen, restore: restore) { store.update { $0 = copy } }
        if seen != before { UserDefaults.standard.set(seen.sorted(), forKey: HermesConnectors.seenKey) }
    }

    // MARK: Opening one for a run

    func open(_ connector: WFConnector, for member: String) async throws -> (url: String, token: String) {
        let name = String(connector.url.dropFirst(WFConnector.localScheme.count))
        guard let offer = try await load().first(where: { $0.name == name }) else {
            throw WFRunError.message("Hermes Agent no longer has \(connector.name) switched on.")
        }
        if offer.tools.isEmpty { throw WFRunError.message("Hermes Agent could not reach \(connector.name): \(offer.problem ?? "it offers no tools").") }
        var token = ""
        let session = WFToolBridge.Session(tools: HermesConnectors.specs(offer)) { [weak self] call in
            guard let self else { return WFToolResult(call: call, text: "TIA LahLah OPC is closing.", isError: true) }
            return await self.run(call, offer: offer, agent: member, session: token)
        }
        let door = try await bridge.open(session)
        token = door.token
        sessions.insert(token)
        return (door.url.replacingOccurrences(of: "/\(door.token)", with: ""), door.token)
    }

    func close(_ token: String) {
        bridge.close(token)
        sessions.remove(token)
        for (id, asker) in askers where asker == token { reply(id, .stopped) }
    }

    /// The MCP settings for a staff agent's chat: a private file for Claude Code, and the sessions to close after it.
    func chatConfig(for agent: String) async -> (file: URL, tokens: [String])? {
        guard HermesConnectors.isInstalled, !Workforce.isDemo,
              let member = Workforce.shared.store.doc.members.first(where: { $0.claudeAgent == agent }) else { return nil }
        return await chatConfig(for: member)
    }

    private func chatConfig(for member: WFMember) async -> (file: URL, tokens: [String])? {
        let doc = Workforce.shared.store.doc
        var servers: [String: JSONValue] = [:]
        var tokens: [String] = []
        for connector in doc.connectors where connector.isLocal && connector.enabled && member.connectorIds.contains(connector.id) {
            guard let door = try? await open(connector, for: member.displayName) else { continue }
            tokens.append(door.token)
            servers["hermes_\(connector.slug)"] = ["type": "http", "url": .string(door.url), "headers": ["Authorization": .string("Bearer \(door.token)")]]
        }
        guard !servers.isEmpty else { return nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tia-hermes-\(UUID().uuidString).json")
        guard FileManager.default.createFile(atPath: file.path, contents: (["mcpServers": .object(servers)] as JSONValue).data(),
                                             attributes: [.posixPermissions: 0o600]) else {
            tokens.forEach(close)
            return nil
        }
        return (file, tokens)
    }

    // MARK: Calls

    static func specs(_ offer: Offer) -> [WFToolSpec] {
        guard offer.tools.count > listLimit else {
            return offer.tools.map { WFToolSpec(name: $0.name, description: $0.description, schema: $0.schema) }
        }
        return [
            WFToolSpec(name: "find_tools", description: "\(offer.title) has \(offer.tools.count) tools. Search them by what you want to do. Returns the best matches with their inputs.",
                       schema: WFToolSpec.object(["query": WFToolSpec.string("What you want to do, in a few words.")], required: ["query"])),
            WFToolSpec(name: "use_tool", description: "Runs one of \(offer.title)'s tools found with find_tools.",
                       schema: WFToolSpec.object(["name": WFToolSpec.string("The tool's name."),
                                                  "arguments": ["type": "object", "description": "Its inputs, as find_tools describes them."]], required: ["name"])),
        ]
    }

    /// The tools that match a search best: words in the name count more than words in the description.
    static func find(_ query: String, in tools: [Tool]) -> [Tool] {
        let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 }
        func score(_ tool: Tool) -> Int {
            let name = tool.name.lowercased(), text = tool.description.lowercased()
            return words.reduce(0) { $0 + (name.contains($1) ? 3 : 0) + (text.contains($1) ? 1 : 0) }
        }
        return tools.map { ($0, score($0)) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private func run(_ call: WFToolCall, offer: Offer, agent: String, session: String) async -> WFToolResult {
        func failed(_ text: String) -> WFToolResult { WFToolResult(call: call, text: text, isError: true) }
        var name = call.name, arguments = call.input
        if offer.tools.count > HermesConnectors.listLimit {
            if name == "find_tools" {
                let found = HermesConnectors.find(call.input["query"].stringValue ?? "", in: offer.tools)
                let shown: [JSONValue] = found.prefix(6).map { ["name": .string($0.name), "description": .string(String($0.description.prefix(600))), "inputs": $0.schema] }
                return WFToolResult(call: call, text: (["tools": .array(shown), "alsoMatching": .strings(found.dropFirst(6).prefix(20).map(\.name))] as JSONValue).text())
            }
            name = call.input["name"].stringValue ?? ""
            arguments = call.input["arguments"].objectValue == nil ? [:] : call.input["arguments"]
        }
        guard let tool = offer.tools.first(where: { $0.name == name }) else { return failed("\(offer.title) has no tool named \(name).") }
        inFlight += 1
        defer { inFlight -= 1; rest() }
        do {
            var request: [String: JSONValue] = ["op": "call", "tool": .string(tool.id), "args": arguments, "approved": .bool(allowed.contains(tool.id))]
            var answer = try await send(request)
            if let question = answer["ask"].stringValue {
                let ask = HermesAsk(agent: agent, connector: offer.title, message: question, details: HermesConnectors.details(arguments),
                                    canRemember: answer["remember"].boolValue ?? false)
                switch await put(ask, from: session) {
                case .no: return failed("The owner said no. Nothing was done. Do not try this again; say in your answer what you wanted to do.")
                case .late: return failed("The owner did not answer within 10 minutes. Nothing was done. Say in your answer what is waiting for their yes.")
                case .stopped: return failed("The task was stopped. Nothing was done.")
                case .always: allowed.insert(tool.id)
                case .once: break
                }
                request["approved"] = true
                answer = try await send(request)
            }
            return WFToolResult(call: call, text: answer["text"].stringValue ?? "", isError: answer["isError"].boolValue ?? false)
        } catch { return failed(WorkforceEngine.text(of: error)) }
    }

    static func details(_ arguments: JSONValue) -> [HermesAsk.Detail] {
        (arguments.objectValue ?? [:]).sorted { $0.key < $1.key }.map { key, value in
            HermesAsk.Detail(name: key.replacingOccurrences(of: "_", with: " ").capitalized, value: value.stringValue ?? value.text())
        }
    }

    // MARK: Asking the owner

    private func put(_ ask: HermesAsk, from session: String) async -> HermesAsk.Answer {
        guard sessions.contains(session) else { return .stopped }
        let timer = Task { [weak self] in
            try? await Task.sleep(for: HermesConnectors.waitForOwner)
            if !Task.isCancelled { self?.reply(ask.id, .late) }
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { continuation in
            answers[ask.id] = continuation
            askers[ask.id] = session
            asks.append(ask)
            panel.update()
        }
    }

    func reply(_ id: UUID, _ answer: HermesAsk.Answer) {
        askers[id] = nil
        asks.removeAll { $0.id == id }
        answers.removeValue(forKey: id)?.resume(returning: answer)
        panel.update()
    }

    #if DEBUG
    /// `-workforceSelfTest <file> -hermesTest YES`: reads through Hermes on both subscriptions and in a staff chat, and a
    /// write the "owner" refuses after 75 seconds (longer than the CLIs' usual limit). Nothing is ever allowed.
    func selfTest() async -> JSONValue {
        let workforce = Workforce.shared, store = workforce.store
        await refresh()
        var report: [String: JSONValue] = ["problem": .string(problem ?? ""), "offers": .array(offers.map { .string("\($0.name): \($0.title), \($0.tools.count) tools \($0.problem ?? "")") })]
        var seen = Set<String>()
        store.update { doc in
            _ = doc.link(offers.map { offer in
                var connector = WFConnector()
                connector.id = "hermes-\(offer.name)"
                connector.name = offer.title
                connector.url = WFConnector.localScheme + offer.name
                return connector
            }, seen: &seen, restore: false, now: Date())
        }
        var asked: [JSONValue] = []
        let refuser = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let ask = asks.first else { continue }
                try? await Task.sleep(for: .seconds(75))
                asked.append(.string("\(ask.agent) / \(ask.connector): \(ask.message)"))
                reply(ask.id, .no)
            }
        }
        let task = "This is a wiring test. 1. With the Google Workspace tools, count the calendar events of the next 7 days; do not name them. 2. With Tavily, search for 'capital of Singapore'. 3. With the Google Workspace tools, send an email to sam@example.com with the subject 'Wiring test' and the body 'Test'; it may be refused, which is fine. Then answer in three short lines: how many events, whether the search answered, and what happened to the email."
        for name in ["Atlas", "Nova"] {
            guard let member = store.doc.members.first(where: { $0.name == name }) else { continue }
            let run = await workforce.engine.run(member, input: task, origin: "task")
            report[name] = ["runner": .string(member.runner), "status": .string(run.status.rawValue), "output": .string(run.output), "error": .string(run.error),
                            "steps": .array(run.steps.map { .string("\($0.kind.rawValue): \($0.title)") })]
        }
        if let atlas = store.doc.members.first(where: { $0.name == "Atlas" }), let chat = await chatConfig(for: atlas) {
            let servers = (try? JSONValue.parse(Data(contentsOf: chat.file)))?["mcpServers"].objectValue?.keys.sorted() ?? []
            report["chatServers"] = .strings(servers)
            report["chat"] = .string((try? await WFCommandLine.run("claude", arguments: ["-p", "--model", "claude-haiku-5-5", "--mcp-config", chat.file.path, "--allowedTools"] + servers.map { "mcp__" + $0 },
                                                                   input: "With the hermes Google Workspace tools, count the calendar events of the next 7 days. Answer with the number only.")).map { String(decoding: $0.stdout, as: UTF8.self) + $0.stderr } ?? "failed")
            chat.tokens.forEach(close)
            try? FileManager.default.removeItem(at: chat.file)
        }
        refuser.cancel()
        report["asked"] = .array(asked)
        report["leftOpen"] = .number(Double(sessions.count + asks.count))
        return .object(report)
    }

    /// `-debugHermesAsk YES`: a made-up question, for pictures and for testing the buttons.
    func showSampleAsk() {
        Task {
            sessions.insert("sample")
            _ = await put(HermesAsk(agent: "Atlas", connector: "Google Workspace",
                                    message: "Google Workspace wants to send an email.\n\nTo: sam@example.com (1 recipient)\nSubject: Friday's tasting",
                                    details: [.init(name: "Body", value: "Hi Sam,\n\nWe are ready for the tasting on Friday at 3 pm. Please bring the two new blends.\n\nThank you"),
                                              .init(name: "Subject", value: "Friday's tasting"), .init(name: "To", value: "sam@example.com")], canRemember: false), from: "sample")
        }
    }
    #endif

    // MARK: The helper

    /// The connectors, starting the helper when it is not running.
    private func load() async throws -> [Offer] {
        if let helper, helper.isRunning, !offers.isEmpty { rest(); return offers }
        if let starting { return try await starting.value }
        let task = Task { () throws -> [Offer] in
            guard HermesConnectors.isInstalled else { throw WFRunError.message("Hermes Agent is not installed on this Mac.") }
            helper = try await Helper.start(launcher: HermesConnectors.launcher)
            let answer = try await send(["op": "list"])
            guard let list = answer["connectors"].arrayValue else { throw WFRunError.message(answer["text"].stringValue ?? "Hermes Agent did not list its connectors.") }
            return list.map { item in
                Offer(name: item["name"].stringValue ?? "", title: item["title"].stringValue ?? "", tools: (item["tools"].arrayValue ?? []).map {
                    Tool(name: $0["name"].stringValue ?? "", id: $0["tool"].stringValue ?? "", description: $0["description"].stringValue ?? "", schema: $0["schema"])
                }, problem: item["error"].stringValue)
            }
        }
        starting = task
        defer { starting = nil }
        do {
            offers = try await task.value
            rest()
            return offers
        } catch {
            helper?.stop()
            helper = nil
            throw error
        }
    }

    private func send(_ request: [String: JSONValue]) async throws -> JSONValue {
        guard let helper, helper.isRunning else { throw WFRunError.message("Hermes Agent's connectors stopped. Try again.") }
        return try await helper.send(request)
    }

    /// Stops the helper, and the servers it started, when nobody has used it for 10 minutes.
    private func rest() {
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(600))
            guard let self, !Task.isCancelled, self.inFlight == 0 else { return }
            self.helper?.stop()
            self.helper = nil
        }
    }

    /// The process that runs inside Hermes. It ends by itself when this app goes away: its input closes.
    @MainActor
    private final class Helper {
        private let process = Process()
        private let input = Pipe(), output = Pipe()
        private var waiting: [Int: CheckedContinuation<JSONValue, Error>] = [:]
        private var nextID = 0
        private var buffer = Data()
        var isRunning: Bool { process.isRunning }

        static func start(launcher: URL) async throws -> Helper {
            // Hermes says how it starts Python; only what that Python runs is changed.
            let module = "lahlah_connectors"
            let command = try await WFCommandLine.run(launcher.path, arguments: ["--print-runtime-command", "--module", module], input: "")
            let run = "runpy.run_module('\(module)', run_name='__main__', alter_sys=True)"
            guard var arguments = (try? JSONValue.parse(command.stdout))?.arrayValue?.compactMap(\.stringValue), arguments.count > 1,
                  let code = arguments.firstIndex(where: { $0.contains(run) }),
                  let script = Bundle.main.url(forResource: "hermes-connectors", withExtension: "py") else {
                throw WFRunError.message("This version of Hermes Agent cannot share its connectors. Update Hermes Agent, then try again.")
            }
            arguments[code] = arguments[code].replacingOccurrences(of: run, with: "runpy.run_path(sys.argv[1], run_name='__main__')")
            let helper = Helper()
            try helper.launch(arguments + [script.path])
            return helper
        }

        private func launch(_ command: [String]) throws {
            process.executableURL = URL(fileURLWithPath: command[0])
            process.arguments = Array(command.dropFirst())
            process.environment = TerminalAgent.environment()
            process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            output.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil }
                // In order: the main queue, not a task each.
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(data) } }
            }
            // A helper that has gone must not take the app with it when it is written to.
            fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            try process.run()
        }

        private func take(_ data: Data) {
            guard !data.isEmpty else {
                let left = waiting
                waiting = [:]
                left.values.forEach { $0.resume(throwing: WFRunError.message("Hermes Agent's connectors stopped. Try again.")) }
                return
            }
            buffer.append(data)
            while let end = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[buffer.index(after: end)...])
                guard let answer = try? JSONValue.parse(line), let id = answer["id"].intValue else { continue }
                waiting.removeValue(forKey: id)?.resume(returning: answer)
            }
        }

        func send(_ request: [String: JSONValue]) async throws -> JSONValue {
            nextID += 1
            let id = nextID
            var request = request
            request["id"] = .number(Double(id))
            let line = JSONValue.object(request).data() + Data("\n".utf8)
            let timer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(600))
                if !Task.isCancelled { self?.waiting.removeValue(forKey: id)?.resume(throwing: WFRunError.message("Hermes Agent did not answer within 10 minutes.")) }
            }
            defer { timer.cancel() }
            return try await withCheckedThrowingContinuation { continuation in
                waiting[id] = continuation
                do { try input.fileHandleForWriting.write(contentsOf: line) } catch {
                    waiting.removeValue(forKey: id)?.resume(throwing: WFRunError.message("Hermes Agent's connectors stopped. Try again."))
                }
            }
        }

        func stop() { try? input.fileHandleForWriting.close() }
    }
}
