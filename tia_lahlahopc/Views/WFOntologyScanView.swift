import SwiftUI

/// The sheet behind Update from Sources… (spec sections 74 and 78). Nothing is read until the CEO presses its button.
struct WFScanSheet: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    /// The sources that are on, besides files, and the connector of each.
    @State private var on: Set<WFScanSource> = []
    @State private var through: [WFScanSource: String] = [:]
    @State private var days = WFOntologyScan.periods[0]
    @State private var phrase = ""
    @State private var places: [WFFiles.Attached] = []
    @State private var agent = ""
    @State private var repeats = false
    @State private var every = WFScanStanding.Every.daily
    @State private var until = Date().addingTimeInterval(Double(WFOntologyScan.standingDays) * 86_400)
    @State private var problem = ""

    private var doc: WorkforceDoc { workforce.store.doc }
    private var agents: [WFMember] { doc.members.filter(WFOntologyScan.canScan) }
    private var chosen: WFMember? { agents.first { $0.id == agent } }
    private var sources: WFScanSources {
        var sources = WFScanSources()
        sources.days = days
        func place(_ source: WFScanSource) -> WFScanPlace? {
            guard on.contains(source), let one = WFOntologyScan.connectors(doc, for: source).first(where: { $0.id == through[source] }) else { return nil }
            return WFScanPlace(id: one.id, name: one.name)
        }
        if let mail = place(.email) {
            (sources.email, sources.connectorId, sources.connectorName) = (true, mail.id, mail.name)
            sources.phrase = WFOntologyScan.oneLine(phrase, WFOntologyScan.phraseLimit)
        }
        (sources.calendar, sources.documents, sources.accounts, sources.work) = (place(.calendar), place(.documents), place(.accounts), on.contains(.work))
        sources.folders = places.map(\.name)
        return sources
    }

    var body: some View {
        WFSheet(title: WFOntologyScan.sheetTitle, saveTitle: repeats ? WFOntologyScan.authoriseStanding : WFOntologyScan.authorise,
                canSave: !sources.isEmpty && chosen != nil && !OntologyScanner.shared.busy, height: 700, save: authorise) {
            Section {
                source(.email, "Email", "")
                if on.contains(.email) { TextField("Search words", text: $phrase, prompt: Text("Optional, such as supplier or invoice")) }
                source(.calendar, "Calendar", "Events from up to 60 days back to 30 days ahead")
                source(.documents, "Meeting Minutes and Transcripts", "Documents in Google Drive whose title says minutes, transcript, meeting or notes")
                source(.accounts, "Accounting Records", "Customers, suppliers, products, invoices, quotations and bills. No payroll, bank accounts or balances")
                source(.work, "The Team's Own Work", "The results of what your agents finished, scheduled jobs too")
                if !on.isSubset(of: [.accounts]) {
                    Picker("Period", selection: $days) { ForEach(WFOntologyScan.periods, id: \.self) { Text("The last \($0) days").tag($0) } }
                }
            } header: { Text("What to read") } footer: {
                Text(WFOntologyScan.sheetLead)
            }
            Section("Folders and files") {
                ForEach(places) { place in
                    HStack(spacing: 8) {
                        LLIcon(place.kind == .folder ? "folder" : "file-text", size: 14).foregroundStyle(LL.muted)
                        Text(place.name).lineLimit(1)
                        Spacer(minLength: 0)
                        Button("Remove") { places.removeAll { $0.id == place.id } }.buttonStyle(.link)
                    }
                }
                Button("Add Folders or Files…", action: pick).disabled(places.count >= WFOntologyScan.folderMax).accessibilityIdentifier("scan.pick")
            }
            Section("Who reads it") {
                if agents.isEmpty { Text(WFOntologyScan.noAgent).foregroundStyle(LL.muted) } else {
                    Picker("Agent", selection: $agent) { ForEach(agents) { Text(WorkforceEngine.label($0)).tag($0.id) } }.accessibilityIdentifier("scan.agent")
                }
            }
            Section("What will happen") {
                ForEach(WFOntologyScan.statement(provider: chosen.map(WFOntologyScan.providerName) ?? ""), id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        LLIcon("check", size: 12).foregroundStyle(LL.muted)
                        Text(line).font(.ll(size: 13)).foregroundStyle(LL.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Section {
                Toggle("Repeat on a schedule", isOn: $repeats).accessibilityIdentifier("scan.repeat")
                if repeats {
                    Picker("How often", selection: $every) { ForEach(WFScanStanding.Every.allCases, id: \.self) { Text($0.title).tag($0) } }
                    DatePicker("Until", selection: $until, in: Date().addingTimeInterval(86_400)...Date().addingTimeInterval(Double(WFOntologyScan.standingDays) * 86_400), displayedComponents: .date)
                }
            } footer: {
                Text(problem.isEmpty ? (repeats ? WFOntologyScan.standingNote(every) : "Off: this one scan only.") : problem).foregroundStyle(problem.isEmpty ? LL.muted : LL.danger)
            }
        }
        .onAppear {
            for source in WFScanSource.connected where through[source] == nil { through[source] = WFOntologyScan.connectors(doc, for: source).first?.id }
            if agent.isEmpty { agent = (agents.first { $0.id == doc.coordinatorId } ?? agents.first)?.id ?? "" }
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "debugScanSheet"), Workforce.isDemo {
                (on, repeats) = (Set(WFScanSource.connected.filter { through[$0] != nil } + [.work]), true)
                places = [WFFiles.Attached(name: "Handbook", kind: .folder, path: "/nonexistent/Handbook"), WFFiles.Attached(name: "Price list 2027.xlsx", kind: .file, path: "/nonexistent/Price list 2027.xlsx")]
            }
            #endif
        }
    }

    /// One source: its switch, what is read, and the connector it goes through. Without a connector it is dimmed and says why.
    @ViewBuilder private func source(_ source: WFScanSource, _ title: String, _ detail: String) -> some View {
        let ways = WFOntologyScan.connectors(doc, for: source), none = source != .work && ways.isEmpty
        Toggle(isOn: Binding(get: { on.contains(source) }, set: { if $0 { on.insert(source) } else { on.remove(source) } })) {
            Text(title)
            if none { Text(source == .email ? WFOntologyScan.noEmail : WFOntologyScan.noConnector) } else if !detail.isEmpty { Text(detail) }
        }
        .disabled(none).accessibilityIdentifier("scan.\(source.rawValue)")
        if on.contains(source), !ways.isEmpty {
            Picker("Through", selection: Binding(get: { through[source] ?? "" }, set: { through[source] = $0 })) { ForEach(ways) { Text($0.name).tag($0.id) } }
        }
    }

    private func pick() {
        let panel = NSOpenPanel()
        (panel.allowsMultipleSelection, panel.canChooseDirectories, panel.canChooseFiles, panel.prompt) = (true, true, true, "Choose")
        guard panel.runModal() == .OK else { return }
        problem = ""
        for url in panel.urls where places.count < WFOntologyScan.folderMax {
            guard OntologyScanner.mayPick(url) else { problem = OntologyScanner.tooWide; continue }
            guard !places.contains(where: { $0.path == url.path }) else { continue }
            var folder: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &folder)
            places.append(WFFiles.Attached(name: WFFiles.uniqueName(url.lastPathComponent, taken: places.map(\.name)), kind: folder.boolValue ? .folder : .file, path: url.path))
        }
    }

    /// The CEO's press. Only this starts a scan.
    private func authorise() {
        guard let chosen, !sources.isEmpty else { problem = WFOntologyScan.nothingChosen; return }
        OntologyScanner.shared.authorise(agent: chosen, sources: sources, places: places, standing: repeats ? (every, until) : nil)
        dismiss()
    }
}

