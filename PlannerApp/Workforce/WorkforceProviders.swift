import Foundation

/// The network, behind a protocol so tests can script the answers.
protocol WFHTTP: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct WFURLSessionHTTP: WFHTTP {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 600
        configuration.timeoutIntervalForResource = 900
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await WFURLSessionHTTP.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw WFRunError.message("No answer from the server.") }
        return (data, http)
    }
}

enum WFRunError: LocalizedError, Equatable {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text } else { return nil } }
}

/// Where things are set (spec section 65). A Mac has the pages AI Providers and Company Setting in its sidebar; the
/// phone has one Settings page.
enum WFPlace {
    #if os(macOS)
    static let settings = "Company Setting"
    /// Where a key and the model of new agents are set.
    static let models = "AI Providers"
    /// Where the agents of this device are switched on and the data notice is agreed to.
    static let agents = "Company Setting ▸ Agents"
    #else
    static let settings = "Settings"
    static let models = "Settings ▸ AI models"
    static let agents = "Settings"
    #endif
    static let jobs = "Routines ▸ Scheduled Jobs"
    static let companyMemory = "Company ▸ Company Memory"
}

/// Signing in to a subscription from the app (spec section 64): the program's own sign-in, of which only the link and
/// the one-time code are read.
enum WFSignIn {
    static let minutes = 15
    static func arguments(_ kind: WFRunnerKind) -> [String] { kind == .claudeCode ? ["auth", "login"] : ["login", "--device-auth"] }

    /// Where each program's sign-in page may be. Any other link is not opened.
    static func hosts(_ kind: WFRunnerKind) -> Set<String> {
        kind == .claudeCode ? ["claude.ai", "claude.com", "platform.claude.com", "console.anthropic.com"] : ["auth.openai.com"]
    }

    /// The link and, for Codex, the one-time code in what the program has written so far. Empty until they are there.
    static func read(_ kind: WFRunnerKind, _ output: String) -> (url: String, code: String) {
        let text = output.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
        // Only a link with something after it: one still being written has nothing yet.
        let url = matches("https://[^\\s\"'<>]+(?=\\s)", in: text).first { found in
            guard let parts = URLComponents(string: found), parts.user == nil, parts.port == nil, let host = parts.host else { return false }
            return hosts(kind).contains(host)
        } ?? ""
        var code = ""
        if kind == .codex, let start = text.range(of: "one-time code", options: .caseInsensitive) {
            code = matches("(?m)^[ \\t]*[A-Z0-9]{4,8}-[A-Z0-9]{4,8}[ \\t]*\\r?$", in: String(text[start.upperBound...])).first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        return (url, code)
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    /// The code pasted from Claude's page, as it goes to the program, or nil when it is not one.
    static func pastedCode(_ text: String) -> String? {
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !code.isEmpty && code.count <= 2000 && code.rangeOfCharacter(from: .whitespacesAndNewlines) == nil ? code : nil
    }
    static let notACode = "That does not look like the code. Copy it again from the page."
    static let expired = "The code has expired. Try again."
    static func failed(_ kind: WFRunnerKind) -> String {
        "The sign-in did not finish. Try again, or run \(kind == .claudeCode ? "claude auth login" : "codex login") in a terminal."
    }
}

/// The model providers an agent can run on. Keys and base-URL overrides are kept per device.
enum WFProvider: String, CaseIterable, Identifiable, Sendable {
    case anthropic, openai, deepseek, glm, kimi, minimax, openrouter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .anthropic: return "Claude"
        case .openai: return "OpenAI"
        case .deepseek: return "DeepSeek"
        case .glm: return "GLM"
        case .kimi: return "Kimi"
        case .minimax: return "MiniMax"
        case .openrouter: return "OpenRouter"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .anthropic: return "https://api.anthropic.com"
        case .openai: return "https://api.openai.com/v1"
        case .deepseek: return "https://api.deepseek.com/v1"
        case .glm: return "https://api.z.ai/api/paas/v4"
        case .kimi: return "https://api.moonshot.ai/v1"
        case .minimax: return "https://api.minimax.io/v1"
        case .openrouter: return "https://openrouter.ai/api/v1"
        }
    }

