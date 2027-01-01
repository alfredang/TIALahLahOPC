import Foundation
import Observation

/// One step inside a run: a tool call, a hand-off to another member, or a note.
struct WFRunStep: Hashable, Sendable, Codable {
    enum Kind: String, Codable, Sendable { case tool, handoff, note }
    var at = Date()
    var kind = Kind.note
    var title = ""
    var detail = ""
}

/// One step of a job's workflow in one run: what the agent reported about it (spec section 40).
struct WFFlowState: Hashable, Sendable, Codable {
    enum State: String, Codable, Sendable { case waiting, running, done, skipped, failed }
    var title: String
    var state = State.waiting
    var startedAt: Date?
    var endedAt: Date?
    var note = ""
}

/// A record of one agent run, kept on this device only.
struct WFRun: Hashable, Sendable, Codable, Identifiable {
    enum Status: String, Codable, Sendable { case running, succeeded, failed }
    var id = UUID().uuidString.lowercased()
    var parentRunId: String?
    var memberId = ""
    var memberName = ""
    var origin = "task"
    var input = ""
    var output = ""
    var status = Status.running
    var error = ""
    var steps: [WFRunStep] = []
    var startedAt = Date()
    var endedAt: Date?
    /// The team it was for; nil is the whole company.
    var teamId: String?
    /// The to-do it was started from, if any.
    var itemId: String?
    /// The project it is part of, if any (spec section 20).
    var projectId: String?
    /// How the team worked on it: `hub`, `kanban` or `a2a`. Nil in older records and when the team's own way applied.
    var mode: String?
    /// The scheduled job it is a run of, by the job's id (spec section 27).
    var job: String?
    /// The steps of that job as they were when the run started, and how far each got. Nil in older records.
    var flow: [WFFlowState]?
    /// A program gathered facts before this run started.
    var collected: Bool?
    /// The files its agents saved in the attached folders, by their names in the chat (spec section 57). Nil when there are none.
    var saved: [String]?
    /// The tokens of this run's own calls to the model, as the provider reported them (spec section 61). Nil when it reported none.
    var tokensIn: Int?
    var tokensOut: Int?
    /// The A2A message that started it (spec section 76). Nil for every other run.
    var a2a: WFRunA2A?

    var id8: String { String(id.prefix(8)) }
}

/// Where secrets live: provider keys, connector tokens and webhook secrets. Never in the team file.
protocol WFSecretStore: AnyObject {
    func secret(_ key: String) -> String
    func setSecret(_ value: String, for key: String)
}

final class WFMemorySecrets: WFSecretStore {
    private var values: [String: String] = [:]
    init(_ values: [String: String] = [:]) { self.values = values }
    func secret(_ key: String) -> String { values[key] ?? "" }
    func setSecret(_ value: String, for key: String) { values[key] = value.isEmpty ? nil : value }
}

enum WFSecretKey {
    static func provider(_ provider: WFProvider) -> String { "provider.\(provider.rawValue)" }
    static func connector(_ id: String) -> String { "connector.\(id)" }
    static func webhook(_ id: String) -> String { "webhook.\(id)" }
    /// The access token of an agent on another A2A server, by member id, or `server`: the one other programs need here (spec section 76).
    static func a2a(_ id: String) -> String { "a2a.\(id)" }
    /// The sign-in or key of one agent's own account for one connector (spec section 54).
    static func account(_ memberId: String, _ connectorId: String) -> String { "account.\(memberId).\(connectorId)" }
    /// The name that sign-in was made for, where the app itself holds the sign-in (Google).
    static func accountName(_ memberId: String, _ connectorId: String) -> String { "account.\(memberId).\(connectorId).for" }
}

/// The shared copy of the team that Apple devices keep in iCloud. Behind a protocol for tests.
protocol WFCloud: AnyObject {
    func read() -> Data?
    func write(_ data: Data)
    /// Calls back when another device changed the shared copy.
    func observe(_ changed: @escaping @MainActor () -> Void)
}

/// What is shared between devices: the team, what was deleted (so a deletion is not undone by an
/// older copy), and when the team-wide settings last changed.
struct WFSyncState: Equatable {
    var doc = WorkforceDoc()
    var deleted: [String: Date] = [:]
    var metaAt = Date(timeIntervalSince1970: 0)

    init(doc: WorkforceDoc = WorkforceDoc(), deleted: [String: Date] = [:], metaAt: Date = Date(timeIntervalSince1970: 0)) {
        self.doc = doc
        self.deleted = deleted
        self.metaAt = metaAt
    }

    init?(data: Data) {
        guard let json = try? JSONValue.parse(data), let doc = try? WorkforceDoc(json: json["doc"]) else { return nil }
        self.doc = doc
        deleted = (json["deleted"].objectValue ?? [:]).compactMapValues { WFTime.date($0.stringValue) }
        metaAt = WFTime.date(json["metaAt"].stringValue) ?? Date(timeIntervalSince1970: 0)
    }

