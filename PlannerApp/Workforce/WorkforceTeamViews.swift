import CryptoKit
import SwiftUI
#if os(macOS)
import PDFKit
import UniformTypeIdentifiers
#endif
import UniformTypeIdentifiers

// MARK: Team list

struct WFTeamView: View {
    /// Only agents or only people; nil shows everyone.
    var kind: WFMemberKind?
    @Environment(Workforce.self) private var workforce
    @State private var editing: WFMember?
    @State private var deleting: WFMember?
    #if os(macOS)
    @State private var importingAgents = false
    #endif

    private var doc: WorkforceDoc { workforce.store.doc }

    @ViewBuilder private var addButtons: some View {
        if kind != .human {
            Button { editing = newMember(.agent) } label: { Label("Add agent", systemImage: "plus").lineLimit(1).fixedSize() }
                .llButton(prominent: true)
                .accessibilityIdentifier("workforce.addAgent")
        }
        if kind != .agent {
            Button { editing = newMember(.human) } label: { Label("Add person", systemImage: "person.badge.plus").lineLimit(1).fixedSize() }
                .llButton()
        }
    }

    @ViewBuilder private var templateMenu: some View {
        if kind != .human {
            Menu {
                ForEach(WFRoleTemplate.all) { template in
                    Button(template.title) { editing = workforce.store.add(template) }
                }
            } label: { Label("Add from a template", systemImage: "square.grid.2x2") }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityIdentifier("workforce.addTemplate")
        }
    }