    /// The provider's China endpoint, where it has one.
    var chinaBaseURL: String? {
        switch self {
        case .glm: return "https://open.bigmodel.cn/api/paas/v4"
        case .kimi: return "https://api.moonshot.cn/v1"
        case .minimax: return "https://api.minimaxi.com/v1"
        default: return nil
        }
    }

    /// The one-tap model choices (spec section 11), default first. "Load models" and a typed id
    /// stay for every provider; GLM, Kimi and OpenRouter have no built-in choices.
    /// MiniMax's are of spec section 64.
    var modelChoices: [(id: String, label: String)] {
        switch self {
        case .anthropic:
            return [("claude-haiku-5-5", "Claude Haiku 5.5"), ("claude-opus-5-6", "Claude Opus 5.6"),
                    ("claude-sonnet-5-6", "Claude Sonnet 5.6"), ("claude-fable-5-2", "Claude Fable 5.2")]
        case .openai:
            return [("gpt-6.2-sol", "GPT-6.2 Sol"), ("gpt-6.3-astra", "GPT-6.3 Astra"),
                    ("gpt-6.1-terra", "GPT-6.1 Terra"), ("gpt-6-luna", "GPT-6 Luna")]
        case .deepseek:
            return [("deepseek-flash", "DeepSeek V4.1 Flash (1214)"), ("deepseek-v4-pro", "DeepSeek V4 Pro")]
        case .minimax:
            return [("MiniMax-M4", "MiniMax M4"), ("MiniMax-M4-Highspeed", "MiniMax M4 Highspeed"), ("MiniMax-M3.1-Flash", "MiniMax M3.1 Flash")]
        case .glm, .kimi, .openrouter:
            return []
        }
    }

    var builtInModels: [String] { modelChoices.map(\.id) }

    /// The model an agent has after its provider changes to this one: kept when this provider
    /// lists it, else this provider's default, else empty.
    func model(keeping current: String) -> String {
        builtInModels.contains(current) ? current : (builtInModels.first ?? "")
    }

    /// "GPT-6.2 Sol" for a built-in choice, else the id as it is.
    func modelLabel(_ id: String) -> String { modelChoices.first { $0.id == id }?.label ?? id }

    static let efforts = ["", "low", "medium", "high", "xhigh", "max"]

    /// The providers Settings ▸ AI models shows first, in this order. The rest are under "More providers".
    static let mainProviders: [WFProvider] = [.anthropic, .openai, .deepseek]
    static var moreProviders: [WFProvider] { allCases.filter { !mainProviders.contains($0) } }

    /// The page "Get a key" opens in the browser.
    var keyURL: URL? {
        switch self {
        case .anthropic: return URL(string: "https://platform.claude.com/settings/keys")
        case .openai: return URL(string: "https://platform.openai.com/api-keys")
        case .deepseek: return URL(string: "https://platform.deepseek.com/api_keys")
        case .glm: return URL(string: "https://z.ai/manage-apikey/apikey-list")
        case .kimi: return URL(string: "https://platform.moonshot.ai/console/api-keys")
        case .openrouter: return URL(string: "https://openrouter.ai/settings/keys")
        case .minimax: return URL(string: "https://platform.minimax.io/user-center/basic-information/interface-key")
        }
    }

    /// Claude models that take the server-side refusal fallback.
    static let fallbackModels: Set<String> = [
        "claude-fable-5-2", "claude-fable-5-1", "claude-opus-5-6", "claude-opus-5-5", "claude-opus-5",
        "claude-sonnet-5-6", "claude-sonnet-5-5",
    ]
}

extension WFModelRef {
    /// The model a new agent starts on: this device's choice (Settings ▸ AI models) when it is
    /// usable, else the app's default (the same on every platform). Usable means a known provider
    /// and a model id of 1 to 200 characters after trimming. It has no effort.
    static func newAgent(provider: String, model: String) -> WFModelRef {
        var ref = WFModelRef()
        let id = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let known = WFProvider(rawValue: provider), (1...200).contains(id.count) else { return ref }
        ref.provider = known.rawValue
        ref.model = id
        return ref
    }

    /// "GPT-6.2 Sol" for a model choice, "GLM glm-5" for a typed id.
    var label: String {
        guard let known = WFProvider(rawValue: provider) else { return model }
        return known.builtInModels.contains(model) ? known.modelLabel(model) : "\(known.title) \(model)"
    }
}

