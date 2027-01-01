import SwiftUI

/// Agentic Workflows ▸ Ontology re-training (spec section 79): when it is, where every agent stands, and the runs.
struct WFTrainingView: View {
    @Environment(Workforce.self) private var workforce
    var close: () -> Void
    @State private var tab: String

    init(opensOn: String, close: @escaping () -> Void) {
        self.close = close
        _tab = State(initialValue: opensOn)
    }

    private var store: WorkforceStore { workforce.store }
    private var doc: WorkforceDoc { store.doc }
    private var agents: [WFMember] { doc.members.filter(WFTraining.takesPart) }

    var body: some View {
        VStack(spacing: 0) {
            LLPageHeader(title: WFTraining.name, subtitle: WFTraining.lead) {
                Button { close() } label: { Label("All workflows", systemImage: "chevron.left") }.llButton()
                    .accessibilityIdentifier("workflow.back")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        LLSegmented(options: [("workflow", "Workflow"), ("execution", "Execution")], selection: $tab)
                        Spacer(minLength: 0)
                        if tab == "workflow" {
                            let free = agents.filter { $0.enabled && workforce.retraining($0) != .running }
                            Button(WFTraining.trainAll) { for agent in free { workforce.engine.retrain(agent) } }
                                .llButton(prominent: true).disabled(free.isEmpty || !store.settings.consented).accessibilityIdentifier("retraining.all")
                        }
                    }
                    if tab == "workflow" {
                        if !store.settings.consented {
                            Text("Re-training starts after you agree to what agents send to your model provider (Company Setting ▸ Agents).").font(.ll(size: 13)).foregroundStyle(LL.danger)
                        }
                        timetable
                        WFBesideOrAbove { WFFlowBoxes(boxes: boxes, title: "RE-TRAINING FLOW") } people: { people }
                    } else {
                        WFExecutionView(scope: WFRunScope(holds: { $0.origin == WFTraining.origin }, empty: "No agent has been re-trained yet."))
                    }
                }
                .padding(20)
            }
        }
        .background(Theme.bg)
    }

    /// The switch, the day and the line of the list.
    private var timetable: some View {
        let plan = doc.ontologyTraining
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { settings(plan); Spacer(minLength: 0); standing.fixedSize() }
            VStack(alignment: .leading, spacing: 10) { HStack(spacing: 20) { settings(plan) }; standing }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.ll(size: 14))
        .padding(14).llRows()
    }

    @ViewBuilder private func settings(_ plan: WFTrainingPlan) -> some View {
        Toggle(WFTraining.every, isOn: Binding(get: { plan.on }, set: { store.setTraining(on: $0) })).toggleStyle(.switch).tint(LL.ember).fixedSize()
            .accessibilityIdentifier("retraining.on")
        Picker(WFTraining.dayOfMonth, selection: Binding(get: { plan.day }, set: { store.setTraining(day: $0) })) {
            ForEach(1...28, id: \.self) { Text("\($0)").tag($0) }
        }
        .fixedSize().disabled(!plan.on).accessibilityIdentifier("retraining.day")
    }

    private var standing: some View {
        Text(WFTraining.line(doc, now: Date())).font(.ll(size: 13, weight: .semibold)).foregroundStyle(LL.ink).accessibilityIdentifier("retraining.line")
    }

    private var boxes: [WFFlowBox] {
        let states = agents.filter(\.enabled).map { workforce.retraining($0) }
        let mark: WFFlowMark = states.contains(.running) ? .now : !states.isEmpty && states.allSatisfy { $0 == .trained } ? .done : .none
        return WFTraining.steps(doc).enumerated().map { index, step in
            WFFlowBox(id: index, title: step.title, tag: ["Timetable", "Company", "Company", "Agent"][index], member: nil, points: step.points, mark: mark)
        }
    }

    private var people: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("AGENTS").font(.ll(.caption, .bold)).foregroundStyle(LL.muted)
            if agents.isEmpty { Text("No agents yet.").foregroundStyle(LL.muted) }
            VStack(spacing: 0) {
                ForEach(agents) { agent in
                    let state = workforce.retraining(agent)
                    HStack(spacing: 8) {
                        WFAvatar(member: agent, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(agent.displayName).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1)
                            Text(WFTraining.learned(agent).map { "Last learned \(WFTraining.words($0))" } ?? "Not onboarded")
                                .font(.ll(size: 12)).foregroundStyle(LL.muted).lineLimit(1)
                        }
                        .help(agent.trainingNote)
                        Spacer(minLength: 6)
                        if !agent.enabled { WFStatusPill.status(agent) }
                        if state != .none { WFStatusPill.training(state).fixedSize() }
                        Button(WFTraining.trainNow) { workforce.engine.retrain(agent) }
                            .llButton().fixedSize().disabled(state == .running || !agent.enabled || !store.settings.consented)
                            .accessibilityIdentifier("retraining.start.\(agent.displayName)")
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    if agent.id != agents.last?.id { Rectangle().fill(LL.hairline).frame(height: 1) }
                }
            }
            .llRows()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("retraining.agents")
    }
}
