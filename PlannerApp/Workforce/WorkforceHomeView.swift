import SwiftUI

/// The Workforce area: give the team work, see the team and its org chart, read past runs, and
/// set up connectors, skills and model providers. Shared by the iPhone, iPad and Mac apps.
/// On the iPhone and iPad it is the app's home page and opens on Home, which holds the org chart.
struct WorkforceHomeView: View {
    enum Area: String, CaseIterable, Identifiable {
        case home, work, team, chart, runs, setup, company, connectors, skills
        var id: String { rawValue }
        var title: String {
            switch self {
            case .home: return "Home"
            case .work: return "Work"
            case .team: return "Team"
            case .chart: return "Org chart"
            case .runs: return "Runs"
            case .setup: return "Settings"
            case .company: return "Company"
            case .connectors: return "Connectors"
            case .skills: return "Skills"
            }
        }

        /// The areas in the picker. Home carries the org chart on the phone and iPad; the Mac keeps
        /// Org chart as its own area.
        static var shown: [Area] {
            #if os(iOS)
            [.home, .work, .team, .runs, .setup]
            #else
            [.company, .work, .team, .chart, .connectors, .skills]
            #endif
        }
    }

    @State private var workforce = Workforce.shared
    @State private var area: Area

    /// One area on its own, without the picker (the Mac's sidebar has a row for each).
    private let fixed: Area?

    init(_ fixed: Area? = nil) {
        self.fixed = fixed
        var start = fixed ?? Area.shown[0]
        #if DEBUG
        for candidate in Area.allCases where fixed == nil && CommandLine.arguments.contains("-workforce\(candidate.rawValue.capitalized)") {
            // An area this device does not show opens the first one (the chart is on Home).
            start = Area.shown.contains(candidate) ? candidate : Area.shown[0]
        }
        #endif
        _area = State(initialValue: start)
    }

    var body: some View {
        #if os(macOS)
        Group {
            switch area {
            case .chart: WFOrgBuilderView().llPage("Org Chart")
            case .connectors: WFConnectorsView().llPage("Connectors")
            case .skills: WFSkillsView().llPage("Skills")
            default: WFCompanyView().llPage("Company Profile")
            }
        }
        .environment(workforce)
        #else
        NavigationStack {
            VStack(spacing: 0) {
                if fixed == nil {
                    Picker("Area", selection: $area) {
                        ForEach(Area.shown) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .accessibilityIdentifier("workforce.areas")
                    Divider()
                }
                switch area {
                case .home: WFHomeView(showTeam: { area = .team })
                case .work: WFWorkView()
                case .team: WFTeamView()
                case .chart: WFOrgChartView()
                case .runs: WFRunsView()
                case .setup, .company, .connectors, .skills: WFSetupView()
                }
            }
            .background(Theme.bg)
            .navigationTitle(fixed?.title ?? "Workforce")
            .navigationDestination(for: WFRunLink.self) { WFRunDetailView(runID: $0.id) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { AppMoreMenu() }
            }
        }
        .environment(workforce)
        #endif
    }
}

struct WFRunLink: Hashable { var id: String }

// MARK: Small shared pieces

struct WFHeader: View {
    var title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased())
            .font(.ll(.caption, .semibold))
            .foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// Sheets need a size of their own on the Mac.
    func wfSheetSize(width: CGFloat = 520, height: CGFloat = 600) -> some View {
        #if os(macOS)
        frame(minWidth: width, idealWidth: width, minHeight: height, idealHeight: height)
        #else
        self
        #endif
    }

    /// Text boxes for names, ids and addresses: no capitals, no autocorrect.
    func wfPlainInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }
}

struct WFAvatar: View {
    var member: WFMember
    var size: CGFloat = 34

    var body: some View {
        let face = Workforce.shared.store.doc.face(of: member)
        ZStack {
            if case .robot = face { Circle().fill(Theme.accent.opacity(0.12)) }
            WFFaceView(face: face, headOnly: true).padding(face.isRobot ? size * 0.12 : 0)
        }
        .frame(width: size, height: size)
        .opacity(member.enabled ? 1 : 0.45)
        .accessibilityHidden(true)
    }
}

extension WFFace {
    var isRobot: Bool { if case .robot = self { true } else { false } }
}