/// One way to power the agents (spec section 50): a subscription, or an API key of one provider.
struct WFAIChoice: Identifiable, Hashable, Sendable {
    /// The runner of a subscription, or the provider of an API key.
    var id: String
    var title: String
    var about: String
    var runner: WFRunnerKind
    var provider: WFProvider
    /// The letter on its card.
    var mark: String

    private static func plan(_ runner: WFRunnerKind, _ provider: WFProvider, _ about: String, _ mark: String) -> WFAIChoice {
        WFAIChoice(id: runner.rawValue, title: runner.title, about: about, runner: runner, provider: provider, mark: mark)
    }
    private static func key(_ provider: WFProvider, _ mark: String, about: String = "Pay for what you use") -> WFAIChoice {
        WFAIChoice(id: provider.rawValue, title: "\(provider.title) API key", about: about, runner: .api, provider: provider, mark: mark)
    }

    /// In the order they are shown: each company's subscription beside its API key, then the other API keys.
    static let all = [
        plan(.claudeCode, .anthropic, "Your Claude plan, through Claude Code", "C"), key(.anthropic, "C"),
        plan(.codex, .openai, "Your ChatGPT plan, through Codex", "O"), key(.openai, "O"),
        key(.deepseek, "D"), key(.kimi, "K"), key(.glm, "G"),
        key(.minimax, "M", about: "Pay for what you use, or an M Plan Subscription Key"), key(.openrouter, "R"),
    ]
    static func named(_ id: String) -> WFAIChoice { all.first { $0.id == id } ?? all[0] }
}

/// What this device has for its agents: the choice of new agents, the keys that are set and the subscriptions that are signed in.
struct WFAISetup: Equatable, Sendable {
    var runner = WFRunnerKind.api
    /// What new agents start on. A subscription of another provider starts on its app's own default model.
    var model = WFModelRef()
    var keys: Set<WFProvider> = []
    var signedIn: Set<WFRunnerKind> = []

    var inUse: WFAIChoice { .named(runner == .api ? model.provider : runner.rawValue) }
    /// The model of the choice in use; empty when its app decides.
    var modelInUse: String { inUse.provider.rawValue == model.provider ? model.model : "" }
    func isReady(_ choice: WFAIChoice) -> Bool { choice.runner == .api ? keys.contains(choice.provider) : signedIn.contains(choice.runner) }

    /// The choice that is open when the page opens: the one in use when it works, else the first one that works, else the one in use.
    var toOpen: WFAIChoice { isReady(inUse) ? inUse : WFAIChoice.all.first(where: isReady) ?? inUse }

    /// The model stored when `choice` is connected while the one in use does not work, so that the agents can start.
    /// Nil when it is the one in use already (its model stays), when the one in use works, or when it has no built-in models.
    func modelOnConnect(_ choice: WFAIChoice) -> WFModelRef? {
        guard let first = choice.provider.builtInModels.first, choice != inUse, !isReady(inUse) else { return nil }
        return .newAgent(provider: choice.provider.rawValue, model: first)
    }

    /// "Claude subscription · Claude Haiku 5.5", "OpenAI subscription", "OpenAI · GPT-6.2 Sol".
    var label: String {
        let name = runner == .api ? inUse.provider.title : inUse.title
        return modelInUse.isEmpty ? name : "\(name) · \(inUse.provider.modelLabel(modelInUse))"
    }
}

extension WFProvider {
    /// The models to offer beside the built-in ones: the loaded ones that hold what is typed, and what is typed itself
    /// when no model has that name.
    func models(loaded: [String], typed: String) -> (more: [String], own: String) {
        let query = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var seen = Set(builtInModels)
        let more = loaded.filter { seen.insert($0).inserted && (query.isEmpty || $0.lowercased().contains(query)) }
        let known = (builtInModels + loaded).contains { $0.lowercased() == query }
        return (more, query.isEmpty || known ? "" : String(typed.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)))
    }
}

/// A tool as offered to a model.
struct WFToolSpec: Hashable, Sendable {
    var name: String
    var description: String
    var schema: JSONValue

    static func object(_ properties: [String: JSONValue], required: [String] = []) -> JSONValue {
        ["type": "object", "properties": .object(properties), "required": .strings(required)]
    }

    static func string(_ description: String) -> JSONValue { ["type": "string", "description": .string(description)] }
    static func integer(_ description: String) -> JSONValue { ["type": "integer", "description": .string(description)] }
}

