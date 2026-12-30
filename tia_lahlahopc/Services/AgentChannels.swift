import Foundation
import Observation

/// The CEO's chats with the agents on their phone. On Telegram every agent has a bot of its own; on
/// WhatsApp the agents share one linked account and are called by name. Only the CEO is ever answered.
@MainActor
@Observable
final class AgentChannels {
    static let shared = AgentChannels()

    /// Where a task was started from, so that a question can be put there.
    struct Chat: Hashable, Sendable {
        enum Kind: String, Sendable {
            case telegram, whatsapp, discord, slack, matrix, mattermost, signal
            /// The shared bot behind it (spec section 28), for every kind but the first two.
            var shared: SharedChannelKind? { SharedChannelKind(rawValue: rawValue) }
        }
        var kind: Kind
        var memberId: String
        /// The Telegram chat, or the WhatsApp number.
        var address: String
        var key: String { "\(kind.rawValue)-\(memberId)" }
    }
    @TaskLocal static var chat: Chat?

    struct Telegram: Codable, Equatable {
        var bot = ""
        /// The CEO's own chat with the bot. Nil until paired.
        var chatId: Int64?
        var name = ""
        var offset: Int64 = 0
        var sendsScheduled = true
    }

    struct WhatsApp: Codable, Equatable {
        var isOn = false
        /// The CEO writes in their own chat with themselves; otherwise from one of `numbers`.
        var usesOwnChat = true
        var numbers: [String] = []
        var memberIds: [String] = []
        var lastMemberId: String?
        var sendsScheduled = false
    }

    /// A shared bot in another chat service (spec section 28).
    struct Shared: Codable, Equatable {
        /// The CEO's id in the service. Nil until paired.
        var owner: String?
        /// Where the CEO's direct chat is, for scheduled reports.
        var address: String?
        var memberIds: [String] = []
        var lastMemberId: String?
        var sendsScheduled = false
    }

    struct Settings: Codable, Equatable {
        var telegram: [String: Telegram] = [:]
        var whatsApp = WhatsApp()
        /// By the service's name. Optional, so settings from before 4.13 still load.
        var shared: [String: Shared]?
        /// A bot that only carries reminders; another program may be listening to it.
        var alertChatId: Int64?
    }

    enum BotState: Equatable { case connecting, on, failed(String) }

    private(set) var settings = Settings()
    private(set) var bots: [String: BotState] = [:]
    /// The open pairing of an agent's bot: whoever sends this code first is the CEO.
    private(set) var codes: [String: (code: String, until: Date)] = [:]
    let whatsApp = WhatsAppLink()
    private(set) var sharedStates: [SharedChannelKind: BotState] = [:]
    private(set) var sharedCodes: [SharedChannelKind: (code: String, until: Date)] = [:]
    @ObservationIgnored private var links: [SharedChannelKind: SharedLink] = [:]
    @ObservationIgnored private var sharedTasks: [SharedChannelKind: Task<Void, Never>] = [:]
    @ObservationIgnored private var sharedMisses: [SharedChannelKind: Int] = [:]

    @ObservationIgnored private var polls: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var misses: [String: Int] = [:]
    @ObservationIgnored private var queues: [String: [String]] = [:]
    @ObservationIgnored private var running: [String: (id: UUID, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private var questions: [UUID: (chat: Chat, code: String, message: Int64)] = [:]
    @ObservationIgnored private var activity: NSObjectProtocol?

    private static let key = "channels"
    static let alertToken = "telegram.alerts"
    static func tokenKey(_ memberId: String) -> String { "telegram.\(memberId)" }
    private var workforce: Workforce { .shared }
    private func bot(_ memberId: String) -> TelegramBot { TelegramBot(token: workforce.store.secrets.secret(Self.tokenKey(memberId))) }
    private func member(_ id: String) -> WFMember? { workforce.store.doc.members.first { $0.id == id && $0.isAgent && $0.enabled } }

    // MARK: Starting

    func start() {
        guard !Workforce.isDemo else { return }
        if let data = UserDefaults.standard.data(forKey: Self.key), let saved = try? JSONDecoder().decode(Settings.self, from: data) { settings = saved }
        whatsApp.onMessage = { [weak self] in self?.receive($0) }
        workforce.engine.onFinished = { [weak self] run, member in self?.finished(run, member) }
        for id in settings.telegram.keys { listen(id) }
        if settings.whatsApp.isOn, WhatsAppLink.hasSignIn { startWhatsApp() }
        for kind in SharedChannelKind.allCases where settings.shared?[kind.rawValue] != nil { listen(kind) }
        stayAwake()
    }

    private func save() {
        if !Workforce.isDemo, let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: Self.key) }
        stayAwake()
    }

