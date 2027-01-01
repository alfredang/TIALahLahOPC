import SwiftUI

/// The Human and Agent pages: everyone of one kind, sorted into the groups the owner makes
/// (Staff, Trainers…). The same page as in LahLah OPC (docs/WORKFORCE-SPEC.md, section 15).
struct WFMembersView: View {
    var kind: WFMemberKind
    /// The one group to show, or nil for everyone of this kind.
    var groupID: String?

    @Environment(Workforce.self) private var workforce
    /// How wide the cards' part of the page is.
    @State private var width: CGFloat?
    @State private var editing: WFMember?
    @State private var deleting: WFMember?
    @State private var deletingGroup: WFGroup?
    @State private var importingAgents = false
    @State private var naming: Naming?
    @State private var asksForStaff = false
    @State private var staffResult = ""
    /// Cards or List, one choice for the Human and Agent pages, kept on this Mac (spec section 44).
    @AppStorage("members.layout") private var layout = "cards"

    /// The group being named: a new one, or the one with `id`.
    private struct Naming: Equatable { var id: String?; var name = ""; var problem = "" }

    private var store: WorkforceStore { workforce.store }
    private var doc: WorkforceDoc { store.doc }
    private var groups: [WFGroup] { doc.groups(of: kind) }
    private var only: WFGroup? { groups.first { $0.id == groupID } }
    private var word: String { kind == .agent ? "agent" : "human" }
    private var about: String {
        kind == .agent ? "The AI agents on your team. Active agents take work; a stopped one keeps its setup and takes none. Terminate removes an agent for good."
            : "The people on your team, such as staff and trainers. Agents know their name and role, not their contact."
    }