struct WFToolCall: Hashable, Sendable {
    var id: String
    var name: String
    var input: JSONValue
    /// Set when the model's arguments were not valid JSON; the call is answered with this text.
    var parseError: String?
}

struct WFToolResult: Sendable {
    var call: WFToolCall
    var text: String
    var isError = false
    /// A picture the agent asked to see (spec section 57).
    var picture: WFPicture?
}

enum WFTurn: Equatable, Sendable {
    case toolCalls([WFToolCall], text: String)
    case answer(String)
}

/// One conversation with a model, in that provider's own message format. The engine asks for the
/// next turn, runs any tool calls, hands the results back, and repeats.
protocol WFConversation: AnyObject {
    /// The tokens of the turns so far.
    var usage: WFUsageCount { get }
    func next() async throws -> WFTurn
    func addToolResults(_ results: [WFToolResult])
}

struct WFModelRequest: Sendable {
    var provider: WFProvider
    var model: String
    var effort: String
    var baseURL: String
    var apiKey: String
    var system: String
    var input: String
    var tools: [WFToolSpec]
}

/// The tokens one run used, added up over its calls to the model (spec section 61).
final class WFUsageCount: @unchecked Sendable {
    private(set) var tokensIn = 0, tokensOut = 0
    private(set) var reported = false

    func add(in input: Int, out output: Int) {
        tokensIn += max(0, input)
        tokensOut += max(0, output)
        reported = true
    }

    /// Claude's `usage`: what was written to and read from the cache is input too.
    func add(claude usage: JSONValue) {
        guard usage.objectValue != nil else { return }
        add(in: ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"].reduce(0) { $0 + (usage[$1].intValue ?? 0) },
            out: usage["output_tokens"].intValue ?? 0)
    }

    /// The `usage` of an OpenAI-style answer. Codex names the two as Claude does.
    func add(openAI usage: JSONValue) {
        guard usage.objectValue != nil else { return }
        add(in: usage["prompt_tokens"].intValue ?? usage["input_tokens"].intValue ?? 0,
            out: usage["completion_tokens"].intValue ?? usage["output_tokens"].intValue ?? 0)
    }

    func keep(in run: inout WFRun) {
        guard reported else { return }
        run.tokensIn = tokensIn
        run.tokensOut = tokensOut
    }
}

enum WFProviderClient {
    static func conversation(_ request: WFModelRequest, http: WFHTTP) -> WFConversation {
        request.provider == .anthropic ? AnthropicConversation(request, http: http) : OpenAIConversation(request, http: http)
    }

    /// The provider's model ids, sorted.
    static func models(provider: WFProvider, baseURL: String, apiKey: String, http: WFHTTP) async throws -> [String] {
        let path = provider == .anthropic ? "/v1/models?limit=1000" : "/models"
        guard let url = URL(string: trimmed(baseURL) + path) else { throw WFRunError.message("The base URL is not valid.") }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        authorize(&request, provider: provider, apiKey: apiKey)
        let (data, response) = try await http.send(request)
        try check(provider, data, response)
        let ids = (try? JSONValue.parse(data))?["data"].arrayValue?.compactMap { $0["id"].stringValue } ?? []
        return Array(Set(ids)).sorted()
    }

    /// "Test key": asks for the model list and says in plain words whether the key works.
    static func testKey(provider: WFProvider, baseURL: String, apiKey: String, http: WFHTTP) async -> (works: Bool, message: String) {
        do {
            let found = try await models(provider: provider, baseURL: baseURL, apiKey: apiKey, http: http)
            return (true, "The key works. \(found.count) model\(found.count == 1 ? "" : "s") available.")
        } catch let error as WFRunError {
            let detail = (error.errorDescription ?? "").replacingOccurrences(of: keyHint, with: "")
            return (false, "The key did not work. \(detail)")
        } catch {
            let detail = await WorkforceEngine.text(of: error)
            return (false, "The key could not be tested. \(detail)")
        }
    }

    static let keyHint = " Check the API key in \(WFPlace.models)."