    /// Serialized for iCloud, which holds about 1 MB: members, connectors and skills always go;
    /// cards go newest first until the budget is used. Older cards stay on the device that has them.
    func data(budget: Int = 700_000) -> Data {
        var shared = doc
        shared.cards = []
        var size = shared.json.data().count
        for card in doc.cards.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            let cost = card.json.data().count + 1
            if size + cost > budget { break }
            size += cost
            shared.cards.append(card)
        }
        let json: JSONValue = [
            "doc": shared.json,
            "deleted": .object(deleted.mapValues { .string(WFTime.string($0)) }),
            "metaAt": .string(WFTime.string(metaAt)),
        ]
        return json.data()
    }

    /// Combines two copies. For each member, connector, skill and card the newer edit wins; a
    /// deletion wins over an edit made before it; the team-wide settings follow the newer copy.
    static func merge(_ local: WFSyncState, _ remote: WFSyncState) -> WFSyncState {
        var out = local
        if remote.metaAt > local.metaAt {
            out.metaAt = remote.metaAt
            out.doc.companyName = remote.doc.companyName
            out.doc.mission = remote.doc.mission
            out.doc.vision = remote.doc.vision
            out.doc.revenueModel = remote.doc.revenueModel
            out.doc.about = remote.doc.about
            out.doc.companyExtra = remote.doc.companyExtra
            out.doc.mode = remote.doc.mode
            out.doc.coordinatorId = remote.doc.coordinatorId
            out.doc.reviewBeforeDone = remote.doc.reviewBeforeDone
            out.doc.groups = remote.doc.groups
            out.doc.teams = remote.doc.teams
            out.doc.projects = remote.doc.projects
            out.doc.ceoNotes = remote.doc.ceoNotes
            out.doc.prompts = remote.doc.prompts
            out.doc.promptStarters = remote.doc.promptStarters
            out.doc.goalLoops = remote.doc.goalLoops
            out.doc.ontology = remote.doc.ontology
            out.doc.teamMemory = remote.doc.teamMemory
            out.doc.memoryRules = remote.doc.memoryRules
            out.doc.sample = remote.doc.sample
            out.doc.extra = remote.doc.extra
        }
        out.deleted = local.deleted.merging(remote.deleted) { max($0, $1) }
        let cutoff = Date().addingTimeInterval(-90 * 86_400)
        out.deleted = out.deleted.filter { $0.value > cutoff }

        func combine<T: Identifiable>(_ mine: [T], _ theirs: [T], updated: (T) -> Date) -> [T] where T.ID == String {
            var result = mine
            for item in theirs {
                if let index = result.firstIndex(where: { $0.id == item.id }) {
                    if updated(item) > updated(result[index]) { result[index] = item }
                } else {
                    result.append(item)
                }
            }
            return result.filter { item in out.deleted[item.id].map { $0 < updated(item) } ?? true }
        }
        out.doc.members = combine(local.doc.members, remote.doc.members) { $0.updatedAt }
        out.doc.connectors = combine(local.doc.connectors, remote.doc.connectors) { $0.updatedAt }
        out.doc.skills = combine(local.doc.skills, remote.doc.skills) { $0.updatedAt }
        out.doc.cards = combine(local.doc.cards, remote.doc.cards) { $0.updatedAt }

        // Two devices can each make a valid edit that together leave a reporting loop or a manager
        // who is gone. Break those rather than keep a chart that cannot be drawn.
        let known = Set(out.doc.members.map(\.id))
        for index in out.doc.members.indices {
            if let manager = out.doc.members[index].managerId, !known.contains(manager) {
                out.doc.members[index].managerId = nil
            }
        }
        for index in out.doc.members.indices
        where out.doc.wouldLoop(memberId: out.doc.members[index].id, managerId: out.doc.members[index].managerId) {
            out.doc.members[index].managerId = nil
        }
        return out
    }
}

/// Settings that belong to this device, not to the team.
struct WFDeviceSettings: Equatable {
    var consented = false { didSet { if consented != oldValue { consentedAt = consented ? Date() : nil } } }
    /// When the notice was agreed; nil for one agreed before the app kept the date.
    var consentedAt: Date?
    var runsAgentsHere = WFDeviceSettings.defaultRunsHere
    var baseURLs: [String: String] = [:]
    var webhookListenerOn = false
    var webhookPort = 8765
    /// Mac only: other A2A agents on this Mac may reach the agents of the A2A teams. Same listener and port as the webhooks.
    var a2aServerOn = false
    /// Mac only: Claude Code agents may also use the shell and edit files.
    var claudeCodeFullAccess = false
    /// Mac only: keep the copy of each agent's Claude Code file in the team up to date.
    var mirrorsRoster = true
    /// Agents review their finished work and improve their memory and skills. Each review is one more model run.
    var agentsLearn = true
    var firstSeen: [String: Date] = [:]
    /// The provider and model new agents start on, chosen in Settings ▸ AI models. Empty until chosen.
    var defaultProvider = ""
    var defaultModel = ""

    /// Mac only: what new agents are powered by, chosen in Settings. The API unless chosen.
    var defaultRunner = WFRunnerKind.api

    /// Puts a new agent on the runner chosen above.
    func prepare(_ member: inout WFMember) {
        if member.isAgent, defaultRunner != .api { member.use(defaultRunner, apiDefault: newAgentModel) }
    }

    /// What a new agent starts on: the choice above when it is usable, else the app's default.
    var newAgentModel: WFModelRef { .newAgent(provider: defaultProvider, model: defaultModel) }

    static var defaultRunsHere: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }

    func baseURL(_ provider: WFProvider) -> String {
        let custom = (baseURLs[provider.rawValue] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? provider.defaultBaseURL : custom
    }
}

enum WFStoreError: LocalizedError {
    /// Why a reporting line cannot be made (`WorkforceDoc.chartProblem`).
    case chart(String)
    var errorDescription: String? {
        switch self {
        case .chart(let problem): return problem
        }
    }
}