extension WFCardStatus {
    var color: Color {
        switch self {
        case .triage: return Theme.secondaryText
        case .todo: return .blue
        case .running: return Theme.accent
        case .blocked: return Theme.calendarMissed
        case .review: return .purple
        case .done: return .green
        }
    }
}

/// The one-time notice before any task is sent to a model provider.
struct WFConsentSheet: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    var onAgree: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Before your agents start", systemImage: "hand.raised.fill")
                .font(.ll(.title3, .bold))
            Text(WorkforceEngine.consentText)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text("The provider's own terms and privacy policy apply to what you send. You can withdraw this in \(WFPlace.agents).")
                .font(.ll(.footnote))
                .foregroundStyle(Theme.faintText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack {
                Button("Not now") { dismiss() }.llButton()
                Spacer()
                Button("Agree") {
                    workforce.store.settings.consented = true
                    dismiss()
                    onAgree()
                }
                .llButton(prominent: true)
                .accessibilityIdentifier("workforce.consent.agree")
            }
        }
        .padding(24)
        .presentationDetents([.medium])
        .wfSheetSize(width: 440, height: 300)
    }
}

// MARK: Work

/// The Work area of the iPhone and iPad: give a task, the board when it is used, and the latest runs.
/// The Mac has `WFTasksView`.
struct WFWorkView: View {
    /// Shown above the composer (the phone lists its workflows there).
    var top: AnyView?
    @Environment(Workforce.self) private var workforce
    @State private var openRun: WFRunLink?

    var body: some View {
        let doc = workforce.store.doc
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let top { top }
                if doc.members.isEmpty {
                    WFEmptyTeam()
                } else {
                    WFComposer { run in if let run { openRun = WFRunLink(id: run) } }
                    if !doc.cards.isEmpty || doc.allTeams.contains(where: { $0.mode == .kanban }) {
                        WFHeader("Board")
                        WFBoardView()
                    }
                    latestRuns
                }
            }
            .padding(18)
        }
        .navigationDestination(item: $openRun) { WFRunDetailView(runID: $0.id) }
    }

    private var latestRuns: some View {
        VStack(alignment: .leading, spacing: 8) {
            WFHeader("Latest runs")
            let runs = Array(workforce.store.topLevelRuns.prefix(8))
            if runs.isEmpty {
                Text("Nothing has run yet. Give the team a task above.")
                    .font(.ll(.callout))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardSurface()
            } else {
                VStack(spacing: 0) {
                    ForEach(runs) { run in
                        NavigationLink(value: WFRunLink(id: run.id)) { WFRunRow(run: run) }
                            .buttonStyle(.plain)
                        if run.id != runs.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 14)
                .background(Theme.card, in: Theme.cardShape)
            }
        }
    }
}

struct WFEmptyTeam: View {
    @Environment(Workforce.self) private var workforce

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Build your team", systemImage: "person.3.fill")
                .font(.ll(.title3, .bold))
            Text("You are the CEO. Your team is AI agents, and people if you have them, each with a role, a soul, instructions, a model, tools and a manager. Start with a company team (a chief of staff with strategy, market research, product and customer service) and change it to fit your company.")
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                workforce.store.createStarterTeam()
            } label: {
                Label("You and five AI agents", systemImage: "sparkles")
            }
            .llButton(prominent: true)
            .accessibilityIdentifier("workforce.starter")
            ForEach(WFSample.all) { sample in
                Button {
                    workforce.loadSampleCompany(sample)
                } label: {
                    Label("Sample company: \(sample.title)", systemImage: sample.id == "kopi-kakis" ? "cup.and.saucer" : "film")
                }
                .llButton()
                .accessibilityIdentifier("workforce.starter.sample.\(sample.id)")
            }
            Text("A sample is a made-up company to learn with: \(WFSample.all.map { "\($0.title), \($0.summary)" }.joined(separator: "; ")). Each has a team, projects, memory, skills, connectors, a board, finished work and planner items. To start from scratch, add your own agents and people.")
                .font(.ll(.footnote))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}

