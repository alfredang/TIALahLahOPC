import Foundation

/// A program on this Mac that talks in lines of JSON over its standard input and output: an MCP server,
/// the Google helper or the WhatsApp link. It ends when this app goes away, because its input closes.
@MainActor
final class LineProcess {
    private let process = Process()
    private let input = Pipe(), output = Pipe(), errors = Pipe()
    private let writing = DispatchQueue(label: "lahlah.line-process")
    private var buffer = Data()
    private let onLine: (JSONValue) -> Void
    private let onEnd: () -> Void
    private(set) var isRunning = false
    /// The last of what it printed as errors, to explain a failure.
    private(set) var complaint = ""

    init(onLine: @escaping (JSONValue) -> Void, onEnd: @escaping () -> Void) {
        self.onLine = onLine
        self.onEnd = onEnd
    }

    func start(_ command: [String], environment: [String: String] = [:], directory: URL? = nil) throws {
        // A login shell, so the owner's own PATH applies; arguments are positional, never spliced into the line.
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", #"exec "$@""#, "zsh"] + command
        process.environment = TerminalAgent.environment().merging(environment) { $1 }
        process.currentDirectoryURL = directory ?? FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // In order: the main queue, not a task each.
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(data) } }
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.complaint = String(((self?.complaint ?? "") + String(decoding: data, as: UTF8.self)).suffix(2_000)) } }
        }
        // One that has gone must not take the app with it when it is written to.
        fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        isRunning = true
    }

    private func take(_ data: Data) {
        guard !data.isEmpty else {
            guard isRunning else { return }
            isRunning = false
            onEnd()
            return
        }
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<end])
            buffer = Data(buffer[buffer.index(after: end)...])
            if let message = try? JSONValue.parse(line), message.objectValue != nil { onLine(message) }
        }
    }

    func send(_ message: JSONValue) {
        guard isRunning else { return }
        let line = message.data() + Data("\n".utf8), handle = input.fileHandleForWriting
        // A failed write means the program ended, which its output reports.
        writing.async { try? handle.write(contentsOf: line) }
    }

    /// Closes its input, which tells it to finish, and ends it if it does not.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        let handle = input.fileHandleForWriting, process = process
        writing.async { try? handle.close() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if process.isRunning { process.terminate() } }
    }

    /// One line for the owner: what it said last, if anything.
    var lastWords: String {
        let line = complaint.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
        return line.isEmpty ? "" : " It said: \(line.suffix(300))"
    }
}

/// Requests with an id and the answers that come back for them.
@MainActor
final class LineRequests {
    private var waiting: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var lastID = 0
    var isIdle: Bool { waiting.isEmpty }

    /// Hands a new id to `send` and waits for `answer` with that id.
    func ask(name: String, seconds: Int, send: (Int) -> Void) async throws -> JSONValue {
        lastID += 1
        let id = lastID
        let timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.take(id)?.resume(throwing: WFRunError.message("\(name) did not answer in time.")) }
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            send(id)
        }
    }

    private func take(_ id: Int) -> CheckedContinuation<JSONValue, Error>? { waiting.removeValue(forKey: id) }
    func answer(_ id: Int, _ value: JSONValue) { take(id)?.resume(returning: value) }

    func fail(_ text: String) {
        let left = waiting
        waiting = [:]
        left.values.forEach { $0.resume(throwing: WFRunError.message(text)) }
    }
}