/// The team on this device: the file, the run history, the device's settings and iCloud sync.
@MainActor
@Observable
final class WorkforceStore {
    private(set) var doc = WorkforceDoc()
    private(set) var runs: [WFRun] = []
    var settings = WFDeviceSettings() { didSet { if settings != oldValue { saveSettings() } } }
    /// Set when the shared copy could not be written, for the Settings screen.
    private(set) var syncNote = ""

    @ObservationIgnored let secrets: WFSecretStore
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let cloud: WFCloud?
    @ObservationIgnored private var deleted: [String: Date] = [:]
    @ObservationIgnored private var metaAt = Date(timeIntervalSince1970: 0)
    @ObservationIgnored private var diaries: [String: [WFDiaryEntry]] = [:]
    @ObservationIgnored private var saveRunsTask: Task<Void, Never>?
    @ObservationIgnored private var pushTask: Task<Void, Never>?

    #if os(macOS)
    static let runLimit = 500
    #else
    static let runLimit = 200
    #endif
    private static let settingsKey = "workforce.settings"

    init(directory: URL, secrets: WFSecretStore, defaults: UserDefaults = .standard, cloud: WFCloud? = nil) {
        self.directory = directory
        self.secrets = secrets
        self.defaults = defaults
        self.cloud = cloud
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        loadSettings()
        if let data = try? Data(contentsOf: stateURL), let state = WFSyncState(data: data) {
            doc = state.doc
            deleted = state.deleted
            metaAt = state.metaAt
            doc.keepPersonOnTop()
        }
        if let data = try? Data(contentsOf: runsURL), let saved = try? JSONDecoder.workforce.decode([WFRun].self, from: data) {
            // A run that was in flight when the app quit never finished.
            runs = saved.map { run in
                var run = run
                if run.status == .running {
                    run.status = .failed
                    run.error = "The app closed before this run finished."
                    run.endedAt = run.endedAt ?? Date()
                }
                return run
            }
        }
        rememberSchedules()
        loadTidyLog()
        cloud?.observe { [weak self] in self?.pull() }
        pull()
        pruneMemory()
    }

    /// Where an agent's own AGENTS.md is (spec section 68).
    var agentsFolder: URL { directory.appendingPathComponent(WFAgentsFile.folder) }
    private var stateURL: URL { directory.appendingPathComponent("workforce-state.json") }
    private var runsURL: URL { directory.appendingPathComponent("runs.json") }

    // MARK: Settings

    private func loadSettings() {
        guard let stored = defaults.dictionary(forKey: WorkforceStore.settingsKey) else { return }
        var loaded = WFDeviceSettings()
        loaded.consented = stored["consented"] as? Bool ?? false
        loaded.consentedAt = stored["consentedAt"] as? Date
        loaded.runsAgentsHere = stored["runsAgentsHere"] as? Bool ?? WFDeviceSettings.defaultRunsHere
        loaded.baseURLs = stored["baseURLs"] as? [String: String] ?? [:]
        loaded.webhookListenerOn = stored["webhookListenerOn"] as? Bool ?? false
        loaded.webhookPort = stored["webhookPort"] as? Int ?? 8765
        loaded.a2aServerOn = stored["a2aServerOn"] as? Bool ?? false
        loaded.claudeCodeFullAccess = stored["claudeCodeFullAccess"] as? Bool ?? false
        loaded.mirrorsRoster = stored["mirrorsRoster"] as? Bool ?? true
        loaded.agentsLearn = stored["agentsLearn"] as? Bool ?? true
        loaded.firstSeen = (stored["firstSeen"] as? [String: Date]) ?? [:]
        loaded.defaultProvider = stored["defaultProvider"] as? String ?? ""
        loaded.defaultModel = stored["defaultModel"] as? String ?? ""
        loaded.defaultRunner = (stored["defaultRunner"] as? String).flatMap(WFRunnerKind.init) ?? .api
        settings = loaded
    }

    private func saveSettings() {
        var stored: [String: Any] = [
            "consented": settings.consented,
            "runsAgentsHere": settings.runsAgentsHere,
            "baseURLs": settings.baseURLs,
            "webhookListenerOn": settings.webhookListenerOn,
            "webhookPort": settings.webhookPort,
            "a2aServerOn": settings.a2aServerOn,
            "claudeCodeFullAccess": settings.claudeCodeFullAccess,
            "mirrorsRoster": settings.mirrorsRoster,
            "agentsLearn": settings.agentsLearn,
            "firstSeen": settings.firstSeen,
            "defaultProvider": settings.defaultProvider,
            "defaultModel": settings.defaultModel,
            "defaultRunner": settings.defaultRunner.rawValue,
        ]
        stored["consentedAt"] = settings.consentedAt
        defaults.set(stored, forKey: WorkforceStore.settingsKey)
    }

    /// Notes when this device first saw each schedule, so one that was never run is due from then,
    /// not from the beginning of time. One that is off is forgotten, and one whose times differ from
    /// `before` starts again, so neither fires for a time already past.
    private func rememberSchedules(after before: WorkforceDoc? = nil, now: Date = Date()) {
        var seen = settings.firstSeen
        let live = doc.members.filter { $0.isAgent && $0.enabled }.flatMap(\.schedules).filter(\.enabled)
        let old = Dictionary((before?.members ?? []).flatMap(\.schedules).map { ($0.id, $0.timing) }, uniquingKeysWith: { first, _ in first })
        for schedule in live where seen[schedule.id] == nil || old[schedule.id].map({ $0 != schedule.timing }) == true { seen[schedule.id] = now }
        let ids = Set(live.map(\.id))
        seen = seen.filter { ids.contains($0.key) }
        if seen != settings.firstSeen { settings.firstSeen = seen }
    }

