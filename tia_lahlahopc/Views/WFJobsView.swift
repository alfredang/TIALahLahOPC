import SwiftUI

/// Schedules ▸ Scheduled jobs: every agent's jobs in one list, with a form to add one, as in LahLah
/// OPC. This Mac's other schedulers (Digital Workforce, Hermes, OpenClaw) have a list of their own.
struct WFJobsView: View {
    @State private var showsMac = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                LLSegmented(options: [(false, "Team jobs"), (true, "Other jobs on this Mac")], selection: $showsMac)
                    .accessibilityIdentifier("workforce.jobs.look")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            if showsMac { MacSchedulePane() } else { WFTeamJobs() }
        }
        .background(Theme.bg)
        .navigationTitle("Scheduled jobs")
    }
}

private struct WFTeamJobs: View {
    @Environment(Workforce.self) private var workforce
    @State private var editing: Editing?
    @State private var deleting: WFSchedule?
    @State private var asking = false
    /// The job to run once the owner has agreed to the data notice.
    @State private var waiting: Job?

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
        .sorted { ($0.next ?? .distantFuture, $0.schedule.name) < ($1.next ?? .distantFuture, $1.schedule.name) }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let jobs = jobs(now: timeline.date)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Text("Work your agents do on a timetable. Jobs run while LahLah OPC is open or in the menu bar.")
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
                    if !store.settings.runsAgentsHere {
                        warning("Agents are switched off on this Mac, so no job starts here. Turn on “Run agents on this Mac” in Settings.")
                    } else if !store.settings.consented, !jobs.isEmpty {
                        HStack {
                            warning("Jobs start after you agree to what agents send to your model provider.")
                            Spacer(minLength: 0)
                            Button("Review and agree") { asking = true }.llButton()
                        }
                    }
                    if jobs.isEmpty {
                        Text("No scheduled jobs yet. Try a morning brief: every day at 7:00, “List today's appointments and the three to-dos that matter most.”")
                            .foregroundStyle(LL.muted)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(jobs) { job in
                                row(job)
                                if job.id != jobs.last?.id { Rectangle().fill(LL.hairline).frame(height: 1) }
                            }
                        }
                        .llRows()
                    }
                }
                .padding(20)
            }
        }
        .sheet(item: $editing) { job in
            WFScheduleEditor(schedule: job.schedule, agents: agents, agentID: job.memberID) { saved, agentID in
                if let saved, let agentID { store.saveJob(saved, for: agentID) } else { store.deleteJob(job.schedule.id) }
            }
        }
        .sheet(isPresented: $asking, onDismiss: { waiting = nil }) {
            WFConsentSheet { if let job = waiting { start(job) } }
        }
        .confirmationDialog("Delete \(deleting.map(name) ?? "this job")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { schedule in
            Button("Delete", role: .destructive) { store.deleteJob(schedule.id) }
        }
    }

    private func warning(_ text: String) -> some View { Text(text).font(.ll(size: 14)).foregroundStyle(LL.danger) }
    private func name(_ schedule: WFSchedule) -> String { schedule.name.isEmpty ? "Untitled job" : schedule.name }

    private func start(_ job: Job) {
        _ = workforce.engine.start(job.agent, input: job.schedule.prompt, origin: "schedule")
        MacCommands.shared.page = .work
    }

    private func row(_ job: Job) -> some View {
        let name = name(job.schedule)
        let edit = { editing = Editing(memberID: job.agent.id, schedule: job.schedule) }
        return HStack(spacing: 8) {
            Button(action: edit) {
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
            Toggle("\(name) on", isOn: Binding(get: { job.schedule.enabled }, set: { on in
                var changed = job.schedule
                changed.enabled = on
                store.saveJob(changed, for: job.agent.id)
            }))
            .toggleStyle(.switch).controlSize(.small).tint(LL.ember).labelsHidden()
            LLIconButton("play", "Run \(name) now") {
                if store.settings.consented { start(job) } else { waiting = job; asking = true }
            }
            .disabled(!job.agent.enabled)
            LLIconButton("pencil", "Edit \(name)", action: edit)
            LLDeleteButton(label: "Delete \(name)") { deleting = job.schedule }
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
    }

    private func facts(_ job: Job) -> String {
        var parts = [job.schedule.summary]
        if let next = job.next { parts.append("Next run \(next.formatted(.dateTime.weekday().day().month().hour().minute()))") }
        else { parts.append(!job.schedule.enabled ? "Off" : !job.agent.enabled ? "\(job.agent.displayName) is switched off" : "Never runs") }
        if let last = job.schedule.lastRunAt { parts.append("Last run \(last.formatted(.dateTime.day().month().hour().minute()))") }
        return parts.joined(separator: "   ")
    }
}
