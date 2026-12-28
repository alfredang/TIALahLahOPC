import Foundation

/// One shared bot, connected (spec section 28). It listens until its task is cancelled and sends answers.
@MainActor
protocol SharedLink: AnyObject {
    /// Runs until cancelled. Calls `ready` once the service has accepted the sign-in. Throws when the connection ends.
    func listen(ready: @escaping () -> Void, onMessage: @escaping (ChannelMessage) -> Void) async throws
    func send(_ text: String, to address: String) async throws
}

enum SharedLinks {
    @MainActor static func make(_ kind: SharedChannelKind, _ values: [String: String]) -> SharedLink {
        func value(_ key: String) -> String { (values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func server() -> String {
            var address = value("server")
            while address.hasSuffix("/") { address.removeLast() }
            return address.contains("://") ? address : "https://" + address
        }
        switch kind {
        case .discord: return DiscordLink(token: value("token"))
        case .slack: return SlackLink(app: value("app"), bot: value("bot"))
        case .matrix: return MatrixLink(server: server(), token: value("token"))
        case .mattermost: return MattermostLink(server: server(), token: value("token"))
        case .signal: return SignalLink(number: value("number"))
        }
    }
}

private enum ChannelWeb {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        return URLSession(configuration: configuration)
    }()

    /// One call. A 401 or 403 is final: the token is wrong.
    @discardableResult
    static func call(_ method: String, _ address: String, headers: [String: String] = [:], body: JSONValue? = nil, service: String) async throws -> JSONValue {
        guard let url = URL(string: address), url.scheme == "https" || url.host == "localhost" || url.host == "127.0.0.1" else {
            throw ChannelProblem(text: "The address must start with https://.", isFinal: true)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body.data()
        }
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw ChannelProblem(text: "\(service) does not accept this token. Copy it again.", isFinal: true) }
        guard (200..<300).contains(code) else { throw ChannelProblem(text: "\(service) answered with an error (\(code)).") }
        return (try? JSONValue.parse(data)) ?? .null
    }

    /// A web socket's messages as JSON, until it closes or the task is cancelled.
    static func read(_ socket: URLSessionWebSocketTask, _ each: (JSONValue) async throws -> Void) async throws {
        socket.resume()
        try await withTaskCancellationHandler {
            while !Task.isCancelled {
                let value: JSONValue
                switch try await socket.receive() {
                case .string(let text): value = (try? JSONValue.parse(text)) ?? .null
                case .data(let data): value = (try? JSONValue.parse(data)) ?? .null
                @unknown default: value = .null
                }
                try await each(value)
            }
        } onCancel: { socket.cancel(with: .goingAway, reason: nil) }
    }

    static func socket(_ address: String, headers: [String: String] = [:]) throws -> URLSessionWebSocketTask {
        guard let url = URL(string: address) else { throw ChannelProblem(text: "The address is not a web address.", isFinal: true) }
        var request = URLRequest(url: url)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return session.webSocketTask(with: request)
    }
}

@MainActor
private final class DiscordLink: SharedLink {
    let token: String
    init(token: String) { self.token = token }

    func listen(ready: @escaping () -> Void, onMessage: @escaping (ChannelMessage) -> Void) async throws {
        let socket = try ChannelWeb.socket("wss://gateway.discord.gg/?v=10&encoding=json")
        var me = "", sequence = JSONValue.null, beat: Task<Void, Never>?
        defer { beat?.cancel() }
        do {
            try await ChannelWeb.read(socket) { event in
                if !event["s"].isNull { sequence = event["s"] }
                switch event["op"].intValue {
                case 10:
                    let every = (event["d"]["heartbeat_interval"].doubleValue ?? 41_250) / 1_000
                    beat = Task {
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .seconds(every))
                            try? await socket.send(.string(JSONValue.object(["op": 1, "d": sequence]).text()))
                        }
                    }
                    // Direct messages only (1 << 12): their text needs no privileged intent.
                    let identify: JSONValue = ["op": 2, "d": ["token": .string(self.token), "intents": 4_096, "properties": ["os": "macos", "browser": "lahlah-opc", "device": "lahlah-opc"]]]
                    try await socket.send(.string(identify.text()))
                case 0:
                    if event["t"].stringValue == "READY" { me = event["d"]["user"]["id"].stringValue ?? ""; ready() }
                    if event["t"].stringValue == "MESSAGE_CREATE", let message = ChannelParse.discord(event["d"], me: me) { onMessage(message) }
                case 7, 9: throw ChannelProblem(text: "Discord asked to connect again.")
                default: break
                }
            }
        } catch {
            // 4004: the token is wrong. 4014: an intent that is not allowed.
            if socket.closeCode.rawValue == 4_004 { throw ChannelProblem(text: "Discord does not accept this token. Copy it again from the Bot page.", isFinal: true) }
            throw error
        }
    }

    func send(_ text: String, to address: String) async throws {
        for part in ChannelParse.parts(text, limit: SharedChannelKind.discord.limit) {
            try await ChannelWeb.call("POST", "https://discord.com/api/v10/channels/\(address)/messages", headers: ["Authorization": "Bot \(token)"], body: ["content": .string(part)], service: "Discord")
        }
    }
}