    /// Keeps macOS from putting the app to sleep while a chat is open. The Mac itself may still sleep.
    private func stayAwake() {
        let wanted = !settings.telegram.isEmpty || settings.whatsApp.isOn || settings.shared?.isEmpty == false
        if wanted, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Chats with the agents")
        } else if !wanted, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    // MARK: Telegram

    /// Gives an agent its bot. The CEO pairs with it next.
    func connect(_ memberId: String, token: String) async throws {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        for other in settings.telegram.keys where other != memberId && workforce.store.secrets.secret(Self.tokenKey(other)) == token {
            throw WFRunError.message("\(member(other)?.displayName ?? "Another agent") already uses this bot. Each agent needs its own.")
        }
        let bot = TelegramBot(token: token)
        let me = try await bot.call("getMe")
        if let hook = try await bot.call("getWebhookInfo")["url"].stringValue, !hook.isEmpty {
            throw WFRunError.message("Another service receives this bot's messages. Make a new bot with BotFather.")
        }
        // Looks once without taking anything, to see whether another program is listening.
        do { try await bot.call("getUpdates", ["timeout": 0, "limit": 1]) } catch let problem as TelegramBot.Problem where problem.code == 409 {
            throw WFRunError.message("Another program is listening to this bot. Make a new bot with BotFather for this agent.")
        }
        workforce.store.secrets.setSecret(token, for: Self.tokenKey(memberId))
        settings.telegram[memberId] = Telegram(bot: me["username"].stringValue ?? "")
        save()
        newCode(memberId)
        listen(memberId)
        try? await bot.call("setMyCommands", ["commands": [["command": "new", "description": "Start a new conversation"], ["command": "stop", "description": "Stop the task"], ["command": "help", "description": "What I can do"]]])
    }

    func newCode(_ memberId: String) {
        let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        codes[memberId] = (String((0..<8).map { _ in letters[Int.random(in: 0..<letters.count)] }), Date().addingTimeInterval(900))
        misses[memberId] = 0
    }

    func pairingLink(_ memberId: String) -> URL? {
        guard let code = codes[memberId], code.until > Date(), let bot = settings.telegram[memberId]?.bot else { return nil }
        return URL(string: "https://t.me/\(bot)?start=\(code.code)")
    }

    func disconnect(_ memberId: String) {
        polls.removeValue(forKey: memberId)?.cancel()
        workforce.store.secrets.setSecret("", for: Self.tokenKey(memberId))
        settings.telegram[memberId] = nil
        bots[memberId] = nil
        codes[memberId] = nil
        save()
    }

    func setSendsScheduled(_ on: Bool, telegram memberId: String) {
        settings.telegram[memberId]?.sendsScheduled = on
        save()
    }

