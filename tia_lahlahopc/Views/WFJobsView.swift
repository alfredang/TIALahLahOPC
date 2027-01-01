import SwiftUI

/// Two pages over the same jobs, as in LahLah OPC (spec section 65). Routines ▸ Scheduled Jobs (`flows` false) is
/// where a job is made and timed: a press on one opens its form. Workflows ▸ Agentic Workflows (`flows` true) draws
/// each job as a workflow with its executions. This Mac's other schedulers (Digital Workforce, Hermes, OpenClaw)
/// have a list of their own.
struct WFJobsView: View {
    var flows = true
    private enum Look: String { case team, execution, mac }
    /// `-debugWorkflows execution` opens another look, for a picture.
    @State private var look = Look(rawValue: UserDefaults.standard.string(forKey: "debugWorkflows") ?? "") ?? .team
    /// The workflow that Agentic Workflows opens when it is next shown: set by "Open the workflow" on Scheduled Jobs.
    @MainActor static var toOpen: String?
    /// The workflow that is open, by its job's id.
    @State private var opened: String? = UserDefaults.standard.string(forKey: "debugWorkflow")

    var body: some View {
        VStack(spacing: 0) {
            if !flows {
                LLPageHeader(title: "Scheduled Jobs") { EmptyView() }
            } else if opened == nil {
                LLPageHeader(title: "Agentic Workflows") {
                    LLSegmented(options: [(Look.team, "Team workflows"), (.execution, "Execution"), (.mac, "Other jobs on this Mac")], selection: $look)
                        .accessibilityIdentifier("workforce.jobs.look")
                }
            }
            switch flows ? look : .team {
            case .team: WFTeamJobs(flows: flows, opened: $opened)
            case .execution: WFAllRunsView()
            case .mac: MacSchedulePane()
            }
        }
        .background(Theme.bg)
        .onAppear {
            if flows, let id = WFJobsView.toOpen { (look, opened) = (.team, id) }
            WFJobsView.toOpen = nil
        }
    }
}