    // MARK: Changes

    /// Every change to the team goes through here: it is saved and sent to iCloud.
    func update(meta: Bool = false, _ change: (inout WorkforceDoc) -> Void) {
        var next = doc
        change(&next)
        next.keepPersonOnTop()
        next.trimCards()
        next.tidyAccounts()
        next.applyDefaults()
        next.giveBadges()
        guard next != doc || meta else { return }
        if meta { metaAt = Date() }
        let before = doc
        doc = next
        // An account that went takes its sign-in or key on this device with it (spec section 54).
        for gone in before.ownAccountKeys.subtracting(next.ownAccountKeys) {
            let ids = gone.split(separator: "|", maxSplits: 1).map(String.init)
            if ids.count == 2 { forgetAccount(memberId: ids[0], connectorId: ids[1]) }
        }
        rememberSchedules(after: before)
        persist()
    }

    /// Hears of every sign-in of an agent's own that was removed, to clear what is kept outside the secrets (a folder).
    var onAccountForgotten: ((_ memberId: String, _ connectorId: String) -> Void)?

    /// Removes the sign-in or key of an agent's own account from this device. The name in the team file is not touched.
    func forgetAccount(memberId: String, connectorId: String) {
        secrets.setSecret("", for: WFSecretKey.account(memberId, connectorId))
        secrets.setSecret("", for: WFSecretKey.accountName(memberId, connectorId))
        onAccountForgotten?(memberId, connectorId)
    }