/// Proposals: what the scans propose, each with Accept, Edit Then Accept and Reject. Nothing is in the ontology before a yes.
struct WFScanProposalsPane: View {
    @Environment(Workforce.self) private var workforce
    @State private var problems: [String: String] = [:]
    @State private var editing: Edited?
    @State private var askingAll = false

    struct Edited: Identifiable {
        var scan: String
        var proposal: WFScanProposal
        var id: String { proposal.id }
    }

    private var store: WorkforceStore { workforce.store }
    private var waiting: [(scan: WFScanRecord, proposal: WFScanProposal)] { store.doc.waitingProposals }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WFFlow(spacing: 8) {
                Text(WFOntologyScan.proposalsTitle).font(.ll(size: 18, weight: .bold)).foregroundStyle(LL.ink)
                Text("\(waiting.count) waiting").font(.ll(.caption)).foregroundStyle(LL.muted).frame(height: 24)
                Button(WFOntologyScan.acceptAll) { askingAll = true }.llButton().fixedSize().disabled(waiting.isEmpty).accessibilityIdentifier("scan.acceptAll")
            }
            Text("An agent proposed these from what you let it read. Nothing is in the ontology until you accept it.").font(.ll(size: 13)).foregroundStyle(LL.muted)
            if OntologyScanner.shared.busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("A scan is reading now. Its proposals come here when it ends.").font(.ll(size: 13)).foregroundStyle(LL.muted)
                    Button("Stop") { OntologyScanner.shared.stop() }.buttonStyle(.link)
                }
            } else if !OntologyScanner.shared.problem.isEmpty {
                Text("The last scan did not finish. \(OntologyScanner.shared.problem)").font(.ll(size: 13)).foregroundStyle(LL.danger)
            }
            if waiting.isEmpty {
                Text(WFOntologyScan.noProposals).foregroundStyle(LL.muted).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView { VStack(spacing: 12) { ForEach(waiting, id: \.proposal.id) { card($0.scan, $0.proposal) } } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .confirmationDialog(WFOntologyScan.acceptAllQuestion(waiting.count), isPresented: $askingAll, titleVisibility: .visible) {
            Button(WFOntologyScan.acceptAll) { for one in waiting { accept(one.scan.id, one.proposal) } }
        } message: { Text(WFOntologyScan.acceptAllDetail) }
        .sheet(item: $editing) { one in
            WFScanEditSheet(proposal: one.proposal) { changed in store.accept(proposal: changed.id, of: one.scan, edited: changed) }
        }
        .accessibilityIdentifier("scan.proposals")
    }

    private func card(_ scan: WFScanRecord, _ proposal: WFScanProposal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(proposal.kind.title).font(.ll(.caption, .semibold)).foregroundStyle(LL.muted).fixedSize()
                    .padding(.horizontal, 8).padding(.vertical, 3).background(LL.select, in: Capsule())
                Text(proposal.page).font(.ll(size: 15, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1)
                Spacer(minLength: 0)
            }
            if !proposal.reason.isEmpty { Text(proposal.reason).font(.ll(size: 13)).foregroundStyle(LL.ink) }
            if !proposal.find.isEmpty {
                Text("In place of: \(proposal.find)").font(.system(size: 12.5, design: .monospaced)).foregroundStyle(LL.muted).strikethrough().lineLimit(3)
            }
            Text(proposal.text).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(LL.ink).lineLimit(14).textSelection(.enabled)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.bg, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(LL.hairline))
            Text("From: \(proposal.source.isEmpty ? "not said" : proposal.source) · scan of \(scan.at.formatted(date: .abbreviated, time: .shortened)) by \(scan.agentName)")
                .font(.ll(.caption)).foregroundStyle(LL.muted).lineLimit(2)
            if let problem = problems[proposal.id] { Text(problem).font(.ll(size: 13)).foregroundStyle(LL.danger) }
            WFFlow(spacing: 8) {
                Button(WFOntologyScan.accept) { accept(scan.id, proposal) }.llButton(prominent: true)
                Button(WFOntologyScan.editAccept) { editing = Edited(scan: scan.id, proposal: proposal) }.llButton()
                Button(WFOntologyScan.reject) { store.reject(proposal: proposal.id, of: scan.id) }.llButton()
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).llRows()
    }

    private func accept(_ scan: String, _ proposal: WFScanProposal) {
        problems[proposal.id] = store.accept(proposal: proposal.id, of: scan)
    }
}