    @ViewBuilder private var importButton: some View {
        #if os(macOS)
        Button { importingAgents = true } label: { Label("Import Claude Code agents", systemImage: "square.and.arrow.down") }
            .llButton()
        #endif
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if doc.members.isEmpty { WFEmptyTeam() }
                if kind != .human { group("AI agents", doc.members.filter(\.isAgent)) }
                if kind != .agent { group("People", doc.members.filter { !$0.isAgent }) }
                // One row where it fits; on an iPhone the template menu goes on a second one.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { addButtons; templateMenu; importButton }
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) { addButtons }
                        templateMenu
                        importButton
                    }
                }
            }
            .padding(18)
        }
        .sheet(item: $editing) { WFMemberEditor(member: $0) }
        #if os(macOS)
        .sheet(isPresented: $importingAgents) { WFClaudeAgentImportView() }
        #endif
        .confirmationDialog("Remove \(deleting?.displayName ?? "this member")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { member in
            Button(member.isAgent ? "Terminate" : "Remove", role: .destructive) { workforce.store.deleteMember(member.id) }
        } message: { member in
            let reports = doc.reports(of: member.id).count
            Text(reports == 0 ? "Their cards stay on the board without an assignee."
                 : "Their \(reports) direct report\(reports == 1 ? "" : "s") move up to \(doc.member(member.managerId)?.displayName ?? "the top of the chart").")
        }
    }

    private func newMember(_ kind: WFMemberKind) -> WFMember {
        var member = WFMember()
        member.kind = kind
        member.managerId = kind == .agent ? (doc.coordinator ?? doc.ceo)?.id : nil
        if kind == .agent { member.model = workforce.store.settings.newAgentModel }
        if kind == .human { member.builtinTools = [] }
        return member
    }

    @ViewBuilder
    private func group(_ title: String, _ members: [WFMember]) -> some View {
        if !members.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                WFHeader(title)
                VStack(spacing: 0) {
                    ForEach(members) { member in
                        row(member)
                        if member.id != members.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 14)
                .background(Theme.card, in: Theme.cardShape)
            }
        }
    }

    private func row(_ member: WFMember) -> some View {
        HStack(spacing: 12) {
            Button { editing = member } label: {
                HStack(spacing: 12) {
                    WFAvatar(member: member)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(member.displayName).font(.ll(.callout, .semibold))
                            if doc.coordinator?.id == member.id {
                                Text("Coordinator").font(.ll(.caption2, .semibold)).foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Theme.accent.opacity(0.14), in: Capsule())
                            }
                        }
                        Text(subtitle(member)).font(.ll(.caption)).foregroundStyle(Theme.secondaryText).lineLimit(1)
                        if member.isAgent {
                            // Active in green, Stopped in red, and whether it went through its onboarding (spec section 29).
                            let state = WFOnboarding.state(member, doc: doc, running: workforce.store.runs.contains { $0.origin == WFOnboarding.origin && $0.memberId == member.id && $0.status == .running })
                            WFFlow(spacing: 6) {
                                Text(member.enabled ? "Active" : "Stopped").font(.ll(.caption2, .semibold))
                                    .foregroundStyle(member.enabled ? Color.green : Color.red)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background((member.enabled ? Color.green : Color.red).opacity(0.14), in: Capsule())
                                if !member.isOutside {
                                    Text(WFOnboarding.label(state)).font(.ll(.caption2, .semibold))
                                        .foregroundStyle(state == .confirmed ? Color.green : Theme.secondaryText)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background((state == .confirmed ? Color.green : Theme.secondaryText).opacity(0.14), in: Capsule())
                                }
                                // A re-training that is missed, due or going on (spec section 79).
                                let training = workforce.retraining(member)
                                if [.missed, .due, .running].contains(training) {
                                    let color = training == .missed ? Color.red : Theme.secondaryText
                                    Text(WFTraining.label(training)).font(.ll(.caption2, .semibold)).foregroundStyle(color)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(color.opacity(0.14), in: Capsule())
                                        .accessibilityIdentifier("workforce.member.retraining.\(member.displayName)")
                                }
                            }
                            .accessibilityIdentifier("workforce.member.status.\(member.displayName)")
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workforce.member.\(member.displayName)")
            Toggle(member.isAgent ? "Active" : "Enabled", isOn: Binding(get: { member.enabled }, set: { on in
                var changed = member
                changed.enabled = on
                try? workforce.store.save(changed)
            }))
            .labelsHidden()
            Menu {
                Button("Edit") { editing = member }
                Button("Duplicate") { try? workforce.store.save(member.duplicate()) }
                if member.isAgent {
                    Button("Make coordinator") { workforce.store.setMeta { $0.coordinatorId = member.id } }
                    Button(member.enabled ? "Stop" : "Make active") {
                        var changed = member
                        changed.enabled.toggle()
                        try? workforce.store.save(changed)
                    }
                    if !member.isOutside { Button(member.onboardedAt == nil ? "Onboard" : "Onboard again") { workforce.engine.onboard(member) }.disabled(!member.enabled) }
                }
                Divider()
                Button(member.isAgent ? "Terminate" : "Remove", role: .destructive) { deleting = member }
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(Theme.secondaryText)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("More for \(member.displayName)")
        }
        .padding(.vertical, 10)
    }

    private func subtitle(_ member: WFMember) -> String {
        var parts: [String] = []
        if !member.role.isEmpty { parts.append(member.role) }
        if member.isAgent {
            parts.append(member.modelLine)
            if !member.schedules.isEmpty { parts.append("\(member.schedules.count) schedule\(member.schedules.count == 1 ? "" : "s")") }
        } else {
            if !member.department.isEmpty { parts.append(member.department) }
            if !member.contact.isEmpty { parts.append(member.contact) }
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: Org chart

struct WFOrgChartView: View {
    @Environment(Workforce.self) private var workforce
    @State private var editing: WFMember?

    private var doc: WorkforceDoc { workforce.store.doc }

    var body: some View {
        Group {
            if doc.members.isEmpty {
                ScrollView { WFEmptyTeam().padding(18) }
            } else {
                ScrollView([.horizontal, .vertical]) {
                    HStack(alignment: .top, spacing: 28) {
                        ForEach(doc.roots) { WFOrgNode(member: $0, doc: doc, edit: { editing = $0 }) }
                    }
                    .padding(24)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Text("Tap a member to change who they report to.")
                .font(.ll(.caption))
                .foregroundStyle(Theme.faintText)
                .padding(8)
        }
        .sheet(item: $editing) { WFMemberEditor(member: $0) }
    }
}

/// The chart as a card on the Home page: centred when it fits, scrolling sideways when it does not.
struct WFOrgChartCard: View {
    @Environment(Workforce.self) private var workforce
    @State private var editing: WFMember?

    private var doc: WorkforceDoc { workforce.store.doc }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            chart.frame(maxWidth: .infinity)
            ScrollView(.horizontal) { chart }
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(.center)
        }
        .sheet(item: $editing) { WFMemberEditor(member: $0) }
    }

    private var chart: some View {
        HStack(alignment: .top, spacing: 20) {
            ForEach(doc.roots) { WFOrgNode(member: $0, doc: doc, edit: { editing = $0 }) }
        }
        .padding(.vertical, 4)
    }
}

/// A member's box with its reports laid out beneath it, joined by lines. Reports that have no
/// reports of their own stack in a column from three up, so a large team stays narrow enough for
/// a phone; a long column shows its first few until it is opened.
private struct WFOrgNode: View {
    var member: WFMember
    var doc: WorkforceDoc
    var edit: (WFMember) -> Void
    @State private var showsAll = false

    static let stackFrom = 3
    static let foldFrom = 8
    static let foldedCount = 5

    private let line = Theme.faintText.opacity(0.55)

    var body: some View {
        let reports = doc.reports(of: member.id)
        VStack(spacing: 0) {
            Button { edit(member) } label: { box }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workforce.chart.\(member.displayName)")
            if !reports.isEmpty {
                Rectangle().fill(line).frame(width: 1.5, height: 16)
                if reports.count >= WFOrgNode.stackFrom, reports.allSatisfy({ doc.reports(of: $0.id).isEmpty }) {
                    column(reports)
                } else {
                    row(reports)
                }
            }
        }
        .fixedSize()
    }

    private func row(_ reports: [WFMember]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(reports.enumerated()), id: \.element.id) { index, report in
                VStack(spacing: 0) {
                    Rectangle().fill(line).frame(width: 1.5, height: 17.5)
                    WFOrgNode(member: report, doc: doc, edit: edit).padding(.horizontal, 8)
                }
                // The bar across the top reaches from the first report's middle to the last one's.
                // As an overlay it takes the branch's full width, so branches of different widths
                // still join up.
                .overlay(alignment: .top) {
                    HStack(spacing: 0) {
                        Rectangle().fill(index == 0 ? .clear : line)
                        Rectangle().fill(index == reports.count - 1 ? .clear : line)
                    }
                    .frame(height: 1.5)
                }
            }
        }
    }

    private func column(_ reports: [WFMember]) -> some View {
        let folds = reports.count >= WFOrgNode.foldFrom
        let shown = folds && !showsAll ? Array(reports.prefix(WFOrgNode.foldedCount)) : reports
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { report in
                Button { edit(report) } label: { line(for: report) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("workforce.chart.\(report.displayName)")
                if report.id != shown.last?.id { Divider() }
            }
            if folds {
                Divider()
                Button { withAnimation(.snappy) { showsAll.toggle() } } label: {
                    Text(showsAll ? "Show fewer" : "Show all \(reports.count)")
                        .font(.ll(.caption, .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workforce.chart.showAll.\(member.displayName)")
            }
        }
        .frame(width: 214)
        .background(Theme.card, in: Theme.rowShape)
        .overlay(Theme.rowShape.strokeBorder(Theme.faintText.opacity(0.25), lineWidth: 1))
        .padding(.horizontal, 8)
    }

    private func line(for report: WFMember) -> some View {
        HStack(spacing: 9) {
            WFAvatar(member: report, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(report.displayName).font(.ll(.footnote, .semibold)).lineLimit(1)
                Text(WFOrgNode.caption(report)).font(.ll(.caption2)).foregroundStyle(Theme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .opacity(report.enabled ? 1 : 0.5)
        .contentShape(Rectangle())
    }

    /// A stacked report's second line: its role, else what kind of member it is.
    static func caption(_ member: WFMember) -> String {
        if !member.role.isEmpty { return member.role }
        return member.isAgent ? member.modelLine : (member.department.isEmpty ? "Human" : member.department)
    }

    private var box: some View {
        VStack(spacing: 4) {
            WFAvatar(member: member, size: 30)
            Text(member.displayName).font(.ll(.callout, .semibold)).lineLimit(1)
            if !member.role.isEmpty {
                Text(member.role).font(.ll(.caption)).foregroundStyle(Theme.secondaryText).lineLimit(1)
            }
            Text(member.isAgent ? member.modelLine : (member.department.isEmpty ? "Human" : member.department))
                .font(.ll(.caption2))
                .foregroundStyle(Theme.faintText)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minWidth: 118, maxWidth: 170)
        .background(Theme.card, in: Theme.rowShape)
        .overlay(Theme.rowShape.strokeBorder(doc.coordinator?.id == member.id ? Theme.accent : Theme.faintText.opacity(0.25),
                                             lineWidth: doc.coordinator?.id == member.id ? 1.5 : 1))
        .opacity(member.enabled ? 1 : 0.5)
        .contentShape(Rectangle())
    }
}

// MARK: Member editor

extension Workforce {
    /// Where this agent's onboarding stands now.
    func onboarding(_ member: WFMember) -> WFOnboarding.State {
        let running = store.runs.contains { $0.origin == WFOnboarding.origin && $0.memberId == member.id && $0.status == .running }
        return WFOnboarding.state(member, doc: store.doc, running: running)
    }

    /// Where this agent's monthly re-training stands now (spec section 79).
    func retraining(_ member: WFMember) -> WFTraining.State {
        let running = store.runs.contains { $0.origin == WFTraining.origin && $0.memberId == member.id && $0.status == .running }
        return WFTraining.state(member, doc: store.doc, running: running, now: Date())
    }
}

/// Lays its children out like words, on as many lines as they need.
struct WFFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { arrange(proposal.width ?? .infinity, subviews).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, arrange(bounds.width, subviews).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            // A point to spare: the width given to place the children is the measured one, rounded to the screen's pixels.
            if x > 0, x + size.width > width + 1 { x = 0; y += row + spacing; row = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + row))
    }
}

/// The red flag at the top of an agent's page when it missed the re-training (spec section 79).
struct WFTrainingBanner: View {
    @Environment(Workforce.self) private var workforce
    /// The saved agent, not the draft.
    var member: WFMember
    var start: () -> Void

    var body: some View {
        if workforce.retraining(member) == .missed, let words = WFTraining.banner(member, doc: workforce.store.doc, now: Date()) {
            let text = HStack(alignment: .center, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text(words.title).font(.ll(.callout, .semibold)).foregroundStyle(.red)
                    Text(words.detail).font(.ll(.footnote)).foregroundStyle(.primary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            let button = Button(WFTraining.trainNow, action: start).llButton(prominent: true).disabled(!member.enabled).fixedSize()
                .accessibilityIdentifier("workforce.member.retrain.banner")
            // On a phone the button goes under the words, so that they keep the whole width.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { text.frame(minWidth: 380); button }
                VStack(alignment: .leading, spacing: 10) { text; button }
            }
            .padding(12)
            .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.red.opacity(0.4)))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("workforce.member.retraining.missed")
        }
    }
}

struct WFMemberEditor: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    @State var member: WFMember
    @State private var problem = ""
    @State private var models: [String] = []
    @State private var loadingModels = false
    @State private var modelNote = ""
    /// "Outside agent (A2A)" is picked, also before its address is typed. Nil: as the member was opened.
    @State private var outside: Bool?
    @State private var outsideToken = ""
    @State private var editingSchedule: WFSchedule?
    @State private var editingWebhook: WFWebhook?
    @State private var asking = false
    @State private var askingConsent = false
    @State private var showsFullPrompt = false
    @State private var newNote = ""
    @State private var memoryPart = WFMemoryNote.Part.instruction
    @State private var clearingMemory = false
    @State private var deletingMemory = false
    @State private var memoryProblem = ""
    @State private var soulNote = ""
    @State private var promptNote = ""
    @State private var memoryNote = ""
    /// The open group. `-debugAgentGroup think` opens another one for a picture.
    @State private var group = UserDefaults.standard.string(forKey: "debugAgentGroup").flatMap(WFAgentGroup.init) ?? .who
    @State private var exportingMemory = false
    @State private var importingMemory = false
    @State private var knowledgeNote = ""
    /// The memory as it was when this editor opened, so a save keeps what an agent added since.
    @State private var openedMemory: [WFMemoryNote]?
    /// What the owner pressed before the data notice came up.
    private enum Waiting { case onboarding, retraining }
    @State private var consentedTo = Waiting.onboarding

    private var doc: WorkforceDoc { workforce.store.doc }
    private var isNew: Bool { doc.member(member.id) == nil }
    private var provider: WFProvider { WFProvider(rawValue: member.model.provider) ?? .anthropic }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
            if let saved = doc.member(member.id), saved.isAgent { WFTrainingBanner(member: saved, start: startTraining).padding(.horizontal, 20).padding(.top, 10) }
            if member.isAgent { WFAgentGroupTabs(group: $group).padding(.horizontal, 20).padding(.vertical, 10) }
            Form {
                Group {
                    if member.isAgent {
                        switch group {
                        case .who:
                            identity
                            soul
                            instructions
                            manner
                        case .think:
                            model
                            if !answersOutside {
                                knowledge
                                WFUsageSection(member: member)
                                WFProvidersSection()
                            }
                        case .memory:
                            memorySwitch
                            learning
                            memory
                            WFSharedMemorySections(member: member)
                        case .capabilities:
                            accountConnectors
                            tools
                            skills
                        case .channels:
                            channels
                            webhooks
                        case .routines:
                            schedules
                            jobs
                        }
                    } else {
                        identity
                        Section("Contact") {
                            TextField("Email or phone", text: $member.contact).wfPlainInput()
                        }
                    }
                    if !problem.isEmpty {
                        Section { Text(problem).foregroundStyle(Theme.calendarMissed) }
                    }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .formStyle(.grouped)
            // Another group starts at its top, not where the last one was scrolled to.
            .id(group)
            }
            .background(Theme.bg)
            .navigationTitle(isNew ? (member.isAgent ? "New agent" : "New person") : member.displayName)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(member.name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("workforce.member.save")
                }
            }
            .sheet(item: $editingSchedule) { schedule in
                WFScheduleEditor(schedule: schedule) { saved, _ in
                    if let saved {
                        if let index = member.schedules.firstIndex(where: { $0.id == saved.id }) { member.schedules[index] = saved }
                        else { member.schedules.append(saved) }
                    } else {
                        member.schedules.removeAll { $0.id == schedule.id }
                    }
                }
            }
            .sheet(item: $editingWebhook) { hook in
                WFWebhookEditor(hook: hook) { saved in
                    if let saved {
                        if let index = member.webhooks.firstIndex(where: { $0.id == saved.id }) { member.webhooks[index] = saved }
                        else { member.webhooks.append(saved) }
                    } else {
                        member.webhooks.removeAll { $0.id == hook.id }
                    }
                }
            }
            .sheet(isPresented: $asking) { WFAskView(member: member) }
            .sheet(isPresented: $askingConsent) { WFConsentSheet(onAgree: consentedTo == .retraining ? startTraining : startOnboarding) }
        }
        .wfSheetSize(width: 620, height: 720)
        .onAppear { if openedMemory == nil { openedMemory = member.memory } }
        // What an agent saved, or a shorter time deleted, while this editor is open.
        .onChange(of: doc.member(member.id)?.memory) { _, stored in
            guard let stored, let opened = openedMemory else { return }
            member.memory = WFMember.mergedMemory(stored: stored, opened: opened, edited: member.memory)
            openedMemory = stored
        }
    }

    /// How the agent words what it says, and the voice it speaks with (spec section 61).
    private var manner: some View {
        Section {
            Picker("Conversational style", selection: $member.style) {
                if !member.style.isEmpty, WFStyle(rawValue: member.style) == nil { Text(member.style).tag(member.style) }
                ForEach(WFStyle.allCases) { Text($0.title).tag($0 == .standard ? "" : $0.rawValue) }
            }
            .accessibilityIdentifier("workforce.member.style")
            if let line = WFStyle(rawValue: member.style)?.line, !line.isEmpty {
                Text(line).font(.ll(.footnote)).foregroundStyle(Theme.secondaryText)
            }
            Picker("Voice", selection: $member.voice) {
                Text(WFVoice.title("")).tag("")
                if !member.voice.isEmpty, !WFVoice.all.contains(where: { $0.id == member.voice }) { Text(member.voice).tag(member.voice) }
                ForEach(WFVoice.all, id: \.id) { Text($0.title).tag($0.id) }
            }
            .accessibilityIdentifier("workforce.member.voice")
        } header: { Text("Conversational style and voice") } footer: {
            Text("The style changes the agent's wording only, never the facts. The voice is saved with the agent; it does not change a task.")
        }
    }

    /// The chat services this agent can be reached on (spec section 61).
    private var channels: some View {
        Section {
            if let facts = workforce.localFacts {
                ForEach(facts.channels(of: member)) { WFFactLineRow(line: $0) }
            } else {
                Text("Channels are set up on the Mac. This device has none.").foregroundStyle(Theme.secondaryText)
            }
        } header: { Text("Channels") } footer: {
            if workforce.localFacts != nil { Text("Set them up in Plugins ▸ Channels.") }
        }
        .accessibilityIdentifier("workforce.member.channels")
    }

    /// The scheduled jobs this agent does (spec section 61).
    @ViewBuilder private var jobs: some View {
        if let facts = workforce.localFacts {
            let lines = facts.jobs(of: member)
            Section {
                if lines.isEmpty { Text("No scheduled job is done by this agent.").foregroundStyle(Theme.secondaryText) }
                ForEach(lines) { WFFactLineRow(line: $0) }
            } header: { Text("Scheduled jobs") } footer: {
                Text("Change them in \(WFPlace.jobs).")
            }
            .accessibilityIdentifier("workforce.member.jobs")
        }
    }

    private var identity: some View {
        Section {
            TextField("Name", text: $member.name).accessibilityIdentifier("workforce.member.name")
            LabeledContent("Avatar") { WFAvatarPicker(member: $member, doc: workforce.store.doc) }
            if member.isAgent, !member.badge.isEmpty { LabeledContent("Badge ID", value: member.badge).accessibilityIdentifier("workforce.member.badge") }
            TextField("Role", text: $member.role, prompt: Text("e.g. Head of Marketing")).accessibilityIdentifier("workforce.member.role")
            TextField("Responsibilities", text: $member.responsibilities, prompt: Text("What this \(member.isAgent ? "agent" : "person") answers for, one per line"), axis: .vertical)
                .lineLimit(2...6).accessibilityIdentifier("workforce.member.responsibilities")
            Picker("Type", selection: $member.kind) {
                ForEach(WFMemberKind.allCases) { Text($0.title).tag($0) }
            }
            Picker("Reports to", selection: Binding(get: { member.managerId ?? "" }, set: { member.managerId = $0.isEmpty ? nil : $0 })) {
                // The CEO is always a person.
                Text(member.isAgent ? (doc.ceo.map { "\($0.displayName) (CEO)" } ?? "The CEO") : "No one (top of the chart)").tag("")
                let below = doc.descendants(of: member.id)
                ForEach(doc.members.filter { $0.id != member.id && !below.contains($0.id) && !(member.isAgent && $0.id == doc.ceo?.id && member.managerId != $0.id) }) { Text(WorkforceEngine.label($0)).tag($0.id) }
            }
            .accessibilityIdentifier("workforce.member.manager")
            let groups = doc.groups(of: member.kind)
            if !groups.isEmpty {
                Picker("Group", selection: Binding(get: { doc.group(of: member)?.id ?? "" }, set: { member.groupId = $0.isEmpty ? nil : $0 })) {
                    Text("No group").tag("")
                    ForEach(groups) { Text($0.name).tag($0.id) }
                }
                .accessibilityIdentifier("workforce.member.group")
            }
            WFDepartmentField(department: $member.department)
            Toggle(member.isAgent ? "Active" : "Enabled", isOn: $member.enabled)
            if !member.isAgent {
                if !member.employeeId.isEmpty { LabeledContent("Employee ID", value: member.employeeId).accessibilityIdentifier("workforce.member.employeeId") }
                if !member.employment.isEmpty { LabeledContent("Employment", value: member.employment) }
            }
            if let summary = member.claudeProfile?.summary, !summary.isEmpty {
                Text(summary).font(.ll(.footnote)).foregroundStyle(Theme.secondaryText)
            }
            if member.isAgent, !isNew {
                Button { asking = true } label: { Label("Ask \(member.displayName) something", systemImage: "bubble.left.and.text.bubble.right") }
                if let saved = doc.member(member.id), saved.isAgent, !saved.isOutside {
                    onboardingRow(saved)
                    trainingRow(saved)
                }
            }
        } header: { Text("Identity") } footer: {
            Text((!member.isAgent && member.id == doc.ceo?.id ? "The CEO. This is always a person: AI agents work below. " : "") + "Everyone in one department is a team. Left empty, the department of the manager counts.")
        }
    }

    /// Starts the agent's onboarding, with where it stands (spec section 29). It works on the saved agent, not the draft.
    private func onboardingRow(_ saved: WFMember) -> some View {
        let state = workforce.onboarding(saved)
        return HStack(spacing: 10) {
            Button(action: startOnboarding) { Label(saved.onboardedAt == nil ? "Start onboarding" : "Onboard again", systemImage: "graduationcap") }
                .disabled(!saved.enabled || state == .running)
                .accessibilityIdentifier("workforce.member.onboard")
            if state == .running { ProgressView().controlSize(.small) }
            Text(saved.enabled ? WFOnboarding.label(state) : "Stopped: set it to Active and save first")
                .font(.ll(.footnote)).foregroundStyle(Theme.secondaryText)
                .accessibilityIdentifier("workforce.member.onboarding")
        }
    }

    /// The monthly re-training, with where it stands and when the next one is (spec section 79).
    private func trainingRow(_ saved: WFMember) -> some View {
        let state = workforce.retraining(saved)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Button(action: startTraining) { Label(WFTraining.trainNow, systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(!saved.enabled || state == .running)
                    .accessibilityIdentifier("workforce.member.retrain")
                if state == .running { ProgressView().controlSize(.small) }
                Text(WFTraining.label(state)).font(.ll(.footnote)).foregroundStyle(state == .missed ? Color.red : Theme.secondaryText)
                    .accessibilityIdentifier("workforce.member.retraining")
            }
            Text(WFTraining.dates(saved, doc: doc, now: Date())).font(.ll(.footnote)).foregroundStyle(Theme.secondaryText)
        }
    }

    private func startTraining() {
        guard workforce.store.settings.consented else {
            (consentedTo, askingConsent) = (.retraining, true)
            return
        }
        guard let saved = doc.member(member.id), saved.enabled, WFTraining.takesPart(saved), workforce.retraining(saved) != .running else { return }
        workforce.engine.retrain(saved)
    }

    private func startOnboarding() {
        guard workforce.store.settings.consented else {
            consentedTo = .onboarding
            askingConsent = true
            return
        }
        guard let saved = doc.member(member.id), saved.enabled, !saved.isOutside, workforce.onboarding(saved) != .running else { return }
        workforce.engine.onboard(saved)
    }

    /// What the CEO gives the agent to read: notes and the text of files.
    private var knowledge: some View {
        Section {
            ForEach($member.knowledge) { $entry in
                DisclosureGroup {
                    TextField("Title", text: $entry.title)
                    TextField("Text", text: $entry.text, axis: .vertical).lineLimit(3...12)
                    Button("Remove", role: .destructive) { member.knowledge.removeAll { $0.id == entry.id } }
                } label: {
                    HStack { Text(entry.title.isEmpty ? "Untitled" : entry.title); Spacer(); Text("\(entry.text.count) characters").font(.ll(.caption)).foregroundStyle(Theme.secondaryText) }
                }
            }
            HStack {
                Button("Add note") { member.knowledge.append(WFKnowledge(title: "New note")) }
                #if os(macOS)
                Button("Add file…") { addKnowledgeFile() }
                #endif
                if !knowledgeNote.isEmpty { Text(knowledgeNote).font(.ll(.caption)).foregroundStyle(Theme.secondaryText) }
            }
            .disabled(member.knowledge.count >= WFKnowledge.limit)
        } header: {
            Text("Knowledge base")
        } footer: {
            Text("What you give this agent to read, such as a price list or a policy. It sees the titles and opens what a task needs. Up to \(WFKnowledge.limit) entries of \(WFKnowledge.textLimit) characters; its memory is what it learns by itself.")
        }
    }

    #if os(macOS)
    private func addKnowledgeFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .text, .pdf, .json, .commaSeparatedText]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where member.knowledge.count < WFKnowledge.limit {
            var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            if text.isEmpty, let pdf = PDFDocument(url: url) { text = pdf.string ?? "" }
            guard !text.isEmpty else { knowledgeNote = "\(url.lastPathComponent) has no text that could be read."; continue }
            member.knowledge.append(WFKnowledge(title: url.deletingPathExtension().lastPathComponent, text: text))
            knowledgeNote = text.count > WFKnowledge.textLimit ? "\(url.lastPathComponent): only the first \(WFKnowledge.textLimit) characters were kept." : "Added \(url.lastPathComponent)."
        }
    }
    #endif

    private var soul: some View {
        Section {
            TextField("Soul", text: $member.soul, prompt: Text("Who this agent is: its character, values and voice."), axis: .vertical)
                .labelsHidden()
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(3...14)
                .accessibilityIdentifier("workforce.member.soul")
            #if os(macOS)
            HStack {
                Button("Import soul.md…") { importSoul() }
                Button("Export soul.md…") { exportSoul() }
                    .disabled(member.soul.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if !soulNote.isEmpty { Text(soulNote).font(.ll(.caption)).foregroundStyle(Theme.secondaryText) }
            }
            #endif
        } header: { Text("Persona") } footer: {
            Text("Who this agent is: its character, values and voice. Kept as its soul.md.")
        }
    }

    #if os(macOS)
    /// A text file of up to 64 KB the owner picked: its text, or why it was not read. Nil when nothing was picked.
    private func importText(limit: Int = 64 * 1024, limitSaid: String = "That file is over 64 KB.") -> (text: String?, note: String)? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "md") ?? .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= limit else { return (nil, limitSaid) }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return (nil, "That file could not be read as text.") }
        return (text, "Imported \(url.lastPathComponent).")
    }

    /// Saves `<name>-<kind>.md` where the owner chooses, and says what happened.
    private func exportText(_ text: String, named kind: String) -> String {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(member.displayName.replacingOccurrences(of: "/", with: "-"))-\(kind).md"
        guard panel.runModal() == .OK, let url = panel.url else { return "" }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return "Saved \(url.lastPathComponent)."
        } catch {
            return "Could not save the file."
        }
    }

    private func importSoul() {
        guard let read = importText() else { return }
        if let text = read.text { member.soul = String(text.prefix(WFMember.soulLimit)) }
        soulNote = read.note
    }

    private func exportSoul() { soulNote = exportText(member.soul, named: "soul") }
    #endif

    private var memory: some View {
        Section {
            WFMemoryTabs(part: $memoryPart, memory: member.memory)
            ForEach(Array(member.memory.enumerated().reversed()).filter { $0.element.part == memoryPart }, id: \.offset) { index, note in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.text).fixedSize(horizontal: false, vertical: true)
                        if !note.why.isEmpty { Text("Why: \(note.why)").font(.ll(.footnote)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true) }
                        WFMemoryFrom(note: note, months: doc.memoryMonths(of: member))
                    }
                    Spacer(minLength: 8)
                    WFKeepButton(note: note) { memoryProblem = member.keepMemory(note, !note.keep) ? "" : WFMemoryRules.keptFull }
                    Menu {
                        ForEach(WFMemoryNote.Part.allCases.filter { $0 != note.part }, id: \.self) { other in
                            Button("To \(other.title)") {
                                memoryProblem = member.moveProblem(note, to: other) ?? ""
                                _ = member.moveMemory(note, to: other)
                            }
                        }
                    } label: { Image(systemName: "arrow.right.arrow.left") }
                        .menuStyle(.button).buttonStyle(.borderless).fixedSize()
                        .accessibilityLabel("Move this entry")
                    Button { member.memory.remove(at: index) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).disabled(note.keep).help(note.keep ? WFMemoryRules.stillKept : "")
                        .accessibilityLabel("Delete this note")
                }
            }
            if !memoryProblem.isEmpty { Text(memoryProblem).font(.ll(.footnote)).foregroundStyle(Theme.calendarMissed) }
            HStack {
                TextField(memoryPart.example, text: $newNote).accessibilityIdentifier("workforce.member.memory.new")
                Button("Add") {
                    if member.remember(newNote, kind: memoryPart.kind, section: memoryPart.section) { newNote = "" }
                }
                .disabled(WFMemoryNote.clean(newNote).isEmpty)
                .accessibilityIdentifier("workforce.member.memory.add")
            }
            let kept = member.memory.filter(\.keep).count, loose = member.memory.count - kept
            if loose > 0 {
                Button(kept == 0 ? "Clear all memory" : "Clear all memory but the kept", role: .destructive) { clearingMemory = true }
                    .confirmationDialog("Clear \(member.displayName)'s memory?", isPresented: $clearingMemory, titleVisibility: .visible) {
                        Button("Clear \(loose) note\(loose == 1 ? "" : "s")", role: .destructive) { member.clearMemory() }
                    } message: { Text("The notes are removed when you save. This cannot be undone.") }
            }
            if member.isAgent {
                Button("Delete all memory", role: .destructive) { deletingMemory = true }
                    .disabled(member.memory.isEmpty)
                    .accessibilityIdentifier("workforce.member.memory.deleteAll")
                    .confirmationDialog("Delete all of \(member.displayName)'s memory?", isPresented: $deletingMemory, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { member.memory.removeAll() }
                        Button("Cancel", role: .cancel) {}
                    } message: { Text(member.deleteAllMemoryText) }
            }
            // The memory as a file (spec section 48): memory.md with its four parts.
            if member.isAgent {
                HStack {
                    Button(WFMemoryFile.importButton) { importingMemory = true }
                        .fileImporter(isPresented: $importingMemory, allowedContentTypes: WFMemoryDocument.readableContentTypes) { importMemory($0) }
                        .accessibilityIdentifier("workforce.member.memory.import")
                    Button(WFMemoryFile.exportButton) { exportingMemory = true }
                        .disabled(member.memory.isEmpty)
                        .fileExporter(isPresented: $exportingMemory, document: WFMemoryDocument(text: WFMemoryFile.text(name: member.name, notes: member.memory)),
                                      contentType: WFMemoryDocument.markdown, defaultFilename: WFMemoryFile.fileName(member.displayName)) { result in
                            if case .success(let url) = result { memoryNote = "Saved \(url.lastPathComponent)." } else if case .failure = result { memoryNote = "Could not save the file." }
                        }
                        .accessibilityIdentifier("workforce.member.memory.export")
                }
                .buttonStyle(.borderless)
                if !memoryNote.isEmpty { Text(memoryNote).font(.ll(.caption)).foregroundStyle(Theme.secondaryText) }
            }
            if member.isAgent, !isNew, let show = WFAgentsFile.show {
                HStack {
                    Text(WFAgentsFile.line).font(.ll(.footnote)).foregroundStyle(Theme.secondaryText)
                    Spacer()
                    Button(WFAgentsFile.showButton) { show(member.id) }.buttonStyle(.borderless)
                        .accessibilityIdentifier("workforce.member.memory.agentsFile")
                }
            }
            if !isNew { WFAgentMemoryRules(memberId: member.id) }
        } header: { Text("Agent memory") } footer: {
            Text("Read at the start of every task. Instructions are what you told this agent to do from now on: here, or in a message such as “From now on, …”. They are never dropped, and neither is an entry you keep. Facts, preferences and commitments are notes: up to \(WFMember.memoryLimit) entries in all, the oldest notes go first, and each goes when its time under Rules for this memory has ended. It also keeps a searchable diary of its tasks on this device.")
        }
    }

    /// The switch of section 17, and what the agent learnt by itself (spec section 66).
    /// The switch of the agent's own memory (spec section 68).
    private var memorySwitch: some View {
        Section {
            Toggle("Use its own memory", isOn: Binding(get: { !member.memoryOff }, set: { member.memoryOff = !$0 }))
                .accessibilityIdentifier("workforce.member.memory.on")
        } footer: {
            Text("Off: this agent reads nothing from its own memory and saves nothing to it. The entries stay. The company's memory and the memories of its projects and teams are not changed by this.")
        }
    }

    private var learning: some View {
        Section {
            Toggle("Learns from its work", isOn: $member.learns).accessibilityIdentifier("workforce.member.learns")
            Text(doc.learntLine(of: member)).foregroundStyle(Theme.secondaryText).accessibilityIdentifier("workforce.member.learnt")
        } footer: {
            Text("After a task it looks back once and improves its memory and skills. That is one more model call.")
        }
    }

    /// Adds the entries of a memory.md that are not there yet; they are kept when the editor is saved.
    private func importMemory(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= WFMemoryFile.max else { memoryNote = WFMemoryFile.tooLarge; return }
        guard let data = try? Data(contentsOf: url), data.count <= WFMemoryFile.max, let text = String(data: data, encoding: .utf8) else { memoryNote = "That file could not be read as text."; return }
        memoryNote = member.importMemory(text)
    }

    private var instructions: some View {
        let own = member.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let mirrored = member.mirroredPrompt
        return Section {
            TextField("Instructions", text: $member.systemPrompt,
                      prompt: Text(mirrored.isEmpty ? "What this agent does, how it should work and what it must not do." : "Type here to use your own instructions instead of the ones below."),
                      axis: .vertical)
                .labelsHidden()
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(mirrored.isEmpty || !own.isEmpty ? 5...18 : 1...18)
                .accessibilityIdentifier("workforce.member.prompt")
            #if os(macOS)
            HStack {
                Button("Import instruction.md…") {
                    if let read = importText() {
                        if let text = read.text { member.systemPrompt = text }
                        promptNote = read.note
                    }
                }
                Button("Export instruction.md…") { promptNote = exportText(own.isEmpty ? mirrored : own, named: "instruction") }
                    .disabled(own.isEmpty && mirrored.isEmpty)
                if !promptNote.isEmpty { Text(promptNote).font(.ll(.caption)).foregroundStyle(Theme.secondaryText) }
            }
            #endif
            if own.isEmpty, !mirrored.isEmpty {
                Text(mirrored)
                    .font(.ll(.footnote))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(showsFullPrompt ? nil : 14)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("workforce.member.linkedPrompt")
                Button(showsFullPrompt ? "Show less" : "Show all") { showsFullPrompt.toggle() }
                    .font(.ll(.footnote))
                    .accessibilityIdentifier("workforce.member.linkedPrompt.more")
            }
        } header: { Text("System prompt") } footer: {
            if let linked = member.claudeAgent {
                Text(own.isEmpty
                     ? "These are the instructions in the Claude Code agent file \(linked).md on your Mac. Edit them there, or type above to replace them in this app."
                     : "Your text replaces the instructions in the Claude Code agent file \(linked).md.")
            }
        }
    }

    private var answersOutside: Bool { outside ?? member.isOutside }

    /// What the agent answers with: one of the runners of this device, or an agent on another A2A server (nil, spec section 76).
    private var powered: Binding<WFRunnerKind?> {
        Binding(get: { answersOutside ? nil : member.runnerKind }, set: { runner in
            outside = runner == nil
            if let runner {
                member.outsideURL = ""
                // The phone shows no subscriptions: going back to a model there leaves the runner as it was.
                if runner != member.runnerKind { member.use(runner, apiDefault: workforce.store.settings.newAgentModel) }
            } else { member.runner = WFRunnerKind.api.rawValue }
            models = []
            modelNote = ""
        })
    }

    private var model: some View {
        Section {
            Picker("Powered by", selection: powered) {
                #if os(macOS)
                ForEach(WFRunnerKind.allCases) { Text($0 == .api ? $0.title : "\($0.title) (\($0.app) on this Mac)").tag(Optional($0)) }
                #else
                Text(member.runnerKind == .api ? "API key" : member.runnerKind.title).tag(Optional(member.runnerKind))
                #endif
                Text("Outside agent (A2A)").tag(WFRunnerKind?.none)
            }
            .accessibilityIdentifier("workforce.member.runner")
            #if os(iOS)
            if !answersOutside, member.runnerKind != .api {
                Label("This agent runs on \(member.runnerKind.app) on the Mac.", systemImage: "desktopcomputer")
                    .font(.ll(.footnote))
                    .foregroundStyle(Theme.secondaryText)
            }
            #endif
            if answersOutside {
                WFOutsideFields(url: $member.outsideURL, token: $outsideToken, memberID: member.id)
            } else if onSubscription {
                Picker("Model", selection: $member.model.model) {
                    Text("\(member.runnerKind.app)'s default").tag("")
                    if !member.model.model.isEmpty, !provider.builtInModels.contains(member.model.model) {
                        Text(member.model.model).tag(member.model.model)
                    }
                    ForEach(provider.builtInModels, id: \.self) { Text(provider.modelLabel($0)).tag($0) }
                }
                .accessibilityIdentifier("workforce.member.model")
                TextField("Model id", text: $member.model.model, prompt: Text("Type a model id")).wfPlainInput()
            } else {
                apiModel
            }
        } header: { Text("Model") } footer: {
            if answersOutside {
                Text("An agent made with other software that speaks the A2A protocol 1.0. It gets the text of each message and nothing else: no company profile, memory, skills or files. Messages to it leave this device.")
            } else if onSubscription {
                Text(member.runnerKind == .codex
                     ? "Uses your ChatGPT plan through Codex on this Mac, so no API key is needed. Tools and skills that belong to Claude Code, such as its Gmail and Drive connectors, are not available on Codex."
                     : "Uses your Claude plan through Claude Code on this Mac, so no API key is needed.")
            } else if provider == .anthropic, member.model.model == "claude-opus-5-6" || member.model.model == "claude-fable-5-2" {
                Text("This Claude model needs 30-day data retention on your Anthropic account.")
            }
        }
    }

    /// The agent runs on a subscription app on this device. The iPhone and iPad show the API fields,
    /// because an agent started there can only use a key.
    private var onSubscription: Bool {
        #if os(macOS)
        return member.runnerKind != .api
        #else
        return false
        #endif
    }

    @ViewBuilder
    private var apiModel: some View {
        Picker("Provider", selection: Binding(get: { provider }, set: { choice in
            member.model.provider = choice.rawValue
            member.model.model = choice.model(keeping: member.model.model)
            if choice != .anthropic { member.model.effort = "" }
            models = []
            modelNote = ""
        })) {
            ForEach(WFProvider.allCases) { Text($0.title).tag($0) }
        }
        .accessibilityIdentifier("workforce.member.provider")
        let choices = provider.builtInModels + models.filter { !provider.builtInModels.contains($0) }.sorted()
        if !choices.isEmpty {
            Picker("Model", selection: $member.model.model) {
                if !choices.contains(member.model.model) { Text(member.model.model.isEmpty ? "Choose…" : member.model.model).tag(member.model.model) }
                ForEach(choices, id: \.self) { Text(provider.modelLabel($0)).tag($0) }
            }
            .accessibilityIdentifier("workforce.member.model")
        }
        TextField("Model id", text: $member.model.model, prompt: Text("Type a model id")).wfPlainInput()
        HStack {
            Button(loadingModels ? "Loading…" : "Load models from \(provider.title)") { loadModels() }
                .disabled(loadingModels)
            if !modelNote.isEmpty { Text(modelNote).font(.ll(.caption)).foregroundStyle(Theme.secondaryText) }
        }
        if provider == .anthropic {
            Picker("Effort", selection: $member.model.effort) {
                ForEach(WFProvider.efforts, id: \.self) { Text($0.isEmpty ? "Model default" : $0).tag($0) }
            }
        }
    }

    /// The tools of the allow list (spec section 56), each with its switch, and what can be added to it.
    /// The switch of the AI account's connectors (spec section 69).
    private var accountConnectors: some View {
        Section {
            Toggle("Use the connectors of its AI account", isOn: Binding(get: { !member.accountConnectorsOff }, set: { member.accountConnectorsOff = !$0 }))
                .accessibilityIdentifier("workforce.member.accountConnectors")
        } footer: {
            Text("On: an agent on a Claude or ChatGPT subscription reaches a connector through that account when you have not connected it in the app. Off: it uses only what you connected in the app, or an account of its own.")
        }
    }

    private var tools: some View {
        Section {
            let builtin = [("planner", "Planner", "Read tasks and appointments, add new ones"), ("board", "Team board", "List, add and update cards")]
            ForEach(builtin.filter { member.place(of: $0.0, in: .builtin) != .gone }, id: \.0) { id, name, hint in
                allowed(id, in: .builtin, name, hint)
            }
            ForEach(doc.connectors.filter { member.place(of: $0.id, in: .connectors) != .gone }) { connector in
                allowed(connector.id, in: .connectors, connector.name, about(connector))
                // Under a connector that is on: the company's account, or one of the agent's own (spec section 54).
                if member.connectorIds.contains(connector.id) {
                    WFAccountRow(member: $member, connector: connector, isNew: isNew).id(connector.id)
                }
            }
            if member.allowed(.builtin).isEmpty, !doc.connectors.contains(where: { member.place(of: $0.id, in: .connectors) != .gone }) {
                Text("No tools on the list. This agent can only use its memory and hand work over.").foregroundStyle(Theme.secondaryText)
            }
            DisclosureGroup("Add to the list") {
                ForEach(builtin.filter { member.place(of: $0.0, in: .builtin) == .gone }, id: \.0) { id, name, hint in
                    WFAddRow(name: name, hint: hint) { member.put(id, in: .builtin, .on) }
                }
                ForEach(doc.connectors.filter { member.place(of: $0.id, in: .connectors) == .gone }) { connector in
                    WFAddRow(name: connector.name, hint: about(connector)) { member.put(connector.id, in: .connectors, .on) }
                }
                WFReadyToAddRows(member: $member)
                Text("Any other server or program is added in \(WFPlaces.connectors).").font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
            }
            .accessibilityIdentifier("workforce.member.addTools")
            if let profile = member.claudeProfile {
                WFFactRow(title: "Claude Code tools", value: profile.tools.isEmpty ? "All tools" : profile.tools.joined(separator: ", "))
                    .accessibilityIdentifier("workforce.member.claudeTools")
                if !profile.connectors.isEmpty {
                    WFFactRow(title: "Works with", value: profile.connectors.joined(separator: ", "))
                        .accessibilityIdentifier("workforce.member.claudeConnectors")
                }
            }
        } header: { Text("Connected tools") } footer: {
            Text("The allow list of this agent. It has the tools that are on this list and switched on, and no others. A tool that is switched off keeps its place and its account.")
        }
    }

    private func about(_ connector: WFConnector) -> String {
        (connector.isAccountOnly ? "From your Claude or ChatGPT account, for agents on that plan" : "MCP connector") + (connector.enabled ? "" : " (off for the whole company)")
    }

    private func allowed(_ id: String, in list: WFAllowList, _ name: String, _ hint: String, removes: Bool = true) -> some View {
        WFAllowRow(name: name, hint: hint, isOn: Binding(get: { member.place(of: id, in: list) == .on }, set: { member.put(id, in: list, $0 ? .on : .off) }),
                   remove: removes && !doc.isDefault(id, in: list) ? { member.put(id, in: list, .gone) } : nil,
                   tag: doc.isDefault(id, in: list) ? "Company default" : "")
    }

    private var skills: some View {
        Section {
            let given = doc.skills.filter { member.place(of: $0.id, in: .skills) != .gone }
            ForEach(given) { skill in
                let own = skill.learnedBy == member.id
                allowed(skill.id, in: .skills, skill.name, own ? "It learned this one itself. \(skill.description)" : skill.description, removes: !own)
            }
            if given.isEmpty { Text("No skills on the list.").foregroundStyle(Theme.secondaryText) }
            DisclosureGroup("Add to the list") {
                ForEach(doc.skills.filter { member.place(of: $0.id, in: .skills) == .gone && (!$0.isLearned || $0.learnedBy == member.id) }) { skill in
                    WFAddRow(name: skill.name, hint: skill.description) { member.put(skill.id, in: .skills, .on) }
                }
                WFLibrarySkillRows(member: $member)
                Text("Write a skill of your own in \(WFPlaces.skills).").font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
            }
            .accessibilityIdentifier("workforce.member.addSkills")
            let claudeSkills = member.claudeProfile?.skills ?? []
            if !claudeSkills.isEmpty {
                WFFactRow(title: "Claude Code skills", value: claudeSkills.joined(separator: ", "))
                    .accessibilityIdentifier("workforce.member.claudeSkills")
            }
        } header: { Text("Skills") } footer: {
            Text("The allow list of this agent's skills. It has the ones that are on this list and switched on.")
        }
    }

    private var schedules: some View {
        Section {
            ForEach(member.schedules) { schedule in
                Button { editingSchedule = schedule } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(schedule.name.isEmpty ? "Schedule" : schedule.name).foregroundStyle(.primary)
                            Text(schedule.summary).font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                        }
                        Spacer()
                        if !schedule.enabled { Text("Off").font(.ll(.caption)).foregroundStyle(Theme.faintText) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button { editingSchedule = WFSchedule() } label: { Label("Add schedule", systemImage: "plus") }
                .accessibilityIdentifier("workforce.member.addSchedule")
        } header: { Text("Schedules") } footer: {
            Text("Schedules fire on a device with “Run agents on this device” on, while the app is open.")
        }
    }

    private var webhooks: some View {
        Section {
            ForEach(member.webhooks) { hook in
                Button { editingWebhook = hook } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(hook.name.isEmpty ? "Webhook" : hook.name).foregroundStyle(.primary)
                            Text(hook.direction == .out ? "Outgoing · \(hook.url)" : "Incoming · starts a run").font(.ll(.caption)).foregroundStyle(Theme.secondaryText).lineLimit(1)
                        }
                        Spacer()
                        if !hook.enabled { Text("Off").font(.ll(.caption)).foregroundStyle(Theme.faintText) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button { editingWebhook = WFWebhook() } label: { Label("Add webhook", systemImage: "plus") }
        } header: { Text("Webhooks") }
    }

    private func loadModels() {
        let key = workforce.store.secrets.secret(WFSecretKey.provider(provider))
        guard !key.isEmpty else {
            modelNote = "Add a \(provider.title) API key in \(WFPlace.models)."
            return
        }
        loadingModels = true
        modelNote = ""
        let chosen = provider
        let base = workforce.store.settings.baseURL(chosen)
        Task {
            do {
                models = try await WFProviderClient.models(provider: chosen, baseURL: base, apiKey: key, http: workforce.engine.http)
                modelNote = "\(models.count) models"
            } catch {
                modelNote = WorkforceEngine.text(of: error)
            }
            loadingModels = false
        }
    }

    private func save() {
        member.name = member.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if member.soul.count > WFMember.soulLimit { member.soul = String(member.soul.prefix(WFMember.soulLimit)) }
        if answersOutside, let wrong = WFA2A.addressProblem(member.outsideURL) { problem = wrong; return }
        do {
            try workforce.store.save(member, openedMemory: openedMemory)
            let token = outsideToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if !member.isOutside { workforce.store.secrets.setSecret("", for: WFSecretKey.a2a(member.id)) }
            else if !token.isEmpty { workforce.store.secrets.setSecret(token, for: WFSecretKey.a2a(member.id)) }
            dismiss()
        } catch {
            problem = WorkforceEngine.text(of: error)
        }
    }
}

/// The address and the token of an agent on another A2A server, and what its card says (spec section 76).
struct WFOutsideFields: View {
    @Environment(Workforce.self) private var workforce
    @Binding var url: String
    @Binding var token: String
    var memberID: String
    @State private var card: WFA2A.OutsideCard?
    @State private var note = ""
    @State private var reading = false
    /// Counts up when a saved token is taken away, so the row is drawn again.
    @State private var removed = 0

    private var hasToken: Bool { removed >= 0 && !workforce.store.secrets.secret(WFSecretKey.a2a(memberID)).isEmpty }

    var body: some View {
        // `verbatim`, or the example is drawn as a link. An iPhone's form shows no labels of its own.
        #if os(iOS)
        LabeledContent("Address") { address.multilineTextAlignment(.trailing) }
        LabeledContent("Access token") { secret.multilineTextAlignment(.trailing) }
        #else
        address
        secret
        #endif
        if hasToken {
            Button("Remove the access token", role: .destructive) {
                workforce.store.secrets.setSecret("", for: WFSecretKey.a2a(memberID))
                removed += 1
            }
        }
        Button(reading ? "Reading the card…" : "Read Its Card") { read() }
            .disabled(reading || url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("workforce.member.a2a.read")
        if !note.isEmpty { Text(note).font(.ll(.caption)).foregroundStyle(.orange) }
        if let card {
            VStack(alignment: .leading, spacing: 4) {
                Text(card.name.isEmpty ? "No name" : card.name).font(.ll(.callout, .semibold))
                if !card.description.isEmpty { Text(card.description).font(.ll(.callout)) }
                ForEach(Array(card.skills.enumerated()), id: \.offset) { _, skill in
                    Text("• \(skill.name)\(skill.description.isEmpty || skill.description == skill.name ? "" : ": \(skill.description)")").font(.ll(.footnote)).foregroundStyle(Theme.secondaryText)
                }
                Text("Messages go to \(card.url)").font(.ll(.caption)).foregroundStyle(Theme.secondaryText).textSelection(.enabled)
            }
            .accessibilityIdentifier("workforce.member.a2a.card")
        }
    }

    private var address: some View {
        TextField("Address", text: $url, prompt: Text(verbatim: "https://agent.example.com"))
            .wfPlainInput()
            .accessibilityIdentifier("workforce.member.a2a.address")
            .onChange(of: url) { (card, note) = (nil, "") }
    }

    private var secret: some View {
        SecureField("Access token", text: $token, prompt: Text(hasToken ? "Saved. Type to replace it" : "Not set"))
            .accessibilityIdentifier("workforce.member.a2a.token")
    }

    private func read() {
        let typed = url
        (reading, note, card) = (true, "", nil)
        Task {
            do {
                let found = try await WFA2A.fetchCard(typed, http: workforce.engine.outsideHTTP)
                if url == typed { card = found }
            } catch { if url == typed { note = WorkforceEngine.text(of: error) } }
            reading = false
        }
    }
}

/// Where things are set: the Mac has a page for each in the sidebar, the iPhone and iPad one Settings page.
enum WFPlaces {
    #if os(macOS)
    static let connectors = "Plugins ▸ Connectors", skills = "Plugins ▸ Skills"
    #else
    static let connectors = "\(WFPlace.settings) ▸ Connectors", skills = "\(WFPlace.settings) ▸ Skills"
    #endif
}

/// A read-only fact in the member editor: a small title over its value, which may run to several lines.
struct WFFactRow: View {
    var title: String
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
            Text(value).font(.ll(.callout)).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Ask one agent something directly and read its answer.
struct WFAskView: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    var member: WFMember
    @State private var question = ""
    @State private var runID: String?
    @State private var showingConsent = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TextField("Ask \(member.displayName)…", text: $question, axis: .vertical)
                        .lineLimit(2...8)
                        .textFieldStyle(.plain)
                        .cardSurface()
                    Button(action: ask) { Label("Ask", systemImage: "paperplane.fill") }
                        .llButton(prominent: true)
                        .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let runID, let run = workforce.store.run(runID) { WFRunBody(run: run, depth: 0) }
                }
                .padding(18)
            }
            .background(Theme.bg)
            .navigationTitle(member.displayName)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .sheet(isPresented: $showingConsent) { WFConsentSheet(onAgree: ask) }
        }
        .wfSheetSize()
    }

    private func ask() {
        guard workforce.store.settings.consented else {
            showingConsent = true
            return
        }
        let current = workforce.store.doc.member(member.id) ?? member
        runID = workforce.engine.start(current, input: question.trimmingCharacters(in: .whitespacesAndNewlines), origin: "chat")
        question = ""
    }
}

