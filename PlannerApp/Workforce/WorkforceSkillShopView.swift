import SwiftUI

/// The dialog Skills from skills.sh (spec section 59): one field, Find skills, and the skills found with Add. Only text is
/// read: each skill's SKILL.md and the text files in its folder. Nothing in the repository is run.
struct WFSkillShopSheet: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var found: WFSkillShop.Found?
    @State private var problem: String?
    @State private var finding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(WFSkillShop.dialogTitle).font(.ll(.title3, .bold)).foregroundStyle(.primary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding([.horizontal, .top], 20)
            Form {
                Group {
                    Section {
                        TextField(WFSkillShop.field, text: $source, prompt: Text("owner/repo, a link, or the npx skills add line"))
                            .wfPlainInput()
                            .onSubmit(find)
                            .accessibilityIdentifier("skillShop.source")
                        HStack(spacing: 8) {
                            Button(WFSkillShop.find, action: find).disabled(finding || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .accessibilityIdentifier("skillShop.find")
                            if finding { ProgressView().controlSize(.small) }
                        }
                    } footer: {
                        Text(problem ?? WFSkillShop.note).foregroundStyle(problem == nil ? Theme.secondaryText : Theme.calendarMissed)
                    }
                    if let found {
                        Section {
                            let open = found.skills.filter { !WFSkillShop.isAdded(workforce.store.doc.skills, $0.name) }
                            if found.skills.count > 1 {
                                Button(WFSkillShop.addAll) { open.forEach(add) }.disabled(open.isEmpty).accessibilityIdentifier("skillShop.addAll")
                            }
                            ForEach(found.skills, id: \.name) { skill in
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(skill.name).font(.ll(.body, .semibold)).foregroundStyle(.primary)
                                        if !skill.description.isEmpty {
                                            Text(skill.description).font(.ll(.footnote)).foregroundStyle(Theme.secondaryText).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                                        }
                                        if !skill.files.isEmpty {
                                            Text("With \(skill.files.count) text file\(skill.files.count == 1 ? "" : "s"), to read").font(.ll(.caption)).foregroundStyle(Theme.faintText)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    if WFSkillShop.isAdded(workforce.store.doc.skills, skill.name) {
                                        Text(WFSkillShop.added).font(.ll(.footnote, .semibold)).foregroundStyle(Theme.secondaryText)
                                    } else {
                                        Button(WFSkillShop.add) { add(skill) }.accessibilityLabel("Add \(skill.name)")
                                    }
                                }
                            }
                        } header: { Text(found.from) }
                    }
                }
                .listRowBackground(Theme.card)
            }
            .formStyle(.grouped).scrollContentBackground(.hidden)
        }
        #if os(macOS)
        .frame(width: 560, height: 520)
        #endif
        .background(Theme.bg)
    }

    private func find() {
        guard !finding else { return }
        (problem, found) = (nil, nil)
        guard let from = WFSkillShop.readSource(source) else { problem = WFSkillShop.sourceHelp; return }
        finding = true
        Task {
            do { found = try await WFSkillFetcher.find(from) } catch { problem = WorkforceEngine.text(of: error) }
            finding = false
        }
    }

    /// An imported skill of that name gets the new text; one the CEO wrote, took from the library or that an agent learned is left alone.
    private func add(_ skill: WFSkillShop.SkillText) {
        let old = WFSkillShop.taken(workforce.store.doc.skills, skill.name)
        guard !WFSkillShop.blocks(old) else { problem = WFSkillShop.already(old?.name ?? skill.name); return }
        workforce.store.save(WFSkillShop.skill(from: skill, replacing: old))
    }
}