    private func listen(_ memberId: String) {
        polls[memberId]?.cancel()
        bots[memberId] = .connecting
        polls[memberId] = Task { [weak self] in
            var wait = 1
            while !Task.isCancelled {
                guard let self, let link = self.settings.telegram[memberId] else { return }
                do {
                    let updates = try await self.bot(memberId).updates(from: link.offset)
                    guard !Task.isCancelled else { return }
                    self.bots[memberId] = .on
                    wait = 1
                    for update in updates {
                        // Taken before it is handled, so a crash never does the same task twice.
                        self.settings.telegram[memberId]?.offset = update.id + 1
                        self.save()
                        self.receive(update, memberId: memberId)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    let code = (error as? TelegramBot.Problem)?.code
                    if code == 401 || code == 404 { self.bots[memberId] = .failed("The token no longer works. Connect the bot again."); return }
                    if code == 409 { self.bots[memberId] = .failed("Another program is listening to this bot.") } else if (error as? URLError)?.code != .timedOut {
                        self.bots[memberId] = .failed("No connection to Telegram. Trying again.")
                    }
                    wait = code == 409 ? 60 : min(wait * 2, 60)
                    try? await Task.sleep(for: .seconds(wait))
                }
            }
        }
    }

    private func receive(_ update: TelegramBot.Update, memberId: String) {
        // Groups are never answered: others could read along or write.
        guard update.isPrivate, update.chatId != 0, let link = settings.telegram[memberId] else { return }
        let chat = Chat(kind: .telegram, memberId: memberId, address: String(update.chatId))
        if update.text.hasPrefix("/start"), let code = codes[memberId], code.until > Date() {
            let given = update.text.dropFirst(6).trimmingCharacters(in: .whitespaces).uppercased()
            if WorkforceEngine.constantTimeEqual(given, code.code) {
                codes[memberId] = nil
                settings.telegram[memberId]?.chatId = update.chatId
                settings.telegram[memberId]?.name = update.name
                save()
                say("Connected. I am \(member(memberId)?.nameAndRole ?? "your agent"). Send me a task, a photo or a file.\n\n/new starts a new conversation, /stop stops the task.", in: chat)
                return
            }
            misses[memberId, default: 0] += 1
            if misses[memberId, default: 0] >= 5 { codes[memberId] = nil }
        }
        // Everyone else gets no answer at all.
        guard update.chatId == link.chatId, update.userId == link.chatId else { return }
        if let button = update.button {
            let parts = button.data.split(separator: " ").map(String.init)
            let known = parts.count == 2 && answer(parts[1], allow: parts[0] == "yes", in: chat)
            Task { try? await bot(memberId).call("answerCallbackQuery", ["callback_query_id": .string(button.id), "text": .string(known ? "" : "This was already answered.")]) }
            return
        }
        guard let file = update.file else {
            if update.isOther { say("I can read text, photos and files, but not this.", in: chat) } else { take(update.text, in: chat) }
            return
        }
        guard member(memberId)?.runnerKind != .api else {
            say("I can only read text while I run on a model API. On the Claude or ChatGPT subscription I can also open photos and files.", in: chat)
            return
        }
        Task {
            do {
                let copy = try await bot(memberId).download(file)
                defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
                take(ChatAttachments.join(update.text, [try ChatAttachments.keep(copy)]), in: chat)
            } catch { say("I could not open that file. \(WorkforceEngine.text(of: error))", in: chat) }
        }
    }

    // MARK: WhatsApp

    func changeWhatsApp(_ change: (inout WhatsApp) -> Void) {
        change(&settings.whatsApp)
        save()
        whatsApp.allow(own: settings.whatsApp.usesOwnChat, numbers: settings.whatsApp.usesOwnChat ? [] : settings.whatsApp.numbers)
    }

    func startWhatsApp() {
        settings.whatsApp.isOn = true
        save()
        whatsApp.start(own: settings.whatsApp.usesOwnChat, numbers: settings.whatsApp.usesOwnChat ? [] : settings.whatsApp.numbers)
    }

    func stopWhatsApp() async {
        settings.whatsApp.isOn = false
        save()
        await whatsApp.signOut()
    }

    /// The agent a message is for, when it starts with a name ("Nova, …"), and the rest of it.
    static func addressed(_ text: String, to members: [WFMember]) -> (member: WFMember, text: String)? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The name the agent has now wins over another agent's former name.
        let names = members.flatMap { member in member.callNames.map { (member: member, name: $0, own: $0 == member.displayName) } }
        for (member, name, _) in names.sorted(by: { ($0.own ? 1 : 0, $0.name.count) > ($1.own ? 1 : 0, $1.name.count) }) {
            let start = text.hasPrefix("@") ? text.dropFirst() : Substring(text)
            guard let range = start.range(of: name, options: [.anchored, .caseInsensitive]) else { continue }
            let rest = start[range.upperBound...]
            guard rest.first.map({ !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }) ?? true else { continue }
            return (member, rest.trimmingCharacters(in: CharacterSet(charactersIn: ":,-–. \n\t，：、。")))
        }
        return nil
    }

