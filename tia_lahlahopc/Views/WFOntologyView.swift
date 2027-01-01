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
    /// The default page that is open, by its title. It is not in the team file until it is saved.
    @State private var blank: String?
    /// A default page that is being filled in: a page of the team file once it is saved.
    @State private var draft: WFKnowledge?
    /// The sheet behind Scan Email and Files… (spec section 74).
    @State private var scanning = false

    /// The first row: what the CEO told all agents. It is not a page of the file; it is the CEO's own memory.
    private static let ceoPage = "ceo"
    /// What the scans propose, and the record of the scans (spec section 74). Not pages of the file either.
    private static let proposalsPage = "scan.proposals", scansPage = "scan.records"
    private var waiting: Int { store.doc.waitingProposals.count }
    private var told: Int { store.doc.ceo.map { $0.instructions.count + $0.notes.count } ?? 0 }
    private var store: WorkforceStore { workforce.store }
    private var pages: [WFKnowledge] { store.doc.ontology }
    private var page: WFKnowledge? { pages.first { $0.id == picked } ?? (draft?.id == picked ? draft : nil) }
    private var left: [WFOntology.Default] { WFOntology.defaultsLeft(pages) }
    private var standard: WFOntology.Default? { left.first { $0.title == blank } }
    private var changed: Bool { page.map { $0.title != title || $0.text != text } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            LLPageHeader(title: "Company Ontology", subtitle: "The company in pages. Every agent knows which pages there are and opens the ones its task touches.") {
                Menu("Add page") {
                    ForEach(left) { one in Button(one.title) { fill(one) } }
                    Divider()
                    Button("Empty page") { add(freeTitle("New page"), "") }
                }
                .fixedSize().disabled(pages.count >= WFOntology.limit).accessibilityIdentifier("ontology.add")
                Button(WFOntologyScan.button) { scanning = true }.llButton().accessibilityIdentifier("ontology.scan")
                Button("Import text…", action: importFiles).llButton()
                Button("Export…", action: export).llButton().disabled(pages.isEmpty)
            }
            HStack(alignment: .top, spacing: 16) {
                ScrollView {
                    VStack(spacing: 0) {
                        Button { open(nil); picked = Self.ceoPage } label: {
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
                        Rectangle().fill(LL.hairline).frame(height: 1)
                        scanRow(Self.proposalsPage, "list-checks", WFOntologyScan.proposalsTitle, waiting == 0 ? "Nothing waits for you" : "\(waiting) wait\(waiting == 1 ? "s" : "") for your yes or no")
                        Rectangle().fill(LL.hairline).frame(height: 1)
                        scanRow(Self.scansPage, "clock", WFOntologyScan.recordsTitle, "\(store.doc.ontologyScans.count) so far\(store.doc.ontologyScanStanding == nil ? "" : ", one standing authorisation")")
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
                    if !left.isEmpty { defaultRows }
                }
                .frame(width: 250)
                if picked == Self.ceoPage {
                    Form { WFHandbookSection().listRowBackground(Theme.card) }.formStyle(.ll)
                } else if picked == Self.proposalsPage {
                    WFScanProposalsPane()
                } else if picked == Self.scansPage {
                    WFScanRecordsPane { scanning = true }
                } else if let page { editor(page) } else if let standard { shown(standard) } else {
                    Text("Pick a page to read or change it.").foregroundStyle(LL.muted).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .padding(20)
        }
        .background(Theme.bg)
        .onAppear {
            OntologyScanner.shared.tidy()
            if picked == nil, blank == nil { openFirst() }
            #if DEBUG
            // Pictures on sample data: the sheet, made-up proposals, the record of scans.
            if UserDefaults.standard.bool(forKey: "debugScanProposals") { OntologyScanner.shared.showSample(); open(nil); picked = Self.proposalsPage }
            if UserDefaults.standard.string(forKey: "debugScanPane") == "scans" { open(nil); picked = Self.scansPage }
            if UserDefaults.standard.bool(forKey: "debugScanSheet") { scanning = true }
            #endif
        }
        .sheet(isPresented: $scanning) { WFScanSheet().onDisappear { if OntologyScanner.shared.busy { open(nil); picked = Self.proposalsPage } } }
        .confirmationDialog("Delete \(deleting?.title ?? "this page")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { page in
            Button("Delete", role: .destructive) { store.deletePage(page.id); openFirst() }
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

    private func scanRow(_ id: String, _ icon: String, _ name: String, _ about: String) -> some View {
        Button { open(nil); picked = id } label: {
            HStack(spacing: 8) {
                LLIcon(icon, size: 14).foregroundStyle(LL.muted)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1)
                    Text(about).font(.ll(.caption)).foregroundStyle(LL.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(picked == id ? LL.select : .clear).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("ontology.\(id)")
    }

    private func editor(_ page: WFKnowledge) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Title", text: $title).textFieldStyle(LLFieldStyle()).font(.ll(size: 15, weight: .semibold))
                Button("Save") { save() }.llButton(prominent: true).disabled(!changed || title.trimmingCharacters(in: .whitespaces).isEmpty)
                    .keyboardShortcut("s", modifiers: .command)
                if page.id == draft?.id {
                    Button("Cancel") { (draft, picked, problem) = (nil, nil, "") }.llButton()
                } else {
                    LLDeleteButton(label: "Delete \(page.title)") { deleting = page }
                }
            }
            if !problem.isEmpty { Text(problem).font(.ll(size: 13)).foregroundStyle(LL.danger) }
            TextEditor(text: $text)
                .font(.system(size: 13.5, design: .monospaced)).scrollContentBackground(.hidden).padding(8)
                .background(LL.panel, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(LL.hairline))
                .accessibilityLabel("Text of \(page.title)")
            Text("Plain text: the first line says what the page holds, a line in capitals is a heading. Agents see this page as “\(WorkforceDoc.ontologyLine(WFKnowledge(title: title, text: text)).dropFirst(2))”. \(text.count) of \(WFKnowledge.textLimit) characters.")
                .font(.ll(.caption)).foregroundStyle(text.count > WFKnowledge.textLimit ? LL.danger : LL.muted).lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The default pages that are not there yet, each with what it holds.
    private var defaultRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Default pages, to fill in").font(.ll(.caption, .semibold)).foregroundStyle(LL.muted).padding(.horizontal, 12).padding(.top, 12)
            VStack(spacing: 0) {
                ForEach(left) { one in
                    Button { open(nil); blank = one.title } label: {
                        HStack(spacing: 8) {
                            LLIcon("file-text", size: 14).foregroundStyle(LL.muted)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(one.title).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.muted).lineLimit(1)
                                Text(one.about).font(.ll(.caption)).foregroundStyle(LL.muted).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(picked != Self.ceoPage && picked != Self.proposalsPage && picked != Self.scansPage && (page == nil || draft != nil) && blank == one.title ? LL.select : .clear).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(one.about).accessibilityIdentifier("ontology.default.\(one.title)")
                    if one.id != left.last?.id { Rectangle().fill(LL.hairline).frame(height: 1) }
                }
            }
            .llRows()
        }
    }

    /// A default page as it is before it is filled in: its headings.
    private func shown(_ one: WFOntology.Default) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(one.title).font(.ll(size: 18, weight: .bold)).foregroundStyle(LL.ink)
                Spacer(minLength: 0)
                Button("Fill in this page") { fill(one) }.llButton(prominent: true).disabled(pages.count >= WFOntology.limit)
                    .accessibilityIdentifier("ontology.fill")
            }
            Text("\(one.about). A default page: your agents see it once you have filled it in and saved it.").font(.ll(size: 13)).foregroundStyle(LL.muted)
            ForEach(one.heads, id: \.self) { Text($0).font(.ll(size: 15, weight: .semibold)).foregroundStyle(LL.ink) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).llRows()
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    /// Opens the editor on a default page. Nothing is in the team file until it is saved.
    private func fill(_ one: WFOntology.Default) {
        open(nil)
        let page = WFKnowledge(title: one.title, text: one.text)
        (draft, blank) = (page, one.title)
        (picked, title, text) = (page.id, page.title, page.text)
    }

    private func openFirst() {
        open(pages.first)
        blank = pages.isEmpty ? left.first?.title : nil
    }

    private func open(_ page: WFKnowledge?) {
        if changed { save() }
        (draft, blank) = (nil, nil)
        (picked, title, text, problem) = (page?.id, page?.title ?? "", page?.text ?? "", "")
    }

    private func save() {
        guard var page else { return }
        (page.title, page.text) = (title, text)
        problem = store.save(page: page) ? "" : "Another page has this title."
        if problem.isEmpty { draft = nil }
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
        if picked == nil { openFirst() }
    }

    private func export() {
        if changed { save() }
        let panel = NSOpenPanel()
        (panel.canChooseFiles, panel.canChooseDirectories, panel.canCreateDirectories, panel.prompt) = (false, true, true, "Save here")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        for page in pages {
            let name = page.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            try? Data(page.text.utf8).write(to: folder.appendingPathComponent("\(name).txt"), options: .atomic)
        }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}
