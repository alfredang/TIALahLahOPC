import Foundation

/// One conversation with Claude Code or Codex, as the agent panel shows it. Saved in the
/// workspace (`chats/`, this Mac only) so earlier ones can be reopened.
struct PanelChatThread: Codable, Identifiable {
    var id = UUID()
    var session: String?
    var updated = Date()
    var messages: [PanelChatMessage] = []

    var title: String {
        let first = messages.first { $0.role == .user }.map { ChatAttachments.split($0.text).text } ?? "New chat"
        let flat = first.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.count > 48 ? String(flat.prefix(47)) + "…" : flat
    }
}

/// Runs the user's own `claude` or `codex` headless, one process per message, in the Planner
/// workspace (whose `AGENTS.md` / `CLAUDE.md` tell it how to read and edit the plan), and
/// streams the JSON it prints into the chat.
@MainActor
final class PanelChat: ObservableObject {
    static let claude = PanelChat(agent: .claude)
    static let codex = PanelChat(agent: .codex)

    static func of(_ agent: TerminalAgent) -> PanelChat { agent == .codex ? codex : claude }

    let agent: TerminalAgent
    @Published private(set) var thread = PanelChatThread()
    @Published private(set) var running = false
    /// Messages typed while Codex works. They go to it, together, when it finishes.
    @Published private(set) var waiting: [String] = []
    /// What is in the message box (kept here so it survives hiding the panel).
    @Published var draft = ""
    /// The images and files that go with it.
    let attachments = ChatAttachments()

    private var process: Process?
    /// Where Claude Code reads its messages. Open for as long as it works.
    private var input: FileHandle?
    private var turn: PanelChatTurn?
    private var stopped = false

    private init(agent: TerminalAgent) { self.agent = agent }

    // MARK: - Model and access

    static let accessKey = "panelChatAccess"

    /// (model id, menu title); the first is the default. "" leaves it to the CLI's own config.
    var models: [(id: String, title: String)] {
        agent == .claude
            ? [(TerminalAgent.claudeModel, "Opus 5.6"), ("sonnet", "Sonnet"), ("", "My default")]
            : [(TerminalAgent.codexModel, "Astra 6.3"), ("gpt-6.1-terra", "Terra 6.1"), ("", "My default")]
    }

    var modelKey: String { "panelChatModel.\(agent.rawValue)" }

    var model: String { UserDefaults.standard.string(forKey: modelKey) ?? models[0].id }

    private var access: PanelChatAccess {
        UserDefaults.standard.string(forKey: Self.accessKey).flatMap(PanelChatAccess.init) ?? .full
    }

    // MARK: - Sending

