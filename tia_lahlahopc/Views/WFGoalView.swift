import SwiftData
import SwiftUI

/// CEO ▸ CEO Goal (spec section 36): the goals, and the loop an agent runs on each.
/// The goals are the planner's goal items, so the phone shows the same ones; a loop is kept in the team file
/// under the goal's id. `pages` is the planner's own view of the goals with their researched pages.
struct WFGoalsPage<Pages: View>: View {
    @AppStorage("ceoGoal.look") private var look = "loops"
    @ViewBuilder var pages: () -> Pages

    var body: some View {
        VStack(spacing: 0) {
            LLPageHeader(title: "CEO Goal", subtitle: "You set the goal. An agent evaluates it, plans, acts after your approval, and reports for your review.") {
                LLSegmented(options: [("loops", "Goals"), ("pages", "Researched pages")], selection: $look)
                    .accessibilityIdentifier("ceoGoal.look")
            }
            if look == "pages" { pages() } else { WFGoalsList().environment(Workforce.shared) }
        }
        .background(Theme.bg)
    }

    /// Whether the researched pages show, which have the planner's search field and capture bar.
    static var showsPages: Bool { UserDefaults.standard.string(forKey: "ceoGoal.look") == "pages" }
}

struct WFGoalsList: View {
    @Environment(\.modelContext) private var context
    @Environment(Workforce.self) private var workforce
    @Query(filter: #Predicate<PlannerItem> { !$0.isArchived }, sort: \PlannerItem.createdAt) private var items: [PlannerItem]
    @State private var newGoal = ""
    @State private var open: UUID?
    @State private var removing: PlannerItem?

    static func key(_ goal: PlannerItem) -> String { goal.id.uuidString.lowercased() }

    var body: some View {
        let all = items.filter(\.isGoal)
        // Reached ones last.
        let goals = all.filter { !$0.isDone } + all.filter(\.isDone)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    TextField("New goal", text: $newGoal, prompt: Text("e.g. More than 5 franchisees by 2027"))
                        .textFieldStyle(LLFieldStyle()).onSubmit(add).accessibilityIdentifier("ceoGoal.new")
                    Button("Add goal", action: add).llButton(prominent: true).disabled(newGoal.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("ceoGoal.add")
                }
                if !workforce.store.settings.consented {
                    Text("A goal's loop starts after you agree to what agents send to your model provider (Providers ▸ AI data notice).")
                        .font(.ll(size: 13)).foregroundStyle(LL.danger)
                }
                WFGoalPictureView(goal: goals.first { $0.id == open })
                if goals.isEmpty {
                    Text("No goals yet. Write what the company should reach, with a number and a date if you can.")
                        .font(.ll(size: 14)).foregroundStyle(LL.muted).padding(.top, 20)
                }
                ForEach(goals) { goal in
                    WFGoalCard(goal: goal, isOpen: open == goal.id,
                               toggle: { withAnimation(.easeInOut(duration: 0.15)) { open = open == goal.id ? nil : goal.id } },
                               remove: { removing = goal })
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            workforce.engine.recoverGoalLoops()
            #if DEBUG
            // `-debugGoalOpen YES` opens the first goal, for a picture.
            if open == nil, UserDefaults.standard.bool(forKey: "debugGoalOpen") { open = goals.first?.id }
            #endif
        }
        .confirmationDialog("Remove this goal?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { goal in
            Button("Remove the goal and its loop", role: .destructive) {
                workforce.store.setGoalLoop(nil, goal: Self.key(goal))
                context.delete(goal)
                removing = nil
            }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { goal in
            Text("“\(goal.title)” and every step of its loop are removed. A run that is going is left to end.")
        }
    }

    private func add() {
        let title = newGoal.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        let goal = PlannerItem(title: title, kind: .goal)
        context.insert(goal)
        newGoal = ""
        open = goal.id
    }
}

/// One goal: its line, and when open its loop.
private struct WFGoalCard: View {
    @Environment(Workforce.self) private var workforce
    @Bindable var goal: PlannerItem
    var isOpen: Bool
    var toggle: () -> Void
    var remove: () -> Void
    @State private var comment = ""
    @State private var refusal = ""
    @State private var agentChoice = ""
    @State private var wide: Set<String> = []

    private var key: String { WFGoalsList.key(goal) }
    private var loop: WFGoalLoop? { workforce.store.doc.goalLoop(key) }
    private var agents: [WFMember] {
        let doc = workforce.store.doc
        let active = doc.members.filter { $0.isAgent && $0.enabled }
        guard let first = doc.coordinator else { return active }
        return [first] + active.filter { $0.id != first.id }
    }
    /// The agent the loop has, or the one picked for a loop that has not started.
    private var agent: String { loop?.agent ?? (agentChoice.isEmpty ? agents.first?.id ?? "" : agentChoice) }

    var body: some View {
        let loop = loop
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button { goal.toggleDone() } label: {
                    Image(systemName: goal.isDone ? "checkmark.circle.fill" : "circle").font(.system(size: 17)).foregroundStyle(goal.isDone ? LL.ok : LL.muted)
                }
                .buttonStyle(.plain).help(goal.isDone ? "Reached. Click to reopen." : "Mark as reached").accessibilityLabel(goal.isDone ? "Reached" : "Mark as reached")
                if isOpen {
                    TextField("Goal", text: $goal.title).textFieldStyle(.plain).font(.ll(size: 15, weight: .semibold)).foregroundStyle(LL.ink)
                } else {
                    Text(goal.title).font(.ll(size: 15, weight: .semibold)).strikethrough(goal.isDone).foregroundStyle(goal.isDone ? LL.muted : LL.ink).lineLimit(2)
                }
                Spacer(minLength: 8)
                statePill(loop)
                LLIcon("chevron-right", size: 14).foregroundStyle(LL.muted).rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .contentShape(Rectangle())
            .onTapGesture { if !isOpen { toggle() } }
            .padding(14)
            if isOpen {
                Divider().overlay(LL.hairline)
                VStack(alignment: .leading, spacing: 14) {
                    boxes(WFGoalLoop.boxes(loop))
                    agentRow(loop)
                    actions(loop)
                    if !refusal.isEmpty { Text(refusal).font(.ll(size: 13)).foregroundStyle(LL.danger) }
                    steps(loop)
                    HStack {
                        Button("Close", action: toggle).llButton()
                        Spacer()
                        Button("Remove goal", role: .destructive, action: remove).llButton()
                    }
                }
                .padding(14)
            }
        }
        .background(LL.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(loop?.waitsForCEO == true ? Theme.accent.opacity(0.7) : LL.hairline))
        .accessibilityIdentifier("ceoGoal.goal")
    }

    private func statePill(_ loop: WFGoalLoop?) -> WFStatusPill {
        let words = WFGoalLoop.words(loop)
        switch loop?.state {
        case nil, .stopped: return WFStatusPill(text: words, color: LL.muted)
        case .evaluating, .acting: return WFStatusPill(text: words, color: Color(red: 0.16, green: 0.4, blue: 0.85))
        case .plan, .review: return WFStatusPill(text: words, color: Color(red: 0.72, green: 0.45, blue: 0.0))
        case .problem: return WFStatusPill(text: words, color: LL.danger)
        case .reached: return WFStatusPill(text: words, color: LL.ok, icon: "checkmark")
        }
    }

    /// Goal → Evaluate and plan → Approve → Act → Review.
    private func boxes(_ marks: [WFGoalLoop.Box]) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(WFGoalLoop.boxTitles.enumerated()), id: \.offset) { index, title in
                if index > 0 { LLIcon("chevron-right", size: 13).foregroundStyle(LL.muted) }
                let mark = marks[index]
                let who = [0, 2, 4].contains(index) ? "CEO" : "Agent"
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        switch mark {
                        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(LL.ok)
                        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(LL.danger)
                        case .now: Image(systemName: "circle.inset.filled").foregroundStyle(Theme.accent)
                        case .idle: Image(systemName: "circle").foregroundStyle(LL.muted)
                        }
                        Text(who).font(.ll(.caption, .bold)).foregroundStyle(LL.muted)
                    }
                    .font(.system(size: 11))
                    Text(title).font(.ll(size: 13, weight: .semibold)).foregroundStyle(mark == .idle ? LL.muted : LL.ink).lineLimit(1)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(mark == .now ? Theme.accent.opacity(0.10) : mark == .failed ? LL.dangerSoft : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(mark == .now ? Theme.accent : mark == .failed ? LL.danger : LL.hairline, lineWidth: mark == .now ? 1.5 : 1))
            }
        }
        .accessibilityIdentifier("ceoGoal.boxes")
    }

    private func agentRow(_ loop: WFGoalLoop?) -> some View {
        HStack(spacing: 8) {
            Text("Agent").font(.ll(size: 13, weight: .semibold)).foregroundStyle(LL.muted)
            Picker("Agent", selection: Binding(get: { agent }, set: { id in
                if loop == nil { agentChoice = id } else { workforce.engine.setGoalAgent(id, goal: key) }
                refusal = ""
            })) {
                ForEach(agents) { Text($0.displayName).tag($0.id) }
                // The loop's own agent, when it is gone or stopped, so the picker can show what is saved.
                if let loop, !agents.contains(where: { $0.id == loop.agent }) {
                    Text((workforce.store.doc.member(loop.agent)?.displayName).map { "\($0) (stopped)" } ?? "No agent").tag(loop.agent)
                }
            }
            .labelsHidden().frame(maxWidth: 260).disabled(loop?.isWorking == true)
            if loop?.isWorking == true { ProgressView().controlSize(.small) }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func actions(_ loop: WFGoalLoop?) -> some View {
        let state = loop?.state
        let canRun = workforce.store.settings.consented
        let hasWords = !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 8) {
            if state == .plan || state == .review {
                TextField("Comment", text: $comment, prompt: Text(state == .plan ? "What to change in the plan, or a note with your approval" : "What you think of the report, and what to do next"), axis: .vertical)
                    .lineLimit(2...6).textFieldStyle(LLFieldStyle()).accessibilityIdentifier("ceoGoal.comment")
            }
            HStack(spacing: 8) {
                switch state {
                case nil:
                    Button("Start the loop") { send(.start(agent: agent)) }.llButton(prominent: true).disabled(!canRun || agent.isEmpty)
                case .reached, .stopped:
                    Button("Start again") { send(.start(agent: agent)) }.llButton(prominent: true).disabled(!canRun || agent.isEmpty)
                case .plan:
                    Button("Approve the plan") { send(.approve(comment)) }.llButton(prominent: true).disabled(!canRun)
                    Button("Ask for changes") { send(.comment(comment)) }.llButton().disabled(!canRun || !hasWords)
                    Button("Goal reached") { send(.reached) }.llButton()
                case .review:
                    Button("Continue with my comment") { send(.comment(comment)) }.llButton(prominent: true).disabled(!canRun || !hasWords)
                    Button("Ask for a new plan") { send(.replan(comment)) }.llButton().disabled(!canRun || !hasWords)
                    Button("Goal reached") { send(.reached) }.llButton()
                case .problem:
                    Button("Try again") { send(.retry) }.llButton(prominent: true).disabled(!canRun)
                    Button("Goal reached") { send(.reached) }.llButton()
                case .evaluating, .acting:
                    Text(state == .evaluating ? "The agent is evaluating the goal and writing a plan." : "The agent is working on the plan.")
                        .font(.ll(size: 13)).foregroundStyle(LL.muted)
                }
                Spacer(minLength: 0)
                if let loop, !loop.isEnded { Button("Stop the goal") { send(.stop) }.llButton() }
            }
        }
    }

    private func send(_ event: WFGoalEvent) {
        let before = loop
        refusal = workforce.engine.goal(event, goal: key, name: goal.title) ?? ""
        guard refusal.isEmpty, loop != before else { return }
        comment = ""
        if loop?.state == .reached, !goal.isDone { goal.toggleDone() }
    }

    /// The steps, newest first.
    @ViewBuilder
    private func steps(_ loop: WFGoalLoop?) -> some View {
        if let loop, !loop.steps.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("STEPS").font(.ll(.caption, .bold)).foregroundStyle(LL.muted)
                ForEach(loop.steps.reversed()) { step in
                    let fromCEO = [.approval, .comment, .reached, .stopped].contains(step.kind)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(step.title).font(.ll(size: 13, weight: .semibold)).foregroundStyle(step.kind == .problem ? LL.danger : LL.ink)
                            Text(fromCEO ? "CEO" : workforce.store.doc.member(loop.agent)?.displayName ?? "Agent").font(.ll(.caption, .bold)).foregroundStyle(LL.muted)
                            Spacer(minLength: 6)
                            Text(step.at.formatted(date: .abbreviated, time: .shortened)).font(.ll(size: 12)).foregroundStyle(LL.muted)
                        }
                        if !step.text.isEmpty {
                            let isWide = wide.contains(step.id) || step.id == loop.steps.last?.id
                            Text(step.text).font(.ll(size: 13)).foregroundStyle(LL.ink).textSelection(.enabled)
                                .lineLimit(isWide ? nil : 3).fixedSize(horizontal: false, vertical: true)
                            if step.id != loop.steps.last?.id, step.text.count > 200 {
                                Button(isWide ? "Show less" : "Show all") { if isWide { wide.remove(step.id) } else { wide.insert(step.id) } }
                                    .buttonStyle(.plain).font(.ll(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(fromCEO ? LL.select : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(LL.hairline))
                }
            }
        }
    }
}