    static func trimmed(_ baseURL: String) -> String {
        var text = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    static func authorize(_ request: inout URLRequest, provider: WFProvider, apiKey: String) {
        if provider == .anthropic {
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        } else {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
    }

    /// Turns a failed answer into "<Provider> <status>: <the API's message>". Never includes the key.
    static func check(_ provider: WFProvider, _ data: Data, _ response: HTTPURLResponse) throws {
        guard !(200..<300).contains(response.statusCode) else { return }
        let body = try? JSONValue.parse(data)
        var detail = body?["error"]["message"].stringValue ?? body?["error"].stringValue ?? body?["message"].stringValue
            ?? String(decoding: data.prefix(300), as: UTF8.self)
        detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = "\(provider.title) \(response.statusCode)" + (detail.isEmpty ? "" : ": \(detail)")
        if response.statusCode == 401 || response.statusCode == 403 {
            text += keyHint
        }
        throw WFRunError.message(text)
    }

    static func post(_ url: URL, body: JSONValue, provider: WFProvider, apiKey: String,
                     headers: [String: String] = [:], http: WFHTTP) async throws -> (JSONValue, HTTPURLResponse, Data) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        authorize(&request, provider: provider, apiKey: apiKey)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = body.data()
        let (data, response) = try await http.send(request)
        return ((try? JSONValue.parse(data)) ?? .null, response, data)
    }
}

/// OpenAI chat completions, which DeepSeek, GLM, Kimi and OpenRouter also speak.
final class OpenAIConversation: WFConversation {
    private let request: WFModelRequest
    private let http: WFHTTP
    private var messages: [JSONValue]
    private var pending: [WFToolCall] = []
    /// Where the messages that carry pictures are, and whether the model refused them. A tool's message can hold only text.
    private var pictures: [Int] = []
    private var noPictures = false
    let usage = WFUsageCount()

    init(_ request: WFModelRequest, http: WFHTTP) {
        self.request = request
        self.http = http
        messages = [["role": "system", "content": .string(request.system)], ["role": "user", "content": .string(request.input)]]
    }

    private func body(_ messages: [JSONValue]) -> JSONValue {
        var body: JSONValue = ["model": .string(request.model), "messages": .array(messages)]
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map {
                ["type": "function",
                 "function": ["name": .string($0.name), "description": .string($0.description), "parameters": $0.schema]]
            })
        }
        return body
    }

    func next() async throws -> WFTurn {
        guard let url = URL(string: WFProviderClient.trimmed(request.baseURL) + "/chat/completions") else {
            throw WFRunError.message("The \(request.provider.title) base URL is not valid.")
        }
        var (json, response, data) = try await WFProviderClient.post(url, body: body(messages), provider: request.provider,
                                                                     apiKey: request.apiKey, http: http)
        // Some providers want their reasoning text back, others refuse it: if this one refuses, drop it once.
        if response.statusCode == 400, String(decoding: data, as: UTF8.self).contains("reasoning_content") {
            let stripped = messages.map { message -> JSONValue in
                guard message["role"].stringValue == "assistant", var object = message.objectValue else { return message }
                object.removeValue(forKey: "reasoning_content")
                return .object(object)
            }
            (json, response, data) = try await WFProviderClient.post(url, body: body(stripped), provider: request.provider,
                                                                     apiKey: request.apiKey, http: http)
            if (200..<300).contains(response.statusCode) { messages = stripped }
        }
        // Not every model can look at a picture: ask once more without them.
        if (400..<500).contains(response.statusCode), ![401, 403, 408, 429].contains(response.statusCode), !pictures.isEmpty, !noPictures {
            noPictures = true
            for index in pictures { messages[index] = ["role": "user", "content": .string(WFFiles.noPictures)] }
            (json, response, data) = try await WFProviderClient.post(url, body: body(messages), provider: request.provider,
                                                                     apiKey: request.apiKey, http: http)
        }
        try WFProviderClient.check(request.provider, data, response)
        usage.add(openAI: json["usage"])
        let message = json["choices"].arrayValue?.first?["message"] ?? .null
        guard message.objectValue != nil else {
            throw WFRunError.message("\(request.provider.title) sent an answer this app could not read.")
        }
        // Keep the assistant message exactly as it came, unknown fields included.
        messages.append(message)
        let text = message["content"].stringValue ?? ""
        let calls = (message["tool_calls"].arrayValue ?? []).enumerated().map { index, call -> WFToolCall in
            let name = call["function"]["name"].stringValue ?? ""
            let id = call["id"].stringValue ?? "call_\(index)"
            let arguments = call["function"]["arguments"].stringValue ?? ""
            if arguments.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return WFToolCall(id: id, name: name, input: [:])
            }
            if let input = try? JSONValue.parse(arguments), input.objectValue != nil {
                return WFToolCall(id: id, name: name, input: input)
            }
            return WFToolCall(id: id, name: name, input: [:], parseError: "The arguments were not valid JSON: \(arguments.prefix(200))")
        }
        if calls.isEmpty { return .answer(text) }
        pending = calls
        return .toolCalls(calls, text: text)
    }

    func addToolResults(_ results: [WFToolResult]) {
        for result in results {
            messages.append(["role": "tool", "tool_call_id": .string(result.call.id), "content": .string(result.text)])
        }
        let shown = results.compactMap { result in result.picture.map { (result.text, $0) } }
        if !shown.isEmpty {
            if !noPictures { pictures.append(messages.count) }
            messages.append(["role": "user", "content": noPictures ? .string(WFFiles.noPictures) : .array(shown.flatMap { text, picture -> [JSONValue] in
                [["type": "text", "text": .string(text)], ["type": "image_url", "image_url": ["url": .string("data:\(picture.mime);base64,\(picture.data)")]]]
            })])
        }
        pending = []
    }
}

