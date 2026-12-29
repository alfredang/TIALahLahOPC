import SwiftUI

/// Schedules ▸ Scheduled jobs: every agent's jobs in one list, with a form to add one, as in LahLah
/// OPC. This Mac's other schedulers (Digital Workforce, Hermes, OpenClaw) have a list of their own.
struct WFJobsView: View {
    private enum Look: String { case team, execution, mac }
    /// `-debugWorkflows execution` opens another look, for a picture.
    @State private var look = Look(rawValue: UserDefaults.standard.string(forKey: "debugWorkflows") ?? "") ?? .team
    /// The workflow that is open, by its job's id.
    @State private var opened: String? = UserDefaults.standard.string(forKey: "debugWorkflow")

    var body: some View {
        VStack(spacing: 0) {
            if opened == nil {
                LLPageHeader(title: "Agentic workflows") {
                    LLSegmented(options: [(Look.team, "Team workflows"), (.execution, "Execution"), (.mac, "Other jobs on this Mac")], selection: $look)
                        .accessibilityIdentifier("workforce.jobs.look")
                }
            }
            switch look {
            case .team: WFTeamJobs(opened: $opened)
            case .execution: WFAllRunsView()
            case .mac: MacSchedulePane()
            }
        }
        .background(Theme.bg)
    }
}

private struct WFTeamJobs: View {
    @Environment(Workforce.self) private var workforce
    @Binding var opened: String?
    @State private var editing: Editing?
    @State private var deleting: WFSchedule?
    @State private var asking = false
    /// The job to run once the owner has agreed to the data notice.
    @State private var waiting: Job?
    @State private var editingMac: MacJob?
    @State private var deletingMac: MacJob?
    /// Cards, three in a row, or a list: the owner's choice, remembered.
    @AppStorage("workflows.layout") private var layout = "cards"

    private enum Entry: Identifiable {
        case team(Job), mac(MacJob, next: Date?)
        var id: String { switch self { case .team(let job): job.id; case .mac(let job, _): job.id } }
        var next: Date? { switch self { case .team(let job): job.next; case .mac(_, let next): next } }
        var name: String { switch self { case .team(let job): job.schedule.name; case .mac(let job, _): job.name } }
    }

    private var mac: MacJobs { .shared }

    private struct Editing: Identifiable { var id: String { schedule.id }; var memberID: String; var schedule: WFSchedule }
    private struct Job: Identifiable { var id: String { schedule.id }; var agent: WFMember; var schedule: WFSchedule; var next: Date? }

    private var store: WorkforceStore { workforce.store }
    private var agents: [WFMember] { store.doc.members.filter(\.isAgent) }

    private func jobs(now: Date) -> [Job] {
        agents.flatMap { agent in
            agent.schedules.map { schedule in
                let live = schedule.enabled && agent.enabled && WFScheduleMath.problem(schedule) == nil
                // An interval counts from its last run, or from when this Mac first saw the job.
                let next = schedule.kind == .interval ? WFScheduleMath.owedRun(schedule, firstSeen: store.settings.firstSeen[schedule.id] ?? now)
                    : WFScheduleMath.nextRun(schedule, after: now)
                return Job(agent: agent, schedule: schedule, next: live ? next.map { max($0, now) } : nil)
            }
        }
    }