private struct WFTeamJobs: View {
    @Environment(Workforce.self) private var workforce
    var flows = true
    @Binding var opened: String?
    /// The workflow was opened by its status, so it opens on its executions.
    @State private var onRuns = false
    @State private var editing: Editing?
    @State private var deleting: WFSchedule?
    @State private var asking = false
    /// The job to run once the owner has agreed to the data notice.
    @State private var waiting: Job?
    @State private var editingMac: MacJob?
    @State private var deletingMac: MacJob?
    /// One job of this Mac to delete on Scheduled Jobs, where a part is a row of its own.
    @State private var deletingOne: MacJob?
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
        (jobs(now: now).map(Entry.team) + (flows ? mac.workflows.map { job in
            .mac(job, next: mac.parts(job).compactMap { next($0, now: now) }.min())
        } : mac.jobs.map { .mac($0, next: next($0, now: now)) }))
        .sorted { ($0.next ?? .distantFuture, $0.name) < ($1.next ?? .distantFuture, $1.name) }
    }

    private func next(_ job: MacJob, now: Date) -> Date? {
        job.memberId == nil || store.doc.member(job.memberId)?.enabled == true ? mac.next(job, now: now) : nil
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let jobs = entries(now: timeline.date)
            if !flows {
                timetable(jobs)
            } else if opened == WFOnboarding.origin {
                WFOnboardingView(opensOn: onRuns ? "execution" : UserDefaults.standard.string(forKey: "debugWorkflowTab") ?? "workflow", close: { opened = nil })
            } else if opened == WFTraining.origin {
                WFTrainingView(opensOn: onRuns ? "execution" : UserDefaults.standard.string(forKey: "debugWorkflowTab") ?? "workflow", close: { opened = nil })
            } else if let open = jobs.first(where: { $0.id == opened }) {
                WFWorkflowView(name: open.name.isEmpty ? "Untitled job" : open.name, parts: flows(open), close: { opened = nil }, opensOn: onRuns ? "execution" : nil)
            } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // The text goes above the controls where the page is narrow.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { about.frame(minWidth: 320, idealWidth: 320, maxWidth: .infinity, alignment: .leading); controls }
                        VStack(alignment: .leading, spacing: 10) { about; HStack(spacing: 10) { controls } }
                    }
                    warnings(jobs)
                    let standings = Dictionary(jobs.map { ($0.id, flows($0).map { ($0, status($0)) }) }, uniquingKeysWith: { first, _ in first })
                    if let all = WFWorkflowStatus.summary(standings.values.map { WFWorkflowStatus.whole($0.map(\.1.state)) }) {
                        Text(all).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink).accessibilityIdentifier("workforce.jobs.summary")
                    }
                    onboardingRow
                    trainingRow
                    if jobs.isEmpty {
                        Text("No scheduled job yet. Make one under Routines ▸ Scheduled Jobs, and it is drawn here as a workflow.")
                            .foregroundStyle(LL.muted)
                    } else if layout != "list" {
                        WFCards {
                            ForEach(jobs) { job in
                                switch job {
                                case .team(let team): card(team, standings[job.id] ?? [])
                                case .mac(let mac, let next): card(mac, next: next, standings[job.id] ?? [])
                                }
                            }
                        }
                        .accessibilityIdentifier("workforce.jobs.cards")
                    } else {
                        VStack(spacing: 0) {
                            ForEach(jobs) { job in
                                switch job {
                                case .team(let team): row(team, standings[job.id] ?? [])
                                case .mac(let mac, let next): row(mac, next: next, standings[job.id] ?? [])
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
            Button("Delete", role: .destructive) { mac.parts(job).reversed().forEach(mac.delete) }
        } message: { job in Text(mac.parts(job).count > 1 ? "Its \(mac.parts(job).count) parts, their instructions and notes go too." : "Its instructions and notes go too.") }
        .confirmationDialog("Delete \(deletingOne.map(mac.title) ?? "this job")?", isPresented: Binding(get: { deletingOne != nil }, set: { if !$0 { deletingOne = nil } }),
                            titleVisibility: .visible, presenting: deletingOne) { job in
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

    @ViewBuilder private func warnings(_ jobs: [Entry]) -> some View {
        if !store.settings.runsAgentsHere {
            warning("Agents are switched off on this Mac, so no job starts here. Turn on “Run agents on this Mac” in Company Setting ▸ Agents.")
        } else if !store.settings.consented, !jobs.isEmpty {
            HStack {
                warning("Jobs start after you agree to what agents send to your model provider.")
                Spacer(minLength: 0)
                Button("Review and agree") { asking = true }.llButton()
            }
        }
    }

    /// Routines ▸ Scheduled Jobs: every job as a row with its times, its switch and its buttons. A press opens its form.
    private func timetable(_ jobs: [Entry]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text("Scheduled jobs: give an agent work to do at set times. Each job is an agentic workflow: its steps and executions are under Workflows.")
                        .font(.ll(size: 14)).foregroundStyle(LL.muted)
                    Spacer(minLength: 0)
                    if let first = store.doc.coordinator ?? agents.first {
                        Button("New scheduled job") { editing = Editing(memberID: first.id, schedule: WFSchedule()) }
                            .llButton(prominent: true)
                            .accessibilityIdentifier("workforce.addJob")
                    } else {
                        Button("Add an agent first") { MacCommands.shared.page = .agent }.llButton()
                    }
                }
                warnings(jobs)
                if jobs.isEmpty {
                    Text("No scheduled jobs yet. Try a morning brief: every day at 7:00, “List today's appointments and the three tasks that matter most.”")
                        .foregroundStyle(LL.muted)
                } else {
                    VStack(spacing: 0) {
                        ForEach(jobs) { job in
                            switch job {
                            case .team(let team): timeRow(team)
                            case .mac(let part, let next): timeRow(part, next: next)
                            }
                            if job.id != jobs.last?.id { Rectangle().fill(LL.hairline).frame(height: 1) }
                        }
                    }
                    .llRows()
                    .accessibilityIdentifier("workforce.scheduledJobs.rows")
                }
            }
            .padding(20)
        }
    }

    private func timeLabel(_ name: String, tag: String, facts: String, last: Date?, dim: Bool, edit: @escaping () -> Void) -> some View {
        Button(action: edit) {
            HStack(spacing: 10) {
                LLDisc(icon: "clock")
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 7) {
                        Text(name).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1)
                        LLTag(tag)
                    }
                    Text(facts + (last.map { "   Last run \(Self.stamp($0))" } ?? "")).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .opacity(dim ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .help("Edit the job")
        .accessibilityIdentifier("workforce.scheduledJob.\(name)")
    }

    private func openFlow(_ id: String) {
        WFJobsView.toOpen = id
        MacCommands.shared.page = .jobs
    }

    private func timeRow(_ job: Job) -> some View {
        let name = name(job.schedule)
        return HStack(spacing: 8) {
            timeLabel(name, tag: job.agent.displayName, facts: facts(job), last: job.schedule.lastRunAt, dim: job.next == nil) {
                editing = Editing(memberID: job.agent.id, schedule: job.schedule)
            }
            LLIconButton("calendar-clock", "Open the workflow of \(name)") { openFlow(job.id) }
            controls(job, spread: false)
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 8)
    }

    /// A job that stays on this Mac. A part of a workflow is a row of its own, named with its workflow.
    private func timeRow(_ job: MacJob, next: Date?) -> some View {
        let running = mac.running.contains(job.id), name = mac.title(job)
        return HStack(spacing: 8) {
            timeLabel(name, tag: job.memberId == nil ? "This Mac" : store.doc.member(job.memberId)?.displayName ?? "No agent",
                      facts: facts(job, next: next, running: running), last: mac.records[job.id]?.lastRun, dim: next == nil && !running) { editingMac = job }
            LLIconButton("calendar-clock", "Open the workflow of \(name)") { openFlow(mac.top(job).id) }
            if running { ProgressView().controlSize(.small) }
            Toggle("\(name) on", isOn: Binding(get: { job.enabled }, set: { on in
                var changed = job
                changed.enabled = on
                mac.save(changed)
            }))
            .toggleStyle(.switch).controlSize(.small).tint(LL.ember).labelsHidden()
            if running { LLIconButton("square", "Stop \(name)") { mac.stop(job) } }
            else { LLIconButton("play", "Run \(name) now") { run(job) } }
            LLIconButton("pencil", "Edit \(name)") { editingMac = job }
            LLDeleteButton(label: "Delete \(name)") { deletingOne = job }.fixedSize()
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 8)
    }

    /// The parts of a workflow, one for most, as the workflow page shows them.
    private func flows(_ entry: Entry) -> [WFFlowJob] {
        guard case .mac(let job, _) = entry else { return [flow(entry)] }
        let parts = mac.parts(job), now = Date()
        return parts.map { part in
            var flow = flow(.mac(part, next: next(part, now: now)))
            if parts.count > 1, part.id == job.id, let name = part.part { flow.name = name }
            return flow
        }
    }

    private func status(_ flow: WFFlowJob) -> WFWorkflowStatus {
        let last = mac.records[flow.id]?.lastRun ?? agents.lazy.flatMap(\.schedules).first { $0.id == flow.id }?.lastRunAt
        return WFWorkflowStatus(runs: store.topLevelRuns.filter(flow.holds), programs: flow.programRuns ?? [],
                                since: flow.running ? last ?? Date() : nil, lastRun: last)
    }

    /// A workflow with parts: each with its name, its agent, its times and how it goes.
    @ViewBuilder private func partLines(_ parts: [(WFFlowJob, WFWorkflowStatus)], id: String) -> some View {
        ForEach(parts, id: \.0.id) { part, status in
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(part.name).font(.ll(size: 13, weight: .semibold)).foregroundStyle(LL.ink)
                    LLTag(part.agent?.displayName ?? MacJobs.logName)
                }
                Text(part.when).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(2)
                Text(part.running ? "Running now" : part.next.map { "Next run \($0.formatted(.dateTime.weekday().day().month().hour().minute()))" } ?? (part.enabled ? "Its agent is switched off" : "Off"))
                    .font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(2)
                statusLine(status, id: id, name: part.name)
            }
        }
    }

    /// How the newest execution went, and the last ones as marks. A press opens the executions.
    @ViewBuilder private func statusLine(_ status: WFWorkflowStatus, id: String, name: String) -> some View {
        do {
            Button { onRuns = true; opened = id } label: {
                VStack(alignment: .leading, spacing: 4) {
                    // On a narrow card the time goes above the marks, so that it is never cut off.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { pill(status); newest(status); marks(status) }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) { pill(status); marks(status) }
                            newest(status)
                        }
                    }
                    if !status.error.isEmpty {
                        Text(status.error).font(.ll(size: 12.5)).foregroundStyle(LL.danger).lineLimit(2).multilineTextAlignment(.leading)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open the executions of \(name)")
            .accessibilityIdentifier("workforce.job.status.\(name)")
        }
    }

    private func pill(_ status: WFWorkflowStatus) -> some View { WFStatusPill(text: status.state.label, color: Self.tint(status.state)).fixedSize() }

    @ViewBuilder private func newest(_ status: WFWorkflowStatus) -> some View {
        if let at = status.marks.first?.at ?? status.lastRun {
            Text([Self.stamp(at), status.marks.first?.ended.map { WFLive.duration($0.timeIntervalSince(at)) }].compactMap { $0 }.joined(separator: " · "))
                .font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1)
        }
    }

    private func marks(_ status: WFWorkflowStatus) -> some View {
        HStack(spacing: 3) {
            ForEach(status.marks.reversed()) { mark in
                RoundedRectangle(cornerRadius: 2).fill(Self.tint(mark.state)).frame(width: 6, height: 14)
                    .help("\(mark.state.label), \(Self.stamp(mark.at))")
            }
        }
    }

    private static func tint(_ state: WFWorkflowStatus.State) -> Color {
        switch state {
        case .running: LL.emberInk
        case .completed: LL.ok
        case .failed: LL.danger
        case .stopped, .never, .earlier: LL.muted
        }
    }
    private static func stamp(_ date: Date) -> String { "\(date.formatted(.dateTime.day().month())), \(WFLive.clock(date, seconds: false))" }

    /// The job as the workflow page shows it.
    private func flow(_ entry: Entry) -> WFFlowJob {
        switch entry {
        case .team(let job):
            let schedule = job.schedule
            return WFFlowJob(id: job.id, name: name(schedule), enabled: schedule.enabled, agent: job.agent, when: Self.words(schedule), next: job.next,
                             instructions: schedule.prompt, updated: nil,
                             holds: { $0.job == schedule.id || ($0.job == nil && $0.origin == "schedule" && $0.memberId == job.agent.id && $0.input == schedule.prompt) },
                             setEnabled: { on in var changed = schedule; changed.enabled = on; store.saveJob(changed, for: job.agent.id) },
                             runNow: { if store.settings.consented { _ = workforce.engine.start(job.agent, input: schedule.prompt, origin: "schedule", job: schedule.id) } else { waiting = job; asking = true } },
                             edit: { editing = Editing(memberID: job.agent.id, schedule: schedule) })
        case .mac(let job, let next):
            let record = mac.records[job.id]
            return WFFlowJob(id: job.id, name: job.name, enabled: job.enabled, agent: store.doc.member(job.memberId), when: WFWorkflow.words(cron: job.cron), next: next,
                             instructions: mac.instructions(job), collects: job.before?.isEmpty == false, tellsPhone: job.tellsPhone == true, telling: job.telling,
                             updated: mac.changed(job), running: mac.running.contains(job.id), minutes: MacJobs.limit(job),
                             programRuns: job.memberId == nil ? mac.entries.filter { $0.job == job.id } : nil, since: record?.lastRun,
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
        _ = workforce.engine.start(job.agent, input: job.schedule.prompt, origin: "schedule", job: job.schedule.id)
        MacCommands.shared.page = .work
    }

    /// The two workflows every company has: what each agent goes through before it works, and again every month.
    private var onboardingRow: some View {
        let active = agents.filter { $0.enabled && !$0.isOutside }, all = !active.isEmpty && active.allSatisfy { workforce.onboarding($0) == .confirmed }
        return builtIn("Agent onboarding", "Profile, Company Ontology, what you told all agents, role and team, then a confirmation", icon: "book-open", origin: WFOnboarding.origin, id: "onboarding",
                       pill: WFStatusPill(text: WFOnboarding.line(store.doc), color: all ? LL.ok : LL.muted, icon: all ? "checkmark" : nil))
    }

    private var about: some View {
        Text("Agentic workflows: work your agents do on a timetable. Open one to see its steps and its executions. They run while TIA LahLah OPC is open or in the menu bar.")
            .font(.ll(size: 14)).foregroundStyle(LL.muted)
    }

    @ViewBuilder private var controls: some View {
        WFLayoutSwitch(layout: $layout)
        if agents.isEmpty {
            Button("Add an agent first") { MacCommands.shared.page = .agent }.llButton()
        } else {
            Button { MacCommands.shared.page = .scheduledJobs } label: { Label { Text("Scheduled Jobs") } icon: { LLIcon("clock", size: 13) } }
                .llButton()
                .accessibilityIdentifier("workforce.jobs.scheduled")
        }
    }

    private var trainingRow: some View {
        let states = agents.map { workforce.retraining($0) }, missed = states.contains(.missed)
        let all = !states.isEmpty && agents.filter { $0.enabled && !$0.isOutside }.allSatisfy { workforce.retraining($0) == .trained }
        return builtIn(WFTraining.name, "Every active agent reads the Company Ontology again every month. One that missed it is flagged on its page", icon: "rotate-cw", origin: WFTraining.origin, id: "retraining",
                       pill: WFStatusPill(text: WFTraining.line(store.doc, now: Date()), color: missed ? LL.danger : all ? LL.ok : LL.muted, icon: missed ? "exclamationmark" : all ? "checkmark" : nil))
    }

    private func builtInText(_ name: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 7) {
                Text(name).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1).layoutPriority(1)
                LLTag("Built in").fixedSize()
            }
            Text(text).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1)
        }
        .frame(minWidth: 0, idealWidth: 300, maxWidth: .infinity, alignment: .leading)
    }

    private func builtIn(_ name: String, _ text: String, icon: String, origin: String, id: String, pill: WFStatusPill) -> some View {
        VStack(alignment: .leading, spacing: 0) {
        Button { onRuns = false; opened = origin } label: {
            HStack(spacing: 10) {
                LLDisc(icon: icon)
                // In a narrow window the standing goes under the text.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { builtInText(name, text); pill.fixedSize() }
                    VStack(alignment: .leading, spacing: 5) { builtInText(name, text); pill }
                }
                LLIcon("chevron-right", size: 14).foregroundStyle(LL.muted)
            }
            .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workforce.job.\(id)")
        // Under the name, past the round icon.
        statusLine(WFWorkflowStatus(runs: store.topLevelRuns.filter { $0.origin == origin }), id: origin, name: name).padding(.leading, 54).padding(.trailing, 10).padding(.bottom, 10)
        }
        .llRows()
    }

    private func row(_ job: Job, _ parts: [(WFFlowJob, WFWorkflowStatus)]) -> some View {
        let name = name(job.schedule)
        return HStack(spacing: 8) {
            Button { onRuns = false; opened = job.id } label: {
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
            if let status = parts.first?.1 { statusLine(status, id: job.id, name: name) }
            controls(job, spread: false)
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
    }

    private func row(_ job: MacJob, next: Date?, _ parts: [(WFFlowJob, WFWorkflowStatus)]) -> some View {
        let running = mac.parts(job).contains { mac.running.contains($0.id) }
        return HStack(spacing: 8) {
            Button { onRuns = false; opened = job.id } label: {
                HStack(spacing: 10) {
                    LLDisc(icon: "calendar-clock")
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 7) {
                            Text(job.name).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1)
                            if parts.count < 2 { LLTag(job.memberId == nil ? "This Mac" : store.doc.member(job.memberId)?.displayName ?? "No agent") }
                        }
                        Text(parts.count > 1 ? "\(parts.count) parts" : facts(job, next: next, running: running)).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1)
                        if let note = job.note, !job.enabled { Text(note).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(2) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .opacity(next == nil && !running ? 0.6 : 1)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workforce.job.\(job.name)")
            if parts.count > 1 { VStack(alignment: .leading, spacing: 8) { partLines(parts, id: job.id) } }
            else if let status = parts.first?.1 { statusLine(status, id: job.id, name: job.name) }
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
        LLDeleteButton(label: "Delete \(name)") { deleting = job.schedule }.fixedSize()
    }

    /// The switch and Stop work on every part of a workflow; Run now and Edit ask which one.
    @ViewBuilder private func controls(_ job: MacJob, running: Bool, spread: Bool) -> some View {
        let parts = mac.parts(job)
        if running { ProgressView().controlSize(.small) }
        Toggle("\(job.name) on", isOn: Binding(get: { parts.contains(where: \.enabled) }, set: { on in
            for part in parts where part.enabled != on {
                var changed = part
                changed.enabled = on
                mac.save(changed)
            }
        }))
        .toggleStyle(.switch).controlSize(.small).tint(LL.ember).labelsHidden()
        if spread { Spacer(minLength: 0) }
        if parts.count > 1 {
            pick("play", "Run \(job.name) now", parts.filter { !mac.running.contains($0.id) }, run)
            if running { LLIconButton("square", "Stop \(job.name)") { parts.forEach(mac.stop) } }
            pick("pencil", "Edit \(job.name)", parts) { editingMac = $0 }
        } else {
            if running { LLIconButton("square", "Stop \(job.name)") { mac.stop(job) } }
            else { LLIconButton("play", "Run \(job.name) now") { run(job) } }
            LLIconButton("pencil", "Edit \(job.name)") { editingMac = job }
        }
        LLDeleteButton(label: "Delete \(job.name)") { deletingMac = job }.fixedSize()
    }

    private func run(_ job: MacJob) { if job.memberId == nil || store.settings.consented { mac.run(job) } else { asking = true } }

    private func pick(_ icon: String, _ label: String, _ parts: [MacJob], _ choose: @escaping (MacJob) -> Void) -> some View {
        Menu {
            ForEach(parts) { part in Button(part.part ?? part.name) { choose(part) } }
        } label: { LLIcon(icon, size: 16).foregroundStyle(LL.ink).frame(width: 30, height: 30).contentShape(Rectangle()) }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(label).accessibilityLabel(label)
    }

    /// A workflow as a card: its name and agent, when it runs, and its switch and buttons at the foot.
    private func jobCard<Controls: View>(id: String, name: String, tag: String, facts: String, note: String?, parts: [(WFFlowJob, WFWorkflowStatus)], dim: Bool,
                                         @ViewBuilder controls: () -> Controls) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { onRuns = false; opened = id } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        LLIcon("calendar-clock", size: 18).foregroundStyle(LL.emberInk)
                        Text(name).font(.ll(.body, .semibold)).foregroundStyle(LL.ink).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    if parts.count < 2 { LLTag(tag) }
                    ForEach(parts.count > 1 ? [] : facts.components(separatedBy: "   "), id: \.self) { Text($0).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(2).multilineTextAlignment(.leading) }
                    if let note { Text(note).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(2).multilineTextAlignment(.leading) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .opacity(dim ? 0.55 : 1)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workforce.job.\(name)")
            if parts.count > 1 { partLines(parts, id: id) } else if let status = parts.first?.1 { statusLine(status, id: id, name: name) }
            Spacer(minLength: 4)
            HStack(spacing: 2) { controls() }
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
    }

    private func card(_ job: Job, _ parts: [(WFFlowJob, WFWorkflowStatus)]) -> some View {
        jobCard(id: job.id, name: name(job.schedule), tag: job.agent.displayName, facts: facts(job), note: nil, parts: parts, dim: job.next == nil) {
            controls(job, spread: true)
        }
    }

    private func card(_ job: MacJob, next: Date?, _ parts: [(WFFlowJob, WFWorkflowStatus)]) -> some View {
        let running = mac.parts(job).contains { mac.running.contains($0.id) }
        return jobCard(id: job.id, name: job.name, tag: job.memberId == nil ? "This Mac" : store.doc.member(job.memberId)?.displayName ?? "No agent",
                       facts: facts(job, next: next, running: running), note: job.enabled ? nil : job.note,
                       parts: parts, dim: next == nil && !running) {
            controls(job, running: running, spread: true)
        }
    }

    /// The times in words: never the five fields when they can be said.
    private static func words(_ schedule: WFSchedule) -> String { schedule.kind == .cron ? WFWorkflow.words(cron: schedule.cron) : schedule.summary }

    private func facts(_ job: MacJob, next: Date?, running: Bool) -> String {
        var parts = [Self.words(job.schedule)]
        if running { parts.append("Running now") }
        else if let next { parts.append("Next run \(next.formatted(.dateTime.weekday().day().month().hour().minute()))") }
        else { parts.append(job.enabled ? "Its agent is switched off" : "Off") }
        return parts.joined(separator: "   ")
    }

    private func facts(_ job: Job) -> String {
        var parts = [Self.words(job.schedule)]
        if let next = job.next { parts.append("Next run \(next.formatted(.dateTime.weekday().day().month().hour().minute()))") }
        else { parts.append(!job.schedule.enabled ? "Off" : !job.agent.enabled ? "\(job.agent.displayName) is switched off" : "Never runs") }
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
