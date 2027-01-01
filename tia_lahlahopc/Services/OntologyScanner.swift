import AppKit
import Observation

/// Company Ontology: an agent reads the company's sources and proposes pages (spec sections 74 and 78). This is the only place that
/// starts a scan: from the CEO's press on the sheet, or for the scheduled job while the CEO's standing authorisation stands.
/// No agent tool, workflow or `planner://` command reaches it.
@MainActor
@Observable
final class OntologyScanner {
    static let shared = OntologyScanner()

    /// A scan the CEO started is running.
    private(set) var busy = false
    private(set) var problem = ""
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var active: Set<String> = []

    private var store: WorkforceStore { Workforce.shared.store }
    private var engine: WorkforceEngine { Workforce.shared.engine }
    /// The places of the standing authorisation, with their paths: on this Mac only, never in the team file.
    private static let placesKey = "ontologyScan.places"

    /// The files of a scan: the places the CEO picked, and nothing else.
    final class Picked: WFScanFiles {
        let places: [WFFiles.Attached]
        init(_ places: [WFFiles.Attached]) { self.places = places }
        func list(_ path: String) async throws -> String {
            let places = places
            return try await Task.detached { try ChatFiles.scanList(places, path) }.value
        }
        func read(_ path: String) async throws -> String {
            let places = places
            return try await Task.detached { try ChatFiles.scanRead(places, path) }.value
        }
    }

    /// What the CEO may pick: not the whole disk, the home folder or the Library, which hold far more than the company.
    static func mayPick(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path, home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        return path != "/" && path != home && !ChatFiles.inside(path, home) && !ChatFiles.inside(home + "/Library", path) && path != "/Users"
    }
    static let tooWide = "Choose a folder of the company, not your whole home folder, the Library or the disk."

    /// The CEO pressed Authorise on the sheet. With `standing`, the authorisation also stands for the scheduled job.
    func authorise(agent: WFMember, sources: WFScanSources, places: [WFFiles.Attached], standing: (every: WFScanStanding.Every, until: Date)?) {
        guard !busy, !sources.isEmpty else { return }
        let by = store.doc.ceo?.displayName ?? "The CEO"
        if let standing {
            var kept = WFScanStanding()
            (kept.by, kept.at, kept.every, kept.agentId, kept.sources, kept.device) = (by, Date(), standing.every, agent.id, sources, engine.deviceName)
            kept.until = WFOntologyScan.until(standing.until, givenAt: kept.at)
            store.update(meta: true) { $0.ontologyScanStanding = kept }
            if !HermesBridge.isSampleRun { UserDefaults.standard.set(try? JSONEncoder().encode(places), forKey: Self.placesKey) }
            var job = MacJobs.shared.jobs.first { $0.id == WFOntologyScan.jobID } ?? MacJob(id: WFOntologyScan.jobID, name: WFOntologyScan.jobName, cron: standing.every.cron)
            (job.name, job.enabled, job.cron, job.memberId, job.minutes, job.note) = (WFOntologyScan.jobName, true, standing.every.cron, agent.id, WFOntologyScan.minutes, nil)
            MacJobs.shared.save(job, instructions: WFOntologyScan.jobInstructions)
        }
        (busy, problem) = (true, "")
        task = Task { [weak self] in
            guard let self else { return }
            let record = await self.engine.scan(agent, sources: sources, by: by, files: places.isEmpty ? nil : Picked(places))
            if record.status == .failed { self.problem = record.note }
            self.busy = false
        }
    }

    /// Stops the scan the CEO started.
    func stop() { task?.cancel() }

    /// The CEO withdrew the standing authorisation: the job goes with it.
    func withdraw() {
        store.update(meta: true) { $0.ontologyScanStanding = nil }
        UserDefaults.standard.removeObject(forKey: Self.placesKey)
        if let job = MacJobs.shared.jobs.first(where: { $0.id == WFOntologyScan.jobID }) { MacJobs.shared.delete(job) }
    }