/// The Claude Messages API.
final class AnthropicConversation: WFConversation {
    private let request: WFModelRequest
    private let http: WFHTTP
    private var messages: [JSONValue]
    let usage = WFUsageCount()

    init(_ request: WFModelRequest, http: WFHTTP) {
        self.request = request
        self.http = http
        messages = [["role": "user", "content": .string(request.input)]]
    }

    func next() async throws -> WFTurn {
        guard let url = URL(string: WFProviderClient.trimmed(request.baseURL) + "/v1/messages") else {
            throw WFRunError.message("The Claude base URL is not valid.")
        }
        var body: JSONValue = ["model": .string(request.model), "max_tokens": 16_000, "system": .string(request.system),
                               "messages": .array(messages)]
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map {
                ["name": .string($0.name), "description": .string($0.description), "input_schema": $0.schema]
            })
        }
        if !request.effort.isEmpty { body["output_config"] = ["effort": .string(request.effort)] }
        var headers: [String: String] = [:]
        if WFProvider.fallbackModels.contains(request.model) {
            // If the model declines on policy grounds, the API retries on its fallback model in the same call.
            headers["anthropic-beta"] = "server-side-fallback-2026-07-01"
            body["fallbacks"] = "default"
        }
        let (json, response, data) = try await WFProviderClient.post(url, body: body, provider: .anthropic,
                                                                     apiKey: request.apiKey, headers: headers, http: http)
        try WFProviderClient.check(.anthropic, data, response)
        usage.add(claude: json["usage"])
        let content = json["content"].arrayValue ?? []
        let text = content.filter { $0["type"].stringValue == "text" }.compactMap { $0["text"].stringValue }
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
        switch json["stop_reason"].stringValue {
        case "tool_use":
            // The whole content array goes back unchanged, thinking blocks included.
            messages.append(["role": "assistant", "content": .array(content)])
            let calls = content.filter { $0["type"].stringValue == "tool_use" }.map {
                WFToolCall(id: $0["id"].stringValue ?? "", name: $0["name"].stringValue ?? "",
                           input: $0["input"].objectValue == nil ? [:] : $0["input"])
            }
            return .toolCalls(calls, text: text)
        case "refusal":
            throw WFRunError.message("The model declined this request.")
        case "max_tokens":
            return .answer(text.isEmpty ? "(cut off at the length limit)" : text + "\n\n(cut off at the length limit)")
        default:
            return .answer(text)
        }
    }

    func addToolResults(_ results: [WFToolResult]) {
        // Every result for one assistant turn goes back in a single user message.
        messages.append(["role": "user", "content": .array(results.map { result -> JSONValue in
            let content: JSONValue = result.picture.map { picture in
                [["type": "text", "text": .string(result.text)],
                 ["type": "image", "source": ["type": "base64", "media_type": .string(picture.mime), "data": .string(picture.data)]]]
            } ?? .string(result.text)
            return ["type": "tool_result", "tool_use_id": .string(result.call.id), "content": content, "is_error": .bool(result.isError)]
        })])
    }
}
