import AppKit
import Foundation
import Network
import Observation
import SwiftUI

// The Mac's own parts of the Workforce: agents that run on the Claude Code CLI, the local bridge
// that gives them this app's team tools, incoming webhooks, and import of Claude Code agents.

struct WFLocalRequest {
    var method: String
    var path: String
    var headers: [String: String]
    var body: Data
}

struct WFLocalResponse {
    var status = 200
    var body = Data()
    var contentType = "application/json"
    var headers: [String: String] = [:]

    static func json(_ value: JSONValue, status: Int = 200) -> WFLocalResponse { WFLocalResponse(status: status, body: value.data()) }
    static let notFound = WFLocalResponse(status: 404, body: Data(), contentType: "text/plain")
}

/// A small HTTP server that listens on this Mac only (127.0.0.1). Other machines cannot reach it.
final class WFLoopbackServer: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "lahlah.workforce.loopback")
    private let handler: @MainActor (WFLocalRequest) async -> WFLocalResponse
    private(set) var port: UInt16 = 0

    init(handler: @escaping @MainActor (WFLocalRequest) async -> WFLocalResponse) { self.handler = handler }

    /// Starts listening. Port 0 picks a free one. Returns the port in use.
    func start(port wanted: UInt16) async throws -> UInt16 {
        stop()
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: wanted) ?? .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        return try await withCheckedThrowingContinuation { continuation in
            var answered = false
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    guard !answered else { return }
                    answered = true
                    let port = listener.port?.rawValue ?? wanted
                    self?.port = port
                    continuation.resume(returning: port)
                case .failed(let error):
                    guard !answered else { return }
                    answered = true
                    continuation.resume(throwing: WFRunError.message("Could not listen on port \(wanted): \(error.localizedDescription)"))
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        port = 0
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, buffer: Data())
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, finished, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if buffer.count > 4 << 20 {
                self.send(WFLocalResponse(status: 413, body: Data(), contentType: "text/plain"), on: connection)
                return
            }
            if let request = WFLoopbackServer.parse(buffer) {
                Task { @MainActor in
                    let response = await self.handler(request)
                    self.send(response, on: connection)
                }
            } else if finished || error != nil {
                connection.cancel()
            } else {
                self.read(connection, buffer: buffer)
            }
        }
    }

    /// A whole request, once its headers and the body its Content-Length promises have arrived.
    static func parse(_ data: Data) -> WFLocalRequest? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[data.startIndex..<split.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ")
        guard start.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = data[split.upperBound...]
        guard body.count >= length else { return nil }
        return WFLocalRequest(method: String(start[0]).uppercased(), path: String(start[1]), headers: headers, body: Data(body.prefix(length)))
    }

    private func send(_ response: WFLocalResponse, on connection: NWConnection) {
        let reasons = [200: "OK", 202: "Accepted", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found", 405: "Method Not Allowed", 413: "Payload Too Large"]
        var head = "HTTP/1.1 \(response.status) \(reasons[response.status] ?? "OK")\r\n"
        head += "Content-Type: \(response.contentType)\r\nContent-Length: \(response.body.count)\r\nConnection: close\r\n"
        for (name, value) in response.headers { head += "\(name): \(value)\r\n" }
        head += "\r\n"
        connection.send(content: Data(head.utf8) + response.body, completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// Serves this app's team tools (hand-offs, the board, the planner) to a Claude Code or Codex run as an
/// MCP server on 127.0.0.1. Each run gets its own random token, in the address or as a bearer token.
@MainActor
final class WFToolBridge {
    struct Session {
        var tools: [WFToolSpec]
        var call: @MainActor (WFToolCall) async -> WFToolResult
    }

    private var sessions: [String: Session] = [:]
    private var server: Task<WFLoopbackServer, Error>?

    /// The one server of this bridge. Runs that begin at the same moment wait for the same start: with
    /// a server each, the last one replaced the others, and their runs waited for an answer in vain.
    private func running() async throws -> WFLoopbackServer {
        let start = server ?? Task {
            let server = WFLoopbackServer { [weak self] request in await self?.answer(request) ?? .notFound }
            _ = try await server.start(port: 0)
            return server
        }
        server = start
        do { return try await start.value } catch {
            if server == start { server = nil }
            throw error
        }
    }

    func open(_ session: Session) async throws -> (url: String, token: String) {
        let port = try await running().port
        let token = UUID().uuidString.lowercased() + UUID().uuidString.lowercased().prefix(8)
        // The calls arrive over HTTP, so the chat this run was started from has to be carried along.
        // So does a job's access: a team member the job hands work to works in the same folder, under the same rules.
        let chat = AgentChannels.chat, access = MacJobs.access, call = session.call
        var session = session
        session.call = { request in await AgentChannels.$chat.withValue(chat) { await MacJobs.$access.withValue(access) { await call(request) } } }
        sessions[token] = session
        return ("http://127.0.0.1:\(port)/mcp/\(token)", token)
    }

    func close(_ token: String) { sessions[token] = nil }

    func answer(_ request: WFLocalRequest) async -> WFLocalResponse {
        let bearer = request.headers["authorization"].flatMap { $0.lowercased().hasPrefix("bearer ") ? String($0.dropFirst(7)) : nil }
        guard let token = request.path == "/mcp" ? bearer : request.path.hasPrefix("/mcp/") ? String(request.path.dropFirst(5)) : nil,
              let session = sessions[token] else { return .notFound }
        guard request.method == "POST" else {
            // No server-to-client stream is offered; an MCP client treats 405 as "none".
            return WFLocalResponse(status: request.method == "DELETE" ? 200 : 405, body: Data(), contentType: "text/plain")
        }
        guard let message = try? JSONValue.parse(request.body), let method = message["method"].stringValue else {
            return WFLocalResponse(status: 400, body: Data(), contentType: "text/plain")
        }
        let id = message["id"]
        if id.isNull { return WFLocalResponse(status: 202, body: Data(), contentType: "text/plain") }
        func result(_ value: JSONValue) -> WFLocalResponse { .json(["jsonrpc": "2.0", "id": id, "result": value]) }
        switch method {
        case "initialize":
            return result(["protocolVersion": .string(message["params"]["protocolVersion"].stringValue ?? "2025-06-18"),
                           "capabilities": ["tools": [:]],
                           "serverInfo": ["name": "lahlah-opc-team", "version": .string(WFMCPClient.bundleVersion)]])
        case "ping":
            return result([:])
        case "tools/list":
            return result(["tools": .array(session.tools.map { ["name": .string($0.name), "description": .string($0.description), "inputSchema": $0.schema] })])
        case "tools/call":
            let params = message["params"]
            let call = WFToolCall(id: UUID().uuidString, name: params["name"].stringValue ?? "",
                                  input: params["arguments"].objectValue == nil ? [:] : params["arguments"])
            let answer = await session.call(call)
            var content: [JSONValue] = [["type": "text", "text": .string(answer.text)]]
            if let picture = answer.picture { content.append(["type": "image", "data": .string(picture.data), "mimeType": .string(picture.mime)]) }
            return result(["content": .array(content), "isError": .bool(answer.isError)])
        default:
            return .json(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found"]])
        }
    }
}

/// Runs an agent on the Claude Code CLI installed on this Mac, with the owner's Claude plan.
/// No API key is involved. The agent gets the team tools through `WFToolBridge`.
@MainActor
final class WFClaudeCodeRunner: WFExternalRunner {
    private let bridge = WFToolBridge()
    private let store: WorkforceStore

    init(store: WorkforceStore) { self.store = store }

    func canRun(_ member: WFMember) -> Bool { true }

    /// The command line for one run. The task itself goes in on standard input.
    static func arguments(system: String, model: String, configPath: String, servers: [String], fullAccess: Bool, allow: [String] = [],
                          account: [String] = [], others: [String] = []) -> [String] {
        var arguments = ["-p", "--verbose", "--output-format", "stream-json", "--no-session-persistence",
                         "--append-system-prompt", system, "--mcp-config", configPath]
        if fullAccess {
            arguments += ["--permission-mode", "bypassPermissions"]
        } else {
            // Read-only: it may read files and use the team tools and its connectors, nothing else.
            // A job on the timetable can add rules of its own, such as one folder it may write in.
            let allowed = ["Read", "Glob", "Grep"] + servers.map { "mcp__\($0)" } + allow
            var tools = ["Read", "Glob", "Grep"]
            for name in allow.map({ String($0.prefix { $0 != "(" }) }) {
                for tool in name == "Edit" ? ["Edit", "Write"] : [name] where !tools.contains(tool) { tools.append(tool) }
            }
            arguments += ["--permission-mode", "default"]
            // With a connector of the owner's Claude account, Claude Code brings its own connectors along. The ones this
            // agent was not given are left out, and every call to the others is put to `approve` first.
            if account.isEmpty { arguments += ["--strict-mcp-config"] } else { tools.append("ToolSearch") }
            arguments += ["--tools", tools.joined(separator: ","), "--allowedTools"] + allowed + (account.isEmpty ? [] : ["ToolSearch"])
            if !account.isEmpty {
                arguments += ["--permission-prompt-tool", "mcp__team__\(Self.approve.name)"]
                if !others.isEmpty { arguments += ["--disallowedTools"] + others.map { "mcp__\($0)" } }
            }
        }
        if model.hasPrefix("claude-") { arguments += ["--model", model] }
        return arguments
    }

    /// A scan for the Company Ontology (spec section 74): Claude Code gets none of its own tools, no connector of its own
    /// and no settings of the owner's. It has the tools the app offers on the team server, which the app checks one by one.
    static func heldArguments(system: String, model: String, configPath: String) -> [String] {
        ["-p", "--verbose", "--output-format", "stream-json", "--no-session-persistence", "--append-system-prompt", system, "--mcp-config", configPath,
         "--permission-mode", "default", "--strict-mcp-config", "--tools", "", "--allowedTools", "mcp__team"] + (model.hasPrefix("claude-") ? ["--model", model] : [])
    }

    var holdsToTools: Bool { true }

    /// Claude Code asks this before a tool it was not told it may use. Only the app answers it.
    static let approve = WFToolSpec(name: "approve", description: "Used by the app itself to check a tool call. Never call it.",
                                    schema: WFToolSpec.object(["tool_name": WFToolSpec.string("The tool."), "input": ["type": "object"]], required: ["tool_name"]))

    /// The answer Claude Code expects from its permission tool.
    static func verdict(_ refusal: String?, input: JSONValue) -> String {
        (refusal.map { ["behavior": "deny", "message": .string($0)] } ?? ["behavior": "allow", "updatedInput": input.objectValue == nil ? [:] : input] as JSONValue).text()
    }

    func run(member: WFMember, system: String, input: String, tools: [WFToolSpec],
             connectors: [(connector: WFConnector, token: String)],
             callTool: @escaping @MainActor (WFToolCall) async -> WFToolResult,
             onStep: @escaping @MainActor (_ title: String, _ detail: String) -> Void) async throws -> String {
        // Connectors of the owner's Claude account are Claude Code's own: it gets their names, not an address.
        let mine = connectors.filter { $0.connector.url.hasPrefix(MacConnectors.claudeDoor) }
            .map { WFAccounts.Item(name: $0.connector.name, key: String($0.connector.url.dropFirst(MacConnectors.claudeDoor.count))) }
        let account = mine.map(\.key)
        let connectors = connectors.filter { !$0.connector.url.hasPrefix(MacConnectors.claudeDoor) && !$0.connector.url.hasPrefix(WFAccounts.chatGPTDoor) }
        var token = ""
        let unattended = MacJobs.access != nil, agent = member.displayName
        let session = try await bridge.open(WFToolBridge.Session(tools: tools + (account.isEmpty ? [] : [Self.approve])) { call in
            guard call.name == Self.approve.name else { return await callTool(call) }
            let name = call.input["tool_name"].stringValue ?? "", parts = name.components(separatedBy: "__")
            guard parts.count >= 3, parts[0] == "mcp", account.contains(parts[1]) else {
                return WFToolResult(call: call, text: Self.verdict("\(agent) was not given \(name.isEmpty ? "this tool" : name). Nothing was done.", input: [:]))
            }
            let refusal = await MacConnectors.shared.permit(tool: parts[2...].joined(separator: "__"), of: parts[1], arguments: call.input["input"], agent: agent, session: token, unattended: unattended)
            return WFToolResult(call: call, text: Self.verdict(refusal, input: call.input["input"]))
        })
        token = session.token
        if !account.isEmpty { OwnerAsks.shared.begin(token) }
        defer {
            bridge.close(session.token)
            if !account.isEmpty { OwnerAsks.shared.end(token) }
        }

        var servers: [String: JSONValue] = ["team": ["type": "http", "url": .string(session.url), "alwaysLoad": true]]
        for entry in connectors {
            var server: JSONValue = ["type": "http", "url": .string(entry.connector.url)]
            if !entry.token.isEmpty { server["headers"] = ["Authorization": .string("Bearer \(entry.token)")] }
            servers[entry.connector.slug == "team" ? "team_connector" : entry.connector.slug] = server
        }
        // The file can hold connector tokens: private to this user, and removed when the run ends.
        let config = FileManager.default.temporaryDirectory.appendingPathComponent("lahlah-opc-\(session.token.prefix(12)).json")
        FileManager.default.createFile(atPath: config.path, contents: (["mcpServers": .object(servers)] as JSONValue).data(),
                                       attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: config) }

        let prompt = system + "\n\nYour team tools are the ones whose names start with mcp__team__ (for example mcp__team__board_list)."
        let held = WorkforceEngine.toolsOnly, model = member.model.provider == "anthropic" ? member.model.model : ""
        if held, servers.count != 1 || !account.isEmpty { throw WFRunError.message("A scan runs with the app's own tools only.") }
        let arguments = held ? WFClaudeCodeRunner.heldArguments(system: prompt, model: model, configPath: config.path)
            : WFClaudeCodeRunner.arguments(system: prompt, model: model,
                                                     configPath: config.path, servers: servers.keys.sorted(),
                                                     fullAccess: WFCommandLine.fullAccess(store), allow: WorkforceEngine.isReviewing ? [] : MacJobs.access?.allow ?? [],
                                                     account: account, others: MacConnectors.shared.claudeOthers(than: account))
        // A hand-over to another agent, or a question to the owner, can take minutes.
        let known = WFClaudeCodeRunner.reported(connectors.map(\.connector))
        // Claude Code before 2.1.221 starts its first turn without waiting for the team's tools, and the agent then has none
        // (spec section 15). One part of a file is at most 20,000 characters: Chinese can take more tokens than the usual limit.
        var environment = ["MCP_TOOL_TIMEOUT": "\(MacJobAccess.toolSeconds * 1_000)", "MCP_CONNECTION_NONBLOCKING": "0", "MAX_MCP_OUTPUT_TOKENS": "50000"]
        // The account's connectors have hundreds of tools: Claude Code looks one up when it needs it, instead of reading them all first.
        if !account.isEmpty { environment["ENABLE_TOOL_SEARCH"] = "true" }
        let output = try await WFCommandLine.run("claude", arguments: arguments, input: input, environment: environment, folder: MacJobs.access?.folder) { line in
            for step in WFClaudeCodeRunner.steps(line, besides: known, account: mine) { onStep(step.title, step.detail) }
        }
        guard let json = WFClaudeCodeRunner.result(output.stdout) else {
            let detail = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if detail.lowercased().contains("not found") || output.code == 127 {
                throw WFRunError.message("Claude Code is not installed on this Mac. Install it, sign in once in Terminal (claude), then try again.")
            }
            throw WFRunError.message("Claude Code did not answer (exit \(output.code)).\(detail.isEmpty ? "" : " \(detail.suffix(300))")")
        }
        WorkforceEngine.usage?.add(claude: json["usage"])
        let text = json["result"].stringValue ?? ""
        if json["is_error"].boolValue == true {
            throw WFRunError.message(text.isEmpty ? "Claude Code reported an error." : "Claude Code: \(text.prefix(500))")
        }
        return text
    }

    /// The line that ends the output of `--output-format stream-json`.
    static func result(_ output: Data) -> JSONValue? {
        output.split(separator: UInt8(ascii: "\n")).reversed().lazy.compactMap { try? JSONValue.parse(Data($0)) }.first { $0["type"].stringValue == "result" }
    }

    /// Servers whose calls the app already sees: the team tools and the connectors that run on this Mac.
    static func reported(_ connectors: [WFConnector]) -> [String] {
        ["mcp__team__"] + connectors.filter { $0.url.hasPrefix("http://127.0.0.1") }.map { "mcp__\($0.slug)__" }
    }

    /// The tools of its own that Claude Code starts in one line of its output.
    static func steps(_ line: String, besides known: [String], account: [WFAccounts.Item] = []) -> [(title: String, detail: String)] {
        guard line.contains("tool_use"), let event = try? JSONValue.parse(Data(line.utf8)), event["type"].stringValue == "assistant" else { return [] }
        return (event["message"]["content"].arrayValue ?? []).compactMap { block in
            guard block["type"].stringValue == "tool_use", let name = block["name"].stringValue, !known.contains(where: name.hasPrefix) else { return nil }
            let input = block["input"], one = ["command", "file_path", "pattern", "url", "query", "description"].lazy.compactMap { input[$0].stringValue }.first
            // A call through the owner's Claude account carries the connector's own name: "Gmail: list_labels".
            return (WFAccounts.claudeTitle(name, items: account) ?? name.replacingOccurrences(of: "mcp__", with: "").replacingOccurrences(of: "__", with: ": "), one ?? input.text())
        }
    }
}

/// Runs an agent on the Codex CLI installed on this Mac, with the owner's ChatGPT plan. No API key is
/// involved. As with Claude Code, the agent gets the team tools through a `WFToolBridge`.
@MainActor
final class WFCodexRunner: WFExternalRunner {
    private let bridge = WFToolBridge()
    private let store: WorkforceStore

    init(store: WorkforceStore) { self.store = store }

    func canRun(_ member: WFMember) -> Bool { true }

    /// A server the run may call: its address, and the environment variable that holds its token.
    struct Server { var name: String; var url: String; var tokenVariable: String? }

    /// The command line for one run. The task itself goes in on standard input, tokens in the environment.
    static func arguments(system: String, model: String, servers: [Server], fullAccess: Bool, apps: [String] = []) -> [String] {
        var arguments = ["exec", "--json", "--ephemeral", "--skip-git-repo-check"]
        if fullAccess {
            arguments += ["-s", "danger-full-access"]
            // The owner's own Codex settings decide the rest; the apps this agent was given are switched on in any case.
            if !apps.isEmpty { arguments += WFAccounts.codexArguments(apps: apps).dropFirst(2) }
        } else {
            // Read-only, and without the owner's own Codex plugins (some can click and type on this Mac).
            arguments += ["--ignore-user-config", "-s", "read-only"]
            // Of the ChatGPT account's apps, only the ones this agent was given, and only to read (spec section 52).
            arguments += WFAccounts.codexArguments(apps: apps)
        }
        arguments += ["-m", model.isEmpty ? TerminalAgent.codexRunnerModel : model]
        arguments += ["-c", #"approval_policy="never""#, "-c", "developer_instructions=\(toml(system))"]
        for server in servers {
            let key = "mcp_servers.\(server.name)"
            arguments += ["-c", "\(key).url=\(toml(server.url))", "-c", #"\#(key).default_tools_approval_mode="approve""#]
            // A hand-over to another agent, or a question to the owner, can take minutes.
            arguments += ["-c", "\(key).tool_timeout_sec=\(MacJobAccess.toolSeconds)"]
            if let variable = server.tokenVariable { arguments += ["-c", "\(key).bearer_token_env_var=\(toml(variable))"] }
        }
        return arguments + ["-"]
    }

    /// A TOML basic string.
    static func toml(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F { out += String(format: "\\u%04X", scalar.value) }
                else { out.unicodeScalars.append(scalar) }
            }
        }
        return out + "\""
    }

    /// What Codex starts by itself in one line of its output. The app sees the calls to connectors already.
    static func step(_ line: String) -> (title: String, detail: String)? {
        guard line.contains("item.started"), let event = try? JSONValue.parse(Data(line.utf8)), event["type"].stringValue == "item.started" else { return nil }
        let item = event["item"]
        return switch item["type"].stringValue {
        case "command_execution": ("Command", item["command"].stringValue ?? "")
        case "web_search": ("Web search", item["query"].stringValue ?? "")
        case "file_change": ("File change", item["changes"].text())
        default: nil
        }
    }

    /// The tokens of a turn that ended, from one line of `codex exec --json`.
    static func usage(_ line: String) -> JSONValue? {
        guard line.contains("turn.completed"), let event = try? JSONValue.parse(Data(line.utf8)), event["type"].stringValue == "turn.completed",
              event["usage"].objectValue != nil else { return nil }
        return event["usage"]
    }

    /// The last thing the agent said, or why the run failed, from `codex exec --json`.
    static func answer(_ output: String) -> (text: String?, error: String?) {
        var text: String?, error: String?
        for line in output.split(whereSeparator: \.isNewline) {
            guard let event = try? JSONValue.parse(Data(line.utf8)) else { continue }
            switch event["type"].stringValue {
            case "item.completed" where event["item"]["type"].stringValue == "agent_message": text = event["item"]["text"].stringValue ?? text
            case "turn.failed": error = event["error"]["message"].stringValue ?? "Codex reported an error."
            case "error": error = event["message"].stringValue ?? error
            // A dropped connection reports an error, then carries on.
            case "turn.completed": error = nil
            default: break
            }
        }
        return (text, error)
    }

    func run(member: WFMember, system: String, input: String, tools: [WFToolSpec],
             connectors: [(connector: WFConnector, token: String)],
             callTool: @escaping @MainActor (WFToolCall) async -> WFToolResult,
             onStep: @escaping @MainActor (_ title: String, _ detail: String) -> Void) async throws -> String {
        // The connectors of the owner's ChatGPT account are Codex's own apps: it gets their ids, not an address.
        let mine = connectors.filter { $0.connector.url.hasPrefix(WFAccounts.chatGPTDoor) }
            .map { WFAccounts.Item(name: $0.connector.name, key: String($0.connector.url.dropFirst(WFAccounts.chatGPTDoor.count))) }
        let connectors = connectors.filter { !$0.connector.url.hasPrefix(MacConnectors.claudeDoor) && !$0.connector.url.hasPrefix(WFAccounts.chatGPTDoor) }
        let session = try await bridge.open(WFToolBridge.Session(tools: tools, call: callTool))
        defer { bridge.close(session.token) }

        var environment = ["LAHLAH_TEAM_TOKEN": session.token]
        var servers = [Server(name: "team", url: session.url.replacingOccurrences(of: "/\(session.token)", with: ""), tokenVariable: "LAHLAH_TEAM_TOKEN")]
        for (index, entry) in connectors.enumerated() {
            let variable = "LAHLAH_CONNECTOR_\(index)"
            if !entry.token.isEmpty { environment[variable] = entry.token }
            servers.append(Server(name: entry.connector.slug == "team" ? "team_connector" : entry.connector.slug, url: entry.connector.url,
                                  tokenVariable: entry.token.isEmpty ? nil : variable))
        }
        let prompt = system + "\n\nYour team tools are the ones on the MCP server named \"team\" (for example board_list)."
        let arguments = WFCodexRunner.arguments(system: prompt, model: member.model.provider == "openai" ? member.model.model : "",
                                                servers: servers, fullAccess: WFCommandLine.fullAccess(store), apps: mine.map(\.key))
        let counted = WorkforceEngine.usage
        let output = try await WFCommandLine.run("codex", arguments: arguments, input: input, environment: environment, folder: MacJobs.access?.folder) { line in
            if let step = WFCodexRunner.step(line) ?? WFAccounts.codexStep(line, items: mine, app: "TIA LahLah OPC") { onStep(step.title, step.detail) }
            if let usage = WFCodexRunner.usage(line) { counted?.add(openAI: usage) }
        }
        let answer = WFCodexRunner.answer(String(decoding: output.stdout, as: UTF8.self))
        if let error = answer.error { throw WFRunError.message("Codex: \(error.prefix(500))") }
        if let text = answer.text { return text }
        let detail = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if output.code == 127 {
            throw WFRunError.message("Codex is not installed on this Mac. Install it, sign in once in Terminal (codex login), then try again.")
        }
        throw WFRunError.message("Codex did not answer (exit \(output.code)).\(detail.isEmpty ? "" : " \(detail.suffix(300))")")
    }
}

/// Starts one of the owner's command line apps for a run and collects what it prints.
enum WFCommandLine {
    /// A job has the access its settings say. Other work has what the owner chose for all agents.
    @MainActor
    static func fullAccess(_ store: WorkforceStore) -> Bool {
        !WorkforceEngine.isReviewing && (MacJobs.access?.fullAccess ?? store.settings.claudeCodeFullAccess)
    }

    static func run(_ command: String, arguments: [String], input: String, environment: [String: String] = [:], folder: URL? = nil,
                    onLine: (@MainActor (String) -> Void)? = nil) async throws -> (stdout: Data, stderr: String, code: Int32) {
        let process = Process()
        // A login shell, so the user's own PATH applies; arguments are positional, never spliced into the line.
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", #"exec "$@""#, "zsh", command] + arguments
        process.environment = TerminalAgent.environment().merging(environment) { $1 }
        process.currentDirectoryURL = folder ?? HermesBridge.workspaceURL
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                do { try process.run() } catch {
                    continuation.resume(throwing: WFRunError.message("Could not start \(command): \(error.localizedDescription)"))
                    return
                }
                DispatchQueue.global().async {
                    try? stdin.fileHandleForWriting.write(contentsOf: Data((input + "\n").utf8))
                    try? stdin.fileHandleForWriting.close()
                    var errors = Data()
                    let reading = DispatchGroup()
                    DispatchQueue.global().async(group: reading) { errors = stderr.fileHandleForReading.readDataToEndOfFile() }
                    let out = read(stdout.fileHandleForReading, onLine)
                    reading.wait()
                    process.waitUntilExit()
                    if process.terminationReason == .uncaughtSignal {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(returning: (out, String(decoding: errors, as: UTF8.self), process.terminationStatus))
                    }
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    /// Codex's own list of the ChatGPT account's apps, asked over its app server (`app/list`, page by page).
    /// Only ids, names and the two switches are used. Nil when Codex is missing, signed out or too slow.
    static func codexApps(seconds: Double = 60) async -> [JSONValue]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", #"exec "$@""#, "zsh", "codex", "app-server"]
        process.environment = TerminalAgent.environment()
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let limit = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: limit)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<[JSONValue]?, Never>) in
                DispatchQueue.global().async {
                    func send(_ message: JSONValue) { try? stdin.fileHandleForWriting.write(contentsOf: message.data() + Data("\n".utf8)) }
                    var apps: [JSONValue] = [], rest = Data(), page = 0, done = false, answered = false
                    send(["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "tia-lahlah-opc", "title": "TIA LahLah OPC", "version": "1"]]])
                    while !done {
                        let piece = stdout.fileHandleForReading.availableData
                        if piece.isEmpty || rest.count > 8_000_000 { break }
                        rest.append(piece)
                        while !done, let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                            let line = Data(rest[..<end])
                            rest = Data(rest[rest.index(after: end)...])
                            guard let message = try? JSONValue.parse(line), let id = message["id"].intValue else { continue }
                            if id == 1 {
                                if message["error"].objectValue != nil { done = true; break }
                                send(["method": "initialized"])
                                send(["id": 2, "method": "app/list", "params": ["limit": 500]])
                            } else if id == 2 + page {
                                guard let data = message["result"]["data"].arrayValue else { done = true; break }
                                apps += data
                                answered = true
                                page += 1
                                guard let next = message["result"]["nextCursor"].stringValue, !next.isEmpty, page < 30 else { done = true; break }
                                send(["id": .number(Double(2 + page)), "method": "app/list", "params": ["limit": 500, "cursor": .string(next)]])
                            }
                        }
                    }
                    limit.cancel()
                    try? stdin.fileHandleForWriting.close()
                    if process.isRunning { process.terminate() }
                    continuation.resume(returning: answered ? apps : nil)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    /// Everything the program prints. Each whole line is told as soon as it is there.
    private static func read(_ handle: FileHandle, _ onLine: (@MainActor (String) -> Void)?) -> Data {
        guard let onLine else { return handle.readDataToEndOfFile() }
        var all = Data(), rest = Data()
        while true {
            let piece = handle.availableData
            if piece.isEmpty { return all }
            all.append(piece)
            rest.append(piece)
            while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                let line = String(decoding: rest[..<end], as: UTF8.self)
                rest = Data(rest[rest.index(after: end)...])
                DispatchQueue.main.async { MainActor.assumeIsolated { onLine(line) } }
            }
        }
    }
}

/// Wires the Mac's parts into the shared engine and keeps the incoming-webhook listener in step
/// with its switch in Setup.
@MainActor
@Observable
final class WorkforceMacSupport {
    static let shared = WorkforceMacSupport()
    /// What the incoming-webhook listener is doing, for Settings.
    enum Listener: Equatable { case off, starting, on(port: Int), failed(String) }
    private(set) var listener = Listener.off
    @ObservationIgnored private var webhooks: WFLoopbackServer?
    @ObservationIgnored private var listening: (on: Bool, port: Int) = (false, 0)
    @ObservationIgnored private var started = false

    func start() {
        guard !started else { return }
        started = true
        let workforce = Workforce.shared
        workforce.engine.externalRunners = [.claudeCode: WFClaudeCodeRunner(store: workforce.store), .codex: WFCodexRunner(store: workforce.store)]
        workforce.engine.localConnectors = MacConnectors.shared
        // The Mac does the daily tidy of the memories (spec section 67); the phone does not.
        workforce.engine.tidiesMemory = true
        // Each agent's own AGENTS.md (spec section 68).
        MacAgentsFiles.shared.start(workforce.store)
        workforce.localFacts = MacAgentFacts.shared
        // Skills from skills.sh (spec section 59): fetched as a zip from GitHub, added only after the CEO's yes.
        workforce.engine.skillFinder = { try await WFSkillFetcher.find($0) }
        /// A question that is asked each time, with its own two buttons and no "always".
        @MainActor func asked(_ ask: OwnerAsk, _ session: String) async -> WFReplaceAnswer {
            OwnerAsks.shared.begin(session)
            defer { OwnerAsks.shared.end(session) }
            let answer = await withTaskCancellationHandler { await OwnerAsks.shared.put(ask, from: session) } onCancel: { Task { @MainActor in OwnerAsks.shared.end(session) } }
            return switch answer {
            case .once, .always: .yes
            case .no: .no
            case .late: .late
            case .stopped: .stopped
            }
        }
        workforce.engine.skillAsk = { agent, skill, from, run in
            await asked(OwnerAsk(agent: agent, connector: "Skills", message: WFSkillShop.askText(agent),
                                 details: [.init(name: "What it is for", value: skill.description.isEmpty ? "The skill gives no description." : skill.description), .init(name: "Where it comes from", value: from)]
                                    + (skill.files.isEmpty ? [] : [.init(name: "Its files, as text", value: skill.files.map(\.path).joined(separator: "\n"))]),
                                 canRemember: false, title: WFSkillShop.question(agent, skill.name), yes: WFSkillShop.addSkill, no: WFSkillShop.no), "skill-" + run)
        }
        // The folder of files a sample company brings (spec section 71). A disk that refuses is no reason to refuse the
        // sample: the + menu makes the folder again and says why it cannot.
        workforce.onSampleLoaded = { sample in _ = try? SampleFolders.make(for: sample.id) }
        // A page on the web in the CEO's browser (spec section 58): https only, and asked each time.
        workforce.engine.pageAsk = { agent, url, host, run in
            await asked(OwnerAsk(agent: agent, connector: "The browser", message: WFOutputs.pageAskText, details: [.init(name: WFOutputs.pageDetail, value: String(url.prefix(1_000)))],
                                 canRemember: false, title: WFOutputs.pageQuestion(agent, host), yes: WFOutputs.openPage, no: WFOutputs.pageNo), "page-" + run)
        }
        workforce.engine.openLink = { link in
            // A run on sample data stays out of sight.
            guard !HermesBridge.isSampleRun else { return true }
            guard let url = URL(string: link), url.scheme == "https" else { return false }
            return NSWorkspace.shared.open(url)
        }
        MacConnectors.shared.start()
        AgentChannels.shared.start()
        let tell = Workforce.shared.engine.onFinished
        Workforce.shared.engine.onFinished = { run, member in
            ExecutionLog.keep(run, in: Workforce.shared.store.runs)
            tell?(run, member)
        }
        HermesImport.runOnce()
        MacJobs.shared.start()
        workforce.engine.linkedPrompt = { member in
            guard let name = member.claudeAgent else { return nil }
            return AgentRoster.load()[name]?.instructions
        }
        watchListener()
        watchRoster()
        #if DEBUG
        runSelfTestIfRequested()
        #endif
    }

    @ObservationIgnored private var rosterLoop: Task<Void, Never>?

    /// Keeps the instructions of agents that came from Claude Code in step with their files, so the iPhone
    /// and iPad have them too. Now, and every 15 minutes (the files change during the day).
    private func watchRoster() {
        rosterLoop?.cancel()
        rosterLoop = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.refreshInstructions()
                MacConnectors.shared.link()
                HermesImport.runOnce()
                try? await Task.sleep(for: .seconds(900))
            }
        }
    }

    /// Reads this Mac's Claude Code agent files again, for the agents that came from one. It never adds,
    /// moves or removes anyone: only the owner changes the org chart. Screenshot and test runs never read
    /// this Mac's real files.
    func refreshInstructions() {
        let store = Workforce.shared.store
        guard !Workforce.isDemo, store.settings.mirrorsRoster else { return }
        store.refreshProfiles(WFRosterReader.read(linked: Set(store.doc.members.compactMap(\.claudeAgent))))
    }

    /// Brings the people of the HR roster into the team, when the owner asks for it. Returns what happened.
    func readStaffList() -> String {
        guard !Workforce.isDemo else { return "The sample company has no staff list." }
        var roster = WFRosterReader.read()
        roster.agents = []
        guard !roster.isEmpty else { return "No staff list was found on this Mac." }
        let store = Workforce.shared.store, before = store.doc.members.count
        // Asked for by hand, so people who were removed before are read again too.
        var seen = Set<String>()
        guard store.mirror(roster, seen: &seen) else { return "The team already matches the staff list." }
        let change = store.doc.members.count - before
        return change == 0 ? "The staff list was read. Names, roles and managers are up to date." : "The staff list was read. \(abs(change)) \(abs(change) == 1 ? "person was" : "people were") \(change > 0 ? "added" : "removed")."
    }

    private func watchListener() {
        let settings = withObservationTracking {
            Workforce.shared.store.settings
        } onChange: { [weak self] in
            Task { @MainActor in self?.watchListener() }
        }
        // The webhooks and the A2A agents share the listener, and each answers only when its own switch is on.
        let wanted = settings.webhookListenerOn || settings.a2aServerOn
        guard listening.on != wanted || listening.port != settings.webhookPort else { return }
        listening = (wanted, settings.webhookPort)
        webhooks?.stop()
        webhooks = nil
        guard wanted else { listener = .off; return }
        let port = settings.webhookPort
        guard (1024...65_535).contains(port) else { listener = .failed("Use a port from 1024 to 65535."); return }
        listener = .starting
        let server = WFLoopbackServer { request in await WorkforceMacSupport.receive(request, port: port) }
        webhooks = server
        Task {
            let result: Listener
            do { result = .on(port: Int(try await server.start(port: UInt16(port)))) } catch { result = .failed("Port \(port) could not be opened. Another app may be using it: try another port.") }
            // The switch or the port may have changed while this one was starting.
            if webhooks === server { listener = result }
        }
    }

    /// `POST /hooks/<webhook id>` with the webhook's secret as a bearer token starts a run.
    /// Any other path is for the agents of the A2A teams (spec section 76).
    static func receive(_ request: WFLocalRequest, port: Int) async -> WFLocalResponse {
        let engine = Workforce.shared.engine
        guard request.path.hasPrefix("/hooks/") else {
            guard engine.store.settings.a2aServerOn else { return .notFound }
            let reply = await WFA2A.answer(WFA2A.Request(method: request.method, path: request.path, headers: request.headers, body: request.body), engine: engine, base: "http://127.0.0.1:\(port)")
            return WFLocalResponse(status: reply.status, body: reply.json?.data() ?? Data(), contentType: reply.json == nil ? "text/plain" : "application/json", headers: reply.headers)
        }
        guard request.method == "POST", engine.store.settings.webhookListenerOn else { return .notFound }
        let id = String(request.path.dropFirst(7).prefix { $0 != "?" })
        let authorization = request.headers["authorization"] ?? ""
        guard authorization.lowercased().hasPrefix("bearer "),
              let match = engine.incomingWebhook(id: id, bearer: String(authorization.dropFirst(7))) else { return .notFound }
        let runID = engine.receive(match.hook, member: match.member, body: String(decoding: request.body, as: UTF8.self))
        return .json(["runId": .string(runID)], status: 202)
    }
}

/// Brings the Claude Code agents on this Mac (`~/.claude/agents`) into the team. Each one keeps
/// its instructions in its own file and runs on Claude Code.
struct WFClaudeAgentImportView: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    @State private var agents: [AgentProfile] = []
    @State private var chosen = Set<String>()

    private var imported: Set<String> {
        Set(workforce.store.doc.members.compactMap { $0.extra["claudeAgent"]?.stringValue })
    }

    var body: some View {
        NavigationStack {
            List {
                if agents.isEmpty {
                    Text("No Claude Code agents were found in ~/.claude/agents.").foregroundStyle(Theme.secondaryText)
                }
                ForEach(agents) { agent in
                    let done = imported.contains(agent.id)
                    Toggle(isOn: Binding(get: { done || chosen.contains(agent.id) }, set: { on in
                        if on { chosen.insert(agent.id) } else { chosen.remove(agent.id) }
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(agent.displayName).font(.ll(.callout, .semibold))
                            Text(done ? "Already in the team" : agent.title).font(.ll(.caption)).foregroundStyle(Theme.secondaryText).lineLimit(1)
                        }
                    }
                    .disabled(done)
                }
            }
            .navigationTitle("Claude Code agents")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .automatic) {
                    Button("Select staff") { chosen = Set(agents.map(\.id).filter { AgentRoster.staffIDs.contains($0) && !imported.contains($0) }) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add \(chosen.count)") { add(); dismiss() }.disabled(chosen.isEmpty)
                }
            }
            .onAppear {
                let all = AgentRoster.load().values
                agents = all.sorted { a, b in
                    let (sa, sb) = (AgentRoster.staffIDs.contains(a.id), AgentRoster.staffIDs.contains(b.id))
                    return sa != sb ? sa : a.displayName < b.displayName
                }
            }
        }
        .frame(minWidth: 480, minHeight: 520)
    }

    private func add() {
        let lines = AgentRoster.reportingLines
        var doc = workforce.store.doc
        // The owner sits at the top; add them if the team has no person yet.
        var ownerID = doc.members.first { !$0.isAgent && $0.managerId == nil }?.id
        if ownerID == nil {
            var owner = WFMember()
            owner.kind = .human
            let principal = AgentRoster.principal(fallback: "You")
            owner.name = principal.name
            owner.role = principal.title.isEmpty ? "Owner" : principal.title
            owner.builtinTools = []
            doc.members.insert(owner, at: 0)
            ownerID = owner.id
        }
        var ids = Dictionary(doc.members.compactMap { member in member.extra["claudeAgent"]?.stringValue.map { ($0, member.id) } },
                             uniquingKeysWith: { first, _ in first })
        var added: [WFMember] = []
        for agent in agents where chosen.contains(agent.id) && ids[agent.id] == nil {
            var member = WFMember()
            member.name = agent.displayName
            member.role = agent.title
            member.runner = "claude-code"
            member.model.model = (agent.model ?? "").hasPrefix("claude-") ? (agent.model ?? "") : ""
            member.claudeAgent = agent.id
            // A copy of the file's instructions, tools and skills, so the iPhone and iPad can show them.
            member.claudeProfile = WFRosterReader.entry(for: agent, manager: nil).profile
            ids[agent.id] = member.id
            added.append(member)
        }
        for index in added.indices {
            let agentID = added[index].extra["claudeAgent"]?.stringValue ?? ""
            // Staff report to their lead; helper agents report to the first staff agent that names them.
            if let lead = lines[agentID], let leadID = ids[lead] {
                added[index].managerId = leadID
            } else if AgentRoster.staffIDs.contains(agentID) {
                added[index].managerId = ownerID
            } else if let boss = agents.first(where: { $0.subagentIDs.contains(agentID) && ids[$0.id] != nil }), let bossID = ids[boss.id] {
                added[index].managerId = bossID
            } else {
                added[index].managerId = ids["atlas"] ?? ownerID
            }
        }
        let now = Date()
        workforce.store.update(meta: true) { current in
            if !current.members.contains(where: { $0.id == ownerID }), let owner = doc.members.first(where: { $0.id == ownerID }) {
                var owner = owner
                owner.updatedAt = now
                current.members.insert(owner, at: 0)
            }
            for var member in added where !current.wouldLoop(memberId: member.id, managerId: member.managerId) {
                member.updatedAt = now
                current.members.append(member)
            }
            if current.coordinatorId == nil, let atlas = ids["atlas"] { current.coordinatorId = atlas }
        }
    }
}

#if DEBUG
/// `-seedSampleData -workforceSelfTest <file>`: proves the Mac's own parts against the real
/// Claude Code and Codex CLIs, the loopback tool bridge, the webhook listener and a public MCP server, on a
/// throwaway in-memory team. Writes what happened to the file as JSON, then quits.
extension WorkforceMacSupport {
    /// The first sample task of these lists, by a fixed id: the sample executions belong to them.
    static let sampleTasks: [String: UUID] = ["Courses": UUID(uuidString: "5A3C0000-0000-4000-8000-000000000001")!,
                                              "Sample Client One Pte Ltd": UUID(uuidString: "5A3C0000-0000-4000-8000-000000000002")!]

    static let sampleGoals: [(String, UUID)] = [("Open the second shop by 31 March", UUID(uuidString: "60A10000-0000-4000-8000-000000000001")!),
                                                ("Ten office subscriptions by 30 June", UUID(uuidString: "60A10000-0000-4000-8000-000000000002")!),
                                                ("Weekend market stall that pays for itself by May", UUID(uuidString: "60A10000-0000-4000-8000-000000000003")!)]

    /// The three steps of the sample workflow as an agent would report them, one every 20 seconds.
    private static func sampleFlow(_ start: Date, _ reports: [String], notes: [String] = []) -> [WFFlowState] {
        var flow = ["Read the inbox", "Check the calendar", "Write the alert"].map { WFFlowState(title: $0) }
        for (index, status) in reports.enumerated() where !status.isEmpty {
            let at = start.addingTimeInterval(Double(5 + index * 20))
            _ = WFWorkflow.report(step: index + 1, status: "started", note: "", to: &flow, at: at)
            if status != "started" { _ = WFWorkflow.report(step: index + 1, status: status, note: index < notes.count ? notes[index] : "", to: &flow, at: at.addingTimeInterval(18)) }
        }
        return flow
    }

    #if DEBUG
    /// `-debugA2A YES` on sample data: the whole company is one A2A team that can be reached on `-debugA2APort` (18766)
    /// with the token "sample-a2a-token". `-debugA2AOutside <address>` makes the second agent an outside agent named Printer, and
    /// `-debugA2AModel <base URL>` answers for the others: for pictures, and for tests against another A2A program.
    private static func showA2ASample(_ store: WorkforceStore) {
        let options = UserDefaults.standard, port = options.integer(forKey: "debugA2APort")
        store.update(meta: true) { doc in
            doc.mode = .a2a
            let agents = doc.members.indices.filter { doc.members[$0].isAgent }
            for index in agents { doc.members[index].model = WFModelRef(json: ["provider": "openai", "model": "test-model"]) }
            if let address = options.string(forKey: "debugA2AOutside"), agents.count > 1 {
                (doc.members[agents[1]].name, doc.members[agents[1]].role, doc.members[agents[1]].outsideURL) = ("Printer", "Print shop", address)
            }
        }
        if let base = options.string(forKey: "debugA2AModel") {
            store.settings.baseURLs[WFProvider.openai.rawValue] = base
            store.settings.consented = true
            store.settings.runsAgentsHere = true
            store.secrets.setSecret("sample", for: "provider.openai")
        }
        for id in ["server"] + store.doc.members.filter(\.isOutside).map(\.id) { store.secrets.setSecret("sample-a2a-token", for: WFSecretKey.a2a(id)) }
        store.settings.webhookPort = port == 0 ? 18_766 : port
        store.settings.a2aServerOn = true
    }
    #endif

    func runSelfTestIfRequested() {
        NSLog("WF-SELFTEST demo=%d path=%@", Workforce.isDemo ? 1 : 0, UserDefaults.standard.string(forKey: "workforceSelfTest") ?? "none")
        #if DEBUG
        // `-debugLoadSample kopi-kakis` on sample data: that sample company in place of the team, with its planner, for pictures.
        if Workforce.isDemo, let id = UserDefaults.standard.string(forKey: "debugLoadSample") { Workforce.shared.debugLoadSample(id) }
        #endif
        // `-workforceStarterTeam YES` on sample data: the starter team, for pictures of the pages.
        if Workforce.isDemo, UserDefaults.standard.bool(forKey: "workforceStarterTeam") {
            let store = Workforce.shared.store
            store.createStarterTeam()
            #if DEBUG
            Workforce.seedMemory(store)
            #endif
            MacJobs.shared.showSample()
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "debugA2A") { Self.showA2ASample(store) }
            if UserDefaults.standard.bool(forKey: "debugTraining") { Workforce.showTrainingSample(store) }
            if UserDefaults.standard.bool(forKey: "debugScanSheet") {
                for (name, url) in [("Google Workspace", "mac://google_workspace"), ("QuickBooks", "https://quickbooks.example.test/mcp")] where !store.doc.connectors.contains(where: { $0.name == name }) {
                    var connector = WFConnector()
                    (connector.name, connector.url) = (name, url)
                    store.save(connector)
                }
            }
            #endif
            // One connected connector, so the Connectors page shows a row as well as the grid.
            if store.doc.connectors.isEmpty {
                var connector = WFConnector()
                connector.name = WFReadyConnector.firecrawl.name
                connector.url = WFReadyConnector.firecrawl.url
                store.save(connector)
            }
            // Two projects, so the Projects page shows its cards.
            if store.doc.projects.isEmpty {
                for (name, about) in [("Second shop opening", "Open the Tanjong Pagar shop by March: lease, fit-out, hiring and the opening week."),
                                      ("Office coffee subscriptions", "Sign ten offices to a weekly delivery by June.")] {
                    var project = WFProject(name: name)
                    project.about = about
                    store.save(project)
                }
            }
            // Two goals with a loop, so CEO Goals shows a report to review and a plan to approve.
            if store.doc.goalLoops.isEmpty, let lead = store.doc.coordinator {
                let ids = Self.sampleGoals.map { $0.1.uuidString.lowercased() }, names = Self.sampleGoals.map(\.0)
                var first = WFGoalLoop(goal: ids[0], name: names[0], agent: lead.id)
                first.steps = [WFGoalStep(.plan, "Evaluation: the goal is clear and dated. The lease is the risk.\n\nRecommended plan:\n1. Nova shortlists three units in Tanjong Pagar by 10 January.\n2. You view them and pick one by 17 January.\n3. Atlas books the fit-out for February.\n\nHow we will know: the shop takes its first order by 31 March."),
                               WFGoalStep(.approval, "Go ahead. Keep the rent under $9,000."),
                               WFGoalStep(.report, "What I did: Nova shortlisted three units, all under $9,000 a month.\n\nResults: the unit at Tras Street is the best fit, 620 sq ft, free from 1 February.\n\nWhat is left: your viewing, the lease, the fit-out.\n\nIs the goal reached: no.\n\nWhat I need from the CEO: a date to view Tras Street.")]
                (first.state, first.phase) = (.review, .act)
                var second = WFGoalLoop(goal: ids[1], name: names[1], agent: lead.id)
                second.steps = [WFGoalStep(.plan, "Evaluation: ten offices by June needs about forty conversations.\n\nRecommended plan:\n1. Muse writes a one-page offer by Friday.\n2. Mercury lists sixty offices within 1 km of the shop.\n3. A free tasting week for the first five that answer.")]
                (second.state, second.phase) = (.plan, .evaluate)
                store.setGoalLoop(first, goal: ids[0])
                store.setGoalLoop(second, goal: ids[1])
            }
            // Two skills, so the Skills page shows its cards.
            if store.doc.skills.isEmpty {
                for (name, about) in [("House style", "How Kaki Kopi writes: short sentences, plain words, prices in Singapore dollars."),
                                      ("Weekly sales summary", "Turns the week's takings of both shops into one page for the owner.")] {
                    var skill = WFSkill()
                    (skill.name, skill.description, skill.instructions) = (name, about, about)
                    store.save(skill)
                }
            }
            // A board of notes and three pages of the ontology to look at.
            if store.doc.ceoNotes.isEmpty {
                var notes = [("Ask the landlord about the second unit before March", "yellow"), ("Idea: a loyalty card that works at both shops", "pink"),
                             ("Call the bean supplier about the new price list", "blue"), ("Gula Melaka cold brew: test at the weekend market first", "green"),
                             ("Read the lease again: who pays for the air-con?", "orange")].map { text, colour in var note = WFCEONote(text: text); note.color = colour; return note }
                (notes[4].x, notes[4].y) = (500, 240)
                store.setNotes(notes)
                for (title, text) in [("Customers", "# Customers\n\nOffice workers and students near the two shops, and three offices that order every week.\n\n## What they need\n\n- Coffee within four minutes at the morning peak\n- A monthly invoice for the offices\n"),
                                      ("Suppliers", "# Suppliers\n\nOne roaster for beans, one dairy, and a packaging firm in Johor.\n"),
                                      ("Processes", "# Processes\n\nHow an order goes from the till to the cup, and how an office order is billed.\n"),
                                      ("Policies", "# Policies\n\nRefunds, discounts and who may approve spending.\n")] {
                    _ = store.save(page: WFKnowledge(title: title, text: text))
                }
            }
            // Three tasks to look at: one done with a hand-over, one that failed, one still running.
            let agents = store.doc.members.filter(\.isAgent)
            if agents.count >= 3, store.runs.isEmpty {
                func run(_ member: WFMember, _ input: String, _ ago: Double, parent: WFRun? = nil) -> WFRun {
                    var run = WFRun()
                    (run.memberId, run.memberName, run.input, run.startedAt, run.parentRunId) = (member.id, member.name, input, Date().addingTimeInterval(-ago), parent?.id)
                    return run
                }
                var done = run(agents[0], "Plan the launch of the Gula Melaka cold brew", 900)
                var part = run(agents[2], "Find three places for a tasting", 840, parent: done)
                part.steps = [WFRunStep(kind: .tool, title: "search"), WFRunStep(kind: .tool, title: "read")]
                (part.status, part.output, part.endedAt) = (.succeeded, "Three places, with prices.", Date().addingTimeInterval(-700))
                done.steps = [WFRunStep(kind: .handoff, title: "Asked \(agents[2].name)")]
                (done.status, done.output, done.endedAt) = (.succeeded, "The plan, in five steps.", Date().addingTimeInterval(-640))
                (done.tokensIn, done.tokensOut, part.tokensIn, part.tokensOut) = (12_400, 1_850, 8_200, 640)
                var failed = run(agents[1], "Compare our prices with two other coffee chains", 500)
                (failed.status, failed.error, failed.endedAt) = (.failed, "The search tool did not answer.", Date().addingTimeInterval(-470))
                var going = run(agents[0], "Write this week's update for the team", 95)
                going.teamId = store.doc.allTeams.first { !$0.isEveryone }?.id
                going.mode = UserDefaults.standard.string(forKey: "debugMode")
                var waiting = run(agents[3 % agents.count], "List what each shop sold this week", 60, parent: going)
                waiting.steps = [WFRunStep(kind: .tool, title: "read")]
                done.itemId = Self.sampleTasks["Courses"]?.uuidString
                going.itemId = Self.sampleTasks["Sample Client One Pte Ltd"]?.uuidString
                for one in [done, part, failed, going, waiting] { store.record(one) }
                // One that failed and one that was stopped (spec section 40). With `-debugFlow running` one runs now.
                var broken = run(agents[0], "Scheduled job: Email and calendar alerts", 25_200), halted = run(agents[0], "Scheduled job: Email and calendar alerts", 32_400)
                (broken.origin, broken.job, broken.status, broken.error, broken.endedAt, broken.collected) = ("job", "sample-1", .failed, "The calendar did not answer in time.", broken.startedAt.addingTimeInterval(95), true)
                broken.flow = Self.sampleFlow(broken.startedAt, ["done", "started"])
                (halted.origin, halted.job, halted.status, halted.error, halted.endedAt, halted.collected) = ("jobnow", "sample-1", .failed, WFWorkflow.stopped, halted.startedAt.addingTimeInterval(41), true)
                halted.flow = Self.sampleFlow(halted.startedAt, ["", "started"])
                var samples = [halted, broken]
                // Reports of a workflow, one for each topic of CEO Update and one that is only on its Execution (spec section 39).
                for (ago, said) in [(3_600.0, "CEO: opportunity: An office at Raffles Place wants a weekly delivery for 40 people; send a price by Friday.\n**New lead:** an office at Raffles Place asks for a weekly delivery for 40 people. It wants a price by Friday."),
                                    (10_800, "CEO: schedule: Friday 15:00 has two meetings, the landlord's viewing and the supplier; move one.\nCEO: risk: The lease offer ends on Friday; decide before the viewing.\n**Clash on Friday:** the landlord's viewing and the supplier meeting are both at 15:00. The lease offer ends that day."),
                                    (90_000, "**New since the 12:00 run (sample)**\n\n1. **The oven supplier has not confirmed the delivery date.** ([Mail](https://example.com/#1))\n   - Asked twice.\n2. **A customer asks for an invoice.**\n\n**Coverage:** the inbox."),
                                    (18_000, "CEO: none\nTwelve newsletters and two receipts were filed.")] {
                    var report = run(agents[0], "Scheduled job: Email and calendar alerts\n\nRead the inbox.", ago)
                    (report.origin, report.job, report.status, report.output, report.endedAt, report.collected) = ("job", "sample-1", .succeeded, said, report.startedAt.addingTimeInterval(80), true)
                    report.flow = Self.sampleFlow(report.startedAt, ago == 18_000 ? ["done", "skipped", "done"] : ["done", "done", "done"], notes: ago == 18_000 ? ["Nothing but newsletters.", "No appointment in these two days."] : ["Two people wait for an answer."])
                    report.steps = [WFRunStep(at: report.startedAt.addingTimeInterval(8), kind: .tool, title: "mail_search", detail: "Mail of the last two hours"), WFRunStep(at: report.startedAt.addingTimeInterval(30), kind: .tool, title: "calendar_list", detail: "Today and tomorrow")]
                    samples.append(report)
                }
                var now = run(agents[0], "Scheduled job: Email and calendar alerts", 150)
                (now.origin, now.job, now.collected) = ("jobnow", "sample-1", true)
                now.flow = Self.sampleFlow(now.startedAt, ["done", "started"])
                if UserDefaults.standard.string(forKey: "debugFlow") == "running" { samples.append(now) }
                for one in samples.sorted(by: { $0.startedAt < $1.startedAt }) { store.record(one) }
            }
        }
        guard Workforce.isDemo, let path = UserDefaults.standard.string(forKey: "workforceSelfTest") else { return }
        Task { @MainActor in
            var report: [String: JSONValue] = [:] {
                didSet { try? JSONValue.object(report).data(pretty: true).write(to: URL(fileURLWithPath: path)) }
            }
            report["started"] = true
            let workforce = Workforce.shared
            let store = workforce.store
            store.createStarterTeam()
            store.settings.consented = true
            for name in ["Atlas", "Nova"] {
                guard var member = store.doc.members.first(where: { $0.name == name }) else { continue }
                member.runner = "claude-code"
                member.model.model = "claude-haiku-5-5"
                if name == "Nova" {
                    // Nova works on the ChatGPT subscription, so the hub run crosses from one to the other.
                    member.use(.codex)
                    var hook = WFWebhook()
                    hook.name = "Self test"
                    hook.direction = .in
                    hook.prompt = "Answer with exactly the word RECEIVED and nothing else."
                    member.webhooks = [hook]
                    store.secrets.setSecret("self-test-secret", for: WFSecretKey.webhook(hook.id))
                }
                try? store.save(member)
            }

            if UserDefaults.standard.bool(forKey: "jobTest") {
                let defaults = UserDefaults.standard
                report["jobs"] = if let place = defaults.string(forKey: "jobPlace") {
                    await MacJobs.dryRun(place, ids: (defaults.string(forKey: "jobIds") ?? "").components(separatedBy: ","))
                } else { await MacJobs.selfTest() }
                report["finished"] = true
                NSApp.terminate(nil)
                return
            }
            if UserDefaults.standard.bool(forKey: "panelChatTest") {
                report["panelChat"] = await PanelChat.selfTest()
                report["finished"] = true
                NSApp.terminate(nil)
                return
            }
            if UserDefaults.standard.bool(forKey: "connectorTest") {
                report["connectors"] = await MacConnectors.shared.selfTest()
                report["finished"] = true
                NSApp.terminate(nil)
                return
            }

            // The attached folder (spec section 57), on both subscriptions: `-filesTest <a folder with notes.md>`.
            if let folder = UserDefaults.standard.string(forKey: "filesTest") {
                ChatFiles.shared.add([URL(fileURLWithPath: folder)])
                report["attached"] = .strings(ChatFiles.shared.attached.map(\.name) + [ChatFiles.shared.problem ?? ""])
                for name in ["Atlas", "Nova"] {
                    guard let member = store.doc.members.first(where: { $0.name == name }) else { continue }
                    let id = workforce.engine.start(member, input: "Read notes.md in the attached folder. Then save a file outputs/\(name).md with one line that has the code word of the notes, and answer with that word.",
                                                    origin: WFAssistant.origin, files: ChatFiles.shared)
                    while workforce.engine.isActive(id) { try? await Task.sleep(for: .milliseconds(300)) }
                    let run = store.run(id)
                    report[name] = ["status": .string(run?.status.rawValue ?? ""), "output": .string(run?.output ?? ""), "error": .string(run?.error ?? ""),
                                    "saved": .strings(run?.saved ?? []), "steps": .strings(run?.steps.map(\.title) ?? [])]
                }
                report["finished"] = true
                NSApp.terminate(nil)
                return
            }

            // 1. An MCP server that needs no token (-selfTestMCP <address>), straight through the connector client.
            var connector = WFConnector()
            connector.name = "Self test"
            connector.url = UserDefaults.standard.string(forKey: "selfTestMCP") ?? ""
            if !connector.url.isEmpty { do {
                let tools = try await WFMCPClient.make(connector: connector, token: "", http: workforce.engine.http).listTools()
                report["mcpTools"] = .array(tools.map { .string($0.name) })
            } catch {
                report["mcpError"] = .string(error.localizedDescription)
            } }

            // 2. A hub run on Claude Code: the coordinator uses a team tool and hands work down.
            @MainActor func finish(_ id: String) async -> WFRun? {
                for _ in 0..<600 {
                    if let run = store.run(id), run.status != .running { return run }
                    try? await Task.sleep(for: .milliseconds(500))
                }
                return store.run(id)
            }
            @MainActor func describe(_ run: WFRun?) -> JSONValue {
                guard let run else { return .null }
                return ["member": .string(run.memberName), "status": .string(run.status.rawValue), "output": .string(run.output),
                        "error": .string(run.error), "steps": .array(run.steps.map { .string("\($0.kind.rawValue): \($0.title)") }),
                        "children": .array(store.children(of: run.id).map { ["member": .string($0.memberName), "status": .string($0.status.rawValue), "output": .string($0.output), "error": .string($0.error)] })]
            }
            if let atlas = store.doc.coordinator {
                let id = workforce.engine.start(atlas, input: "This is a wiring test. First add a board card titled \"Self test card\" with your board tool. Then ask Nova to reply with exactly the word PONG. Then answer with exactly: DONE followed by a space and Nova's reply.", origin: "task")
                report["hubRun"] = describe(await finish(id))
                report["cards"] = .array(store.doc.cards.map { .string($0.title) })
            }

            // 2b. A Codex agent calls a team tool of its own.
            if let nova = store.doc.members.first(where: { $0.name == "Nova" }) {
                let id = workforce.engine.start(nova, input: "This is a wiring test. Add a board card titled \"Codex card\" with your board tool. Then answer with exactly the word ADDED.", origin: "task")
                report["codexRun"] = describe(await finish(id))
                report["cardsAfterCodex"] = .array(store.doc.cards.map { .string($0.title) })
            }

            // 3. The incoming webhook listener, called over HTTP like an outside service would.
            let port = 18_765
            store.settings.webhookPort = port
            store.settings.webhookListenerOn = true
            try? await Task.sleep(for: .seconds(1))
            if let nova = store.doc.members.first(where: { $0.name == "Nova" }), let hook = nova.webhooks.first {
                func post(_ bearer: String) async -> (Int, String) {
                    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/hooks/\(hook.id)")!)
                    request.httpMethod = "POST"
                    request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
                    request.httpBody = Data(#"{"event":"self-test"}"#.utf8)
                    guard let (data, response) = try? await URLSession.shared.data(for: request) else { return (0, "") }
                    return ((response as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
                }
                report["webhookWrongSecret"] = .number(Double(await post("wrong").0))
                let accepted = await post("self-test-secret")
                report["webhookStatus"] = .number(Double(accepted.0))
                if let id = (try? JSONValue.parse(Data(accepted.1.utf8)))?["runId"].stringValue {
                    report["webhookRun"] = describe(await finish(id))
                }
            }
            report["finished"] = true
            NSApp.terminate(nil)
        }
    }
}
#endif

@MainActor
extension AgentProfile {
    /// The name the team gives this agent ("承宇 Chengyu"), else its file's name.
    var teamName: String {
        Workforce.shared.store.doc.members.first { $0.claudeAgent == id }?.displayName ?? displayName
    }

    var teamInitials: String {
        Workforce.shared.store.doc.members.first { $0.claudeAgent == id }?.initials ?? initials
    }

    /// "承宇 Chengyu CSO": the name the owner sees on charts, headers and in the sidebar.
    var fullName: String { roleCode.map { "\(teamName) \($0)" } ?? teamName }
}