    private static func day(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .omitted) }

    /// The scheduled job. Without a standing authorisation that stands on this Mac it reads nothing and says why.
    func runStanding(_ job: MacJob, byHand: Bool) async throws -> String {
        let doc = store.doc, standing = doc.ontologyScanStanding
        let state = WFOntologyScan.state(standing, now: Date(), device: engine.deviceName, agents: doc.members)
        guard state == .stands, let standing, let agent = doc.member(standing.agentId) else {
            var why = WFOntologyScan.why(state)
            if case .ended(let end) = state {
                why = WFOntologyScan.why(state, day: Self.day(end))
                // It asks once, then stays off until the CEO gives it again.
                var off = MacJobs.shared.jobs.first { $0.id == job.id } ?? job
                (off.enabled, off.note) = (false, "The standing authorisation ended on \(Self.day(end)).")
                MacJobs.shared.save(off)
            }
            return why
        }
        let places = UserDefaults.standard.data(forKey: Self.placesKey).flatMap { try? JSONDecoder().decode([WFFiles.Attached].self, from: $0) } ?? []
        guard standing.sources.folders.isEmpty || !places.isEmpty else { return WFOntologyScan.why(.elsewhere(standing.device)) }
        let record = await engine.scan(agent, sources: standing.sources, by: standing.by, standing: true, files: places.isEmpty ? nil : Picked(places),
                                       job: job.id, origin: byHand ? MacJobs.handOrigin : "job")
        guard record.status == .done else {
            if Task.isCancelled { throw CancellationError() }
            throw WFRunError.message(record.note)
        }
        return store.runs.first { $0.id == record.runId }?.output ?? ""
    }

    /// A scan whose record still says it runs, though the app was closed meanwhile, has failed.
    func tidy() {
        let scans = store.doc.ontologyScans
        guard !busy, scans.contains(where: { $0.status == .running }), !MacJobs.shared.running.contains(WFOntologyScan.jobID) else { return }
        store.update(meta: true) { $0.ontologyScans = WFOntologyScan.tidy(scans, now: Date()) }
    }

    #if DEBUG
    /// `-debugScanProposals YES`, on sample data only: made-up scans and proposals, for pictures.
    func showSample() {
        guard Workforce.isDemo, store.doc.ontologyScans.isEmpty else { return }
        let agent = store.doc.members.first(where: WFOntologyScan.canScan)
        func proposal(_ kind: WFScanProposal.Kind, _ page: String, _ text: String, _ reason: String, _ source: String, find: String = "") -> WFScanProposal {
            var one = WFScanProposal()
            (one.kind, one.page, one.text, one.reason, one.source, one.find) = (kind, page, text, reason, source, find)
            return one
        }
        var sources = WFScanSources()
        (sources.email, sources.connectorId, sources.connectorName, sources.days, sources.folders) = (true, "sample", "Gmail", 90, ["Handbook", "Price list 2027.xlsx"])
        (sources.calendar, sources.documents, sources.accounts, sources.work) = (WFScanPlace(id: "sample", name: "Google Calendar"), WFScanPlace(id: "sample", name: "Google Drive"), WFScanPlace(id: "sample", name: "QuickBooks"), true)
        var first = WFScanRecord()
        (first.at, first.endedAt, first.by, first.status, first.sources) = (Date().addingTimeInterval(-3_600), Date().addingTimeInterval(-3_300), "Sam", .done, sources)
        (first.agentId, first.agentName, first.provider, first.model) = (agent?.id ?? "", agent?.displayName ?? "Nova", "Claude", "claude-sonnet-5-5")
        (first.read, first.searches) = (WFScanCounts(emails: 34, calendar: 2, documents: 5, accounts: 4, work: 11, files: 6), 7)
        first.proposals = [
            proposal(.new, "Suppliers", "Who the company buys from, and on what terms.\n\nWHO SUPPLIES WHAT\n- Bean House: coffee beans, every Tuesday.\n- Paper and Cup: cups and lids, every second Friday.\n\nTERMS AND LEAD TIMES\n- Beans are paid within 30 days of the invoice.\n- An order placed before Thursday noon arrives the next Tuesday.",
                     "Agents that order stock must know who delivers what, and when.", "Email: Delivery terms for 2027, 12 Dec 2026"),
            proposal(.add, "Customers", "WHAT THEY COMPLAIN ABOUT\n- Offices ask for an invoice each month, not each order.", "Three offices asked for the same thing this quarter.", "Email: Monthly invoice, please, 3 Dec 2026"),
            proposal(.replace, "Products and Services", "- Catering for meetings: from 12 people, ordered two working days ahead.", "The price list of 2027 changed the smallest order.", "File: Price list 2027.xlsx",
                     find: "- Catering for meetings: from 8 people, ordered one working day ahead."),
        ]
        first.proposed = 4
        first.accepted = 1
        var second = WFScanRecord()
        (second.at, second.endedAt, second.by, second.status, second.standing) = (Date().addingTimeInterval(-8 * 86_400), Date().addingTimeInterval(-8 * 86_400 + 200), "Sam", .done, true)
        (second.agentId, second.agentName, second.provider, second.model, second.sources) = (first.agentId, first.agentName, first.provider, first.model, sources)
        (second.read, second.proposed, second.accepted, second.rejected) = (WFScanCounts(emails: 21, calendar: 1, work: 4, files: 4), 2, 1, 1)
        var standing = WFScanStanding()
        (standing.by, standing.at, standing.until, standing.agentId, standing.sources, standing.device) = ("Sam", Date().addingTimeInterval(-9 * 86_400), Date().addingTimeInterval(60 * 86_400), first.agentId, sources, engine.deviceName)
        store.update(meta: true) { doc in
            doc.ontologyScans = [first, second]
            doc.ontologyScanStanding = standing
        }
    }
    #endif
}
