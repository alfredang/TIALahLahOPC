import SwiftUI

/// The Human and Agent pages: everyone of one kind, sorted into the groups the owner makes
/// (Staff, Trainers…). The same page as in LahLah OPC (docs/WORKFORCE-SPEC.md, section 15).
struct WFMembersView: View {
    var kind: WFMemberKind
    /// The one group to show, or nil for everyone of this kind.
    var groupID: String?

    @Environment(Workforce.self) private var workforce
    @State private var editing: WFMember?
    @State private var deleting: WFMember?
    @State private var deletingGroup: WFGroup?
    @State private var importingAgents = false
    @State private var naming: Naming?
    @State private var asksForStaff = false
    @State private var staffResult = ""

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
        .sheet(isPresented: $importingAgents) { WFClaudeAgentImportView() }
        .confirmationDialog("\(deleting?.isAgent == true ? "Terminate" : "Remove") \(deleting?.displayName ?? "this member")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { member in
            Button(member.isAgent ? "Terminate" : "Remove", role: .destructive) { store.deleteMember(member.id) }
            if member.isAgent, member.enabled { Button("Stop it instead") { var changed = member; changed.enabled = false; try? store.save(changed) } }
        } message: { member in Text(removal(member)) }
        .confirmationDialog("Delete the group \(deletingGroup?.name ?? "")?", isPresented: Binding(get: { deletingGroup != nil }, set: { if !$0 { deletingGroup = nil } }),
                            titleVisibility: .visible, presenting: deletingGroup) { group in
            Button("Delete group", role: .destructive) { store.deleteGroup(group.id) }
        } message: { _ in Text("Everyone in it stays on the team, in no group.") }
    }

    @ViewBuilder private var bar: some View {
        Group {
            if kind == .agent, only == nil {
                Menu("Add from…") {
                    Section("Templates") {
                        ForEach(WFRoleTemplate.all) { template in
                            Button("\(template.title) (\(template.name))") { editing = store.add(template) }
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

    /// What removing this member does, said before it happens.
    private func removal(_ member: WFMember) -> String {
        let reports = doc.reports(of: member.id).count
        let first = member.isAgent ? "The agent, its memory, its scheduled jobs and its onboarding are deleted. This cannot be undone. Stop it instead to keep them. " : ""
        let above = doc.member(member.managerId)?.displayName ?? "the top of the chart"
        return first + (reports == 0 ? "Their cards stay on the board without an assignee." : "Their \(reports) direct report\(reports == 1 ? "" : "s") move up to \(above).")
    }

    private func rows(_ members: [WFMember]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(members) { member in
                row(member)
                if member.id != members.last?.id { Rectangle().fill(LL.hairline).frame(height: 1) }
            }
        }
        .llRows()
    }

    private func row(_ member: WFMember) -> some View {
        HStack(spacing: 8) {
            Button { editing = member } label: {
                HStack(spacing: 10) {
                    LLDisc(icon: kind == .agent ? "bot" : "user")
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 7) {
                            Text(member.displayName).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink)
                            if doc.coordinator?.id == member.id { LLTag("Coordinator") }
                            if doc.ceo?.id == member.id { LLTag("CEO") }
                            if member.isAgent {
                                WFStatusPill.status(member)
                                WFStatusPill.onboarding(workforce.onboarding(member))
                            }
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
            if !groups.isEmpty {
                Picker("Group of \(member.displayName)", selection: Binding(get: { doc.group(of: member)?.id ?? "" }, set: { store.setGroup($0.isEmpty ? nil : $0, for: member.id) })) {
                    Text("No group").tag("")
                    ForEach(groups) { Text($0.name).tag($0.id) }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 130)
                .help("Move to another group")
            }
            Toggle("\(member.displayName) active", isOn: Binding(get: { member.enabled }, set: { on in
                var changed = member
                changed.enabled = on
                try? store.save(changed)
            }))
            .toggleStyle(.switch).controlSize(.small).tint(LL.ember).labelsHidden()
            LLIconButton("pencil", "Edit \(member.displayName)") { editing = member }
            LLIconButton("copy", "Duplicate \(member.displayName)") { try? store.save(member.duplicate()) }
            LLDeleteButton(title: member.isAgent ? "Terminate" : "Delete", label: member.isAgent ? "Terminate \(member.displayName)" : "Delete \(member.displayName)") { deleting = member }
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
        .contextMenu {
            if member.isAgent {
                Button(member.enabled ? "Stop" : "Make active") { var changed = member; changed.enabled.toggle(); try? store.save(changed) }
                Button(member.onboardedAt == nil ? "Onboard" : "Onboard again") { workforce.engine.onboard(member) }.disabled(!member.enabled)
                Button("Terminate…", role: .destructive) { deleting = member }
                Divider()
            }
            if member.isAgent { Button("Make coordinator") { store.setMeta { $0.coordinatorId = member.id } } }
        }
    }

    private func facts(_ member: WFMember) -> String {
        var parts = [member.role.isEmpty ? "No role" : member.role]
        if member.isAgent { parts.append(member.modelLine) }
        if !member.department.isEmpty { parts.append(member.department) }
        parts.append(doc.member(member.managerId).map { "Reports to \($0.displayName)" } ?? "Top of the chart")
        return parts.joined(separator: "   ")
    }
}