// MARK: Schedule and webhook editors

struct WFScheduleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var schedule: WFSchedule
    /// The agents to choose from on the Scheduled jobs page; empty when one agent's editor is open.
    var agents: [WFMember] = []
    @State var agentID: String?
    /// Called with the saved schedule, or nil to delete it, and the chosen agent.
    var done: (WFSchedule?, String?) -> Void

    init(schedule: WFSchedule, agents: [WFMember] = [], agentID: String? = nil, done: @escaping (WFSchedule?, String?) -> Void) {
        _schedule = State(initialValue: schedule)
        _agentID = State(initialValue: agentID)
        self.agents = agents
        self.done = done
    }

    private static let days = [(1, "Mon"), (2, "Tue"), (3, "Wed"), (4, "Thu"), (5, "Fri"), (6, "Sat"), (7, "Sun")]

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section("Schedule") {
                        if !agents.isEmpty {
                            Picker("Agent", selection: $agentID) {
                                ForEach(agents) { Text($0.nameAndRole + ($0.enabled ? "" : " (switched off)")).tag(Optional($0.id)) }
                            }
                            .accessibilityIdentifier("workforce.job.agent")
                        }
                        TextField("Name", text: $schedule.name, prompt: Text("e.g. Morning brief"))
                        Toggle("Enabled", isOn: $schedule.enabled)
                        Picker("Repeats", selection: $schedule.kind) {
                            ForEach(WFSchedule.Kind.allCases) { Text($0.title).tag($0) }
                        }
                        switch schedule.kind {
                        case .interval:
                            Stepper("Every \(schedule.everyMinutes) minutes", value: $schedule.everyMinutes, in: 5...10_080, step: schedule.everyMinutes < 60 ? 5 : 30)
                        case .daily:
                            TextField("Time (HH:mm)", text: $schedule.time).wfPlainInput()
                        case .weekly:
                            TextField("Time (HH:mm)", text: $schedule.time).wfPlainInput()
                            HStack(spacing: 6) {
                                ForEach(WFScheduleEditor.days, id: \.0) { day in
                                    let on = schedule.weekdays.contains(day.0)
                                    Button(day.1) {
                                        if on { schedule.weekdays.removeAll { $0 == day.0 } } else { schedule.weekdays.append(day.0) }
                                        schedule.weekdays.sort()
                                    }
                                    .buttonStyle(.plain)
                                    .font(.ll(.caption, .semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(on ? Theme.accent : Theme.secondaryText.opacity(0.14), in: Capsule())
                                    .foregroundStyle(on ? .white : .primary)
                                }
                            }
                        case .cron:
                            TextField("Cron (minute hour day month weekday)", text: $schedule.cron, prompt: Text("0 9 * * 1-5")).wfPlainInput()
                        }
                        if let problem = WFScheduleMath.problem(schedule) {
                            Text(problem).font(.ll(.footnote)).foregroundStyle(Theme.calendarMissed)
                        } else if let next = WFScheduleMath.nextRun(schedule, after: Date()) {
                            Text("Next: \(next.formatted(date: .complete, time: .shortened))").font(.ll(.footnote)).foregroundStyle(Theme.secondaryText)
                        }
                    }
                    Section("What the agent is asked to do") {
                        TextField("e.g. Check my calendar for tomorrow and list anything I need to prepare.", text: $schedule.prompt, axis: .vertical)
                            .lineLimit(3...10)
                    }
                    Section { Button("Delete schedule", role: .destructive) { done(nil, agentID); dismiss() } }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .formStyle(.grouped)
            .navigationTitle(agents.isEmpty ? "Schedule" : "Scheduled job")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { done(schedule, agentID); dismiss() }
                        .disabled(WFScheduleMath.problem(schedule) != nil || schedule.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .wfSheetSize(width: 480, height: 520)
    }
}

struct WFWebhookEditor: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    @State var hook: WFWebhook
    var done: (WFWebhook?) -> Void
    @State private var secret = ""

    #if os(macOS)
    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section("Webhook") {
                        TextField("Name", text: $hook.name, prompt: Text("e.g. Tell Slack"))
                        Toggle("Enabled", isOn: $hook.enabled)
                        Picker("Direction", selection: $hook.direction) {
                            ForEach(WFWebhook.Direction.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    if hook.direction == .out {
                        Section {
                            TextField("https://…", text: $hook.url).wfPlainInput()
                            ForEach(WFWebhook.allEvents, id: \.self) { event in
                                Toggle(event == "run.succeeded" ? "When a run succeeds" : "When a run fails", isOn: Binding(get: { hook.events.contains(event) }, set: { on in
                                    hook.events.removeAll { $0 == event }
                                    if on { hook.events.append(event) }
                                }))
                            }
                            if !hook.url.isEmpty, !WFWebhook.isAllowedURL(hook.url) {
                                Text("The address must start with https://.").font(.ll(.footnote)).foregroundStyle(Theme.calendarMissed)
                            }
                        } header: { Text("Send to") } footer: {
                            Text("When this agent finishes a task it posts the result here as JSON. With a secret, each post is signed in the X-LahLah-Signature header (HMAC-SHA256).")
                        }
                    } else {
                        Section {
                            TextField("Instructions put before the incoming message", text: $hook.prompt, axis: .vertical).lineLimit(2...8)
                            #if os(macOS)
                            let address = "http://127.0.0.1:\(workforce.store.settings.webhookPort)/hooks/\(hook.id)"
                            LabeledContent("POST to") {
                                HStack {
                                    Text(address).font(.ll(.caption)).textSelection(.enabled)
                                    Button("Copy") { copy(address) }
                                }
                            }
                            if !workforce.store.settings.webhookListenerOn {
                                HStack {
                                    Text("Incoming webhooks are switched off on this Mac.").foregroundStyle(Theme.secondaryText)
                                    Button("Turn on") { workforce.store.settings.webhookListenerOn = true }
                                }
                                .font(.ll(.footnote))
                            }
                            #else
                            Text("Incoming webhooks are received by the Mac and Windows apps. This one is kept with the team and works there.")
                                .font(.ll(.footnote))
                                .foregroundStyle(Theme.secondaryText)
                            #endif
                        } header: { Text("Start a run") } footer: {
                            Text("A request must carry the secret as “Authorization: Bearer <secret>”. A webhook without a secret is refused.")
                        }
                    }
                    Section {
                        SecureField("Secret", text: $secret)
                        #if os(macOS)
                        HStack {
                            // 32 random bytes from the system's generator.
                            Button("Generate") { secret = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).map { String(format: "%02x", $0) }.joined() } }
                            Button("Copy") { copy(secret) }.disabled(secret.isEmpty)
                        }
                        #endif
                    } footer: { Text("Kept in this device's Keychain. It is not part of the team file and does not sync.") }
                    Section { Button("Delete webhook", role: .destructive) { workforce.store.secrets.setSecret("", for: WFSecretKey.webhook(hook.id)); done(nil); dismiss() } }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .formStyle(.grouped)
            .navigationTitle("Webhook")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        workforce.store.secrets.setSecret(secret, for: WFSecretKey.webhook(hook.id))
                        done(hook)
                        dismiss()
                    }
                    .disabled(hook.direction == .out && !WFWebhook.isAllowedURL(hook.url))
                }
            }
            .onAppear { secret = workforce.store.secrets.secret(WFSecretKey.webhook(hook.id)) }
        }
        .wfSheetSize(width: 480, height: 520)
    }
}

/// A memory.md as it is exported and imported (spec section 48).
struct WFMemoryDocument: FileDocument {
    static let markdown = UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText
    static let readableContentTypes: [UTType] = [markdown, .plainText]
    var text = ""

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