    var body: some View {
        let loose = doc.members(of: kind, in: nil)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Text(about).font(.ll(size: 14)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                if naming != nil, naming?.id == nil { nameForm }
                ForEach(only.map { [$0] } ?? groups) { group in
                    let inside = doc.members(of: kind, in: group.id)
                    VStack(alignment: .leading, spacing: 6) {
                        if naming?.id == group.id { nameForm } else { head(group, count: inside.count) }
                        if inside.isEmpty {
                            Text("Empty. Add \(kind == .agent ? "an agent" : "a human") here, or pick this group on someone's row.")
                                .font(.ll(size: 12.5)).foregroundStyle(LL.muted)
                        }
                    }
                    if !inside.isEmpty { rows(inside) }
                }
                if only == nil, !loose.isEmpty {
                    if !groups.isEmpty { title("No group", count: loose.count) }
                    rows(loose)
                }
                if groups.isEmpty, loose.isEmpty, naming == nil {
                    if doc.members.isEmpty { WFEmptyTeam() } else { Text("No \(word)s yet.").foregroundStyle(LL.muted) }
                }
            }
            .padding(.init(top: 0, leading: 20, bottom: 16, trailing: 20))
        }
        .llPage(only?.name ?? (kind == .agent ? "Agent" : "Human")) { bar }
        .sheet(item: $editing) { WFMemberEditor(member: $0) }
        #if DEBUG
        .onAppear { if kind == .agent, UserDefaults.standard.bool(forKey: "debugAgentEdit") { editing = doc.members.first(where: \.isOutside) ?? doc.members.first(where: \.isAgent) } }
        #endif
        .sheet(isPresented: $importingAgents) { WFClaudeAgentImportView() }
        .wfConfirmRemoval($deleting)
        .confirmationDialog("Delete the group \(deletingGroup?.name ?? "")?", isPresented: Binding(get: { deletingGroup != nil }, set: { if !$0 { deletingGroup = nil } }),
                            titleVisibility: .visible, presenting: deletingGroup) { group in
            Button("Delete group", role: .destructive) { store.deleteGroup(group.id) }
        } message: { _ in Text("Everyone in it stays on the team, in no group.") }
    }

    @ViewBuilder private var bar: some View {
        Group {
            WFLayoutSwitch(layout: $layout)
            if kind == .agent, only == nil {
                Menu("Add from…") {
                    Section("Templates") {
                        ForEach(WFRoleTemplate.all) { template in
                            Button(template.title) { editing = store.add(template) }
                        }
                    }
                    Button("Claude Code agents on this Mac…") { importingAgents = true }
                }
                .fixedSize()
                .accessibilityIdentifier("workforce.addTemplate")
            }
            if kind == .human, only == nil {
                Button("Read staff list…") { asksForStaff = true }.llButton().accessibilityIdentifier("workforce.readStaff")
                    .confirmationDialog("Read the staff list on this Mac?", isPresented: $asksForStaff, titleVisibility: .visible) {
                        Button("Read staff list") { staffResult = WorkforceMacSupport.shared.readStaffList() }
                    } message: { Text("People on the HR staff list are added, their roles and managers are updated, and people who left are removed. AI agents are not touched.") }
                    .alert("Staff list", isPresented: Binding(get: { !staffResult.isEmpty }, set: { if !$0 { staffResult = "" } })) { Button("OK") {} } message: { Text(staffResult) }
            }
            if only == nil {
                Button("New group") { naming = Naming() }.llButton().accessibilityIdentifier("workforce.newGroup")
            }
            Button("Add \(word)") { editing = newMember(in: only) }
                .llButton(prominent: true)
                .accessibilityIdentifier(kind == .agent ? "workforce.addAgent" : "workforce.addHuman")
        }
    }

    private func title(_ text: String, count: Int) -> some View {
        HStack(spacing: 8) {
            Text(text).font(.ll(size: 13, weight: .semibold)).foregroundStyle(LL.ink)
            LLTag("\(count)")
        }
    }

    private func head(_ group: WFGroup, count: Int) -> some View {
        HStack(spacing: 4) {
            title(group.name, count: count)
            Spacer(minLength: 0)
            if only == nil { LLIconButton("plus", "Add \(word) to \(group.name)") { editing = newMember(in: group) } }
            LLIconButton("pencil", "Rename \(group.name)") { naming = Naming(id: group.id, name: group.name) }
            LLDeleteButton(title: "Delete group", label: "Delete the group \(group.name)") { deletingGroup = group }
        }
    }

    private var nameForm: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                TextField("Group name", text: Binding(get: { naming?.name ?? "" }, set: { naming?.name = $0; naming?.problem = "" }),
                          prompt: Text(kind == .agent ? "Group name, e.g. Marketing or Finance" : "Group name, e.g. Staff or Trainers"))
                    .textFieldStyle(LLFieldStyle())
                    .frame(maxWidth: 320)
                    .onSubmit(saveName)
                    .onExitCommand { naming = nil }
                    .accessibilityIdentifier("workforce.groupName")
                Button("Save group", action: saveName).llButton(prominent: true)
                    .disabled(WFGroup.clean(naming?.name ?? "").isEmpty)
                Button("Cancel") { naming = nil }.llButton()
            }
            if let problem = naming?.problem, !problem.isEmpty { Text(problem).font(.ll(size: 12.5)).foregroundStyle(LL.danger) }
        }
    }

    private func saveName() {
        guard let current = naming else { return }
        if let problem = store.saveGroup(name: current.name, kind: kind, id: current.id) { naming?.problem = problem } else { naming = nil }
    }

    private func newMember(in group: WFGroup?) -> WFMember {
        var member = WFMember()
        member.kind = kind
        member.groupId = group?.id
        if kind == .agent {
            member.managerId = (doc.coordinator ?? doc.ceo)?.id
            member.model = store.settings.newAgentModel
            store.settings.prepare(&member)
        } else {
            member.builtinTools = []
        }
        return member
    }

    /// One group's members: a grid of cards, three in a row, or a list.
    @ViewBuilder private func rows(_ members: [WFMember]) -> some View {
        if layout != "list" {
            let inARow = WFLayoutSwitch.inARow(width)
            // Rows of three, so the cards of a row are one height whatever their pills and controls need.
            Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 10) {
                ForEach(Array(stride(from: 0, to: members.count, by: inARow)), id: \.self) { start in
                    GridRow {
                        ForEach(0..<inARow, id: \.self) { offset in
                            if start + offset < members.count { card(members[start + offset]) }
                            else { Color.clear.frame(maxWidth: .infinity).frame(height: 1) }
                        }
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .accessibilityIdentifier("workforce.members.cards")
        } else {
            LazyVStack(spacing: 0) {
                ForEach(members) { member in
                    row(member)
                    if member.id != members.last?.id { Rectangle().fill(LL.hairline).frame(height: 1) }
                }
            }
            .llRows()
            .accessibilityIdentifier("workforce.members.list")
        }
    }

    /// Coordinator, CEO, Active or Stopped, onboarding: the same on a card and a row.
    @ViewBuilder private func marks(_ member: WFMember) -> some View {
        if doc.coordinator?.id == member.id { LLTag("Coordinator") }
        if doc.ceo?.id == member.id { LLTag("CEO") }
        if member.isAgent {
            WFStatusPill.status(member)
            if !member.isOutside {
                WFStatusPill.onboarding(workforce.onboarding(member))
                let training = workforce.retraining(member)
                if [.missed, .due, .running].contains(training) { WFStatusPill.training(training) }
            }
        }
    }

    /// Opens the assistant panel with this agent as the one who answers (spec section 44).
    private func chat(_ member: WFMember) -> some View {
        Button { WFAssistantPanel.open(member.id) } label: { Label("Chat", systemImage: "bubble.left") }
            .llButton().controlSize(.small)
            .disabled(!member.enabled)
            .help(member.enabled ? "Chat with \(member.displayName) in the AI assistant" : "\(member.displayName) is stopped. Make it active to chat.")
            .accessibilityIdentifier("workforce.member.chat.\(member.displayName)")
    }

    private func groupPicker(_ member: WFMember) -> some View {
        Picker("Group of \(member.displayName)", selection: Binding(get: { doc.group(of: member)?.id ?? "" }, set: { store.setGroup($0.isEmpty ? nil : $0, for: member.id) })) {
            Text("No group").tag("")
            ForEach(groups) { Text($0.name).tag($0.id) }
        }
        .labelsHidden()
        .controlSize(.small)
        .help("Move to another group")
    }

    private func activeSwitch(_ member: WFMember) -> some View {
        Toggle("\(member.displayName) active", isOn: Binding(get: { member.enabled }, set: { on in
            var changed = member
            changed.enabled = on
            try? store.save(changed)
        }))
        .toggleStyle(.switch).controlSize(.small).tint(LL.ember).labelsHidden()
    }

    @ViewBuilder private func editButtons(_ member: WFMember) -> some View {
        LLIconButton("pencil", "Edit \(member.displayName)") { editing = member }
        LLIconButton("copy", "Duplicate \(member.displayName)") { try? store.save(member.duplicate()) }
        LLDeleteButton(title: member.isAgent ? "Terminate" : "Delete", label: member.isAgent ? "Terminate \(member.displayName)" : "Delete \(member.displayName)") { deleting = member }
    }

    @ViewBuilder private func menu(_ member: WFMember) -> some View {
        if member.isAgent {
            Button("Chat") { WFAssistantPanel.open(member.id) }.disabled(!member.enabled)
            Button(member.enabled ? "Stop" : "Make active") { var changed = member; changed.enabled.toggle(); try? store.save(changed) }
            if !member.isOutside { Button(member.onboardedAt == nil ? "Onboard" : "Onboard again") { workforce.engine.onboard(member) }.disabled(!member.enabled) }
            Button("Terminate…", role: .destructive) { deleting = member }
            Divider()
        }
        if member.isAgent { Button("Make coordinator") { store.setMeta { $0.coordinatorId = member.id } } }
    }

    /// A member as a card: the avatar, the name and marks, the role, what an agent runs on, then the controls of a row.
    private func card(_ member: WFMember) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { editing = member } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        WFAvatar(member: member, size: 56)
                        Text(member.displayName).font(.ll(size: 15, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    // The whole width of the card; pills that do not fit one line go on the next one.
                    WFFlow(spacing: 5) { marks(member) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(member.role.isEmpty ? "No role" : member.role).font(.ll(size: 13)).foregroundStyle(LL.ink)
                            .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                        if member.isAgent { Text(member.badge.isEmpty ? member.modelLine : "\(member.badge) · \(member.modelLine)").font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1) }
                        else if !member.employeeId.isEmpty { Text(member.employeeId).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1) }
                        Text(reportsTo(member)).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .opacity(member.enabled ? 1 : 0.5)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workforce.member.\(member.displayName)")
            Spacer(minLength: 0)
            Rectangle().fill(LL.hairline).frame(height: 1)
            if member.isAgent || !groups.isEmpty {
                HStack(spacing: 8) {
                    if member.isAgent { chat(member) }
                    Spacer(minLength: 0)
                    if !groups.isEmpty { groupPicker(member).frame(maxWidth: 150) }
                }
            }
            HStack(spacing: 4) {
                activeSwitch(member)
                Spacer(minLength: 0)
                editButtons(member)
            }
        }
        .padding(14)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
        .contextMenu { menu(member) }
    }

    private func row(_ member: WFMember) -> some View {
        HStack(spacing: 8) {
            Button { editing = member } label: {
                HStack(spacing: 10) {
                    WFAvatar(member: member, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 7) {
                            Text(member.displayName).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink)
                            marks(member)
                        }
                        Text(facts(member)).font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .opacity(member.enabled ? 1 : 0.5)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workforce.member.\(member.displayName)")
            if member.isAgent { chat(member) }
            if !groups.isEmpty { groupPicker(member).frame(width: 130) }
            activeSwitch(member)
            editButtons(member)
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
        .contextMenu { menu(member) }
    }

    private func reportsTo(_ member: WFMember) -> String {
        doc.member(member.managerId).map { "Reports to \($0.displayName)" } ?? "Top of the chart"
    }

    private func facts(_ member: WFMember) -> String {
        var parts = [member.role.isEmpty ? "No role" : member.role]
        if member.isAgent { parts.append(member.modelLine) }
        if !member.department.isEmpty { parts.append(member.department) }
        parts.append(reportsTo(member))
        return parts.joined(separator: "   ")
    }
}

extension View {
    /// Asks before a member is removed. The Human and Agent pages and the org chart ask the same way.
    func wfConfirmRemoval(_ deleting: Binding<WFMember?>) -> some View { modifier(WFConfirmRemoval(deleting: deleting)) }
}

private struct WFConfirmRemoval: ViewModifier {
    @Environment(Workforce.self) private var workforce
    @Binding var deleting: WFMember?

    func body(content: Content) -> some View {
        content.confirmationDialog("\(deleting?.isAgent == true ? "Terminate" : "Remove") \(deleting?.displayName ?? "this member")?",
                                   isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                   titleVisibility: .visible, presenting: deleting) { member in
            Button(member.isAgent ? "Terminate" : "Remove", role: .destructive) { workforce.store.deleteMember(member.id) }
            if member.isAgent, member.enabled { Button("Stop it instead") { var changed = member; changed.enabled = false; try? workforce.store.save(changed) } }
        } message: { member in Text(removal(member)) }
    }

    /// What removing this member does, said before it happens.
    private func removal(_ member: WFMember) -> String {
        let doc = workforce.store.doc
        let reports = doc.reports(of: member.id).count
        let first = member.isAgent ? "The agent, its memory, its scheduled jobs and its onboarding are deleted. This cannot be undone. Stop it instead to keep them. " : ""
        let above = doc.member(member.managerId)?.displayName ?? "the top of the chart"
        return first + (reports == 0 ? "Their cards stay on the board without an assignee." : "Their \(reports) direct report\(reports == 1 ? "" : "s") move up to \(above).")
    }
}