struct WFCardTile: View {
    var card: WFCard
    var doc: WorkforceDoc

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(card.title.isEmpty ? "Untitled" : card.title)
                .font(.ll(.callout, .medium))
                .multilineTextAlignment(.leading)
                .lineLimit(3)
            HStack(spacing: 6) {
                if let assignee = doc.member(card.assigneeId) {
                    // The agent that is working on the card types at its desk.
                    if card.status == .running, assignee.isAgent {
                        WFFaceView(assignee, in: doc, state: .thinking, still: false).frame(width: 34, height: 34)
                    } else {
                        WFAvatar(member: assignee, size: 22)
                    }
                    Text(assignee.displayName).font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                } else {
                    Text("Unassigned").font(.ll(.caption)).foregroundStyle(Theme.faintText)
                }
                Spacer(minLength: 0)
                if card.status == .running { ProgressView().controlSize(.mini) }
                if !card.comments.isEmpty {
                    Label("\(card.comments.count)", systemImage: "bubble.left").font(.ll(.caption2)).foregroundStyle(Theme.faintText)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// A board card: read the result, move it, reassign it, comment, or delete it.
struct WFCardEditor: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    @State var card: WFCard
    @State private var comment = ""
    @State private var confirmingDelete = false
    @State private var reporting = false

    private var doc: WorkforceDoc { workforce.store.doc }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section("Card") {
                        TextField("Title", text: $card.title)
                        TextField("What needs doing", text: $card.detail, axis: .vertical).lineLimit(2...10)
                        Picker("Status", selection: $card.status) {
                            ForEach(WFCardStatus.allCases) { Text($0.title).tag($0) }
                        }
                        Picker("Assigned to", selection: Binding(get: { card.assigneeId ?? "" }, set: { card.assigneeId = $0.isEmpty ? nil : $0 })) {
                            Text("No one").tag("")
                            ForEach(doc.members) { Text(WorkforceEngine.label($0)).tag($0.id) }
                        }
                    }
                    if !card.result.isEmpty {
                        Section("Result") {
                            Text(card.result).textSelection(.enabled)
                            if card.status == .review {
                                Button {
                                    card.status = .done
                                    save()
                                } label: { Label("Approve and mark done", systemImage: "checkmark.circle.fill") }
                            }
                            Button { reporting = true } label: { Label("Report a problem with this result", systemImage: "flag") }
                                .sheet(isPresented: $reporting) {
                                    FeedbackView(title: "Problem with an AI result (card \(card.id8))",
                                                 message: "Agent: \(doc.member(card.assigneeId)?.displayName ?? "Unassigned")\nWhat was wrong: ")
                                        .wfSheetSize()
                                }
                        }
                    }
                    Section("Comments") {
                        ForEach(Array(card.comments.enumerated()), id: \.offset) { _, entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.by == "admin" ? "You" : (doc.member(entry.by)?.displayName ?? "Someone"))
                                    .font(.ll(.caption, .semibold))
                                    .foregroundStyle(Theme.secondaryText)
                                Text(entry.text).textSelection(.enabled)
                            }
                        }
                        HStack {
                            TextField("Add a comment", text: $comment, axis: .vertical)
                            Button("Post") {
                                card.comments.append(WFComment(text: comment.trimmingCharacters(in: .whitespacesAndNewlines)))
                                comment = ""
                            }
                            .disabled(comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    Section {
                        Button("Delete card", role: .destructive) { confirmingDelete = true }
                    }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .formStyle(.grouped)
            .navigationTitle("Card \(card.id8)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
            .confirmationDialog("Delete this card?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    workforce.store.deleteCard(card.id)
                    dismiss()
                }
            }
        }
        .wfSheetSize()
    }

    private func save() {
        if card.status != .running { card.runningOn = "" }
        workforce.store.save(card)
        dismiss()
    }
}

// MARK: Runs

struct WFRunRow: View {
    var run: WFRun

