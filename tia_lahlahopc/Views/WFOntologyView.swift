import SwiftUI
import UniformTypeIdentifiers

/// Company ▸ Company Ontology (spec section 26): the company in pages, which every agent is told about
/// and opens when its task touches one. Only the CEO writes it.
struct WFOntologyView: View {
    @Environment(Workforce.self) private var workforce
    @State private var picked: String?
    @State private var title = ""
    @State private var text = ""
    @State private var problem = ""
    @State private var deleting: WFKnowledge?
    @State private var replacing: [(title: String, text: String)] = []

    /// The first row: what the CEO told all agents. It is not a page of the file; it is the CEO's own memory.
    private static let ceoPage = "ceo"
    private var told: Int { store.doc.ceo.map { $0.instructions.count + $0.notes.count } ?? 0 }
    private var store: WorkforceStore { workforce.store }
    private var pages: [WFKnowledge] { store.doc.ontology }
    private var page: WFKnowledge? { pages.first { $0.id == picked } }
    private var changed: Bool { page.map { $0.title != title || $0.text != text } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            LLPageHeader(title: "Company Ontology", subtitle: "The company in pages. Every agent knows which pages there are and opens the ones its task touches.") {
                Menu("Add page") {
                    ForEach(WFOntology.starters.filter { starter in !pages.contains { $0.title.lowercased() == starter.title.lowercased() } }, id: \.title) { starter in
                        Button(starter.title) { add(starter.title, starter.text) }
                    }
                    Divider()
                    Button("Empty page") { add(freeTitle("New page"), "") }
                    Button("All the starter pages") { for starter in WFOntology.starters { _ = store.save(page: WFKnowledge(title: starter.title, text: starter.text)) }; if picked == nil { open(pages.first) } }
                }
                .fixedSize().disabled(pages.count >= WFOntology.limit).accessibilityIdentifier("ontology.add")
                Button("Import Markdown…", action: importFiles).llButton()
                Button("Export…", action: export).llButton().disabled(pages.isEmpty)
            }
            if pages.isEmpty, picked != Self.ceoPage {
                VStack(alignment: .leading, spacing: 10) {
                    Button("What your agents know about you") { picked = Self.ceoPage }.llButton()
                    Text("No pages yet. Start with Customers, Suppliers, Processes and Policies: what a new member of staff would be told in the first week.")
                        .foregroundStyle(LL.muted)
                    Button("Add the starter pages") { for starter in WFOntology.starters { _ = store.save(page: WFKnowledge(title: starter.title, text: starter.text)) }; open(pages.first) }
                        .llButton(prominent: true)
                }
                .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    ScrollView {
                        VStack(spacing: 0) {
                            Button { picked = Self.ceoPage } label: {
                                HStack(spacing: 8) {
                                    LLIcon("user", size: 14).foregroundStyle(LL.muted)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("About the CEO").font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1)
                                        Text("What your agents know about you: \(told)").font(.ll(.caption)).foregroundStyle(LL.muted)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(picked == Self.ceoPage ? LL.select : .clear).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityIdentifier("ontology.ceo")
                            if !pages.isEmpty { Rectangle().fill(LL.hairline).frame(height: 1) }
                            ForEach(pages) { page in
                                Button { open(page) } label: {
                                    HStack(spacing: 8) {
                                        LLIcon("file-text", size: 14).foregroundStyle(LL.muted)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(page.title).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1)
                                            Text("Changed \(page.updatedAt.formatted(date: .abbreviated, time: .omitted))").font(.ll(.caption)).foregroundStyle(LL.muted)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(picked == page.id ? LL.select : .clear).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if page.id != pages.last?.id { Rectangle().fill(LL.hairline).frame(height: 1) }
                            }
                        }
                        .llRows()
                    }
                    .frame(width: 250)
                    if picked == Self.ceoPage {
                        Form { WFHandbookSection().listRowBackground(Theme.card) }.formStyle(.ll)
                    } else if let page { editor(page) } else {
                        Text("Pick a page to read or change it.").foregroundStyle(LL.muted).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .padding(20)
            }
        }
        .background(Theme.bg)
        .onAppear { if picked == nil { open(pages.first) } }
        .confirmationDialog("Delete \(deleting?.title ?? "this page")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { page in
            Button("Delete", role: .destructive) { store.deletePage(page.id); open(pages.first) }
        } message: { _ in Text("Agents will no longer see it.") }
        .confirmationDialog("Replace \(replacing.map(\.title).joined(separator: ", "))?", isPresented: Binding(get: { !replacing.isEmpty }, set: { if !$0 { replacing = [] } }),
                            titleVisibility: .visible) {
            Button("Replace") {
                for file in replacing {
                    guard var page = store.doc.ontologyPage(file.title), page.title.lowercased() == file.title.lowercased() else { continue }
                    page.text = file.text
                    _ = store.save(page: page)
                }
                replacing = []
                open(page ?? pages.first)
            }
        } message: { Text("Pages with these titles are there already. Their text is replaced by the files'.") }
        .accessibilityIdentifier("ontology.page")
    }

    private func editor(_ page: WFKnowledge) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Title", text: $title).textFieldStyle(LLFieldStyle()).font(.ll(size: 15, weight: .semibold))
                Button("Save") { save() }.llButton(prominent: true).disabled(!changed || title.trimmingCharacters(in: .whitespaces).isEmpty)
                    .keyboardShortcut("s", modifiers: .command)
                LLDeleteButton(label: "Delete \(page.title)") { deleting = page }
            }
            if !problem.isEmpty { Text(problem).font(.ll(size: 13)).foregroundStyle(LL.danger) }
            TextEditor(text: $text)
                .font(.system(size: 13.5, design: .monospaced)).scrollContentBackground(.hidden).padding(8)
                .background(LL.panel, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(LL.hairline))
                .accessibilityLabel("Text of \(page.title), in Markdown")
            Text("Markdown. Agents see this page as “\(WorkforceDoc.ontologyLine(WFKnowledge(title: title, text: text)).dropFirst(2))”. \(text.count) of \(WFKnowledge.textLimit) characters.")
                .font(.ll(.caption)).foregroundStyle(text.count > WFKnowledge.textLimit ? LL.danger : LL.muted).lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func open(_ page: WFKnowledge?) {
        if changed { save() }
        (picked, title, text, problem) = (page?.id, page?.title ?? "", page?.text ?? "", "")
    }

    private func save() {
        guard var page else { return }
        (page.title, page.text) = (title, text)
        problem = store.save(page: page) ? "" : "Another page has this title."
        if problem.isEmpty, let saved = self.page { (title, text) = (saved.title, saved.text) }
    }

    private func freeTitle(_ base: String) -> String {
        var name = base, number = 2
        while pages.contains(where: { $0.title.lowercased() == name.lowercased() }) { (name, number) = ("\(base) \(number)", number + 1) }
        return name
    }

    private func add(_ title: String, _ text: String) {
        if changed { save() }
        let page = WFKnowledge(title: title, text: text)
        if store.save(page: page) { (picked, self.title, self.text, problem) = (page.id, title, text, "") }
    }

    private func importFiles() {
        let panel = NSOpenPanel()
        (panel.allowsMultipleSelection, panel.canChooseDirectories) = (true, false)
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
        guard panel.runModal() == .OK else { return }
        var known: [(title: String, text: String)] = []
        for url in panel.urls {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let title = String(url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").prefix(WFOntology.titleLimit))
            if pages.contains(where: { $0.title.lowercased() == title.lowercased() }) { known.append((title, text)) }
            else { _ = store.save(page: WFKnowledge(title: title, text: text)) }
        }
        replacing = known
        if picked == nil { open(pages.first) }
    }

    private func export() {
        if changed { save() }
        let panel = NSOpenPanel()
        (panel.canChooseFiles, panel.canChooseDirectories, panel.canCreateDirectories, panel.prompt) = (false, true, true, "Save here")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        for page in pages {
            let name = page.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            try? Data(page.text.utf8).write(to: folder.appendingPathComponent("\(name).md"), options: .atomic)
        }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}