/// Edit Then Accept: the page, the line to replace, and the text, as the CEO wants them.
struct WFScanEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var proposal: WFScanProposal
    @State private var problem = ""
    /// Puts it into the ontology; returns why it could not.
    var accept: (WFScanProposal) -> String?

    var body: some View {
        WFSheet(title: "\(proposal.kind.title): edit, then accept", saveTitle: WFOntologyScan.accept,
                canSave: !proposal.page.trimmingCharacters(in: .whitespaces).isEmpty && !proposal.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, height: 520, save: save) {
            Section {
                TextField("Page", text: $proposal.page)
                if proposal.kind == .replace { TextField("Line to replace", text: $proposal.find) }
                TextEditor(text: $proposal.text).font(.system(size: 13, design: .monospaced)).frame(minHeight: 240)
            } footer: {
                Text(problem.isEmpty ? "Plain text. Marks of Markdown are taken off when it is accepted. \(proposal.text.count) of \(WFOntologyScan.number(WFOntologyScan.textLimit)) characters." : problem)
                    .foregroundStyle(problem.isEmpty ? LL.muted : LL.danger)
            }
        }
    }

    private func save() {
        problem = accept(proposal) ?? ""
        if problem.isEmpty { dismiss() }
    }
}

/// Scans: the standing authorisation with Withdraw, and the record of every scan.
struct WFScanRecordsPane: View {
    @Environment(Workforce.self) private var workforce
    @State private var withdrawing = false
    var scan: () -> Void

