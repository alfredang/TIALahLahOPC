import Foundation
import SwiftData
import CryptoKit

/// Bridges the agents' report files to iCloud so the iPhone can read them and reply:
///  * every page in the Hermes `reports/` folder is saved as an `AgentReport` (re-saved when
///    its content changes);
///  * what the agents told the CEO is saved as one page for the iPhone's CEO Update (`WFCEOPage`);
///  * every `ReportReply` — typed here or on the iPhone — is appended once to
///    ~/DigitalWorkforce/replies/replies.jsonl, the file the agents read at the start of a run.
@MainActor
final class UpdatesSync {
    static let shared = UpdatesSync()

    private var context: ModelContext?
    private var timer: Timer?
    private var uploadTask: Task<Void, Never>?

    nonisolated static var repliesURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("DigitalWorkforce/replies/replies.jsonl")
    }

    func start(container: ModelContainer) {
        guard context == nil else { return }
        context = container.mainContext
        sync()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sync() }
        }
    }

    func sync() {
        guard let context else { return }
        exportReplies(context)
        publishCEOPage(context)
        publishPhoneAlerts(context)
        startReportUpload(container: context.container)
    }

    /// CEO Update for the iPhone (spec section 49): one page, written again only when its lines changed.
    /// Only the Mac that runs the agents writes it.
    private func publishCEOPage(_ context: ModelContext) {
        let store = Workforce.shared.store
        guard store.settings.runsAgentsHere else { return }
        let lines = WFCEOPage.lines(MacJobs.shared.updates(store.runs))
        let file = WFCEOPage.file
        var descriptor = FetchDescriptor<AgentReport>(predicate: #Predicate { $0.file == file })
        descriptor.fetchLimit = 1
        guard let found = try? context.fetch(descriptor) else { return }
        if found.isEmpty, lines.isEmpty { return }
        let html = WFCEOPage.html(lines)
        let hash = SHA256.hash(data: Data(html.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        guard found.first?.contentHash != hash else { return }
        let page = found.first ?? {
            let new = AgentReport(file: file)
            context.insert(new)
            return new
        }()
        page.title = WFCEOPage.title
        page.dateKey = ReportPresentation.dayKey()
        page.summary = lines.first?.title ?? ""
        page.html = html
        page.contentHash = hash
        page.modifiedAt = Date()
        try? context.save()
    }

    // MARK: Alerts and reminders → the CEO's phone (spec section 73)

    /// When this Mac began to send. What was on the page before that is not sent.
    private static let alertsSinceKey = "phoneAlerts.since"

    /// One small record for each new Alerts or Reminders line. The phone has asked iCloud to show a notification when
    /// such a record is made, so the banner comes while the phone app is closed. Always on for the Mac that runs the agents.
    /// The records are the list of what was sent: a line whose record is there is never sent again.
    private func publishPhoneAlerts(_ context: ModelContext, now: Date = Date()) {
        let store = Workforce.shared.store
        guard store.settings.runsAgentsHere else { return }
        let defaults = UserDefaults.standard
        let since: Date
        if let known = defaults.object(forKey: Self.alertsSinceKey) as? Date { since = known } else {
            since = Self.debugAlertsSince ?? now
            defaults.set(since, forKey: Self.alertsSinceKey)
        }
        let page = WFPhoneAlerts.page
        guard let rows = try? context.fetch(FetchDescriptor<ReportReply>(predicate: #Predicate { $0.page == page })) else { return }
        let carriers = rows.filter { WFPhoneAlerts.isAlert(source: $0.source) }
        let sent = carriers.compactMap { WFPhoneAlerts.note(id: $0.id.uuidString, page: $0.page, source: $0.source, item: $0.item, text: $0.text, at: $0.createdAt) }
        let lines = WFCEOPage.lines(MacJobs.shared.updates(store.runs), now: now).map { line in
            WFPhoneAlerts.Said(id: line.id, at: line.at, section: WFCEOPage.home(line)?.rawValue, title: line.title, source: line.source, failed: line.failed)
        }
        let fresh = WFPhoneAlerts.fresh(lines, sent: sent, since: since, now: now)
        let old = Set(WFPhoneAlerts.expired(sent, now: now).map(\.id))
        guard !fresh.isEmpty || !old.isEmpty else { return }
        for row in carriers where old.contains(row.id.uuidString) { context.delete(row) }
        for note in fresh {
            guard let id = UUID(uuidString: note.id) else { continue }
            let row = ReportReply(page: page, item: note.workflow, text: note.text, source: note.kind.rawValue)
            row.id = id
            row.createdAt = note.at
            context.insert(row)
        }
        try? context.save()
    }

    /// `-debugPhoneAlerts YES` (sample runs only): the sample lines count as new, so a check sees the records.
    private static var debugAlertsSince: Date? {
        #if DEBUG
        let arguments = CommandLine.arguments
        if arguments.contains("-seedSampleData"), arguments.contains("-debugPhoneAlerts") { return .distantPast }
        #endif
        return nil
    }

    // MARK: Reports → iCloud

    private struct IndexEntry: Decodable {
        var file: String
        var title: String?
        var agent: String?
        var date: String?
        var summary: String?
        var modified: Int?

        private enum Keys: String, CodingKey { case file, title, agent, date, summary, modified }

        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: Keys.self)
            file = try box.decode(String.self, forKey: .file)
            title = try? box.decodeIfPresent(String.self, forKey: .title)
            agent = try? box.decodeIfPresent(String.self, forKey: .agent)
            date = try? box.decodeIfPresent(String.self, forKey: .date)
            summary = try? box.decodeIfPresent(String.self, forKey: .summary)
            modified = ReportPresentation.seconds(box, .modified)
        }
    }

    /// Runs off the main thread with its own context: this reads every report file and loads
    /// every stored report's HTML (8 MB+), which stalled the UI for ~180 ms each minute when it
    /// ran on the main actor. Saves merge into the main context; one pass at a time.
    private func startReportUpload(container: ModelContainer) {
        guard uploadTask == nil else { return }
        let dir = AgentBrowser.reportsURL
        uploadTask = Task.detached(priority: .utility) { [weak self] in
            Self.uploadReports(ModelContext(container), dir: dir)
            await self?.uploadDidFinish()
        }
    }

    private func uploadDidFinish() {
        uploadTask = nil
    }

    nonisolated private static func uploadReports(_ context: ModelContext, dir: URL) {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("index.json")),
              let entries = (try? JSONDecoder().decode(ReportIndexList<IndexEntry>.self, from: data))?.entries else { return }
        let existing = (try? context.fetch(FetchDescriptor<AgentReport>())) ?? []
        var byFile: [String: AgentReport] = [:]
        for report in existing { byFile[report.file] = report }
        var changed = false
        for entry in entries {
            guard let html = try? String(contentsOf: dir.appendingPathComponent(entry.file), encoding: .utf8),
                  html.utf8.count < 700_000 else { continue }
            let displayHTML = ReportPresentation.title(html)
            let title = ReportPresentation.title(entry.title ?? entry.file)
            let hash = SHA256.hash(data: Data(displayHTML.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
            let report = byFile[entry.file] ?? {
                let new = AgentReport(file: entry.file)
                context.insert(new)
                return new
            }()
            guard report.contentHash != hash || report.title != title else { continue }
            report.title = title
            report.agent = entry.agent ?? ""
            report.dateKey = ReportPresentation.day(date: entry.date, file: entry.file) ?? String(entry.file.prefix(10))
            report.summary = entry.summary ?? ""
            report.html = displayHTML
            report.contentHash = hash
            report.modifiedAt = entry.modified.map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? Date()
            changed = true
        }
        if changed { try? context.save() }
    }

    // MARK: Replies

    /// A reply typed in the Mac's page window.
    func addReply(page: String, item: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let context, !trimmed.isEmpty else { return }
        context.insert(ReportReply(page: page, item: item, text: trimmed, source: "mac"))
        try? context.save()
        exportReplies(context)
    }

    /// Appends every reply not yet in replies.jsonl (matched by its id).
    private func exportReplies(_ context: ModelContext) {
        // A record that carries an alert to the phone (spec section 73) is no reply.
        let replies = ((try? context.fetch(FetchDescriptor<ReportReply>(sortBy: [SortDescriptor(\.createdAt)]))) ?? [])
            .filter { !WFPhoneAlerts.isAlert(source: $0.source) }
        guard !replies.isEmpty else { return }
        let url = Self.repliesURL
        let known = Self.lines().compactMap { $0["id"] }
        let seen = Set(known)
        let fresh = replies.filter { !seen.contains($0.id.uuidString) }
        guard !fresh.isEmpty else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var out = Data()
        for reply in fresh {
            let record: [String: String] = [
                "id": reply.id.uuidString,
                "ts": ISO8601DateFormatter().string(from: reply.createdAt),
                "page": reply.page, "item": reply.item, "text": reply.text, "from": reply.source,
            ]
            if let line = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) {
                out.append(line); out.append(Data("\n".utf8))
            }
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile(); handle.write(out); try? handle.close()
        } else {
            try? out.write(to: url)
        }
    }

    nonisolated private static func lines() -> [[String: String]] {
        guard let text = try? String(contentsOf: repliesURL, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: String]
        }
    }

    nonisolated static func savedReplies(forPage page: String) -> [[String: String]] {
        lines().filter { $0["page"] == page }
    }
}