@MainActor
private final class SlackLink: SharedLink {
    let app: String, bot: String
    init(app: String, bot: String) { (self.app, self.bot) = (app, bot) }

    private func call(_ method: String, token: String, _ body: JSONValue = [:]) async throws -> JSONValue {
        let answer = try await ChannelWeb.call("POST", "https://slack.com/api/\(method)", headers: ["Authorization": "Bearer \(token)"], body: body, service: "Slack")
        guard answer["ok"].boolValue == true else {
            let problem = answer["error"].stringValue ?? "no answer"
            throw ChannelProblem(text: "Slack: \(problem)", isFinal: ["invalid_auth", "not_authed", "account_inactive", "token_revoked", "not_allowed_token_type"].contains(problem))
        }
        return answer
    }

    func listen(ready: @escaping () -> Void, onMessage: @escaping (ChannelMessage) -> Void) async throws {
        _ = try await call("auth.test", token: bot)
        guard let address = try await call("apps.connections.open", token: app)["url"].stringValue else { throw ChannelProblem(text: "Slack gave no connection. Is Socket Mode on?") }
        let socket = try ChannelWeb.socket(address)
        try await ChannelWeb.read(socket) { event in
            // Every event is confirmed, or Slack sends it again.
            if let id = event["envelope_id"].stringValue { try await socket.send(.string(JSONValue.object(["envelope_id": .string(id)]).text())) }
            switch event["type"].stringValue {
            case "hello": ready()
            case "disconnect": throw ChannelProblem(text: "Slack asked to connect again.")
            case "events_api": if let message = ChannelParse.slack(event["payload"]["event"]) { onMessage(message) }
            default: break
            }
        }
    }

    func send(_ text: String, to address: String) async throws {
        for part in ChannelParse.parts(text, limit: SharedChannelKind.slack.limit) { _ = try await call("chat.postMessage", token: bot, ["channel": .string(address), "text": .string(part)]) }
    }
}

@MainActor
private final class MattermostLink: SharedLink {
    let server: String, token: String
    init(server: String, token: String) { (self.server, self.token) = (server, token) }
    private var headers: [String: String] { ["Authorization": "Bearer \(token)"] }

    func listen(ready: @escaping () -> Void, onMessage: @escaping (ChannelMessage) -> Void) async throws {
        guard let me = try await ChannelWeb.call("GET", "\(server)/api/v4/users/me", headers: headers, service: "Mattermost")["id"].stringValue else {
            throw ChannelProblem(text: "This is not a Mattermost server, or the token is not a bot's.", isFinal: true)
        }
        let socket = try ChannelWeb.socket(server.replacingOccurrences(of: "https://", with: "wss://").replacingOccurrences(of: "http://", with: "ws://") + "/api/v4/websocket", headers: headers)
        try await ChannelWeb.read(socket) { event in
            if event["event"].stringValue == "hello" { ready() }
            if let message = ChannelParse.mattermost(event, me: me) { onMessage(message) }
        }
    }

    func send(_ text: String, to address: String) async throws {
        for part in ChannelParse.parts(text, limit: SharedChannelKind.mattermost.limit) {
            try await ChannelWeb.call("POST", "\(server)/api/v4/posts", headers: headers, body: ["channel_id": .string(address), "message": .string(part)], service: "Mattermost")
        }
    }
}

