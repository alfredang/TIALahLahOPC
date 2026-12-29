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
    /// The last run of a program-only job: whether it failed, and what it said.
    var program: (ran: Bool, failed: Bool, said: Bool)?
    /// The runs of a program-only job, the newest first.
    var programRuns: [WFProgramRun] = []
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

    private typealias Mark = WFFlowMark
    private typealias Box = WFFlowBox

    var body: some View {
        VStack(spacing: 0) {
            LLPageHeader(title: job.name, subtitle: WFWorkflow.summary(job.instructions)) {
                Button { close() } label: { Label("All workflows", systemImage: "chevron.left") }.llButton()
                    .accessibilityIdentifier("workflow.back")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        LLSegmented(options: [("workflow", "Workflow"), ("execution", "Execution")], selection: $tab)
                            .accessibilityIdentifier("workflow.tab")
                        Spacer(minLength: 0)
                        if tab == "workflow" { controls }
                    }
                    if tab == "workflow" { WFFlowBoxes(boxes: boxes) } else if job.agent == nil, job.program != nil {
                        WFProgramRunsView(runs: job.programRuns, running: job.running, stop: job.stop)
                    } else {
                        WFExecutionView(scope: WFRunScope(holds: job.holds,
                                                          empty: "This workflow has not run yet. Run now starts it.",
                                                          stop: job.stop))
                    }
                }
                .padding(20)
            }
        }
        .background(Theme.bg)
    }

    @ViewBuilder private var controls: some View {
        if let updated = job.updated {
            Text("Workflow updated: \(updated.formatted(.dateTime.day().month().year()))").font(.ll(size: 12.5)).foregroundStyle(LL.muted)
        }
        Button(job.enabled ? "Pause" : "Resume") { job.setEnabled(!job.enabled) }.llButton().accessibilityIdentifier("workflow.pause")
        if job.running, let stop = job.stop { Button("Stop", action: stop).llButton() }
        else { Button("Run now", action: job.runNow).llButton().disabled(job.running || job.agent?.enabled == false) }
        Button("Edit", action: job.edit).llButton()
        HStack(spacing: 6) {
            Text("STATUS").font(.ll(.caption, .bold)).foregroundStyle(LL.muted)
            Text(job.enabled ? "Active" : "Paused").font(.ll(.caption, .bold)).foregroundStyle(job.enabled ? LL.ok : LL.muted)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background((job.enabled ? LL.ok : LL.muted).opacity(0.14), in: Capsule())
        }
    }

    /// The boxes with their marks after the last run.
    private var boxes: [Box] {
        let last = workforce.store.topLevelRuns.first(where: job.holds)
        let started = last != nil, ok = last?.status == .succeeded, failed = last?.status == .failed, now = last?.status == .running
        var all: [Box] = []
        func add(_ title: String, _ tag: String, _ points: [String], _ mark: Mark, member: WFMember? = nil) {
            all.append(Box(id: all.count, title: title, tag: tag, member: member, points: points, mark: mark))
        }
        var trigger = [job.when]
        if let next = job.next { trigger.append("Next run: \(next.formatted(.dateTime.weekday().day().month().hour().minute()))") }
        else { trigger.append(job.enabled ? "No next run: its agent is switched off" : "Paused: it does not start by itself") }
        if let agent = job.agent {
            add("Trigger", "Schedule", trigger, started ? .done : .none)
            if job.collects { add("Collect", "Program", ["A program gathers the facts before the agent starts"], started ? .done : .none) }
            let steps = WFWorkflow.boxes(job.instructions, agent: agent.displayName)
            for (index, step) in steps.enumerated() {
                add(step.title, agent.displayName, step.points, now ? .now : ok ? .done : failed && index == 0 ? .failed : .none, member: agent)
            }
            var report = [job.telling.point]
            if !job.telling.shows(failed: false) { report.append("Every run is on the Execution tab") }
            if job.tellsPhone { report.append(job.telling.phones ? "It is sent to the CEO's phone" : "A failure is sent to the CEO's phone") }
            add("Report to the CEO", "CEO Update", report, ok && (job.telling.shows(failed: false) || job.telling.phones && job.tellsPhone) && !(last?.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) && last?.output.contains("[SILENT]") == false ? .done : .none)
        } else {
            let program = job.program
            add("Trigger", "Schedule", trigger, program?.ran == true || job.running ? .done : .none)
            add("Run the program", "Program", ["A program on this Mac does the work; no agent takes part"],
                job.running ? .now : program?.ran != true ? .none : program?.failed == true ? .failed : .done)
            var report = [!job.telling.shows(failed: false) ? job.telling.point : "What it has to tell appears in CEO Update"]
            if !job.telling.shows(failed: false) { report.append("Every run is on the Execution tab") }
            if job.tellsPhone { report.append(!job.telling.phones ? "A failure is sent to the CEO's phone" : "It is sent to the CEO's phone") }
            add("Report to the CEO", "CEO Update", report, job.telling.shows(failed: false) && program?.said == true && program?.failed != true ? .done : .none)
        }
        return all
    }
}

enum WFFlowMark { case none, done, failed, now }

/// One box of a flow: a step with its points, who does it, and how it went.
struct WFFlowBox: Identifiable {
    var id: Int
    var title: String
    var tag: String
    var member: WFMember?
    var points: [String]
    var mark: WFFlowMark
}

/// The boxes of a flow, one under the other, joined by dashed lines.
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

    private func tint(_ mark: WFFlowMark) -> Color {
        switch mark {
        case .done: LL.ok
        case .failed: LL.danger
        case .now: Color(red: 0.16, green: 0.4, blue: 0.85)
        case .none: LL.hairlineStrong
        }
    }

    private func card(_ box: WFFlowBox) -> some View {
        let tint = tint(box.mark)
        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(box.mark == .none ? Color.clear : tint).frame(width: 22, height: 22)
                Circle().strokeBorder(tint, lineWidth: 1.5).frame(width: 22, height: 22)
                switch box.mark {
                case .done: Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                case .failed: Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                case .now: Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                case .none: Text("\(box.id + 1)").font(.ll(.caption, .bold)).foregroundStyle(LL.muted)
                }
            }
            .accessibilityLabel(box.mark == .done ? "Done in the last run" : box.mark == .failed ? "Failed in the last run" : box.mark == .now ? "Running now" : "Step \(box.id + 1)")
            VStack(alignment: .leading, spacing: 5) {
                Text(box.title).font(.ll(size: 14.5, weight: .semibold)).foregroundStyle(LL.ink)
                ForEach(box.points, id: \.self) { point in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(LL.muted)
                        Text(point).font(.ll(size: 13)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                if let member = box.member { WFAvatar(member: member, size: 18) }
                Text(box.tag).font(.ll(.caption, .bold)).foregroundStyle(box.member == nil ? LL.muted : LL.emberInk)
            }
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(box.member == nil ? LL.select : LL.emberSoft, in: Capsule())
        }
        .padding(14)
        .frame(width: 640, alignment: .leading)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(box.mark == .none ? LL.hairline : tint, lineWidth: box.mark == .none ? 1 : 1.5))
    }
}
