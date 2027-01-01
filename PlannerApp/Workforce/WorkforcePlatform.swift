import Foundation
import Observation
import Security
import SwiftData
#if os(iOS)
import UIKit
#endif

/// Provider keys, connector tokens and webhook secrets, in this device's Keychain. They are not
/// synced and never leave the device except in the request they authorize.
final class WFKeychainSecrets: WFSecretStore {
    private let service = "com.tertiaryinfotech.plannerapp.workforce"
    private var cache: [String: String] = [:]

    private func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }

    func secret(_ key: String) -> String {
        if let cached = cache[key] { return cached }
        var lookup = query(key)
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let value = SecItemCopyMatching(lookup as CFDictionary, &found) == errSecSuccess
            ? String(decoding: found as? Data ?? Data(), as: UTF8.self) : ""
        cache[key] = value
        return value
    }

    func setSecret(_ value: String, for key: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        cache[key] = trimmed
        SecItemDelete(query(key) as CFDictionary)
        guard !trimmed.isEmpty else { return }
        var item = query(key)
        item[kSecValueData as String] = Data(trimmed.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// The team's shared copy in iCloud's key-value store, compressed. It needs no CloudKit schema,
/// so a new field here can never stall the planner's own sync.
final class WFUbiquitousCloud: WFCloud {
    private static let key = "workforce.v1"
    private let store = NSUbiquitousKeyValueStore.default
    private var observer: NSObjectProtocol?

    func read() -> Data? {
        guard let stored = store.data(forKey: WFUbiquitousCloud.key) else { return nil }
        return (try? (stored as NSData).decompressed(using: .zlib)) as Data? ?? stored
    }

    func write(_ data: Data) {
        let packed = (try? (data as NSData).compressed(using: .zlib)) as Data? ?? data
        store.set(packed, forKey: WFUbiquitousCloud.key)
        store.synchronize()
    }

    func observe(_ changed: @escaping @MainActor () -> Void) {
        observer = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                          object: store, queue: .main) { _ in
            MainActor.assumeIsolated { changed() }
        }
        store.synchronize()
    }
}

/// The planner's to-dos and appointments, for agents that have the planner tool.
@MainActor
final class WFSwiftDataPlanner: WFPlannerBridge {
    private let container: ModelContainer

    init(container: ModelContainer) { self.container = container }

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "EEE d MMM yyyy HH:mm"
        return formatter
    }()

    func list(days: Int) -> String {
        let items = (try? container.mainContext.fetch(FetchDescriptor<PlannerItem>(predicate: #Predicate { !$0.isArchived }))) ?? []
        let now = Date()
        let end = Calendar.current.date(byAdding: .day, value: days, to: now) ?? now
        let todos = items.filter { $0.kind == .task && !$0.isDone }.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
            .prefix(60).map { item -> JSONValue in
                var row: JSONValue = ["title": .string(item.title)]
                if let date = item.date { row["due"] = .string(WFSwiftDataPlanner.stamp.string(from: date)) }
                if !item.assignedTo.isEmpty { row["assignedTo"] = .string(item.assignedTo) }
                return row
            }
        let appointments = items.filter { item in
            guard item.kind == .appointment, let date = item.date else { return false }
            return date >= Calendar.current.startOfDay(for: now) && date <= end
        }.sorted { ($0.date ?? now) < ($1.date ?? now) }.prefix(80).map { item -> JSONValue in
            ["title": .string(item.title), "at": .string(WFSwiftDataPlanner.stamp.string(from: item.date ?? now))]
        }
        return (["todos": .array(Array(todos)), "appointments": .array(Array(appointments))] as JSONValue).text()
    }

    func add(title: String, isAppointment: Bool, date: Date?) throws -> String {
        let item = PlannerItem(title: title, kind: isAppointment ? .appointment : .task, date: date)
        container.mainContext.insert(item)
        try container.mainContext.save()
        let when = date.map { " for \(WFSwiftDataPlanner.stamp.string(from: $0))" } ?? ""
        return "Added the \(isAppointment ? "appointment" : "to-do") \"\(title)\"\(when)."
    }

    #if DEBUG
    /// Empties the planner of a run on sample data, which is in memory.
    func debugEmpty() {
        guard Workforce.isDemo else { return }
        let context = container.mainContext
        for item in (try? context.fetch(FetchDescriptor<PlannerItem>())) ?? [] { context.delete(item) }
        for list in (try? context.fetch(FetchDescriptor<PlannerList>())) ?? [] { context.delete(list) }
        try? context.save()
    }
    #endif

    /// The sample company's goals, tasks and appointments (spec sections 14, 30, 37 and 71). Added only when the
    /// planner has no items at all, archived ones included, so a planner in use is never touched. A project is a
    /// folder under Projects, and a task is in the folder of the project it names. Returns whether anything was added.
    @discardableResult
    func addSampleIfEmpty(_ sample: WFSample = WFSample.all[0], now: Date = Date(), calendar: Calendar = .current) -> Bool {
        let context = container.mainContext
        guard let count = try? context.fetchCount(FetchDescriptor<PlannerItem>()), count == 0 else { return false }
        let plan = sample.plan(now: now, calendar: calendar)
        let lists = (try? context.fetch(FetchDescriptor<PlannerList>())) ?? []
        // A project is a list under the top-level "Projects" list, on iPhone, iPad and Mac alike.
        var folders: [String: PlannerList] = [:]
        if !plan.projects.isEmpty {
            let root: PlannerList = lists.first { $0.parent == nil && $0.name.caseInsensitiveCompare("Projects") == .orderedSame } ?? {
                let made = PlannerList(name: "Projects")
                context.insert(made)
                return made
            }()
            for name in plan.projects {
                folders[name] = (root.children ?? []).first { $0.name.caseInsensitiveCompare(name) == .orderedSame } ?? {
                    let made = PlannerList(name: name, parent: root)
                    context.insert(made)
                    return made
                }()
            }
        }
        for row in plan.items {
            let item = PlannerItem(title: row.title, kind: row.isAppointment ? .appointment : .task, date: row.date)
            (item.id, item.createdAt) = (row.id, row.createdAt)
            // Done the day before, and in the archive as a ticked item is.
            if row.done { (item.isDone, item.isArchived, item.completedAt) = (true, true, now.addingTimeInterval(-86_400)) }
            context.insert(item)
            item.list = row.project.flatMap { folders[$0] }
        }
        // A goal is a planner item here; the loops of the team file name it by this id.
        for (index, goal) in plan.goals.enumerated() {
            let item = PlannerItem(title: goal.title, kind: .goal)
            (item.id, item.createdAt) = (goal.id, now.addingTimeInterval(-60 * Double(index)))
            context.insert(item)
        }
        try? context.save()
        return true
    }
}

/// The Home page's "Key opportunities" request. Every platform sends the same task, and finds
/// the answer again by the marker at the start of a run's task.
enum WFOpportunityScan {
    static let marker = "Opportunity scan:"
    static let task = "Opportunity scan: look at my to-dos, appointments, projects and the team's recent work, then list up to five business opportunities I should act on this week. One line each, most valuable first, each with the next step."
}

/// The app's one team: its store and its engine. Created on first use.
@MainActor
@Observable
final class Workforce {
    static let shared = Workforce()

    let store: WorkforceStore
    let engine: WorkforceEngine
    /// A run the Work screen should open, set when one starts.
    var openRunID: String?
    @ObservationIgnored private var planner: WFSwiftDataPlanner?
    /// Mac: writes the folder of files a sample brings (spec section 71). A disk that refuses does not stop the sample from loading.
    @ObservationIgnored var onSampleLoaded: ((WFSample) -> Void)?
    /// What only this device knows about an agent: its channels, its scheduled jobs, the subscriptions (spec section 61).
    @ObservationIgnored var localFacts: WFLocalFacts?

    /// Screenshot and test runs keep everything in memory: no iCloud, no Keychain, no saved files.
    static var isDemo: Bool {
        #if DEBUG
        return CommandLine.arguments.contains("-seedSampleData")
        #else
        return false
        #endif
    }

    private init() {
        if Workforce.isDemo {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("workforce-demo-\(UUID().uuidString)")
            let defaults = UserDefaults(suiteName: "workforce-demo-\(UUID().uuidString)") ?? .standard
            store = WorkforceStore(directory: directory, secrets: WFMemorySecrets(), defaults: defaults, cloud: nil)
        } else {
            let support = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
                ?? FileManager.default.temporaryDirectory
            store = WorkforceStore(directory: support.appendingPathComponent("Workforce", isDirectory: true),
                                   secrets: WFKeychainSecrets(), cloud: WFUbiquitousCloud())
        }
        engine = WorkforceEngine(store: store)
        // Gives the agents their badges and the company's defaults when the file was written by an older version.
        store.update { _ in }
        #if DEBUG
        if CommandLine.arguments.contains("-workforceDemo") { Workforce.seedDemo(store) }
        if CommandLine.arguments.contains("-workforceDemo"), UserDefaults.standard.bool(forKey: "debugTraining") { Workforce.showTrainingSample(store) }
        if CommandLine.arguments.contains("-workforceLiveDemo") { Workforce.playDemo(store) }
        if CommandLine.arguments.contains("-workforceRosterDemo") {
            var seen = Set<String>()
            store.mirror(Workforce.demoRoster, seen: &seen)
        }
        #endif
        #if os(iOS)
        engine.deviceName = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        engine.deviceName = Host.current().localizedName ?? "Mac"
        #endif
    }

    #if DEBUG
    /// `-debugTraining YES` on sample data: a session has passed, one agent missed it, one never learned, the others are re-trained (spec section 79).
    static func showTrainingSample(_ store: WorkforceStore) {
        let now = Date(), long = now.addingTimeInterval(-70 * 86_400)
        var plan = WFTrainingPlan()
        // A day of the month that is two days ago or more, so that the session is past its first day.
        (plan.day, plan.since) = (min(max(Calendar.current.component(.day, from: now.addingTimeInterval(-3 * 86_400)), 1), 28), long)
        store.update(meta: true) { doc in
            doc.ontologyTraining = plan
            let agents = doc.members.indices.filter { WFTraining.takesPart(doc.members[$0]) }
            for (place, index) in agents.enumerated() {
                doc.members[index].onboardedAt = place == agents.count - 1 && agents.count > 2 ? nil : long
                if place != 0, doc.members[index].onboardedAt != nil { (doc.members[index].trainedAt, doc.members[index].trainingNote) = (now, "I name the new supplier in every order.") }
            }
        }
    }

    /// A made-up roster (`-seedSampleData -workforceRosterDemo`), shaped like what a Mac mirrors
    /// from its Claude Code agents and HR roster: an owner, eleven people and five linked agents.
    static var demoRoster: WFRoster {
        var roster = WFRoster()
        roster.companyName = "Kopi Studio"
        roster.owner = WFRoster.Person(slug: "mei-tan", name: "Mei Tan", role: "Founder", department: "Management", employment: "Full-time")
        let people: [(String, String, String, String, String?)] = [
            ("Arun Pillai", "Operations Manager", "Operations", "Full-time", nil),
            ("Grace Wong", "Sales Executive", "Sales", "Full-time", "arun-pillai"),
            ("Daniel Koh", "Account Manager", "Sales", "Full-time", "arun-pillai"),
            ("Nur Aisyah", "Marketing Executive", "Marketing", "Full-time", "arun-pillai"),
            ("Ben Carter", "Designer", "Marketing", "Part-time", "arun-pillai"),
            ("Priya Nair", "Finance Executive", "Finance", "Full-time", "arun-pillai"),
            ("Lucas Ong", "Developer", "Technology", "Full-time", "arun-pillai"),
            ("Hannah Lee", "Trainer", "Training", "Part-time", "arun-pillai"),
            ("Sam Rivera", "Trainer", "Training", "Part-time", "arun-pillai"),
            ("Ivy Chua", "Marketing Intern", "Marketing", "Intern", "arun-pillai"),
            ("Omar Farid", "", "Technology", "Intern", "arun-pillai"),
        ]
        roster.people = people.map { WFRoster.Person(slug: WFRoster.slug($0.0), name: $0.0, role: $0.1, department: $0.2, employment: $0.3, manager: $0.4) }
        func agent(_ id: String, _ name: String, _ role: String, _ manager: String?, _ model: String, tools: [String] = [],
                   connectors: [String], skills: [String], _ summary: String, _ prompt: String) -> WFRoster.Agent {
            var profile = WFClaudeProfile()
            profile.prompt = prompt
            profile.summary = summary
            profile.model = model
            profile.tools = tools
            profile.connectors = connectors
            profile.skills = skills
            return WFRoster.Agent(id: id, name: name, role: role, manager: manager, profile: profile)
        }
        roster.agents = [
            agent("atlas", "Atlas", "Chief of Staff", nil, "claude-opus-5-5", connectors: ["Planner", "Google Calendar", "Gmail"],
                  skills: ["calendar-sync", "morning-brief"], "Owns the schedule and the morning brief.",
                  "## Mission\nKeep the owner's week clear.\n\n## How you work\n- Check the calendar for clashes every morning.\n- Write the morning brief by 7 am.\n- Ask before you move a meeting.\n\n## Never\n- Never send an email on your own."),
            agent("nova", "Nova", "Chief Growth Officer", nil, "claude-opus-5-5", connectors: ["Web Search", "Gmail"],
                  skills: ["opportunity-scan"], "Finds and sizes growth.",
                  "## Mission\nFind where the next customers come from and say how big each chance is."),
            agent("muse", "Muse", "Marketing Director", "atlas", "claude-sonnet-5-5", tools: ["Read", "Write", "WebSearch"], connectors: ["LinkedIn"],
                  skills: ["linkedin-posts", "blog-pipeline"], "Posts, campaigns and the content calendar.",
                  "## Mission\nWrite the week's posts and keep the content calendar full."),
            agent("ledger", "Ledger", "Finance Officer", "atlas", "claude-sonnet-5-5", connectors: ["Xero"],
                  skills: ["invoice-chase"], "Cash flow, invoices and claims.",
                  "## Mission\nKnow what is owed, chase it politely, and report cash each Monday."),
            agent("mercury", "Mercury", "Sales Director", "nova", "claude-sonnet-5-5", connectors: ["Gmail"],
                  skills: ["proposal-builder"], "Leads, proposals and follow-ups.",
                  "## Mission\nTurn Nova's leads into proposals and follow each one up."),
        ]
        roster.coordinator = "atlas"
        return roster
    }

    /// Screenshot and UI-test data (`-seedSampleData -workforceDemo`): the company team with work
    /// on the board and one finished run. Nothing here is sent anywhere.
    /// Entries in each part of a memory (spec section 48), for pictures and tests: the CEO's handbook and the coordinator's own.
    static func seedMemory(_ store: WorkforceStore) {
        let entries: [(WFMemoryNote.Part, String, String)] = [
            (.instruction, "Keep reports to one page", "The CEO reads them on the phone"), (.instruction, "Quote prices in Singapore dollars", ""),
            (.fact, "The shop is closed on Sunday", ""), (.preference, "I like short emails", ""), (.commitment, "Send the catering quote by Friday", "")]
        for keeper in [store.doc.ceo?.id, store.doc.coordinator?.id].compactMap({ $0 }) {
            for (part, text, why) in entries { store.remember(text, kind: part.kind, why: why, section: part.section, memberId: keeper) }
            // One that goes in ten days, and one the CEO keeps (spec section 56).
            let old = Calendar.current.date(byAdding: .month, value: -WFMemoryRules.standard, to: Date().addingTimeInterval(10 * 86_400)) ?? Date()
            store.remember("The bean supplier is closed in the first week of January", by: "Nova", memberId: keeper, at: old)
            store.remember("Table 4 is always kept for the landlord", memberId: keeper)
            if let kept = store.doc.member(keeper)?.memory.last { store.keep(kept, true, memberId: keeper) }
        }
    }

    private static func seedDemo(_ store: WorkforceStore) {
        store.createStarterTeam()
        seedMemory(store)
        store.setMeta { doc in
            doc.companyName = "Kopi Studio"
            doc.mission = "Help small cafes sell more with simple marketing."
            doc.about = "Kopi Studio sells a monthly marketing kit to independent cafes: one offer, one email and one counter card, ready to use. Customers are owner-run cafes with no marketing staff."
        }
        let agents = store.doc.members.filter(\.isAgent)
        func id(_ name: String) -> String? { agents.first { $0.name == name }?.id }
        for (name, kind) in [("Staff", WFMemberKind.human), ("Trainers", .human), ("Research", .agent)] { _ = store.saveGroup(name: name, kind: kind) }
        func group(_ name: String) -> String? { store.doc.groups.first { $0.name == name }?.id }
        for member in store.doc.members where !member.isAgent { store.setGroup(group("Staff"), for: member.id) }
        if let nova = id("Nova") { store.setGroup(group("Research"), for: nova) }
        if let atlas = id("Atlas") {
            var brief = WFSchedule()
            brief.name = "Morning brief"
            brief.prompt = "List today's appointments and the three to-dos that matter most."
            brief.time = "07:00"
            store.saveJob(brief, for: atlas)
        }
        let board: [(String, String, WFCardStatus, String?, String)] = [
            ("Plan the January promotion", "Three offers a cafe can run with no extra staff.", .triage, nil, ""),
            ("List ten cafes to contact", "Independent cafes in the east, with an owner contact.", .todo, id("Nova"), ""),
            ("Compare loyalty card apps", "Price, setup time and what the customer sees.", .running, id("Nova"), ""),
            ("Write the welcome email", "For new subscribers. Friendly, under 120 words.", .review, id("Echo"),
             "Subject: Welcome to Kopi Studio\n\nThanks for joining. Each week you get one idea you can try in your cafe the same day."),
            ("Summarise last month's feedback", "Group the comments and name the top three themes.", .done, id("Atlas"),
             "Top themes: faster replies, clearer pricing, more examples.")
        ]
        for (index, entry) in board.enumerated() {
            var card = WFCard()
            card.title = entry.0
            card.detail = entry.1
            card.status = entry.2
            card.assigneeId = entry.3
            card.result = entry.4
            card.createdAt = Date().addingTimeInterval(Double(-3600 * (index + 1)))
            card.updatedAt = card.createdAt
            if entry.2 == .running { card.runningOn = "Mac" }
            store.save(card)
        }
        // Recorded first so the newer run stays on top of the list.
        if let atlas = agents.first(where: { $0.name == "Atlas" }) {
            var scan = WFRun()
            scan.memberId = atlas.id
            scan.memberName = atlas.nameAndRole
            scan.input = WFOpportunityScan.task
            scan.output = "1. Three cafes asked about loyalty cards last month. Next step: send them the comparison Nova is finishing.\n2. The January offer can run as a paid pilot. Next step: price it and offer it to two cafes this week.\n3. The welcome email is ready for review. Next step: approve it so new subscribers get it from Monday.\n4. A site visit is booked this week. Next step: bring the counter card sample and ask for a referral."
            scan.status = .succeeded
            scan.startedAt = Date().addingTimeInterval(-5400)
            scan.endedAt = Date().addingTimeInterval(-5340)
            store.record(scan)
        }
        if let atlas = agents.first(where: { $0.name == "Atlas" }) {
            var run = WFRun()
            run.memberId = atlas.id
            run.memberName = atlas.nameAndRole
            run.input = "Draft a one-page plan for the January promotion."
            run.output = "January plan\n\n1. Offer: a second coffee at half price before 10 am.\n2. Nova lists ten cafes to contact this week.\n3. Echo writes the welcome email and the counter card.\n\nNext step for you: approve the offer."
            run.status = .succeeded
            run.steps = [WFRunStep(kind: .handoff, title: "Asked Nova (Market Researcher)", detail: "Which morning offers work for small cafes?"),
                         WFRunStep(kind: .handoff, title: "Asked Echo (Customer Service Lead)", detail: "Write the offer in two lines for a counter card."),
                         WFRunStep(kind: .tool, title: "board_add", detail: "List ten cafes to contact")]
            run.startedAt = Date().addingTimeInterval(-900)
            run.endedAt = Date().addingTimeInterval(-840)
            store.record(run)
        }
        if CommandLine.arguments.contains("-workforceKanban") { store.setMeta { $0.mode = .kanban } }
        var settings = store.settings
        settings.consented = true
        store.settings = settings
    }
    #endif

    #if DEBUG
    /// Plays a made-up task on the Live team view (`-seedSampleData -workforceDemo -workforceLiveDemo`):
    /// three layers, one tool call, about twenty seconds. No model is called.
    private static func playDemo(_ store: WorkforceStore) {
        func named(_ name: String) -> WFMember { store.doc.members.first { $0.name == name } ?? WFMember() }
        var tool = WFConnector()
        tool.name = "Tavily"
        tool.url = "https://mcp.tavily.com/mcp/"
        try? store.save(tool)
        let atlas = named("Atlas"), nova = named("Nova"), echo = named("Echo")
        _ = store.setManager(echo.id, nova.id)
        func start(_ id: String, _ member: WFMember, _ parent: String?, _ input: String) {
            if let parent, var above = store.run(parent) {
                above.steps.append(WFRunStep(kind: .handoff, title: "Asked \(member.displayName)", detail: input))
                store.record(above)
            }
            store.record(WFRun(id: id, parentRunId: parent, memberId: member.id, memberName: member.displayName, input: input, startedAt: Date()))
        }
        func end(_ id: String, _ output: String) {
            guard var run = store.run(id) else { return }
            run.output = output
            run.status = .succeeded
            run.endedAt = Date()
            store.record(run)
        }
        Task { @MainActor in
            func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
            await wait(5)
            start("live-1", atlas, nil, "Find a morning offer for small cafes and write the counter card.")
            await wait(3)
            start("live-2", nova, "live-1", "Which morning offers work for small cafes?")
            await wait(2)
            if var run = store.run("live-2") {
                run.steps.append(WFRunStep(kind: .tool, title: "Tavily: search", detail: "cafe offers"))
                store.record(run)
            }
            await wait(2)
            start("live-3", echo, "live-2", "Write the offer in two lines for a counter card.")
            await wait(4)
            end("live-3", "Second coffee half price before 10 am.\nAsk at the counter.")
            await wait(2)
            end("live-2", "A second coffee at half price before 10 am brings regulars in early.")
            await wait(3)
            end("live-1", "Offer: a second coffee at half price before 10 am.\n\nCounter card: Second coffee half price before 10 am. Ask at the counter.")
        }
    }
    #endif

    /// A sample company, and its planner rows when the planner is empty. Refused when the team has
    /// members, unless they are to be replaced. Nothing runs and no model is called.
    @discardableResult
    func loadSampleCompany(_ sample: WFSample, replace: Bool = false) -> Bool {
        guard store.loadSampleCompany(sample, replace: replace) else { return false }
        // The goals are planner items: in a planner that is in use they are not added, so their loops have nothing to stand on.
        if let planner, !planner.addSampleIfEmpty(sample) { store.clearGoalLoops() }
        // Its folder of files, so that it is there to attach (spec section 71).
        onSampleLoaded?(sample)
        return true
    }

    #if DEBUG
    /// `-seedSampleData -debugLoadSample <id>`: a sample company in place of the team, with its own planner items in
    /// place of the made-up ones. Only on sample data, where the planner is in memory.
    func debugLoadSample(_ id: String) {
        guard Workforce.isDemo, let sample = WFSample.named(id) else { return }
        planner?.debugEmpty()
        _ = loadSampleCompany(sample, replace: true)
    }
    #endif

    /// Gives agents the planner and starts the loop that moves the board and fires schedules.
    func attach(container: ModelContainer) {
        guard planner == nil else { return }
        let planner = WFSwiftDataPlanner(container: container)
        self.planner = planner
        engine.planner = planner
        guard !Workforce.isDemo else { return }
        engine.startLoop()
    }
}