    private func entries(now: Date) -> [Entry] {
        (jobs(now: now).map(Entry.team) + mac.jobs.map { job in
            let agent = store.doc.member(job.memberId)
            return .mac(job, next: job.memberId == nil || agent?.enabled == true ? mac.next(job, now: now) : nil)
        })
        .sorted { ($0.next ?? .distantFuture, $0.name) < ($1.next ?? .distantFuture, $1.name) }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let jobs = entries(now: timeline.date)
            if opened == WFOnboarding.origin {
                WFOnboardingView(close: { opened = nil })
            } else if let open = jobs.first(where: { $0.id == opened }) {
                WFWorkflowView(job: flow(open), close: { opened = nil })
            } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Text("Work your agents do on a timetable. Open one to see its steps and its runs. They run while TIA LahLah OPC is open or in the menu bar.")
                            .font(.ll(size: 14)).foregroundStyle(LL.muted)
                        Spacer(minLength: 0)
                        WFLayoutSwitch(layout: $layout)
                        if let first = store.doc.coordinator ?? agents.first {
                            Button("New scheduled job") { editing = Editing(memberID: first.id, schedule: WFSchedule()) }
                                .llButton(prominent: true)
                                .accessibilityIdentifier("workforce.addJob")
                        } else {
                            Button("Add an agent first") { MacCommands.shared.page = .agent }.llButton()
                        }
                    }
                    if !store.settings.runsAgentsHere {
                        warning("Agents are switched off on this Mac, so no job starts here. Turn on “Run agents on this Mac” in Settings.")
                    } else if !store.settings.consented, !jobs.isEmpty {
                        HStack {
                            warning("Jobs start after you agree to what agents send to your model provider.")
                            Spacer(minLength: 0)
                            Button("Review and agree") { asking = true }.llButton()
                        }
                    }
                    onboardingRow
                    if jobs.isEmpty {
                        Text("No scheduled jobs yet. Try a morning brief: every day at 7:00, “List today's appointments and the three tasks that matter most.”")
                            .foregroundStyle(LL.muted)
                    } else if layout != "list" {
                        LazyVGrid(columns: WFLayoutSwitch.threeCards, alignment: .leading, spacing: 10) {
                            ForEach(jobs) { job in
                                switch job {
                                case .team(let job): card(job)
                                case .mac(let job, let next): card(job, next: next)
                                }
                            }
                        }
                        .accessibilityIdentifier("workforce.jobs.cards")
                    } else {
                        VStack(spacing: 0) {
                            ForEach(jobs) { job in
                                switch job {
                                case .team(let job): row(job)
                                case .mac(let job, let next): row(job, next: next)
                                }
                                if job.id != jobs.last?.id { Rectangle().fill(LL.hairline).frame(height: 1) }
                            }
                        }
                        .llRows()
                    }
                }
                .padding(20)
            }
            }
        }
        .sheet(item: $editing) { job in
            WFScheduleEditor(schedule: job.schedule, agents: agents, agentID: job.memberID) { saved, agentID in
                if let saved, let agentID { store.saveJob(saved, for: agentID) } else { store.deleteJob(job.schedule.id) }
            }
        }
        .sheet(item: $editingMac) { WFMacJobEditor(job: $0, agents: agents) }
        .confirmationDialog("Delete \(deletingMac?.name ?? "this job")?", isPresented: Binding(get: { deletingMac != nil }, set: { if !$0 { deletingMac = nil } }),
                            titleVisibility: .visible, presenting: deletingMac) { job in
            Button("Delete", role: .destructive) { mac.delete(job) }
        } message: { _ in Text("Its instructions and notes go too.") }
        .sheet(isPresented: $asking, onDismiss: { waiting = nil }) {
            WFConsentSheet { if let job = waiting { start(job) } }
        }
        .confirmationDialog("Delete \(deleting.map(name) ?? "this job")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { schedule in
            Button("Delete", role: .destructive) { store.deleteJob(schedule.id) }
        }
    }

    /// The job as the workflow page shows it.
    private func flow(_ entry: Entry) -> WFFlowJob {
        switch entry {
        case .team(let job):
            let schedule = job.schedule
            return WFFlowJob(id: job.id, name: name(schedule), enabled: schedule.enabled, agent: job.agent, when: schedule.summary, next: job.next,
                             instructions: schedule.prompt, updated: nil,
                             holds: { $0.origin == "schedule" && $0.memberId == job.agent.id && $0.input == schedule.prompt },
                             setEnabled: { on in var changed = schedule; changed.enabled = on; store.saveJob(changed, for: job.agent.id) },
                             runNow: { if store.settings.consented { _ = workforce.engine.start(job.agent, input: schedule.prompt, origin: "schedule") } else { waiting = job; asking = true } },
                             edit: { editing = Editing(memberID: job.agent.id, schedule: schedule) })
        case .mac(let job, let next):
            let record = mac.records[job.id]
            return WFFlowJob(id: job.id, name: job.name, enabled: job.enabled, agent: store.doc.member(job.memberId), when: WFWorkflow.words(cron: job.cron), next: next,
                             instructions: mac.instructions(job), collects: job.before?.isEmpty == false, tellsPhone: job.tellsPhone == true, telling: job.telling,
                             updated: mac.changed(job), running: mac.running.contains(job.id),
                             program: job.memberId == nil ? (record?.lastRun != nil, record?.failed == true, record?.textAt != nil) : nil,
                             programRuns: job.memberId == nil ? mac.entries.filter { $0.job == job.id } : [],
                             holds: { job.memberId != nil && MacJobs.belongs($0, to: job) },
                             setEnabled: { on in var changed = job; changed.enabled = on; mac.save(changed) },
                             runNow: { if job.memberId == nil || store.settings.consented { mac.run(job) } else { asking = true } },
                             stop: { mac.stop(job) },
                             edit: { editingMac = job })
        }
    }

    private func warning(_ text: String) -> some View { Text(text).font(.ll(size: 14)).foregroundStyle(LL.danger) }
    private func name(_ schedule: WFSchedule) -> String { schedule.name.isEmpty ? "Untitled job" : schedule.name }

    private func start(_ job: Job) {
        _ = workforce.engine.start(job.agent, input: job.schedule.prompt, origin: "schedule")
        MacCommands.shared.page = .work
    }

    /// The one workflow every company has: what each agent goes through before it works.
    private var onboardingRow: some View {
        let active = agents.filter(\.enabled), through = active.filter { workforce.onboarding($0) == .confirmed }.count
        return Button { opened = WFOnboarding.origin } label: {
            HStack(spacing: 10) {
                LLDisc(icon: "book-open")
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 7) {
                        Text("Agent onboarding").font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink)
                        LLTag("Every agent")
                    }
                    Text("Profile, Company Ontology, what you told all agents, role and team, then a confirmation").font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                WFStatusPill(text: "\(through) of \(active.count) confirmed", color: !active.isEmpty && through == active.count ? LL.ok : LL.muted)
                LLIcon("chevron-right", size: 14).foregroundStyle(LL.muted)
            }
            .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .llRows()
        .accessibilityIdentifier("workforce.job.onboarding")
    }

    private func row(_ job: Job) -> some View {
        let name = name(job.schedule)
        return HStack(spacing: 8) {
            Button { opened = job.id } label: {
                HStack(spacing: 10) {
                    LLDisc(icon: "calendar-clock")
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 7) {
                            Text(name).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink)
                            LLTag(job.agent.displayName)
                        }
                        Text(facts(job)).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .opacity(job.next == nil ? 0.5 : 1)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workforce.job.\(name)")
            controls(job, spread: false)
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
    }

    private func row(_ job: MacJob, next: Date?) -> some View {
        let record = mac.records[job.id], running = mac.running.contains(job.id)
        return HStack(spacing: 8) {
            Button { opened = job.id } label: {
                HStack(spacing: 10) {
                    LLDisc(icon: "calendar-clock")
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 7) {
                            Text(job.name).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1)
                            LLTag(job.memberId == nil ? "This Mac" : store.doc.member(job.memberId)?.displayName ?? "No agent")
                        }
                        Text(facts(job, record, next: next, running: running)).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1)
                        if !running, let record, record.failed { Text(record.text).font(.ll(size: 12.5)).foregroundStyle(LL.danger).lineLimit(2) }
                        else if let note = job.note, !job.enabled { Text(note).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(2) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .opacity(next == nil && !running ? 0.6 : 1)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workforce.job.\(job.name)")
            controls(job, running: running, spread: false)
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
    }

    /// A job's switch and buttons; on a card the switch sits at the left and the buttons at the right.
    @ViewBuilder private func controls(_ job: Job, spread: Bool) -> some View {
        let name = name(job.schedule)
        Toggle("\(name) on", isOn: Binding(get: { job.schedule.enabled }, set: { on in
            var changed = job.schedule
            changed.enabled = on
            store.saveJob(changed, for: job.agent.id)
        }))
        .toggleStyle(.switch).controlSize(.small).tint(LL.ember).labelsHidden()
        if spread { Spacer(minLength: 0) }
        LLIconButton("play", "Run \(name) now") {
            if store.settings.consented { start(job) } else { waiting = job; asking = true }
        }
        .disabled(!job.agent.enabled)
        LLIconButton("pencil", "Edit \(name)") { editing = Editing(memberID: job.agent.id, schedule: job.schedule) }
        LLDeleteButton(label: "Delete \(name)") { deleting = job.schedule }
    }

    @ViewBuilder private func controls(_ job: MacJob, running: Bool, spread: Bool) -> some View {
        if running { ProgressView().controlSize(.small) }
        Toggle("\(job.name) on", isOn: Binding(get: { job.enabled }, set: { on in
            var changed = job
            changed.enabled = on
            mac.save(changed)
        }))
        .toggleStyle(.switch).controlSize(.small).tint(LL.ember).labelsHidden()
        if spread { Spacer(minLength: 0) }
        if running { LLIconButton("square", "Stop \(job.name)") { mac.stop(job) } }
        else { LLIconButton("play", "Run \(job.name) now") { if job.memberId == nil || store.settings.consented { mac.run(job) } else { asking = true } } }
        LLIconButton("pencil", "Edit \(job.name)") { editingMac = job }
        LLDeleteButton(label: "Delete \(job.name)") { deletingMac = job }
    }

    /// A workflow as a card: its name and agent, when it runs, and its switch and buttons at the foot.
    private func jobCard<Controls: View>(id: String, name: String, tag: String, facts: String, note: String?, failed: Bool, dim: Bool,
                                         @ViewBuilder controls: () -> Controls) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { opened = id } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        LLIcon("calendar-clock", size: 18).foregroundStyle(LL.emberInk)
                        Text(name).font(.ll(.body, .semibold)).foregroundStyle(LL.ink).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    LLTag(tag)
                    ForEach(facts.components(separatedBy: "   "), id: \.self) { Text($0).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1) }
                    if let note { Text(note).font(.ll(size: 12.5)).foregroundStyle(failed ? LL.danger : LL.muted).lineLimit(2).multilineTextAlignment(.leading) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .opacity(dim ? 0.55 : 1)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workforce.job.\(name)")
            Spacer(minLength: 4)
            HStack(spacing: 8) { controls() }
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
    }

    private func card(_ job: Job) -> some View {
        jobCard(id: job.id, name: name(job.schedule), tag: job.agent.displayName, facts: facts(job), note: nil, failed: false, dim: job.next == nil) {
            controls(job, spread: true)
        }
    }

    private func card(_ job: MacJob, next: Date?) -> some View {
        let record = mac.records[job.id], running = mac.running.contains(job.id)
        let failed = !running && record?.failed == true
        return jobCard(id: job.id, name: job.name, tag: job.memberId == nil ? "This Mac" : store.doc.member(job.memberId)?.displayName ?? "No agent",
                       facts: facts(job, record, next: next, running: running), note: failed ? record?.text : job.enabled ? nil : job.note,
                       failed: failed, dim: next == nil && !running) {
            controls(job, running: running, spread: true)
        }
    }

    private func facts(_ job: MacJob, _ record: MacJobs.Record?, next: Date?, running: Bool) -> String {
        var parts = [job.schedule.summary]
        if running { parts.append("Running now") }
        else if let next { parts.append("Next run \(next.formatted(.dateTime.weekday().day().month().hour().minute()))") }
        else { parts.append(job.enabled ? "Its agent is switched off" : "Off") }
        if let last = record?.lastRun { parts.append("Last run \(last.formatted(.dateTime.day().month().hour().minute()))\(record?.failed == true ? ", failed" : "")") }
        return parts.joined(separator: "   ")
    }

    private func facts(_ job: Job) -> String {
        var parts = [job.schedule.summary]
        if let next = job.next { parts.append("Next run \(next.formatted(.dateTime.weekday().day().month().hour().minute()))") }
        else { parts.append(!job.schedule.enabled ? "Off" : !job.agent.enabled ? "\(job.agent.displayName) is switched off" : "Never runs") }
        if let last = job.schedule.lastRunAt { parts.append("Last run \(last.formatted(.dateTime.day().month().hour().minute()))") }
        return parts.joined(separator: "   ")
    }
}

