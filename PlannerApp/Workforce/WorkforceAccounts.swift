import Foundation

/// The connectors of the owner's own AI accounts (spec section 52). An agent on the Claude plan uses the connectors
/// the owner signed in to in Claude, and an agent on the ChatGPT plan those of ChatGPT, without a sign-in in this
/// app. The app never sees their sign-ins: Claude Code and Codex hold them and make the calls.
enum WFAccounts {
    /// One connector of an account. `key` is how the program names it: Claude Code's server name as it stands in
    /// a tool's name, or Codex's app id.
    struct Item: Equatable, Sendable, Identifiable {
        var name: String
        var key: String
        var id: String { key }
    }

    /// What one account has. `others` is every server of Claude Code as it stands in tool names: a run leaves out
    /// the ones its agent was not given.
    struct List: Equatable, Sendable {
        var items: [Item] = []
        var others: [String] = []
    }

    /// A connector that exists only in an account: `account:` and its name. It has no address and no sign-in of its own.
    static let scheme = "account:"
    /// How a run is told which of the account's connectors to use: `claude:<server>` and `chatgpt:<app id>`.
    static let claudeDoor = "claude:"
    static let chatGPTDoor = "chatgpt:"

    static func label(_ kind: WFRunnerKind) -> String { kind == .codex ? "ChatGPT" : "Claude" }