    private func receive(_ message: WhatsAppLink.Message) {
        let own = settings.whatsApp
        guard own.isOn, own.usesOwnChat ? message.isSelf : !message.isSelf && own.numbers.contains(message.from) else { return }
        let members = own.memberIds.compactMap(member)
        let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        func reply(_ words: String) { Task { try? await whatsApp.send(words, to: message.from) } }
        let words = text.split(separator: " ").map(String.init)
        if words.count == 2, ["yes", "no"].contains(words[0].lowercased()), words[1].count == 4, Int(words[1]) != nil {
            let chat = questions.values.first { $0.chat.kind == .whatsapp && $0.chat.address == message.from && $0.code == words[1] }?.chat
            if chat.map({ answer(words[1], allow: words[0].lowercased() == "yes", in: $0) }) != true { reply("That question was already answered.") }
            return
        }
        guard !members.isEmpty else { return }
        let names = members.map(\.displayName).joined(separator: ", ")
        if text.isEmpty { reply("I can only read text here."); return }
        if ["/help", "/agents", "/start"].contains(text.lowercased()) {
            reply("Start with a name to choose the agent, such as “\(members[0].displayName), what is on today?”. Without a name, the last one answers.\n\nHere: \(names).\n\n/new starts a new conversation, /stop stops the task.")
            return
        }
        let called = Self.addressed(text, to: members)
        let coordinator = workforce.store.doc.coordinator?.id
        guard let member = called?.member ?? members.first(where: { $0.id == own.lastMemberId }) ?? members.first(where: { $0.id == coordinator }) ?? members.first else { return }
        if own.lastMemberId != member.id { settings.whatsApp.lastMemberId = member.id; save() }
        let chat = Chat(kind: .whatsapp, memberId: member.id, address: message.from)
        guard let task = called?.text, task.isEmpty else { take(called?.text ?? text, in: chat); return }
        say("I am here. What can I do?", in: chat)
    }

    // MARK: Shared bots (spec section 28)

    func shared(_ kind: SharedChannelKind) -> Shared? { settings.shared?[kind.rawValue] }
    private static func secretKey(_ kind: SharedChannelKind, _ field: String) -> String { "channel.\(kind.rawValue).\(field)" }

