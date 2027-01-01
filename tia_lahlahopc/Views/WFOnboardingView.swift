import SwiftUI

/// A small coloured label: Active in green, Stopped in red, and where an agent's onboarding stands.
struct WFStatusPill: View {
    var text: String
    var color: Color
    var icon: String?

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 9, weight: .bold)) }
            Text(text).font(.ll(.caption, .bold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(color.opacity(0.14), in: Capsule())
        .fixedSize()
    }

    /// Active or Stopped (spec section 29).
    static func status(_ member: WFMember) -> WFStatusPill {
        member.enabled ? WFStatusPill(text: "Active", color: LL.ok) : WFStatusPill(text: "Stopped", color: LL.danger)
    }

    static func onboarding(_ state: WFOnboarding.State) -> WFStatusPill {
        switch state {
        case .confirmed: WFStatusPill(text: WFOnboarding.label(state), color: LL.ok, icon: "checkmark")
        case .running: WFStatusPill(text: WFOnboarding.label(state), color: Color(red: 0.16, green: 0.4, blue: 0.85))
        case .stale: WFStatusPill(text: WFOnboarding.label(state), color: Color(red: 0.72, green: 0.45, blue: 0.0))
        case .none: WFStatusPill(text: WFOnboarding.label(state), color: LL.muted)
        }
    }
}

extension WFStatusPill {
    /// Where an agent's monthly re-training stands (spec section 79).
    static func training(_ state: WFTraining.State) -> WFStatusPill {
        let text = WFTraining.label(state)
        return switch state {
        case .missed: WFStatusPill(text: text, color: LL.danger, icon: "exclamationmark")
        case .trained: WFStatusPill(text: text, color: LL.ok, icon: "checkmark")
        case .running: WFStatusPill(text: text, color: Color(red: 0.16, green: 0.4, blue: 0.85))
        case .due, .none: WFStatusPill(text: text, color: Color(red: 0.72, green: 0.45, blue: 0.0))
        }
    }
}

/// Agentic Workflows ▸ Agent onboarding (spec section 29): what every agent goes through, who is
/// through it, and the runs.
struct WFOnboardingView: View {
    @Environment(Workforce.self) private var workforce
    var close: () -> Void
    @State private var tab: String
    @State private var reading: WFMember?

    /// `opensOn`: "execution" when it was opened by its status in the list.
    init(opensOn: String = UserDefaults.standard.string(forKey: "debugWorkflowTab") ?? "workflow", close: @escaping () -> Void) {
        self.close = close
        _tab = State(initialValue: opensOn)
    }

    private var agents: [WFMember] { workforce.store.doc.members.filter { $0.isAgent && !$0.isOutside } }

    var body: some View {
        VStack(spacing: 0) {
            LLPageHeader(title: "Agent onboarding", subtitle: "Every agent reads the company before it works: the profile, the Company Ontology and what you told all agents. It then confirms and gets the badge Onboarded.") {
                Button { close() } label: { Label("All workflows", systemImage: "chevron.left") }.llButton()
                    .accessibilityIdentifier("workflow.back")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        LLSegmented(options: [("workflow", "Workflow"), ("execution", "Execution")], selection: $tab)
                        Spacer(minLength: 0)
                        if tab == "workflow" {
                            let owed = agents.filter { $0.enabled && [.none, .stale].contains(workforce.onboarding($0)) }
                            Button(owed.isEmpty ? "Everyone is onboarded" : "Onboard \(owed.count) agent\(owed.count == 1 ? "" : "s")") { for agent in owed { workforce.engine.onboard(agent) } }
                                .llButton(prominent: true).disabled(owed.isEmpty).accessibilityIdentifier("onboarding.all")
                        }
                    }
                    if tab == "workflow" {
                        if !workforce.store.settings.consented {
                            Text("Onboarding starts after you agree to what agents send to your model provider (Company Setting ▸ Agents).").font(.ll(size: 13)).foregroundStyle(LL.danger)
                        }
                        WFBesideOrAbove { WFFlowBoxes(boxes: boxes, title: "ONBOARDING FLOW") } people: { people }
                    } else {
                        WFExecutionView(scope: WFRunScope(holds: { $0.origin == WFOnboarding.origin }, empty: "No agent has been onboarded yet."))
                    }
                }
                .padding(20)
            }
        }
        .background(Theme.bg)
        .sheet(item: $reading) { member in
            WFSheet(title: "\(member.displayName) is onboarded", saveTitle: "Done", canSave: true, save: { reading = nil }) {
                Section {
                    Text(member.onboardingNote.isEmpty ? "It confirmed without a note." : member.onboardingNote).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                } footer: {
                    if let at = member.onboardedAt { Text("Onboarded \(at.formatted(date: .abbreviated, time: .shortened)).").font(.ll(.footnote)).foregroundStyle(LL.muted) }
                }
            }
        }
    }

    /// The five boxes. A box is ticked when every active agent is through, and shows the dots while one is at it.
    private var boxes: [WFFlowBox] {
        let states = agents.filter(\.enabled).map { workforce.onboarding($0) }
        let mark: WFFlowMark = states.contains(.running) ? .now : !states.isEmpty && states.allSatisfy { $0 == .confirmed } ? .done : .none
        return WFOnboarding.steps(workforce.store.doc).enumerated().map { index, step in
            WFFlowBox(id: index, title: step.title, tag: index == 4 ? "Agent" : index == 2 ? "CEO" : index == 3 ? "Org chart" : "Company", member: nil, points: step.points, mark: mark)
        }
    }

    private var people: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("AGENTS").font(.ll(.caption, .bold)).foregroundStyle(LL.muted)
            if agents.isEmpty { Text("No agents yet.").foregroundStyle(LL.muted) }
            VStack(spacing: 0) {
                ForEach(agents) { agent in
                    let state = workforce.onboarding(agent)
                    HStack(spacing: 8) {
                        WFAvatar(member: agent, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(agent.displayName).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1)
                            Text(agent.onboardedAt.map { "Onboarded \($0.formatted(date: .abbreviated, time: .omitted))" } ?? (agent.role.isEmpty ? "No role" : agent.role))
                                .font(.ll(size: 12)).foregroundStyle(LL.muted).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        WFStatusPill.status(agent)
                        WFStatusPill.onboarding(state)
                        if agent.onboardedAt != nil { Button("Read") { reading = agent }.llButton() }
                        Button(agent.onboardedAt == nil ? "Onboard" : "Again") { workforce.engine.onboard(agent) }
                            .llButton().disabled(state == .running || !agent.enabled)
                            .accessibilityIdentifier("onboarding.start.\(agent.displayName)")
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    if agent.id != agents.last?.id { Rectangle().fill(LL.hairline).frame(height: 1) }
                }
            }
            .llRows()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("onboarding.agents")
    }
}
