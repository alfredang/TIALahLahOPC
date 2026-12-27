import Foundation

/// One Telegram bot. Its token is part of every address, so an address never goes into a message or a log.
struct TelegramBot {
    var token: String

    struct Problem: LocalizedError {
        var code: Int
        var text: String
        var errorDescription: String? { text }
    }

    struct Update {
        var id: Int64
        var chatId: Int64
        var isPrivate: Bool
        var userId: Int64
        var name: String
        var text = ""
        /// Telegram's id and the name of a picture or file that came along.
        var file: (id: String, name: String)?
        /// Something this app cannot read, such as a voice message.
        var isOther = false
        /// A pressed button: its id and what it says.
        var button: (id: String, data: String)?
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 75
        return URLSession(configuration: configuration)
    }()

    @discardableResult
    func call(_ method: String, _ parameters: JSONValue = [:]) async throws -> JSONValue {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/\(method)"), !token.contains("/") else {
            throw Problem(code: 401, text: "This is not a bot token. BotFather gives one like 123456:ABC-DEF….")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = parameters.data()
        let data = try await Self.session.data(for: request).0
        let answer = (try? JSONValue.parse(data)) ?? .null
        guard answer["ok"].boolValue == true else {
            let code = answer["error_code"].intValue ?? 0
            throw Problem(code: code, text: code == 401 || code == 404 ? "Telegram does not know this token. Copy it again from BotFather." : "Telegram: \(answer["description"].stringValue ?? "no answer")")
        }
        return answer["result"]
    }

    /// Waits up to 50 seconds for something new.
    func updates(from offset: Int64) async throws -> [Update] {
        let list = try await call("getUpdates", ["offset": .number(Double(offset)), "timeout": 50, "allowed_updates": ["message", "callback_query"]])
        return (list.arrayValue ?? []).compactMap(Self.update)
    }

    static func update(_ item: JSONValue) -> Update? {
        func number(_ value: JSONValue) -> Int64 { value.doubleValue.map { Int64($0) } ?? 0 }
        let pressed = item["callback_query"], message = pressed.isNull ? item["message"] : pressed["message"]
        let from = pressed.isNull ? message["from"] : pressed["from"]
        guard item["update_id"].doubleValue != nil else { return nil }
        var update = Update(id: number(item["update_id"]), chatId: number(message["chat"]["id"]), isPrivate: message["chat"]["type"].stringValue == "private",
                            userId: number(from["id"]), name: from["first_name"].stringValue ?? "")
        if let id = pressed["id"].stringValue {
            update.button = (id, pressed["data"].stringValue ?? "")
            return update
        }
        update.text = message["text"].stringValue ?? message["caption"].stringValue ?? ""
        if let photo = message["photo"].arrayValue?.last?["file_id"].stringValue {
            update.file = (photo, "photo.jpg")
        } else if let document = message["document"]["file_id"].stringValue {
            update.file = (document, message["document"]["file_name"].stringValue ?? "file")
        } else { update.isOther = update.text.isEmpty }
        return update
    }

    /// Fetches a picture or file. Telegram gives a bot files up to 20 MB.
    func download(_ file: (id: String, name: String)) async throws -> URL {
        guard let path = try await call("getFile", ["file_id": .string(file.id)])["file_path"].stringValue,
              let url = URL(string: "https://api.telegram.org/file/bot\(token)/\(path)") else { throw Problem(code: 0, text: "Telegram did not give the file.") }
        let data = try await Self.session.data(from: url).0
        let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        // Only the last part of the name the sender chose.
        let name = (file.name as NSString).lastPathComponent
        let copy = place.appendingPathComponent(name.isEmpty || name.hasPrefix(".") ? "file" : name)
        try data.write(to: copy)
        return copy
    }

    /// Sends a message in as many parts as it needs. Returns the id of the last one.
    @discardableResult
    func send(_ text: String, to chat: Int64, buttons: [(title: String, data: String)] = []) async throws -> Int64 {
        var last: Int64 = 0
        let parts = ChannelText.parts(text, limit: 3_500)
        for (index, part) in parts.enumerated() {
            var message: [String: JSONValue] = ["chat_id": .number(Double(chat)), "link_preview_options": ["is_disabled": true]]
            if index == parts.count - 1, !buttons.isEmpty {
                message["reply_markup"] = ["inline_keyboard": .array([.array(buttons.map { ["text": .string($0.title), "callback_data": .string($0.data)] })])]
            }
            let sent: JSONValue
            do {
                sent = try await call("sendMessage", .object(message.merging(["text": .string(ChannelText.telegram(part)), "parse_mode": "HTML"]) { $1 }))
            } catch let problem as Problem where problem.code == 400 {
                // Formatting Telegram will not take: the same words without it.
                sent = try await call("sendMessage", .object(message.merging(["text": .string(part)]) { $1 }))
            }
            last = sent["message_id"].doubleValue.map { Int64($0) } ?? 0
        }
        return last
    }
}

/// An agent's Markdown, as chat apps show it.
enum ChannelText {
    /// Splits at paragraphs, then lines, so that no part is longer than the limit.
    static func parts(_ text: String, limit: Int) -> [String] {
        var parts: [String] = [], rest = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        while rest.count > limit {
            let head = rest.prefix(limit)
            let cut = [head.range(of: "\n\n", options: .backwards), head.range(of: "\n", options: .backwards), head.range(of: " ", options: .backwards)]
                .compactMap { $0 }.first { head.distance(from: head.startIndex, to: $0.lowerBound) > limit / 3 }
            let end = cut?.lowerBound ?? head.endIndex
            parts.append(String(rest[..<end]))
            rest = rest[(cut?.upperBound ?? end)...]
        }
        if !rest.isEmpty || parts.isEmpty { parts.append(rest.isEmpty ? "(no answer)" : String(rest)) }
        return parts
    }

    private static func replace(_ text: String, _ pattern: String, _ template: String) -> String {
        text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }

    /// Telegram's few HTML tags.
    static func telegram(_ text: String) -> String {
        let safe = text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        // Every other piece is a code block; one that was not closed is ordinary text.
        let pieces = safe.components(separatedBy: "```")
        return pieces.enumerated().map { index, piece in
            if index % 2 == 1, index < pieces.count - 1 { return "<pre>" + replace(piece, #"^[A-Za-z0-9+-]*\n"#, "") + "</pre>" }
            var line = replace(piece, #"(?m)^#{1,6}[ \t]+(.+?)[ \t]*$"#, "**$1**")
            line = replace(line, #"(?m)^([ \t]*)[*-][ \t]+"#, "$1• ")
            line = replace(line, #"\[([^\]\n]+)\]\((https?://[^)\s"]+)\)"#, #"<a href="$2">$1</a>"#)
            line = replace(line, #"`([^`\n]+)`"#, "<code>$1</code>")
            return replace(line, #"\*\*+([^*\n]+?)\*\*+"#, "<b>$1</b>")
        }.joined()
    }

    static func whatsApp(_ text: String) -> String {
        var text = replace(text, #"(?m)^#{1,6}[ \t]+(.+?)[ \t]*$"#, "**$1**")
        text = replace(text, #"(?m)^([ \t]*)[*-][ \t]+"#, "$1• ")
        text = replace(text, #"\[([^\]\n]+)\]\((https?://[^)\s]+)\)"#, "$1 ($2)")
        return replace(text, #"\*\*+([^*\n]+?)\*\*+"#, "*$1*")
    }
}
