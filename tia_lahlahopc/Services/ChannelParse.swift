import Foundation

/// The chat services the agents share one bot on (spec section 28). Every one connects outwards from this Mac.
enum SharedChannelKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case discord, slack, matrix, mattermost, signal

    struct Field: Identifiable { var id: String; var label: String; var hint: String; var isSecret = true }

    var id: String { rawValue }
    var title: String { self == .mattermost ? "Mattermost" : rawValue.capitalized }
    /// The longest message the service takes.
    var limit: Int { self == .discord ? 2_000 : 4_000 }

    var fields: [Field] {
        switch self {
        case .discord: [Field(id: "token", label: "Bot token", hint: "From the Bot page of your application")]
        case .slack: [Field(id: "app", label: "App-level token", hint: "xapp-…, with connections:write"), Field(id: "bot", label: "Bot token", hint: "xoxb-…")]
        case .matrix: [Field(id: "server", label: "Homeserver address", hint: "https://matrix.org", isSecret: false), Field(id: "token", label: "Access token", hint: "The bot account's access token")]
        case .mattermost: [Field(id: "server", label: "Server address", hint: "https://chat.example.com", isSecret: false), Field(id: "token", label: "Bot access token", hint: "From Integrations, Bot Accounts")]
        case .signal: [Field(id: "number", label: "The bot's phone number", hint: "+6591234567", isSecret: false)]
        }
    }

    /// How the CEO makes the bot, in one paragraph.
    var setup: String {
        switch self {
        case .discord: "Make an application at discord.com/developers, add a bot to it and copy its token. Invite the bot to a server you are in, so that you can write to it directly. It answers direct messages only."
        case .slack: "Make an app at api.slack.com/apps. Turn on Socket Mode (this gives the app-level token), subscribe to the bot event message.im, give it the scopes chat:write and im:history, and install it to your workspace (this gives the bot token). Then open the app's Messages tab in Slack."
        case .matrix: "Make an account for the bot on your homeserver and copy its access token (in Element: Settings, Help and About, Advanced). Then start a chat with the bot's account; it joins by itself. It answers only in a room of two."
        case .mattermost: "Ask your Mattermost admin for a bot account, or make one under Integrations, Bot Accounts, and copy its token. Then send the bot a direct message."
        case .signal: "Install signal-cli (brew install signal-cli) and register or link a number for the bot with it. A spare number is best. Then write to that number from your own Signal."
        }
    }
}

/// The services that deliver messages only to a public web address, which a desk computer does not have.
enum WebhookOnlyChannels {
    static let names = ["LINE", "Microsoft Teams", "Google Chat", "Messenger", "WeCom", "Feishu", "Zalo", "SMS"]
}

/// A direct message that came in.
struct ChannelMessage: Equatable, Sendable {
    /// Who wrote it: their id in the service.
    var from: String
    /// Where the answer goes.
    var address: String
    var text: String
    var name = ""
}

struct ChannelProblem: LocalizedError {
    var text: String
    /// Trying again will not help: the token is wrong, or a program is missing.
    var isFinal = false
    var errorDescription: String? { text }
}

/// What each service sends, read into a message. Nothing here touches the network.
enum ChannelParse {
    /// A text in parts the service takes, cut at line ends where it can. The parts joined are the text.
    static func parts(_ text: String, limit: Int) -> [String] {
        var parts: [String] = [], rest = Substring(text)
        while rest.count > limit {
            let piece = rest.prefix(limit)
            let cut = piece.lastIndex(of: "\n").map { rest.index(after: $0) } ?? piece.endIndex
            parts.append(String(rest[..<cut]))
            rest = rest[cut...]
        }
        if !rest.isEmpty || parts.isEmpty { parts.append(String(rest)) }
        return parts
    }

    /// A Discord gateway event's `d` of `MESSAGE_CREATE`.
    static func discord(_ message: JSONValue, me: String) -> ChannelMessage? {
        let author = message["author"]
        guard message["guild_id"].stringValue == nil, author["bot"].boolValue != true, let from = author["id"].stringValue, from != me,
              let channel = message["channel_id"].stringValue, let text = message["content"].stringValue else { return nil }
        return ChannelMessage(from: from, address: channel, text: text, name: author["global_name"].stringValue ?? author["username"].stringValue ?? "")
    }

    /// The `event` of a Slack Events API payload.
    static func slack(_ event: JSONValue) -> ChannelMessage? {
        guard event["type"].stringValue == "message", event["channel_type"].stringValue == "im", event["bot_id"].stringValue == nil, event["subtype"].stringValue == nil,
              let from = event["user"].stringValue, let channel = event["channel"].stringValue, let text = event["text"].stringValue else { return nil }
        return ChannelMessage(from: from, address: channel, text: text)
    }

    /// A Mattermost web socket event.
    static func mattermost(_ event: JSONValue, me: String) -> ChannelMessage? {
        let data = event["data"]
        guard event["event"].stringValue == "posted", data["channel_type"].stringValue == "D", let post = data["post"].stringValue.flatMap({ try? JSONValue.parse($0) }),
              let from = post["user_id"].stringValue, from != me, let channel = post["channel_id"].stringValue, let text = post["message"].stringValue,
              (post["type"].stringValue ?? "").isEmpty else { return nil }
        return ChannelMessage(from: from, address: channel, text: text, name: (data["sender_name"].stringValue ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "@")))
    }

    /// A line `signal-cli jsonRpc` prints.
    static func signal(_ line: JSONValue) -> ChannelMessage? {
        let envelope = line["params"]["envelope"], data = envelope["dataMessage"]
        guard line["method"].stringValue == "receive", data["groupInfo"].isNull, let text = data["message"].stringValue,
              let from = envelope["sourceNumber"].stringValue ?? envelope["sourceUuid"].stringValue ?? envelope["source"].stringValue else { return nil }
        return ChannelMessage(from: from, address: from, text: text, name: envelope["sourceName"].stringValue ?? "")
    }

    /// A Matrix `/sync` answer: the text messages of others by room, the rooms that invite the bot, and where to go on.
    static func matrix(_ sync: JSONValue, me: String) -> (messages: [ChannelMessage], invites: [String], next: String?) {
        var messages: [ChannelMessage] = []
        for (room, value) in (sync["rooms"]["join"].objectValue ?? [:]).sorted(by: { $0.key < $1.key }) {
            for event in value["timeline"]["events"].arrayValue ?? [] {
                guard event["type"].stringValue == "m.room.message", event["content"]["msgtype"].stringValue == "m.text",
                      let from = event["sender"].stringValue, from != me, let text = event["content"]["body"].stringValue else { continue }
                messages.append(ChannelMessage(from: from, address: room, text: text))
            }
        }
        return (messages, (sync["rooms"]["invite"].objectValue ?? [:]).keys.sorted(), sync["next_batch"].stringValue)
    }
}
