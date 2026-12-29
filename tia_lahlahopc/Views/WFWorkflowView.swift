import SwiftUI

/// A scheduled job as the workflow page shows it (spec section 27), whoever keeps it.
struct WFFlowJob {
    var id: String
    var name: String
    var enabled: Bool
    var agent: WFMember?
    /// Its times in words.
    var when: String
    var next: Date?
    var instructions: String
    /// A program gathers facts before the agent starts.
    var collects = false
    var tellsPhone = false
    var telling = WFTelling.everything
    var updated: Date?
    var running = false
    /// The longest a run may take, when the job has a limit.
    var minutes: Int?
    /// The runs of a job that a program does alone, the newest first. Nil for a job of an agent.
    var programRuns: [WFProgramRun]?
    /// When the program that runs now started.
    var since: Date?
    var holds: (WFRun) -> Bool
    var setEnabled: (Bool) -> Void
    var runNow: () -> Void
    var stop: (() -> Void)?
    var edit: () -> Void
}

struct WFWorkflowView: View {
    @Environment(Workforce.self) private var workforce
    var job: WFFlowJob
    var close: () -> Void
    /// `-debugWorkflowTab execution` opens the other tab, for a picture.
    @State private var tab = UserDefaults.standard.string(forKey: "debugWorkflowTab") ?? "workflow"

    var body: some View {
        VStack(spacing: 0) {
            LLPageHeader(title: job.name, subtitle: WFWorkflow.summary(job.instructions)) {
                Button { close() } label: { Label("All workflows", systemImage: "chevron.left") }.llButton()
                    .accessibilityIdentifier("workflow.back")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // On a narrow page the buttons are under the tabs.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { tabs; Spacer(minLength: 0); controls }
                        VStack(alignment: .leading, spacing: 10) { tabs; HStack(spacing: 10) { controls } }
                        VStack(alignment: .leading, spacing: 10) { tabs; HStack(spacing: 10) { buttons }; HStack(spacing: 10) { standing } }
                    }
                    if tab == "workflow" { WFFlowChart(nodes: WFWorkflow.chart(facts, last: last)) } else {
                        WFExecutionView(scope: WFRunScope(holds: job.holds, empty: "This workflow has not run yet. Run now starts it.", stop: job.stop,
                                                          programs: job.programRuns, since: job.running ? job.since ?? Date() : nil))
                    }
                }
                .padding(20)
            }
        }
        .background(Theme.bg)
    }

    private var tabs: some View {
        LLSegmented(options: [("workflow", "Workflow"), ("execution", "Execution")], selection: $tab).accessibilityIdentifier("workflow.tab")
    }

    @ViewBuilder private var controls: some View { standing; buttons }

    @ViewBuilder private var standing: some View {
        if let updated = job.updated {
            Text("Workflow updated: \(updated.formatted(.dateTime.day().month().year()))").font(.ll(size: 12.5)).foregroundStyle(LL.muted).fixedSize()
        }
        HStack(spacing: 6) {
            Text("STATUS").font(.ll(.caption, .bold)).foregroundStyle(LL.muted)
            Text(job.enabled ? "Active" : "Paused").font(.ll(.caption, .bold)).foregroundStyle(job.enabled ? LL.ok : LL.muted)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background((job.enabled ? LL.ok : LL.muted).opacity(0.14), in: Capsule())
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var buttons: some View {
        Button(job.enabled ? "Pause" : "Resume") { job.setEnabled(!job.enabled) }.llButton().accessibilityIdentifier("workflow.pause")
        if job.running, let stop = job.stop { Button("Stop", action: stop).llButton() }
        else { Button("Run now", action: job.runNow).llButton().disabled(job.running || job.agent?.enabled == false) }
        Button("Edit", action: job.edit).llButton()
    }

    /// The last run as its steps; empty when it never ran.
    private var last: [WFExecStep] {
        if let runs = job.programRuns {
            return job.running ? WFLive.execution(nil, since: job.since ?? Date()) : runs.first.map { WFLive.execution($0) } ?? []
        }
        return workforce.store.topLevelRuns.first(where: job.holds).map { WFLive.execution($0, in: workforce.store.runs) } ?? []
    }

    private var facts: WFFlowFacts {
        var trigger = [job.when]
        if let next = job.next { trigger.append("Next run: \(next.formatted(.dateTime.weekday().day().month().hour().minute()))") }
        else { trigger.append(job.enabled ? "No next run: its agent is switched off" : "Paused: it does not start by itself") }
        let quiet = !job.telling.shows(failed: false)
        var report = [quiet || job.programRuns == nil ? job.telling.point : "What it has to tell appears in CEO Update"]
        if quiet { report.append("Every run is on the Execution tab") }
        if job.tellsPhone { report.append(job.telling.phones ? "It is sent to the CEO's phone" : "A failure is sent to the CEO's phone") }
        var failure: [String] = []
        if job.telling.shows(failed: true) { failure.append("CEO Update shows it") }
        if job.tellsPhone { failure.append("The CEO's phone gets a message") }
        return WFFlowFacts(agent: job.agent.map { ($0.id, $0.displayName) }, trigger: trigger, instructions: job.instructions, collects: job.collects,
                           minutes: job.minutes, report: report, failure: failure)
    }
}

/// One box of a flow: a step with its points, who does it, and how it went.
struct WFFlowBox: Identifiable {
    var id: Int
    var title: String
    var tag: String
    var member: WFMember?
    var points: [String]
    var mark: WFFlowMark

    static func tint(_ mark: WFFlowMark) -> Color {
        switch mark {
        case .done: LL.ok
        case .failed: LL.danger
        case .now: WFStepLook.blue
        case .none: LL.hairlineStrong
        }
    }
}

/// The boxes of a flow without decisions (agent onboarding), one under the other, joined by dashed lines.
struct WFFlowBoxes: View {
    var boxes: [WFFlowBox]
    var title = "AUTOMATIC FLOW"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.ll(.caption, .bold)).foregroundStyle(LL.muted).padding(.bottom, 10)
            ForEach(boxes) { box in
                if box.id > 0 {
                    // The dashed line with a dot between two boxes.
                    VStack(spacing: 0) {
                        Rectangle().fill(.clear).frame(width: 1, height: 11).overlay(Rectangle().stroke(LL.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        Circle().fill(LL.hairlineStrong).frame(width: 6, height: 6)
                        Rectangle().fill(.clear).frame(width: 1, height: 11).overlay(Rectangle().stroke(LL.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    }
                    .frame(width: 640)
                    .accessibilityHidden(true)
                }
                card(box)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("workflow.flow")
    }

    private func card(_ box: WFFlowBox) -> some View {
        HStack(alignment: .top, spacing: 12) {
            WFFlowBadge(mark: box.mark, number: box.id + 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(box.title).font(.ll(size: 14.5, weight: .semibold)).foregroundStyle(LL.ink)
                WFFlowPoints(points: box.points)
            }
            Spacer(minLength: 8)
            WFFlowTag(text: box.tag, member: box.member)
        }
        .padding(14)
        .frame(width: 640, alignment: .leading)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(box.mark == .none ? LL.hairline : WFFlowBox.tint(box.mark), lineWidth: box.mark == .none ? 1 : 1.5))
    }
}