    /// Two names are the same connector when they match without "claude.ai", case, spaces and signs.
    static func nameKey(_ name: String) -> String {
        var text = name.lowercased()
        if text.hasPrefix("claude.ai") {
            let rest = text.dropFirst(9)
            if rest.first?.isWhitespace == true { text = String(rest) }
        }
        return String(text.unicodeScalars.filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) })
    }

    /// A server's name as Claude Code writes it in a tool's name: `mcp__<this>__<tool>`.
    static func serverKey(_ name: String) -> String {
        String(name.map { $0.isASCII && ($0.isLetter || $0.isNumber) || $0 == "_" || $0 == "-" ? $0 : "_" })
    }

    /// `claude mcp list`, one server per line: `<name>: <address or command> - ✔ Connected`.
    /// The account's connectors are the connected ones named "claude.ai …"; every server is in `others`.
    static func claude(_ text: String) -> List {
        var list = List()
        for line in text.split(whereSeparator: \.isNewline) {
            guard let end = line.range(of: " - ", options: .backwards) else { continue }
            let head = line[..<end.lowerBound], state = line[end.upperBound...]
            guard let cut = head.range(of: ": http") ?? head.range(of: ": ") else { continue }
            let name = head[..<cut.lowerBound].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            let key = serverKey(name)
            if !list.others.contains(key) { list.others.append(key) }
            let lower = name.lowercased()
            guard lower.hasPrefix("claude.ai "), state.contains("Connected"), !list.items.contains(where: { $0.key == key }) else { continue }
            let title = name.dropFirst(10).trimmingCharacters(in: .whitespaces)
            if !title.isEmpty { list.items.append(Item(name: title, key: key)) }
        }
        return list
    }

    /// Codex's `app/list`: the apps the ChatGPT account can use and has switched on. ChatGPT's own
    /// (`connector_openai_…`) are no connectors.
    static func chatGPT(_ apps: [JSONValue]) -> List {
        var list = List()
        for app in apps {
            guard let id = app["id"].stringValue, let name = app["name"].stringValue?.trimmingCharacters(in: .whitespaces),
                  app["isAccessible"].boolValue == true, app["isEnabled"].boolValue != false else { continue }
            let plain = !id.isEmpty && id.count <= 120 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) || $0 == "_" || $0 == "-" }
            guard plain, !id.hasPrefix("connector_openai_"), !name.isEmpty, !list.items.contains(where: { $0.key == id }) else { continue }
            list.items.append(Item(name: String(name.prefix(80)), key: id))
        }
        return list
    }

    /// What the Google sign-in of this app covers, as the accounts name them.
    static let googleNames = ["Gmail", "Google Calendar", "Google Drive", "Google Docs", "Google Sheets", "Google Contacts"]

    /// The names a connector goes by: the account's name it was added with, the ready-made one's, then its own.
    static func names(of connector: WFConnector, ready: String = "") -> [String] {
        if connector.url == WFConnector.localScheme + "google_workspace" { return googleNames }
        let added = connector.url.hasPrefix(scheme) ? String(connector.url.dropFirst(scheme.count)) : ""
        var seen: [String] = []
        for name in [added, ready, connector.name] where !nameKey(name).isEmpty && !seen.contains(where: { nameKey($0) == nameKey(name) }) { seen.append(name) }
        return seen
    }

    /// The account's connectors that are this one. One connector of the app can stand for several of an account
    /// (the Google sign-in covers Gmail, Calendar and Drive); an earlier one by its server (`mac://claude/<server>`).
    static func items(for connector: WFConnector, ready: String = "", in list: List?) -> [Item] {
        guard let list else { return [] }
        if connector.isClaude { return list.items.filter { $0.key == connector.claudeServer } }
        if connector.url == WFConnector.localScheme + "google_workspace" {
            return googleNames.compactMap { name in list.items.first { nameKey($0.name) == nameKey(name) } }
        }
        for name in names(of: connector, ready: ready) {
            if let found = list.items.first(where: { nameKey($0.name) == nameKey(name) }) { return [found] }
        }
        return []
    }

    enum Door: Equatable {
        /// The app's own connection, as before.
        case own
        /// The agent's own AI account has it.
        case account([Item])
        /// It exists only in an account, and this agent's account does not have it.
        case none
    }

    /// Which way an agent reaches a connector.
    /// The owner's own sign-in or key in this app comes first: that is how they choose another account.
    /// Without one, an agent on a subscription uses its own account's connector. An agent with an API key has no account.
    static func door(_ connector: WFConnector, ready: String = "", kind: WFRunnerKind, own: Bool, accounts: [WFRunnerKind: List]) -> Door {
        let found = kind == .api ? [] : items(for: connector, ready: ready, in: accounts[kind])
        if connector.isAccountOnly {
            // One read from Claude earlier is Claude's by its server; an agent on ChatGPT finds it by its name.
            if found.isEmpty, connector.isClaude, kind == .codex {
                var named = WFConnector()
                named.name = connector.name
                let same = items(for: named, in: accounts[kind])
                return same.isEmpty ? .none : .account(same)
            }
            return found.isEmpty ? .none : .account(found)
        }
        return own || found.isEmpty ? .own : .account(found)
    }

    /// True when the owner connected a connector in the app itself. `stored` says whether a key or a sign-in is
    /// kept for it; `needsKey` whether it is a ready-made one that cannot work without a key.
    static func ownConnection(_ connector: WFConnector, stored: Bool, needsKey: Bool) -> Bool {
        if connector.isAccountOnly { return false }
        return stored || !needsKey
    }

    /// The accounts that have this connector, for the Connectors page.
    static func kinds(with connector: WFConnector, ready: String = "", accounts: [WFRunnerKind: List]) -> [WFRunnerKind] {
        [WFRunnerKind.claudeCode, .codex].filter { !items(for: connector, ready: ready, in: accounts[$0]).isEmpty }
    }

    /// In words, for the Connectors page: "your Claude account", "your Claude and ChatGPT accounts".
    static func words(_ kinds: [WFRunnerKind]) -> String {
        kinds.count > 1 ? "your \(kinds.map(label).joined(separator: " and ")) accounts" : "your \(label(kinds.first ?? .claudeCode)) account"
    }

    /// The account connectors the app has no ready-made card for and the company has not added yet, by name,
    /// with the accounts that have each.
    static func only(_ accounts: [WFRunnerKind: List], connectors: [WFConnector], readyNames: [String]) -> [(name: String, kinds: [WFRunnerKind])] {
        var taken = Set((readyNames + connectors.flatMap { names(of: $0) }).map(nameKey))
        for connector in connectors where connector.isClaude {
            for item in accounts[.claudeCode]?.items ?? [] where item.key == connector.claudeServer { taken.insert(nameKey(item.name)) }
        }
        var found: [String: (name: String, kinds: [WFRunnerKind])] = [:]
        for kind in [WFRunnerKind.claudeCode, .codex] {
            for item in accounts[kind]?.items ?? [] {
                let key = nameKey(item.name)
                guard !taken.contains(key) else { continue }
                var entry = found[key] ?? (item.name, [])
                if !entry.kinds.contains(kind) { entry.kinds.append(kind) }
                found[key] = entry
            }
        }
        return found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static let readWords: Set<String> = ["get", "list", "search", "read", "find", "fetch", "query", "lookup", "view", "show", "describe", "check", "count",
                                                 "download", "export", "retrieve", "whoami", "status", "suggest"]
    private static let changeWords: Set<String> = ["create", "update", "delete", "send", "write", "add", "remove", "set", "post", "put", "patch", "move", "trash", "untrash",
                                                   "archive", "share", "reply", "forward", "label", "unlabel", "mark", "unmark", "apply", "run", "execute", "deploy", "publish",
                                                   "upload", "import", "insert", "append", "clear", "copy", "rename", "cancel", "respond", "invite", "merge", "save", "edit",
                                                   "modify", "restore", "pause", "reset", "revoke", "rotate", "start", "stop", "restart", "generate", "make", "request", "submit",
                                                   "enable", "disable", "pin", "unpin", "duplicate", "resolve", "book", "pay", "refund", "charge", "transfer"]

    /// True when a tool's name says it only reads. An account's connector does not tell the app what a tool does,
    /// so the name decides: a reading word and no changing word. Anything else waits for the owner's yes.
    static func reads(_ tool: String) -> Bool {
        let words = Set(tool.lowercased().split { !("a"..."z").contains($0) }.map(String.init))
        return !words.isDisjoint(with: readWords) && words.isDisjoint(with: changeWords)
    }

    /// Claude Code saves a connector's long answer to a file under its own folder and tells the agent to read it
    /// there. True only for such a file: `<home>/.claude/projects/<any>/…/tool-results/<file>`, with no step back up.
    static func savedAnswer(_ file: String, home: String) -> Bool {
        guard !home.isEmpty else { return false }
        let path = file.replacingOccurrences(of: "\\", with: "/")
        var root = home.replacingOccurrences(of: "\\", with: "/")
        while root.hasSuffix("/") { root.removeLast() }
        let parts = path.components(separatedBy: "/")
        return path.hasPrefix(root + "/.claude/projects/") && !parts.contains("..") && !parts.contains(".")
            && parts.dropLast().contains("tool-results") && parts.last?.isEmpty == false
    }

    /// Codex cannot stop to ask the owner, so through the ChatGPT account an agent only reads.
    static func chatGPTReads(_ connector: String, app: String) -> String {
        "Through your ChatGPT account an agent can only read from \(connector). Nothing was changed. To let it make changes, connect \(connector) in \(app) itself (Plugins ▸ Connectors): every change then waits for your yes."
    }

    /// A few lines for the agent's instructions about the connectors it has through the account.
    static func prompt(_ kind: WFRunnerKind, names: [String]) -> String {
        guard !names.isEmpty, kind != .api else { return "" }
        let list = names.joined(separator: ", ")
        return kind == .claudeCode
            ? "# Connectors of the owner's Claude account\n\nYou also have these connectors: \(list). Their tools are named mcp__claude_ai_<connector>__<tool>; search for one by that name when you need it. A tool that sends, changes or deletes something waits for the owner's yes."
            : "# Connectors of the owner's ChatGPT account\n\nYou also have these connectors: \(list). Here you can only read through them. When the task needs a change (a draft, an event, a file), do not try again: say in your answer exactly what you would have done, so the owner can do it."
    }

    /// What Codex is told about the account's apps: only the given ones are on, and they may read.
    static func codexArguments(apps: [String]) -> [String] {
        var arguments = ["-c", "apps._default.enabled=false"]
        for id in apps {
            arguments += ["-c", "apps.\(id).enabled=true", "-c", #"apps.\#(id).default_tools_approval_mode="writes""#]
        }
        return arguments
    }

    /// `mcp__<server>__<tool>` in its two parts. A server's own name can hold a double underscore, so the known keys decide.
    static func tool(_ name: String, items: [Item]) -> (item: Item, tool: String)? {
        guard name.hasPrefix("mcp__") else { return nil }
        let rest = name.dropFirst(5)
        guard let item = items.filter({ rest.hasPrefix($0.key + "__") }).max(by: { $0.key.count < $1.key.count }), rest.count > item.key.count + 2 else { return nil }
        return (item, String(rest.dropFirst(item.key.count + 2)))
    }

    /// A step's title for a call Claude Code made to an account's connector: `Gmail: list_labels`.
    static func claudeTitle(_ name: String, items: [Item]) -> String? {
        tool(name, items: items).map { "\($0.item.name): \($0.tool)" }
    }

    /// The call an agent made to its ChatGPT account's connector in one line of Codex's output, for the run's steps.
    static func codexStep(_ line: String, items: [Item], app: String) -> (title: String, detail: String)? {
        guard line.contains("mcp_tool_call"), let event = try? JSONValue.parse(Data(line.utf8)), event["type"].stringValue == "item.completed" else { return nil }
        let item = event["item"]
        guard item["type"].stringValue == "mcp_tool_call", item["server"].stringValue == "codex_apps", let tool = item["tool"].stringValue else { return nil }
        let first = nameKey(String(tool.prefix { $0 != "." && $0 != "/" }))
        let name = items.first { nameKey($0.name) == first || (!first.isEmpty && nameKey($0.name).hasSuffix(first)) }?.name ?? "ChatGPT account"
        let failed = item["status"].stringValue == "failed"
        if failed, (item["error"]["message"].stringValue ?? "").lowercased().contains("requires approval") {
            return ("Not done: \(name), \(tool)", chatGPTReads(name, app: app))
        }
        return ("\(name): \(tool)\(failed ? " (failed)" : "")", String(item["arguments"].text().prefix(2000)))
    }
}

extension WFConnector {
    /// A connector that only an AI account has: added from the Connectors page by its name (`account:<name>`), or
    /// read from Claude earlier (`mac://claude/<server>`).
    var isAccountOnly: Bool { isClaude || url.hasPrefix(WFAccounts.scheme) }
}
