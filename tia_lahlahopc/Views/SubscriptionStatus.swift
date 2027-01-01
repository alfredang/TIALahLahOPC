import SwiftUI

/// One sign-in from the app (spec section 64): starts the program's own, shows its link and code, and ends it.
/// The program keeps the sign-in; what it writes is read for the link and the code and kept nowhere.
@MainActor @Observable
final class MacSignIn {
    let kind: WFRunnerKind
    private(set) var url = ""
    private(set) var code = ""
    private(set) var error = ""
    private(set) var done = false
    private(set) var sent = false

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: FileHandle?
    @ObservationIgnored private var output = ""
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var quitting: (any NSObjectProtocol)?
    @ObservationIgnored private var opened = false

    init(_ kind: WFRunnerKind) { self.kind = kind }

    func start() {
        stop()
        (url, code, error, done, sent, output, opened) = ("", "", "", false, false, "", false)
        let process = Process()
        // A login shell for the user's own PATH, which then becomes the program: ending it ends the program.
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", #"exec "$@""#, "zsh", kind == .claudeCode ? "claude" : "codex"] + WFSignIn.arguments(kind)
        var environment = TerminalAgent.environment()
        for name in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT"] { environment[name] = nil }
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stdout
        // A program that has gone must not take the app with it when the code is written.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        stdout.fileHandleForReading.readabilityHandler = { [weak self, weak process] handle in
            let piece = handle.availableData
            guard !piece.isEmpty else { handle.readabilityHandler = nil; return }
            let text = String(decoding: piece, as: UTF8.self)
            Task { @MainActor in
                guard let self, let process, self.process === process else { return }
                self.read(text)
            }
        }
        process.terminationHandler = { [weak self] ended in
            let status = ended.terminationStatus
            Task { @MainActor in
                guard let self, self.process === ended else { return }
                await MacSubscriptions.shared.check()
                guard self.process === ended else { return }
                self.finish(status == 0 && MacSubscriptions.shared.signedIn.contains(self.kind) ? "" : WFSignIn.failed(self.kind))
            }
        }
        do { try process.run() } catch {
            self.error = WFSignIn.failed(kind)
            return
        }
        self.process = process
        input = stdin.fileHandleForWriting
        quitting = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak process] _ in
            if process?.isRunning == true { process?.terminate() }
        }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(WFSignIn.minutes * 60))
            if !Task.isCancelled { self?.finish(WFSignIn.expired) }
        }
    }

    private func read(_ text: String) {
        guard output.count < 100_000 else { return }
        output += text
        let found = WFSignIn.read(kind, output)
        guard !found.url.isEmpty, kind != .codex || !found.code.isEmpty else { return }
        (url, code) = (found.url, found.code)
        // Claude Code opens the browser itself; Codex only prints its link.
        if kind == .codex, !opened, let link = URL(string: url) {
            opened = true
            NSWorkspace.shared.open(link)
        }
    }

    /// The code of Claude's page, to the waiting program. Empty when it went, else why not.
    func submit(_ text: String) -> String {
        guard let code = WFSignIn.pastedCode(text) else { return WFSignIn.notACode }
        guard process?.isRunning == true, let input, (try? input.write(contentsOf: Data((code + "\n").utf8))) != nil else {
            return "The sign-in is no longer waiting. Try again."
        }
        sent = true
        return ""
    }

    private func finish(_ why: String) {
        stop()
        (error, done) = (why, why.isEmpty)
    }

    func stop() {
        timer?.cancel()
        if let quitting { NotificationCenter.default.removeObserver(quitting) }
        quitting = nil
        let running = process
        process = nil
        input = nil
        if running?.isRunning == true { running?.terminate() }
    }
}

/// Whether Claude Code and Codex are signed in on this Mac, for Company ▸ AI Providers and its row's dot.
@MainActor @Observable
final class MacSubscriptions {
    static let shared = MacSubscriptions()
    private(set) var states: [WFRunnerKind: SubscriptionStatus] = [:]
    var signedIn: Set<WFRunnerKind> { Set(states.filter { $0.value.signedIn }.keys) }

    func check() async {
        async let claude = SubscriptionStatus.read(.claudeCode), codex = SubscriptionStatus.read(.codex)
        states = [.claudeCode: await claude, .codex: await codex]
    }
}

extension WFAISetup {
    /// What this Mac has now.
    @MainActor init(_ store: WorkforceStore) {
        self.init(runner: store.settings.defaultRunner, model: store.settings.newAgentModel,
                  keys: Set(WFProvider.allCases.filter { !store.secrets.secret(WFSecretKey.provider($0)).isEmpty }),
                  signedIn: MacSubscriptions.shared.signedIn)
    }
}

/// What `claude auth status` or `codex login status` says.
struct SubscriptionStatus: Equatable {
    var signedIn: Bool
    var text: String
    /// The program is not on this Mac.
    var missing = false

    static func read(_ kind: WFRunnerKind) async -> SubscriptionStatus {
        let claude = kind == .claudeCode
        do {
            let result = try await WFCommandLine.run(claude ? "claude" : "codex", arguments: claude ? ["auth", "status"] : ["login", "status"], input: "")
            return claude ? self.claude(result.stdout) : codex(String(decoding: result.stdout, as: UTF8.self) + result.stderr)
        } catch {
            return SubscriptionStatus(signedIn: false, text: "Not installed", missing: true)
        }
    }

    static func claude(_ output: Data) -> SubscriptionStatus {
        let json = (try? JSONSerialization.jsonObject(with: output)) as? [String: Any]
        guard json?["loggedIn"] as? Bool == true else {
            return SubscriptionStatus(signedIn: false, text: "Not signed in")
        }
        guard let plan = json?["subscriptionType"] as? String, !plan.isEmpty else {
            return SubscriptionStatus(signedIn: true, text: "Signed in, without a subscription")
        }
        return SubscriptionStatus(signedIn: true, text: "Signed in, \(plan.capitalized) plan")
    }

    static func codex(_ output: String) -> SubscriptionStatus {
        if output.contains("Logged in using ChatGPT") { return SubscriptionStatus(signedIn: true, text: "Signed in with ChatGPT") }
        if output.contains("Logged in") { return SubscriptionStatus(signedIn: true, text: "Signed in with an API key, not a subscription") }
        return SubscriptionStatus(signedIn: false, text: "Not signed in")
    }
}