    /// Keeps the bot's sign-in and starts listening. The CEO pairs with it next.
    func connect(_ kind: SharedChannelKind, values: [String: String]) {
        for field in kind.fields { workforce.store.secrets.setSecret((values[field.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines), for: Self.secretKey(kind, field.id)) }
        var all = settings.shared ?? [:]
        all[kind.rawValue] = Shared(memberIds: all[kind.rawValue]?.memberIds ?? workforce.store.doc.members.filter { $0.isAgent && $0.enabled }.map(\.id))
        settings.shared = all
        save()
        newCode(kind)
        listen(kind)
    }

    func disconnect(_ kind: SharedChannelKind) {
        sharedTasks.removeValue(forKey: kind)?.cancel()
        for field in kind.fields { workforce.store.secrets.setSecret("", for: Self.secretKey(kind, field.id)) }
        settings.shared?[kind.rawValue] = nil
        (links[kind], sharedStates[kind], sharedCodes[kind]) = (nil, nil, nil)
        save()
    }

    func change(_ kind: SharedChannelKind, _ change: (inout Shared) -> Void) {
        guard var own = shared(kind) else { return }
        change(&own)
        settings.shared?[kind.rawValue] = own
        save()
    }

    func newCode(_ kind: SharedChannelKind) {
        let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        sharedCodes[kind] = (String((0..<8).map { _ in letters[Int.random(in: 0..<letters.count)] }), Date().addingTimeInterval(900))
        sharedMisses[kind] = 0
    }

    func retry(_ kind: SharedChannelKind) { if shared(kind) != nil { listen(kind) } }

    private func listen(_ kind: SharedChannelKind) {
        sharedTasks[kind]?.cancel()
        sharedStates[kind] = .connecting
        let values = Dictionary(uniqueKeysWithValues: kind.fields.map { ($0.id, workforce.store.secrets.secret(Self.secretKey(kind, $0.id))) })
        let link = SharedLinks.make(kind, values)
        links[kind] = link
        sharedTasks[kind] = Task { [weak self] in
            var wait = 2
            while !Task.isCancelled {
                do {
                    try await link.listen(ready: { self?.sharedStates[kind] = .on; wait = 2 }, onMessage: { self?.receive($0, kind) })
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    if (error as? ChannelProblem)?.isFinal == true { self.sharedStates[kind] = .failed(WorkforceEngine.text(of: error)); return }
                    self.sharedStates[kind] = .failed("No connection to \(kind.title). Trying again. \((error as? ChannelProblem)?.text ?? "")")
                }
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: .seconds(wait))
                wait = min(wait * 2, 60)
            }
        }
    }

    private func receive(_ message: ChannelMessage, _ kind: SharedChannelKind) {
        guard let own = shared(kind), let chatKind = Chat.Kind(rawValue: kind.rawValue) else { return }
        let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        func reply(_ words: String) { Task { try? await links[kind]?.send(words, to: message.address) } }
        // The first to send the open code is the CEO. Everyone else gets no answer at all.
        if let code = sharedCodes[kind], code.until > Date(), message.from != own.owner || text.count == 8 {
            if WorkforceEngine.constantTimeEqual(text.uppercased(), code.code) {
                sharedCodes[kind] = nil
                change(kind) { ($0.owner, $0.address) = (message.from, message.address) }
                let names = own.memberIds.compactMap(member).map(\.displayName)
                reply("Connected. Start a message with a name to choose the agent\(names.first.map { ", such as “\($0), what is on today?”" } ?? ""). Without a name, the last one answers.\n\n/help lists the agents, /new starts a new conversation, /stop stops the task.")
                return
            }
            if message.from != own.owner {
                sharedMisses[kind, default: 0] += 1
                if sharedMisses[kind, default: 0] >= 5 { sharedCodes[kind] = nil }
            }
        }
        guard let owner = own.owner, message.from == owner else { return }
        if own.address != message.address { change(kind) { $0.address = message.address } }
        let words = text.split(separator: " ").map(String.init)
        if words.count == 2, ["yes", "no"].contains(words[0].lowercased()), words[1].count == 4, Int(words[1]) != nil {
            let chat = questions.values.first { $0.chat.kind == chatKind && $0.chat.address == message.address && $0.code == words[1] }?.chat
            if chat.map({ answer(words[1], allow: words[0].lowercased() == "yes", in: $0) }) != true { reply("That question was already answered.") }
            return
        }
        let members = own.memberIds.compactMap(member)
        guard !members.isEmpty else { reply("No agent is chosen for \(kind.title). Choose who can be reached on the Channels page."); return }
        if text.isEmpty { reply("I can only read text here."); return }
        if ["/help", "/agents", "/start"].contains(text.lowercased()) {
            reply("Start with a name to choose the agent, such as “\(members[0].displayName), what is on today?”. Without a name, the last one answers.\n\nHere: \(members.map(\.displayName).joined(separator: ", ")).\n\n/new starts a new conversation, /stop stops the task.")
            return
        }
        let called = Self.addressed(text, to: members)
        let coordinator = workforce.store.doc.coordinator?.id
        guard let member = called?.member ?? members.first(where: { $0.id == own.lastMemberId }) ?? members.first(where: { $0.id == coordinator }) ?? members.first else { return }
        if own.lastMemberId != member.id { change(kind) { $0.lastMemberId = member.id } }
        let chat = Chat(kind: chatKind, memberId: member.id, address: message.address)
        guard let task = called?.text, task.isEmpty else { take(called?.text ?? text, in: chat); return }
        say("I am here. What can I do?", in: chat)
    }

