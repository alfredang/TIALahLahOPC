import Foundation
import Observation

/// This Mac as a linked device of a WhatsApp account, like WhatsApp Web, through a small Node program
/// (Resources/whatsapp-bridge). It uses an unofficial library: WhatsApp can block an account for it.
@MainActor
@Observable
final class WhatsAppLink {
    enum State: Equatable { case off, installing, starting, scan(String), on(String), waiting, failed(String) }
    struct Message { var from: String; var isSelf: Bool; var text: String }

    private(set) var state = State.off
    @ObservationIgnored var onMessage: ((Message) -> Void)?
    @ObservationIgnored private var process: LineProcess?
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private let requests = LineRequests()
    @ObservationIgnored private var allowed: JSONValue = [:]

    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Planner/whatsapp", isDirectory: true)
    static var hasSignIn: Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent("auth/creds.json").path) }
    var number: String? { if case .on(let number) = state { number } else { nil } }

    func start(own: Bool, numbers: [String]) {
        allow(own: own, numbers: numbers)
        guard process == nil, starting == nil else { return }
        starting = Task { [weak self] in
            do { try await self?.launch() } catch {
                if !Task.isCancelled { self?.state = .failed(WorkforceEngine.text(of: error)) }
            }
            self?.starting = nil
        }
    }

    func allow(own: Bool, numbers: [String]) {
        allowed = ["op": "allow", "own": .bool(own), "numbers": .strings(numbers)]
        process?.send(allowed)
    }

    private func launch() async throws {
        let files = FileManager.default
        guard let source = Bundle.main.url(forResource: "whatsapp-bridge", withExtension: nil) else { throw WFRunError.message("The WhatsApp link is missing from this app.") }
        try files.createDirectory(at: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = Self.folder.appendingPathComponent("package-lock.json"), newLock = source.appendingPathComponent("package-lock.json")
        let done = Self.folder.appendingPathComponent("installed")
        // The library is fetched once, in exactly the version this app was tested with; no install script runs.
        let isInstalled = files.fileExists(atPath: done.path) && files.contentsEqual(atPath: lock.path, andPath: newLock.path)
        for name in ["package.json", "package-lock.json", "bridge.mjs"] {
            let copy = Self.folder.appendingPathComponent(name)
            try? files.removeItem(at: copy)
            try files.copyItem(at: source.appendingPathComponent(name), to: copy)
        }
        if !isInstalled {
            state = .installing
            try? files.removeItem(at: done)
            let result = try await WFCommandLine.run("npm", arguments: ["--prefix", Self.folder.path, "ci", "--ignore-scripts", "--omit=dev", "--no-fund", "--no-audit"], input: "")
            guard result.code == 0 else {
                throw WFRunError.message(result.code == 127 ? "WhatsApp needs Node.js on this Mac. Install it from nodejs.org, then connect again."
                                         : "The WhatsApp library could not be installed. \(result.stderr.split(whereSeparator: \.isNewline).last ?? "")")
            }
            files.createFile(atPath: done.path, contents: nil)
        }
        try Task.checkCancellation()
        state = .starting
        let process = LineProcess(onLine: { [weak self] in self?.take($0) }, onEnd: { [weak self] in self?.ended() })
        try process.start(["node", Self.folder.appendingPathComponent("bridge.mjs").path, Self.folder.appendingPathComponent("auth").path], directory: Self.folder)
        self.process = process
        process.send(allowed)
    }

    private func take(_ line: JSONValue) {
        if let id = line["id"].intValue { requests.answer(id, line); return }
        switch line["event"].stringValue {
        case "qr": state = .scan(line["qr"].stringValue ?? "")
        case "open": state = .on(line["number"].stringValue ?? "")
        case "waiting": if number != nil { state = .waiting }
        case "loggedOut":
            forget()
            state = .failed("WhatsApp ended the link. Connect again to scan a new code.")
        case "message":
            onMessage?(Message(from: line["from"].stringValue ?? "", isSelf: line["self"].boolValue == true, text: line["text"].stringValue ?? ""))
        default: break
        }
    }

    private func ended() {
        let words = process?.lastWords ?? ""
        process = nil
        requests.fail("WhatsApp is not connected.")
        if case .failed = state { return }
        guard state != .off else { return }
        state = .failed("The WhatsApp link stopped.\(words)")
    }

    /// Stops it. The sign-in stays, so it can go on later.
    func stop() {
        starting?.cancel()
        starting = nil
        state = .off
        process?.stop()
        process = nil
        requests.fail("WhatsApp is not connected.")
    }

    /// Ends the link at WhatsApp too, and removes the sign-in from this Mac.
    func signOut() async {
        process?.send(["op": "logout"])
        if process != nil { try? await Task.sleep(for: .seconds(2)) }
        stop()
        forget()
    }

    private func forget() { try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent("auth")) }

    func send(_ text: String, to number: String) async throws {
        guard let process, self.number != nil else { throw WFRunError.message("WhatsApp is not connected.") }
        for part in ChannelText.parts(text, limit: 3_500) {
            let answer = try await requests.ask(name: "WhatsApp", seconds: 60) { id in
                process.send(["op": "send", "id": .number(Double(id)), "to": .string(number), "text": .string(ChannelText.whatsApp(part))])
            }
            if let problem = answer["problem"].stringValue { throw WFRunError.message(problem) }
        }
    }

    func typing(to number: String) { process?.send(["op": "typing", "to": .string(number)]) }

    #if DEBUG
    func showSample(_ state: State) { self.state = state }
    #endif
}