/// A job that stays on this Mac (MacJobs): its times, its agent or program, and its page of instructions.
private struct WFMacJobEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var job: MacJob
    var agents: [WFMember]
    @State private var instructions = ""

    var body: some View {
        let record = MacJobs.shared.records[job.id]
        WFSheet(title: job.name, canSave: WFScheduleMath.problem(job.schedule) == nil && !job.name.isEmpty, height: 640, save: {
            MacJobs.shared.save(job, instructions: job.memberId == nil ? nil : instructions)
            dismiss()
        }) {
            Section {
                TextField("Name", text: $job.name)
                TextField("Times (minute hour day month weekday)", text: $job.cron)
                if let problem = WFScheduleMath.problem(job.schedule) { Text(problem).foregroundStyle(LL.danger) } else { Text(job.schedule.summary).foregroundStyle(LL.muted) }
                if job.memberId != nil {
                    Picker("Agent", selection: $job.memberId) { ForEach(agents) { Text($0.nameAndRole).tag(Optional($0.id)) } }
                }
                if job.memberId != nil, !Workforce.shared.store.doc.openProjects.isEmpty || job.projectId != nil {
                    Picker("Project", selection: $job.projectId) {
                        Text("None").tag(String?.none)
                        ForEach(Workforce.shared.store.doc.openProjects) { Text($0.name).tag(Optional($0.id)) }
                    }
                }
                Picker("What it tells me", selection: Binding(get: { job.telling }, set: { job.tells = $0.rawValue })) {
                    ForEach(WFTelling.allCases.filter { job.memberId != nil || $0 == .everything || $0 == .problems || $0 == .execution }, id: \.self) { Text($0.name).tag($0) }
                }
                .accessibilityIdentifier("workforce.job.telling")
                Toggle("Send the result to my phone", isOn: Binding(get: { job.tellsPhone == true }, set: { job.tellsPhone = $0 }))
                if job.memberId != nil {
                    Toggle("May use everything on this Mac", isOn: Binding(get: { job.fullAccess == true }, set: { job.fullAccess = $0 }))
                }
            } footer: {
                if job.memberId != nil {
                    Text(job.fullAccess == true ? "It can change files and run programs without asking." : "It reads, writes only where this job allows it, and cannot send, change or delete anything through a connector.")
                        .font(.ll(.footnote)).foregroundStyle(LL.muted)
                }
            }
            if job.memberId != nil {
                Section("What the agent does") {
                    TextEditor(text: $instructions).font(.ll(.body)).scrollContentBackground(.hidden).frame(height: 220)
                }
            } else if let command = job.command {
                Section("Program") { Text(command.joined(separator: " ")).textSelection(.enabled).foregroundStyle(LL.muted) }
            }
            if let record, !record.text.isEmpty {
                Section(record.failed ? "What went wrong" : "Last report") {
                    Text(record.text).foregroundStyle(record.failed ? LL.danger : LL.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onAppear { instructions = MacJobs.shared.instructions(job) }
    }
}