    func send(_ text: String) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty || !attachments.files.isEmpty else { return }
        let prompt = attachments.attach(to: typed)
        // While it works: Claude Code reads the message at once, Codex after this reply.
        guard !running else {
            if let input, turn != nil {
                turn?.add(prompt)
                thread.messages = turn?.messages ?? thread.messages
                write(prompt, to: input)
            } else {
                waiting.append(prompt)
            }
            return
        }
        thread.messages.append(PanelChatMessage(role: .user, text: prompt))
        turn = PanelChatTurn(messages: thread.messages + [PanelChatMessage(role: .agent, text: "", live: true)],
                             session: thread.session, owed: agent == .claude ? 1 : 0)
        thread.messages = turn?.messages ?? thread.messages
        running = true
        stopped = false
        start(prompt: prompt)
    }

    private func start(prompt: String) {
        let arguments = PanelChatStream.arguments(claude: agent == .claude, access: access,
                                                  model: model, session: thread.session,
                                                  images: ChatAttachments.split(prompt).files.filter(ChatAttachments.isImage).map(\.path))
        let process = Process()
        // A login shell, so the user's own PATH applies; the CLI and its arguments are passed
        // as positional parameters, never spliced into the command line.
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", #"exec "$@""#, "zsh", agent.executable] + arguments
        process.environment = TerminalAgent.environment()
        HermesBridge.writeOntology()
        process.currentDirectoryURL = HermesBridge.workspaceURL
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        do {
            try process.run()
        } catch {
            apply([.done(ok: false, error: "Could not start \(agent.title): \(error.localizedDescription)")])
            return
        }
        self.process = process
        let claude = agent == .claude
        if claude {
            self.input = input.fileHandleForWriting
            write(prompt, to: input.fileHandleForWriting)
        } else {
            DispatchQueue.global().async {
                try? input.fileHandleForWriting.write(contentsOf: Data((prompt + "\n").utf8))
                try? input.fileHandleForWriting.close()
            }
        }

        let errorTail = ErrorTail()
        let readers = DispatchGroup()
        DispatchQueue.global().async(group: readers) {
            while true {
                let chunk = errors.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                errorTail.append(chunk)
            }
        }
        DispatchQueue.global().async(group: readers) {
            var pending = Data()
            while true {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                pending.append(chunk)
                var events: [PanelChatEvent] = []
                while let newline = pending.firstIndex(of: 0x0A) {
                    let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                    pending.removeSubrange(pending.startIndex...newline)
                    events += claude ? PanelChatStream.claude(line) : PanelChatStream.codex(line)
                }
                if !events.isEmpty {
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.apply(events, from: process) } }
                }
            }
        }
        readers.notify(queue: .global()) {
            process.waitUntilExit()
            let code = process.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.finish(process, code: code, errors: errorTail.text) }
            }
        }
    }

    /// One after the other, so two messages cannot mix.
    private static let writing = DispatchQueue(label: "panel-chat.input")

    private func write(_ text: String, to handle: FileHandle) {
        let line = Data(PanelChatStream.line(text).utf8)
        Self.writing.async { try? handle.write(contentsOf: line) }
    }

    /// Closing its input lets Claude Code end.
    private func closeInput() {
        guard let handle = input else { return }
        input = nil
        Self.writing.async { try? handle.close() }
    }

    private func apply(_ events: [PanelChatEvent], from source: Process? = nil) {
        // Lines from a run that was stopped or replaced are dropped.
        guard source == nil || source === process, var turn else { return }
        events.forEach { turn.apply($0) }
        self.turn = turn
        thread.messages = turn.messages
        thread.session = turn.session
        if turn.finished { end() }
    }

    private func finish(_ source: Process, code: Int32, errors: String) {
        guard source === process else { return }
        if turn?.finished == false {
            // It has ended: nothing more will be taken in.
            turn?.owed = 0
            apply([stopped || code == 0 ? .done(ok: true, error: nil)
                   : .done(ok: false, error: PanelChatStream.failure(errors, code: code))])
        }
        process = nil
        closeInput()
        running = false
        sendWaiting()
    }

    private func end() {
        closeInput()
        running = false
        turn = nil
        thread.updated = Date()
        save()
        if agent != .claude { sendWaiting() }
    }

    /// What was typed while Codex worked goes to it as the next message.
    private func sendWaiting() {
        guard !running, !stopped, !waiting.isEmpty else { return }
        let text = waiting.joined(separator: "\n\n")
        waiting = []
        send(text)
    }

    func stop() {
        stopped = true
        process?.terminate()
        process = nil
        // A stopped turn no longer waits for a message to be taken in.
        turn?.owed = 0
        apply([.done(ok: true, error: nil)])
        closeInput()
        if !waiting.isEmpty {
            draft = (waiting + [draft]).filter { !$0.isEmpty }.joined(separator: "\n\n")
            waiting = []
        }
    }

    // MARK: - Chats

    func newChat() {
        if running { stop() }
        thread = PanelChatThread()
    }

    func open(_ earlier: PanelChatThread) {
        if running { stop() }
        thread = earlier
    }

    fileprivate var folder: URL {
        HermesBridge.workspaceURL.appendingPathComponent("chats/\(agent.rawValue)", isDirectory: true)
    }

    private func save() {
        guard !thread.messages.isEmpty else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(thread.id.uuidString).json")
        try? JSONEncoder().encode(thread).write(to: url, options: .atomic)
    }

    /// The last 15 saved chats, newest first.
    func history() -> [PanelChatThread] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .compactMap { try? JSONDecoder().decode(PanelChatThread.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updated > $1.updated }
            .prefix(15).map { $0 }
    }
}

#if DEBUG
extension PanelChat {
    /// `-workforceSelfTest <file> -panelChatTest YES -panelChatAccess ask`: a second message goes to Claude Code while it
    /// works on the first, and one to Codex waits for its reply to end. Read-only, and the test chats are not kept.
    static func selfTest() async -> JSONValue {
        guard UserDefaults.standard.string(forKey: accessKey) == PanelChatAccess.ask.rawValue else { return ["problem": "Start it with -panelChatAccess ask"] }
        var report: [String: JSONValue] = [:]
        for chat in [claude, codex] {
            chat.newChat()
            chat.send("Count the files in this folder with your file tools, then reply with the single word ALPHA.")
            try? await Task.sleep(for: .seconds(2))
            let midRun = chat.running
            chat.send("One more thing: put the word BRAVO after it.")
            let shownAtOnce = chat.thread.messages.filter { $0.role == .user }.count, waited = chat.waiting.count
            for _ in 0..<240 where chat.running || !chat.waiting.isEmpty { try? await Task.sleep(for: .milliseconds(500)) }
            report[chat.agent.rawValue] = ["sentWhileWorking": .bool(midRun), "shownAtOnce": .number(Double(shownAtOnce)), "waited": .number(Double(waited)),
                                           "stillRunning": .bool(chat.running),
                                           "messages": .strings(chat.thread.messages.map { "\($0.role.rawValue): \($0.text) \($0.steps)" })]
            try? FileManager.default.removeItem(at: chat.folder.appendingPathComponent("\(chat.thread.id.uuidString).json"))
        }
        return .object(report)
    }
}
#endif

/// The last few kilobytes of stderr, gathered off the main thread.
private final class ErrorTail: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()

    func append(_ chunk: Data) {
        lock.lock(); defer { lock.unlock() }
        data.append(chunk)
        if data.count > 4000 { data = data.suffix(4000) }
    }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}