@MainActor
private final class MatrixLink: SharedLink {
    let server: String, token: String
    init(server: String, token: String) { (self.server, self.token) = (server, token) }
    private var headers: [String: String] { ["Authorization": "Bearer \(token)"] }
    private func path(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? text }

    func listen(ready: @escaping () -> Void, onMessage: @escaping (ChannelMessage) -> Void) async throws {
        guard let me = try await ChannelWeb.call("GET", "\(server)/_matrix/client/v3/account/whoami", headers: headers, service: "Matrix")["user_id"].stringValue else {
            throw ChannelProblem(text: "This is not a Matrix homeserver, or the token is not an account's.", isFinal: true)
        }
        // What was said before now is not answered.
        var since = ChannelParse.matrix(try await ChannelWeb.call("GET", "\(server)/_matrix/client/v3/sync?timeout=0", headers: headers, service: "Matrix"), me: me).next
        ready()
        while !Task.isCancelled {
            let sync = ChannelParse.matrix(try await ChannelWeb.call("GET", "\(server)/_matrix/client/v3/sync?timeout=30000&since=\(path(since ?? ""))", headers: headers, service: "Matrix"), me: me)
            since = sync.next ?? since
            for room in sync.invites { _ = try? await ChannelWeb.call("POST", "\(server)/_matrix/client/v3/join/\(path(room))", headers: headers, body: [:], service: "Matrix") }
            for message in sync.messages {
                // A room of two: the bot and one other. In a larger room others would read the answers.
                let members = try? await ChannelWeb.call("GET", "\(server)/_matrix/client/v3/rooms/\(path(message.address))/joined_members", headers: headers, service: "Matrix")
                if members?["joined"].objectValue?.count == 2 { onMessage(message) }
            }
        }
    }

    func send(_ text: String, to address: String) async throws {
        for part in ChannelParse.parts(text, limit: SharedChannelKind.matrix.limit) {
            try await ChannelWeb.call("PUT", "\(server)/_matrix/client/v3/rooms/\(path(address))/send/m.room.message/\(UUID().uuidString)", headers: headers,
                                      body: ["msgtype": "m.text", "body": .string(part)], service: "Matrix")
        }
    }
}

/// Signal through the program signal-cli, which the owner installs and registers.
@MainActor
private final class SignalLink: SharedLink {
    let number: String
    private var process: LineProcess?
    init(number: String) { self.number = number }

    func listen(ready: @escaping () -> Void, onMessage: @escaping (ChannelMessage) -> Void) async throws {
        guard number.hasPrefix("+"), number.dropFirst().allSatisfy(\.isNumber), number.count >= 8 else {
            throw ChannelProblem(text: "Give the bot's number with its country code, such as +6591234567.", isFinal: true)
        }
        let ended = AsyncStream<Void>.makeStream()
        let process = LineProcess(onLine: { line in if let message = ChannelParse.signal(line) { onMessage(message) } }, onEnd: { ended.continuation.finish() })
        do { try process.start(["signal-cli", "-a", number, "jsonRpc"]) } catch {
            throw ChannelProblem(text: "signal-cli did not start. Install it with: brew install signal-cli", isFinal: true)
        }
        self.process = process
        defer { process.stop(); self.process = nil }
        // It prints nothing when it starts well; a program that is still there after two seconds has signed in.
        let started = Task { try? await Task.sleep(for: .seconds(2)); if process.isRunning { ready() } }
        defer { started.cancel() }
        await withTaskCancellationHandler { for await _ in ended.stream {} } onCancel: { ended.continuation.finish() }
        if !Task.isCancelled {
            let said = process.complaint.suffix(300)
            throw ChannelProblem(text: said.isEmpty ? "signal-cli ended. Is it installed, and is \(number) registered with it?" : "signal-cli: \(said)",
                                 isFinal: said.contains("not registered") || said.contains("command not found"))
        }
    }

    func send(_ text: String, to address: String) async throws {
        guard let process, process.isRunning else { throw ChannelProblem(text: "Signal is not connected.") }
        for part in ChannelParse.parts(text, limit: SharedChannelKind.signal.limit) {
            process.send(["jsonrpc": "2.0", "method": "send", "id": .string(UUID().uuidString), "params": ["recipient": [.string(address)], "message": .string(part)]])
        }
    }
}