    private func persist() {
        let state = WFSyncState(doc: doc, deleted: deleted, metaAt: metaAt)
        try? state.data(budget: .max).write(to: stateURL, options: .atomic)
        // Several changes in a row (an agent run touching a card) go to iCloud as one write.
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.push()
        }
    }

    private func push() {
        guard let cloud else { return }
        let data = WFSyncState(doc: doc, deleted: deleted, metaAt: metaAt).data()
        if data.count > 950_000 {
            syncNote = "The team is too large for iCloud sync. Shorten the longest instructions or remove unused members."
            return
        }
        syncNote = ""
        cloud.write(data)
    }

    /// Takes in what another device changed.
    func pull() {
        guard let data = cloud?.read(), let remote = WFSyncState(data: data) else { return }
        let local = WFSyncState(doc: doc, deleted: deleted, metaAt: metaAt)
        var merged = WFSyncState.merge(local, remote)
        merged.doc.keepPersonOnTop()
        guard merged != local else { return }
        let before = doc
        doc = merged.doc
        deleted = merged.deleted
        metaAt = merged.metaAt
        // Every device looks for itself what is too old: an entry another device still had is not taken back.
        doc.pruneMemory()
        merged.doc = doc
        rememberSchedules(after: before)
        try? merged.data(budget: .max).write(to: stateURL, options: .atomic)
        // If this device had something the shared copy lacked, send the combined result back.
        if merged != remote { persist() }
    }

    func setMeta(_ change: (inout WorkforceDoc) -> Void) { update(meta: true, change) }

    /// Refreshes what the team keeps of each agent's Claude Code file. Nobody is added, removed or moved.
    func refreshProfiles(_ roster: WFRoster) {
        var next = doc
        next.refreshProfiles(roster)
        if next != doc { update { $0 = next } }
    }

    /// Brings in the agents and people a Mac found outside this app (`WorkforceDoc.mirror`), when the owner asks for it.
    /// Returns whether the team changed.
    @discardableResult
    func mirror(_ roster: WFRoster, seen: inout Set<String>, now: Date = Date()) -> Bool {
        var next = doc
        let removed = next.mirror(roster, seen: &seen, now: now)
        guard next != doc else { return false }
        for id in removed { deleted[id] = now }
        let meta = next.coordinatorId != doc.coordinatorId || next.companyName != doc.companyName
        update(meta: meta) { $0 = next }
        return true
    }

    /// `openedMemory` is the member's memory when its editor opened: with it, notes an agent saved
    /// in the meantime are kept, and only the editor's own adds and deletes are applied.
    func save(_ member: WFMember, openedMemory: [WFMemoryNote]? = nil) throws {
        var member = member
        // An agent nobody placed yet reports to the CEO.
        if member.isAgent, doc.member(member.managerId) == nil { member.managerId = doc.ceo?.id }
        if let problem = doc.chartProblem(memberId: member.id, managerId: member.managerId), doc.member(member.id)?.managerId != member.managerId {
            throw WFStoreError.chart(problem)
        }
        if let openedMemory, let stored = doc.member(member.id) {
            member.memory = WFMember.mergedMemory(stored: stored.memory, opened: openedMemory, edited: member.memory)
            // The agent may have confirmed its onboarding while the editor was open (spec section 29).
            member.onboardedAt = stored.onboardedAt
            member.onboardingNote = stored.onboardingNote
            member.trainedAt = stored.trainedAt
            member.trainingNote = stored.trainingNote
        }
        if let stored = doc.member(member.id) {
            member.keepFormerName(stored.name)
            // The rules for its memory are changed where they stand, and a skill it learned meanwhile is on its list.
            member.memoryRules = stored.memoryRules
            for id in stored.skillIds where member.place(of: id, in: .skills) == .gone && doc.skills.contains(where: { $0.id == id && $0.learnedBy == member.id }) {
                member.skillIds.append(id)
            }
        }
        member.updatedAt = Date()
        update { doc in
            if let index = doc.members.firstIndex(where: { $0.id == member.id }) { doc.members[index] = member }
            else { doc.members.append(member) }
        }
    }

    /// "Use this model for all AI agents": puts every AI agent on one provider and model, effort
    /// back at the default, each through `save`. People are not touched. Returns how many changed.
    @discardableResult
    func useModelForAllAgents(_ ref: WFModelRef) -> Int {
        let changing = doc.agents(notOn: ref)
        for member in changing { try? save(member.switched(to: ref)) }
        return changing.count
    }

    /// Puts every AI agent on this model and runner (Settings ▸ AI models). Returns how many changed.
    @discardableResult
    func useForAllAgents(_ ref: WFModelRef, runner: WFRunnerKind) -> Int {
        let changing = doc.agents(notOn: ref, runner: runner)
        for member in changing { try? save(member.moved(to: ref, runner: runner)) }
        return changing.count
    }

    func deleteMember(_ id: String) {
        deleted[id] = Date()
        for item in doc.member(id).map({ $0.schedules.map(\.id) + $0.webhooks.map(\.id) }) ?? [] {
            secrets.setSecret("", for: WFSecretKey.webhook(item))
        }
        secrets.setSecret("", for: WFSecretKey.a2a(id))
        clearDiary(id)
        update { $0.removeMember(id) }
    }

    // MARK: Groups and scheduled jobs

    /// Makes a group, or renames the one with `id`. Returns why it could not, or nil when it did.
    @discardableResult
    func saveGroup(name: String, kind: WFMemberKind, id: String? = nil) -> String? {
        if let problem = doc.groupProblem(name: name, kind: kind, id: id) { return problem }
        update(meta: true) { doc in
            if let id, let index = doc.groups.firstIndex(where: { $0.id == id }) { doc.groups[index].name = WFGroup.clean(name) }
            else { doc.groups.append(WFGroup(name: WFGroup.clean(name), kind: kind)) }
        }
        return nil
    }

    func deleteGroup(_ id: String) { update(meta: true) { $0.removeGroup(id) } }

    /// Puts a member in a group; nil takes it out.
    func setGroup(_ groupID: String?, for memberID: String) {
        update { doc in
            guard let index = doc.members.firstIndex(where: { $0.id == memberID }), doc.members[index].groupId != groupID else { return }
            doc.members[index].groupId = groupID
            doc.members[index].updatedAt = Date()
        }
    }

    func saveJob(_ schedule: WFSchedule, for memberID: String) { update { $0.saveJob(schedule, for: memberID) } }
    func deleteJob(_ id: String) { update { $0.removeJob(id) } }

    func save(_ connector: WFConnector) {
        var connector = connector
        connector.updatedAt = Date()
        update { doc in
            if let index = doc.connectors.firstIndex(where: { $0.id == connector.id }) { doc.connectors[index] = connector }
            else { doc.connectors.append(connector) }
        }
    }

    func deleteConnector(_ id: String) {
        deleted[id] = Date()
        secrets.setSecret("", for: WFSecretKey.connector(id))
        update { doc in
            doc.connectors.removeAll { $0.id == id }
            doc.takeOffLists(id, in: .connectors)
        }
    }

    func save(_ skill: WFSkill) {
        var skill = skill
        skill.updatedAt = Date()
        update { doc in
            if let index = doc.skills.firstIndex(where: { $0.id == skill.id }) { doc.skills[index] = skill }
            else { doc.skills.append(skill) }
        }
    }

    func deleteSkill(_ id: String) {
        deleted[id] = Date()
        update { doc in
            doc.skills.removeAll { $0.id == id }
            doc.takeOffLists(id, in: .skills)
        }
    }

    func save(_ card: WFCard) {
        var card = card
        card.updatedAt = Date()
        card.result = String(card.result.prefix(WFCard.resultLimit))
        update { doc in
            if let index = doc.cards.firstIndex(where: { $0.id == card.id }) { doc.cards[index] = card }
            else { doc.cards.append(card) }
        }
    }

    /// Changes one card in place, if it still exists.
    func changeCard(_ id: String, _ change: (inout WFCard) -> Void) {
        guard var card = doc.cards.first(where: { $0.id == id }) else { return }
        change(&card)
        save(card)
    }

    func deleteCard(_ id: String) {
        deleted[id] = Date()
        update { $0.cards.removeAll { $0.id == id } }
    }

    /// Loads a sample company (spec sections 14 and 30) in place of the company profile, projects, ontology pages,
    /// company and team memory, CEO notes, teams, members, skills, connectors and cards. Refused, changing nothing,
    /// when the team has members and `replace` is off.
    @discardableResult
    func loadSampleCompany(_ sample: WFSample = WFSample.all[0], replace: Bool = false, now: Date = Date()) -> Bool {
        guard replace || doc.members.isEmpty else { return false }
        var next = WorkforceDoc.sampleCompany(sample, model: settings.newAgentModel, now: now)
        next.mode = doc.mode
        next.reviewBeforeDone = doc.reviewBeforeDone
        put(next, now: now)
        // Its finished work, but only into an empty history (spec section 30). The newest ends up first.
        if runs.isEmpty { for run in doc.sampleRuns(sample, now: now).reversed() { record(run) } }
        return true
    }

    /// Takes away every goal's loop: a sample's loops, when its goals could not be added to a planner in use.
    func clearGoalLoops() { if !doc.goalLoops.isEmpty { update(meta: true) { $0.goalLoops = [] } } }

    /// Adds one agent from a role template and returns it. Its name, soul and instructions are
    /// filled in, and it starts on this device's default model.
    @discardableResult
    func add(_ template: WFRoleTemplate) -> WFMember {
        var added = WFMember()
        let model = settings.newAgentModel
        update { doc in
            added = doc.add(template, model: model)
            settings.prepare(&added)
            doc.members[doc.members.count - 1] = added
        }
        return added
    }

    /// Saves a note to a member's memory (the `remember` tool). False when the note is empty or the member is gone.
    @discardableResult
    func remember(_ text: String, kind: WFMemoryNote.Kind = .note, why: String = "", by: String = "", section: String = "", memberId: String, at date: Date = Date()) -> Bool {
        // `memberId` is a keeper: a member, or `team:<id>` or `project:<id>` (spec section 20).
        var saved = false
        update(meta: !isMember(memberId)) { doc in
            doc.changeMemory(of: memberId, at: date) { saved = $0.remember(text, kind: kind, why: why, by: by, section: section, at: date) }
        }
        return saved
    }

    /// Saves a skill an agent worked out, and gives it to that agent.
    func saveLearned(_ skill: WFSkill, memberId: String, switchOn: Bool = false) {
        save(skill)
        update { doc in
            guard let index = doc.members.firstIndex(where: { $0.id == memberId }) else { return }
            let place = doc.members[index].place(of: skill.id, in: .skills)
            // A skill the agent has switched off stays off, unless the CEO has just said yes to adding it (spec section 71).
            guard place == .gone || (switchOn && place == .off) else { return }
            doc.members[index].put(skill.id, in: .skills, .on)
            doc.members[index].updatedAt = Date()
        }
    }

    /// Moves an entry to another part of its memory (spec section 48). False, changing nothing, when there is no room for another instruction.
    @discardableResult
    func move(_ note: WFMemoryNote, to part: WFMemoryNote.Part, memberId: String, at date: Date = Date()) -> Bool {
        var moved = false
        update(meta: !isMember(memberId)) { doc in
            doc.changeMemory(of: memberId, at: date) { moved = $0.moveMemory(note, to: part) }
        }
        return moved
    }

    /// Takes one entry out of a member's memory (the `forget` tool). A kept entry stays (spec section 56).
    func forget(_ note: WFMemoryNote, memberId: String, at date: Date = Date()) {
        guard !note.keep else { return }
        update(meta: !isMember(memberId)) { doc in
            doc.changeMemory(of: memberId, at: date) { $0.memory.removeAll { $0 == note } }
        }
    }

    /// Keeps an entry for good, or no longer: only the CEO does. False when it is gone, or 40 notes are kept already.
    @discardableResult
    func keep(_ note: WFMemoryNote, _ on: Bool, memberId: String, at date: Date = Date()) -> Bool {
        var done = false
        update(meta: !isMember(memberId)) { doc in
            doc.changeMemory(of: memberId, at: date) { done = $0.keepMemory(note, on) }
        }
        return done
    }

    /// Changes the words of an entry. False when it is gone, or the text is empty or already there.
    @discardableResult
    func reword(_ note: WFMemoryNote, _ text: String, why: String, memberId: String, at date: Date = Date()) -> Bool {
        var done = false
        update(meta: !isMember(memberId)) { doc in
            doc.changeMemory(of: memberId, at: date) { done = $0.rewordMemory(note, text, why: why) }
        }
        return done
    }

    /// Takes everything out of a keeper's memory but the kept entries.
    func clearMemory(of keeper: String) {
        update(meta: !isMember(keeper)) { doc in doc.changeMemory(of: keeper) { $0.clearMemory() } }
    }

    /// Changes the company's rules for the memory (`memberId` nil) or an agent's own. What is too old then goes at once.
    func setMemoryRules(for memberId: String? = nil, now: Date = Date(), _ change: (inout WFMemoryRules) -> Void) {
        update(meta: memberId == nil) { doc in
            doc.changeMemoryRules(for: memberId, at: now, change)
            doc.pruneMemory(now: now)
        }
    }

    @ObservationIgnored private var prunedAt = Date.distantPast

    /// Deletes the entries whose time has ended. The change carries no new date: every device does the same by itself,
    /// and an edit made on another one is never lost to it.
    func pruneMemory(now: Date = Date()) {
        prunedAt = now
        update { $0.pruneMemory(now: now) }
    }

    /// The same, once an hour.
    func pruneMemoryHourly(now: Date = Date()) {
        if abs(now.timeIntervalSince(prunedAt)) >= 3_600 { pruneMemory(now: now) }
    }

    // MARK: The daily tidy (spec section 67)

    /// What the tidy took out in the last 30 days, oldest first. On this device only.
    private(set) var tidyLog: [WFTidyRecord] = []
    private var tidyURL: URL { directory.appendingPathComponent("memory-tidy.json") }

    private func loadTidyLog(now: Date = Date()) {
        let saved = (try? Data(contentsOf: tidyURL)).flatMap { try? JSONDecoder.workforce.decode([WFTidyRecord].self, from: $0) } ?? []
        tidyLog = WFTidyRecord.kept(saved, now: now)
    }

    private func writeTidyLog() { try? JSONEncoder.workforce.encode(tidyLog).write(to: tidyURL, options: .atomic) }

    func addTidy(_ record: WFTidyRecord, now: Date = Date()) {
        tidyLog = WFTidyRecord.kept(tidyLog + [record], now: now)
        writeTidyLog()
    }

    /// Changes the entries of one memory for the tidy. The limits of a memory are not applied: it only takes out.
    func tidy(_ keeper: String, at date: Date = Date(), _ change: (inout [WFMemoryNote]) -> Void) {
        update(meta: !isMember(keeper)) { doc in doc.changeMemory(of: keeper, at: date) { change(&$0.memory) } }
    }

    /// Puts an entry that the tidy took out back as it was. Nil when it is back; else what is wrong.
    @discardableResult
    func putBack(_ entry: WFTidyRecord.Entry, of record: WFTidyRecord, now: Date = Date()) -> String? {
        guard let note = entry.note else { return nil }
        var problem: String?
        tidy(record.keeper, at: now) { problem = WFMemoryTidy.putBack(note, into: &$0) }
        guard problem == nil else { return problem }
        if let index = tidyLog.firstIndex(where: { $0.id == record.id }) {
            tidyLog[index].gone.removeAll { $0.id == entry.id }
            writeTidyLog()
        }
        return nil
    }

    /// Switches the daily tidy on or off for the company.
    func setTidiesMemory(_ on: Bool) { update(meta: true) { $0.memoryRules.tidy = on } }

    /// A team's and a project's memory are team-wide settings; a member's travels with the member.
    private func isMember(_ keeper: String) -> Bool { !keeper.hasPrefix(WFMemoryLevel.teamPrefix) && !keeper.hasPrefix(WFMemoryLevel.projectPrefix) }

    /// Replaces a team's or a project's whole memory, from the Memory page.
    func setMemory(_ entries: [WFMemoryNote], of keeper: String) {
        update(meta: !isMember(keeper)) { doc in doc.changeMemory(of: keeper) { $0.memory = entries } }
    }

    func save(_ project: WFProject) {
        update(meta: true) { doc in
            var project = project
            project.name = WFGroup.clean(project.name)
            project.about = String(project.about.prefix(WFProject.aboutLimit))
            guard !project.name.isEmpty else { return }
            if let index = doc.projects.firstIndex(where: { $0.id == project.id }) { doc.projects[index] = project } else { doc.projects.append(project) }
        }
    }

    /// The CEO's sticky notes, whole: the board keeps their order, places and colours.
    func setNotes(_ notes: [WFCEONote]) { update(meta: true) { $0.ceoNotes = Array(notes.prefix(WFCEONote.limit)) } }

    /// Saves a goal's loop, or removes it (nil) when the goal is removed.
    func setGoalLoop(_ loop: WFGoalLoop?, goal: String) {
        update(meta: true) { doc in
            doc.goalLoops.removeAll { $0.goal == goal }
            if let loop { doc.goalLoops.append(loop) }
        }
    }

    /// Saves a page of the Company Ontology. False when another page has its title, or there are too many.
    @discardableResult
    func save(page: WFKnowledge) -> Bool {
        var page = page
        page.title = String(WFGroup.clean(page.title).prefix(WFOntology.titleLimit))
        page.text = String(page.text.prefix(WFKnowledge.textLimit))
        page.updatedAt = Date()
        let known = doc.ontology.contains { $0.id == page.id }
        guard !page.title.isEmpty, !doc.ontology.contains(where: { $0.id != page.id && $0.title.lowercased() == page.title.lowercased() }),
              known || doc.ontology.count < WFOntology.limit else { return false }
        update(meta: true) { doc in
            if let index = doc.ontology.firstIndex(where: { $0.id == page.id }) { doc.ontology[index] = page } else { doc.ontology.append(page) }
        }
        return true
    }

    func deletePage(_ id: String) { update(meta: true) { $0.ontology.removeAll { $0.id == id } } }

    /// Takes in a page another app of the owner handed over with the intake address (spec section 26). There is no
    /// yes from the CEO: the page is saved at once, or nothing is saved and the outcome says why.
    @discardableResult
    func intake(_ request: WFOntologyIntake.Request, now: Date = Date()) -> WFOntologyIntake.Outcome {
        let placed = WFOntologyIntake.place(request, in: doc.ontology, now: now)
        if placed.outcome.saved { update(meta: true) { $0.ontology = placed.pages } }
        return placed.outcome
    }

    func deleteProject(_ id: String) { update(meta: true) { doc in doc.projects.removeAll { $0.id == id } } }

    // MARK: The diary: what each agent did, on this device

    static let diaryLimit = 2_000
    private func diaryURL(_ memberId: String) -> URL {
        directory.appendingPathComponent("diary", isDirectory: true).appendingPathComponent(memberId.filter { $0.isLetter || $0.isNumber || $0 == "-" } + ".json")
    }

    /// Oldest first.
    func diary(_ memberId: String) -> [WFDiaryEntry] {
        if let known = diaries[memberId] { return known }
        let saved = (try? Data(contentsOf: diaryURL(memberId))).flatMap { try? JSONDecoder.workforce.decode([WFDiaryEntry].self, from: $0) } ?? []
        diaries[memberId] = saved
        return saved
    }

    func addToDiary(_ entry: WFDiaryEntry, memberId: String) {
        let entries = Array((diary(memberId) + [entry]).suffix(WorkforceStore.diaryLimit))
        diaries[memberId] = entries
        writeDiary(entries, memberId)
    }

    func clearDiary(_ memberId: String) {
        diaries[memberId] = []
        try? FileManager.default.removeItem(at: diaryURL(memberId))
    }

    private func writeDiary(_ entries: [WFDiaryEntry], _ memberId: String) {
        let url = diaryURL(memberId)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder.workforce.encode(entries).write(to: url, options: .atomic)
    }

    /// The memory and diary entries that match a search best, best first, as lines with their dates.
    func recall(_ query: String, memberId: String, teamId: String? = nil, projectId: String? = nil, level: String = "", own: Bool = true, limit: Int = 8) -> [String] {
        let small: Set<String> = ["the", "and", "for", "what", "when", "did", "was", "were", "that", "this", "with", "about", "you", "our", "how", "who", "are", "from"]
        let words = Set(query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 && !small.contains($0) })
        guard !words.isEmpty else { return [] }
        func day(_ date: Date) -> String { String(WFTime.string(date).prefix(10)) }
        func score(_ text: String) -> Int { let text = text.lowercased(); return words.reduce(0) { $0 + (text.contains($1) ? 1 : 0) } }
        // Every match names its level, so the agent knows how far it holds.
        let places: [(String, String, [WFMemoryNote])] = [
            ("me", "your memory", own ? doc.member(memberId)?.memory ?? [] : []),
            ("project", "the project", projectId.map { doc.memory(of: WFMemoryLevel.project($0)) } ?? []),
            ("team", "the team", teamId.map { doc.memory(of: WFMemoryLevel.team($0)) } ?? []),
            ("everyone", "the company", doc.ceo?.memory ?? []),
        ]
        let kept = places.filter { level.isEmpty || level == $0.0 }.flatMap { place in
            place.2.map { (score($0.text) * 2, $0.at, "\(day($0.at)), \(place.1), \($0.kind.rawValue): \($0.line)") }
        }
        let done = level.isEmpty || level == "diary" ? diary(memberId).map { (score($0.asked) * 2 + score($0.answer), $0.at, "\(day($0.at)), your diary, asked: \($0.asked)\n  Your answer: \($0.answer)") } : []
        return (kept + done).filter { $0.0 > 0 }.sorted { ($0.0, $0.1) > ($1.0, $1.1) }.prefix(limit).map(\.2)
    }

    func markScheduleRan(memberId: String, scheduleId: String, at date: Date) {
        update { doc in
            guard let memberIndex = doc.members.firstIndex(where: { $0.id == memberId }),
                  let index = doc.members[memberIndex].schedules.firstIndex(where: { $0.id == scheduleId }) else { return }
            doc.members[memberIndex].schedules[index].lastRunAt = date
            doc.members[memberIndex].updatedAt = date
        }
    }

    // MARK: Import and export

    func exportData() -> Data { doc.json.data(pretty: true) }

    /// Replaces the team with a file's. Throws, changing nothing, when the file is not usable.
    func importData(_ data: Data) throws {
        let now = Date()
        var stamped = try WorkforceDoc(data: data)
        for index in stamped.members.indices { stamped.members[index].updatedAt = now }
        for index in stamped.connectors.indices { stamped.connectors[index].updatedAt = now }
        for index in stamped.skills.indices { stamped.skills[index].updatedAt = now }
        for index in stamped.cards.indices { stamped.cards[index].updatedAt = now }
        put(stamped, now: now)
    }

    /// Puts another team in place of this one.
    private func put(_ incoming: WorkforceDoc, now: Date) {
        // Everything the old team had and the new one lacks is a deletion, or sync brings it back.
        let kept = Set(incoming.members.map(\.id) + incoming.connectors.map(\.id) + incoming.skills.map(\.id) + incoming.cards.map(\.id))
        for id in doc.members.map(\.id) + doc.connectors.map(\.id) + doc.skills.map(\.id) + doc.cards.map(\.id)
        where !kept.contains(id) {
            deleted[id] = now
        }
        for id in kept { deleted[id] = nil }
        update(meta: true) { $0 = incoming }
    }

    /// The company team of spec section 11, with you as the CEO and the agents on this device's
    /// default model. Does nothing when the team already has members.
    func createStarterTeam() {
        guard doc.members.isEmpty else { return }
        let starter = WorkforceDoc.companyTeam(model: settings.newAgentModel)
        update(meta: true) { doc in
            doc.members = starter.members
            doc.coordinatorId = starter.coordinatorId
        }
    }

    // MARK: Runs

    func record(_ run: WFRun) {
        if let index = runs.firstIndex(where: { $0.id == run.id }) { runs[index] = run }
        else { runs.insert(run, at: 0) }
        if runs.count > WorkforceStore.runLimit {
            // Drop the oldest finished top-level runs with their children.
            let extra = runs.count - WorkforceStore.runLimit
            let victims = Set(runs.reversed().filter { $0.status != .running }.prefix(extra).map(\.id))
            runs.removeAll { victims.contains($0.id) }
        }
        saveRunsTask?.cancel()
        saveRunsTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            try? JSONEncoder.workforce.encode(self.runs).write(to: self.runsURL, options: .atomic)
        }
    }

    func run(_ id: String?) -> WFRun? { id.flatMap { id in runs.first { $0.id == id } } }
    func children(of id: String) -> [WFRun] { runs.filter { $0.parentRunId == id }.sorted { $0.startedAt < $1.startedAt } }
    var topLevelRuns: [WFRun] { runs.filter { $0.parentRunId == nil } }

    func clearRuns() {
        runs.removeAll { $0.status != .running }
        try? JSONEncoder.workforce.encode(runs).write(to: runsURL, options: .atomic)
    }
}

extension JSONEncoder {
    static var workforce: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    static var workforce: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