    private var doc: WorkforceDoc { workforce.store.doc }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WFFlow(spacing: 10) {
                Text(WFOntologyScan.recordsTitle).font(.ll(size: 18, weight: .bold)).foregroundStyle(LL.ink)
                Button(WFOntologyScan.button, action: scan).llButton()
            }
            Text("Who let which agent read what, when, and what came of it.").font(.ll(size: 13)).foregroundStyle(LL.muted)
            standingRow
            if doc.ontologyScans.isEmpty {
                Text(WFOntologyScan.noScans).foregroundStyle(LL.muted).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(doc.ontologyScans) { record in
                            let lines = WFOntologyScan.recordLines(record, when: record.at.formatted(date: .abbreviated, time: .shortened))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(lines[0]).font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink)
                                Text(lines[1]).font(.ll(size: 13)).foregroundStyle(LL.muted)
                                Text(lines[2]).font(.ll(size: 13)).foregroundStyle(record.status == .failed ? LL.danger : LL.ink)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                            if record.id != doc.ontologyScans.last?.id { Rectangle().fill(LL.hairline).frame(height: 1) }
                        }
                    }
                    .llRows()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .confirmationDialog("Withdraw the standing authorisation?", isPresented: $withdrawing, titleVisibility: .visible) {
            Button(WFOntologyScan.withdraw, role: .destructive) { OntologyScanner.shared.withdraw() }
        } message: { Text("The job \(WFOntologyScan.jobName) is removed and no scan runs by itself any more. Proposals that wait stay.") }
        .accessibilityIdentifier("scan.records")
    }

    @ViewBuilder private var standingRow: some View {
        let standing = doc.ontologyScanStanding
        let state = WFOntologyScan.state(standing, now: Date(), device: workforce.engine.deviceName, agents: doc.members)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Standing authorisation").font(.ll(.caption, .semibold)).foregroundStyle(LL.muted)
                if let standing, state != .none {
                    let day = WFOntologyScan.until(standing.until, givenAt: standing.at).formatted(date: .abbreviated, time: .omitted)
                    Text(state == .stands ? WFOntologyScan.standingLine(standing, agent: doc.member(standing.agentId)?.displayName ?? "", day: day)
                         : String(WFOntologyScan.why(state, day: day).dropFirst("Nothing was read: ".count)).capitalizedFirst)
                        .font(.ll(size: 13)).foregroundStyle(state == .stands ? LL.ink : LL.danger).fixedSize(horizontal: false, vertical: true)
                    Text("Given by \(standing.by) on \(standing.at.formatted(date: .abbreviated, time: .omitted)).").font(.ll(.caption)).foregroundStyle(LL.muted)
                } else {
                    Text("None. No scan runs by itself.").font(.ll(size: 13)).foregroundStyle(LL.ink)
                }
            }
            Spacer(minLength: 0)
            if standing != nil { Button(WFOntologyScan.withdraw) { withdrawing = true }.llButton().accessibilityIdentifier("scan.withdraw") }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).llRows()
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