    var body: some View {
        HStack(spacing: 10) {
            Group {
                switch run.status {
                case .running: ProgressView().controlSize(.small)
                case .succeeded: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.calendarMissed)
                }
            }
            .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(run.input.split(separator: "\n").first.map(String.init) ?? "Run")
                    .font(.ll(.callout, .medium))
                    .lineLimit(1)
                Text("\(run.memberName) · \(WFRun.title(ofOrigin: run.origin)) · \(run.startedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.ll(.caption))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faintText)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

struct WFRunsView: View {
    @Environment(Workforce.self) private var workforce
    @State private var confirmingClear = false

    var body: some View {
        let runs = workforce.store.topLevelRuns
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if runs.isEmpty {
                    Text("Runs appear here: every task, scheduled job, webhook and board card an agent has worked on, with each step it took.")
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardSurface()
                } else {
                    HStack {
                        WFHeader("History on this device")
                        Button("Clear") { confirmingClear = true }.font(.ll(.caption))
                    }
                    VStack(spacing: 0) {
                        ForEach(runs) { run in
                            NavigationLink(value: WFRunLink(id: run.id)) { WFRunRow(run: run) }.buttonStyle(.plain)
                            if run.id != runs.last?.id { Divider() }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(Theme.card, in: Theme.cardShape)
                }
            }
            .padding(18)
        }
        .confirmationDialog("Clear the run history on this device?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear history", role: .destructive) { workforce.store.clearRuns() }
        }
    }
}

struct WFRunDetailView: View {
    @Environment(Workforce.self) private var workforce
    var runID: String
    @State private var reporting = false

    var body: some View {
        ScrollView {
            if let run = workforce.store.run(runID) {
                VStack(alignment: .leading, spacing: 16) {
                    WFRunBody(run: run, depth: 0)
                    if run.status != .running {
                        Button { reporting = true } label: {
                            Label("Report a problem with this answer", systemImage: "flag")
                        }
                        .llButton()
                        .accessibilityIdentifier("workforce.report")
                    } else if workforce.engine.isActive(run.id) {
                        Button(role: .destructive) { workforce.engine.stop(run.id) } label: { Label("Stop", systemImage: "stop.fill") }
                            .llButton()
                    }
                }
                .padding(18)
                .sheet(isPresented: $reporting) {
                    FeedbackView(title: "Problem with an AI answer (run \(run.id8))",
                                 message: "Agent: \(run.memberName)\nWhat was wrong: ")
                        .wfSheetSize()
                }
            } else {
                Text("This run is no longer in the history.").foregroundStyle(Theme.secondaryText).padding(18)
            }
        }
        .background(Theme.bg)
        .navigationTitle("Run")
    }
}

/// One run with its steps, and the runs it handed work to nested under it.
struct WFRunBody: View {
    @Environment(Workforce.self) private var workforce
    var run: WFRun
    var depth: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                switch run.status {
                case .running: ProgressView().controlSize(.small)
                case .succeeded: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.calendarMissed)
                }
                Text(run.memberName).font(.ll(.headline))
                Text(WFRun.title(ofOrigin: run.origin)).font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 0)
                Text(run.startedAt.formatted(date: .omitted, time: .shortened)).font(.ll(.caption)).foregroundStyle(Theme.faintText)
            }
            if let line = WFA2A.line(run) {
                Text(line).font(.ll(.caption)).foregroundStyle(Theme.secondaryText).textSelection(.enabled).accessibilityIdentifier("workforce.run.a2a")
            }
            block("Task", run.input)
            if run.status == .failed {
                block("Could not finish", run.error, tint: Theme.calendarMissed)
            }
            if !run.output.isEmpty { block(run.status == .running ? "So far" : "Answer", run.output) }
            if !run.steps.isEmpty {
                DisclosureGroup("Steps (\(run.steps.count))") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(run.steps.enumerated()), id: \.offset) { _, step in
                            VStack(alignment: .leading, spacing: 2) {
                                Label(step.title, systemImage: step.kind == .tool ? "wrench.and.screwdriver" : step.kind == .handoff ? "arrowshape.turn.up.right" : "info.circle")
                                    .font(.ll(.footnote, .semibold))
                                Text(step.detail).font(.ll(.caption)).foregroundStyle(Theme.secondaryText).lineLimit(8).textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
                }
                .font(.ll(.footnote))
            }
            ForEach(workforce.store.children(of: run.id)) { child in
                WFRunBody(run: child, depth: depth + 1)
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Rectangle().fill(Theme.accent.opacity(0.35)).frame(width: 2) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(depth == 0 ? 16 : 0)
        .background(depth == 0 ? Theme.card : .clear, in: Theme.cardShape)
    }

    private func block(_ title: String, _ text: String, tint: Color = Theme.secondaryText) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.ll(.caption2, .semibold)).foregroundStyle(tint)
            Text(text).font(.ll(.callout)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}