    // MARK: The conversation

    struct Turn: Codable { var isOwner: Bool; var text: String }
    private static let turnLimit = 24

    private static func file(_ chat: Chat) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Planner/channels/\(chat.key).json")
    }

    private func turns(_ chat: Chat) -> [Turn] {
        (try? Data(contentsOf: Self.file(chat))).flatMap { try? JSONDecoder().decode([Turn].self, from: $0) } ?? []
    }

    private func keep(_ new: [Turn], in chat: Chat) {
        let file = Self.file(chat), turns = Array((turns(chat) + new).suffix(Self.turnLimit))
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(turns), (try? data.write(to: file, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// The new message, then what was said before, newest kept when it is long.
    static func input(_ text: String, earlier: [Turn]) -> String {
        var lines: [String] = [], left = 8_000
        for turn in earlier.reversed() {
            let line = "\(turn.isOwner ? "CEO" : "You"): \(turn.text.prefix(2_000))"
            guard line.count <= left else { break }
            left -= line.count
            lines.insert(line, at: 0)
        }
        return lines.isEmpty ? text : text + WorkforceEngine.earlierMark + lines.joined(separator: "\n\n")
    }

    private func take(_ text: String, in chat: Chat) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        switch text.lowercased() {
        case "/new":
            stop(chat)
            try? FileManager.default.removeItem(at: Self.file(chat))
            say("New conversation. What I saved to memory stays.", in: chat)
            return
        case "/stop":
            say(stop(chat) ? "Stopped." : "Nothing is running.", in: chat)
            return
        case "/help", "/start":
            say("Send me a task, a photo or a file, and I answer here. Tell me how you like things done and I will remember.\n\n/new starts a new conversation, /stop stops the task.", in: chat)
            return
        default: break
        }
        guard member(chat.memberId) != nil else { say("This agent is switched off in LahLah OPC.", in: chat); return }
        queues[chat.key, default: []].append(text)
        work(chat)
    }

    @discardableResult
    private func stop(_ chat: Chat) -> Bool {
        queues[chat.key] = nil
        guard let now = running.removeValue(forKey: chat.key) else { return false }
        now.task.cancel()
        return true
    }

    /// One task at a time in a chat. Messages that arrive close together are one task.
    private func work(_ chat: Chat) {
        guard running[chat.key] == nil else { return }
        let id = UUID()
        let task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            while let self, !Task.isCancelled, let waiting = self.queues.removeValue(forKey: chat.key), !waiting.isEmpty, let member = self.member(chat.memberId) {
                let text = waiting.joined(separator: "\n\n")
                let typing = Task { while !Task.isCancelled { self.typing(chat); try? await Task.sleep(for: .seconds(4)) } }
                let input = Self.input(text, earlier: self.turns(chat))
                let run = await Self.$chat.withValue(chat) { await self.workforce.engine.run(member, input: input, origin: chat.kind.rawValue) }
                typing.cancel()
                guard !Task.isCancelled else { return }
                let answer = run.status == .succeeded ? run.output : "I could not finish this. \(run.error)"
                self.keep([Turn(isOwner: true, text: text), Turn(isOwner: false, text: answer)], in: chat)
                await self.deliver(answer, in: chat)
            }
            if self?.running[chat.key]?.id == id { self?.running[chat.key] = nil }
        }
        running[chat.key] = (id, task)
    }

    private func typing(_ chat: Chat) {
        switch chat.kind {
        case .telegram: Task { try? await bot(chat.memberId).call("sendChatAction", ["chat_id": .number(Double(chat.address) ?? 0), "action": "typing"]) }
        case .whatsapp: whatsApp.typing(to: chat.address)
        default: break
        }
    }

    private func say(_ text: String, in chat: Chat) { Task { await deliver(text, in: chat) } }

    /// Sends, and tries again for a minute when the network is away.
    private func deliver(_ text: String, in chat: Chat) async {
        for wait in [2, 8, 20, 30, 0] {
            do {
                switch chat.kind {
                case .telegram: try await bot(chat.memberId).send(text, to: Int64(chat.address) ?? 0)
                case .whatsapp: try await whatsApp.send("*\(member(chat.memberId)?.displayName ?? "Agent")*\n\(text)", to: chat.address)
                default:
                    guard let kind = chat.kind.shared, let link = links[kind] else { return }
                    // Signal shows no Markdown; the others make the name bold.
                    let name = member(chat.memberId)?.displayName ?? "Agent"
                    try await link.send((kind == .signal ? name : kind == .slack || kind == .mattermost ? "*\(name)*" : "**\(name)**") + "\n" + text, to: chat.address)
                }
                return
            } catch {
                guard wait > 0, !(error is TelegramBot.Problem), (error as? ChannelProblem)?.isFinal != true else { return }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    // MARK: Scheduled work and reminders

    private func finished(_ run: WFRun, _ member: WFMember) {
        guard run.origin == "schedule" else { return }
        let text = run.status == .succeeded ? run.output.trimmingCharacters(in: .whitespacesAndNewlines) : "My scheduled task did not finish. \(run.error)"
        guard !text.isEmpty, !text.hasPrefix("[SILENT]") else { return }
        var chats: [Chat] = []
        if let link = settings.telegram[member.id], link.sendsScheduled, let chat = link.chatId { chats.append(Chat(kind: .telegram, memberId: member.id, address: String(chat))) }
        let own = settings.whatsApp
        if own.isOn, own.sendsScheduled, own.memberIds.contains(member.id), let to = own.usesOwnChat ? whatsApp.number : own.numbers.first {
            chats.append(Chat(kind: .whatsapp, memberId: member.id, address: to))
        }
        for kind in SharedChannelKind.allCases {
            if let own = shared(kind), own.sendsScheduled, own.memberIds.contains(member.id), let to = own.address, let chatKind = Chat.Kind(rawValue: kind.rawValue) {
                chats.append(Chat(kind: chatKind, memberId: member.id, address: to))
            }
        }
        for chat in chats {
            keep([Turn(isOwner: false, text: text)], in: chat)
            say(text, in: chat)
        }
    }

    var canSendWhatsApp: Bool { whatsApp.number != nil }

    /// A reminder on Telegram: the bot for alerts, or an agent the CEO has paired with. Nil when it was sent.
    func remindOnTelegram(_ text: String) async -> String? {
        let store = workforce.store
        var ways: [(TelegramBot, Int64)] = []
        let alerts = store.secrets.secret(Self.alertToken)
        if !alerts.isEmpty, let chat = settings.alertChatId { ways.append((TelegramBot(token: alerts), chat)) }
        let first = store.doc.coordinator?.id
        for (id, link) in settings.telegram.sorted(by: { ($0.key == first ? 0 : 1, $0.key) < ($1.key == first ? 0 : 1, $1.key) }) {
            if let chat = link.chatId { ways.append((bot(id), chat)) }
        }
        var problem = "Telegram is not connected. Connect an agent on the Channels page."
        for (bot, chat) in ways {
            do { try await bot.send(text, to: chat); return nil } catch { problem = WorkforceEngine.text(of: error) }
        }
        return problem
    }

    func setAlertBot(token: String, chatId: Int64?) {
        workforce.store.secrets.setSecret(token, for: Self.alertToken)
        settings.alertChatId = chatId
        save()
    }

    // MARK: Questions

    /// Puts an agent's question in the chat its task came from, with everything the call would pass on.
    func ask(_ ask: OwnerAsk, in chat: Chat) {
        let code = String(format: "%04d", Int.random(in: 0...9_999))
        questions[ask.id] = (chat, code, 0)
        var text = "**\(ask.agent) is asking you**\n\(ask.message)\n\n" + ask.details.map { "**\($0.name)**\n\($0.value)" }.joined(separator: "\n\n")
        // Nothing is allowed unseen: what does not fit here can only be allowed on the Mac.
        let fits = text.count <= 12_000
        if !fits { text = String(text.prefix(6_000)) + "\n\n… This is too long to show in full here. To allow it, answer on your Mac." }
        Task {
            switch chat.kind {
            case .telegram:
                let buttons = (fits ? [(title: "Allow once", data: "yes \(code)")] : []) + [(title: "Don’t allow", data: "no \(code)")]
                if let id = try? await bot(chat.memberId).send(text, to: Int64(chat.address) ?? 0, buttons: buttons) { questions[ask.id]?.message = id }
            default:
                await deliver(text + "\n\n" + (fits ? "Reply *YES \(code)* to allow it once, or *NO \(code)*." : "Reply *NO \(code)* to refuse it."), in: chat)
            }
        }
        if !fits { tooLong.insert(ask.id) }
    }
    @ObservationIgnored private var tooLong = Set<UUID>()

    private func answer(_ code: String, allow: Bool, in chat: Chat) -> Bool {
        guard let id = questions.first(where: { $0.value.code == code && $0.value.chat == chat })?.key, !(allow && tooLong.contains(id)) else { return false }
        return OwnerAsks.shared.reply(id, allow ? .once : .no)
    }

    /// It was answered, here or on the Mac, or is no longer needed.
    func answered(_ id: UUID, _ answer: OwnerAsk.Answer) {
        tooLong.remove(id)
        guard let question = questions.removeValue(forKey: id) else { return }
        let text = switch answer {
        case .once, .always: "Allowed."
        case .no: "Not allowed. Nothing was done."
        case .late: "No answer in 10 minutes. Nothing was done."
        case .stopped: "The task was stopped. Nothing was done."
        }
        if question.chat.kind == .telegram, question.message != 0 {
            Task { try? await bot(question.chat.memberId).call("editMessageReplyMarkup", ["chat_id": .number(Double(question.chat.address) ?? 0), "message_id": .number(Double(question.message))]) }
        }
        say(text, in: question.chat)
    }

    #if DEBUG
    /// Made-up connections, for pictures.
    func showSample() {
        let agents = workforce.store.doc.members.filter(\.isAgent)
        for (index, agent) in agents.prefix(2).enumerated() {
            settings.telegram[agent.id] = Telegram(bot: "kaki_\((agent.callNames.last ?? "agent").lowercased())_bot", chatId: index == 0 ? 1 : nil, name: "Sam")
            bots[agent.id] = .on
        }
        if agents.count > 1 { newCode(agents[1].id) }
        settings.whatsApp = WhatsApp(isOn: true, memberIds: agents.prefix(3).map(\.id))
        settings.shared = ["discord": Shared(owner: "42", address: "7", memberIds: agents.prefix(3).map(\.id)), "slack": Shared(memberIds: agents.prefix(2).map(\.id))]
        (sharedStates[.discord], sharedStates[.slack]) = (.on, .on)
        newCode(.slack)
        whatsApp.showSample(.scan("https://example.com/sample"))
    }
    #endif
}
