import SwiftUI
import AppKit

/// Sidebar ▸ Updates / Logs: the report pages the agents have published (the `reports/` folder and
/// its `index.json`, plus the Mac-only HR pages), newest first, grouped by day. Updates holds only the
/// briefs and weekly updates (`ReportPresentation.isUpdate`); Logs holds everything else, so checks,
/// scans and monitors don't bury the briefs. Clicking one opens it in a panel docked at the side of the
/// list, never in a window of its own (spec section 32).
struct MacUpdatesPane: View {
    enum Feed { case updates, logs }
    var feed: Feed = .updates

    @ObservedObject private var browser = AgentBrowser.shared
    @State private var search = ""
    /// Past days start collapsed; the user's opens/closes are remembered for this session.
    @State private var toggledDays: Set<String> = []
    @Environment(Workforce.self) private var workforce
    /// All, one of the three topics (spec section 39), or the answers to tasks.
    enum Scope: Hashable { case all, topic(WFTopic), tasks }
    @State private var scope = Scope.all
    /// What the side panel shows: an agent's entry (its id) or a report page (its file).
    enum Reading: Equatable { case entry(String), page(String) }
    @State private var reading: Reading?
    /// The report page in the side panel. It is this pane's own, so nothing opens in the page window.
    @StateObject private var pageBrowser = AgentBrowser.makeEmbedded()

    /// What the agents told the CEO at the end of a task or a scheduled run (spec section 23).
    private var entries: [WFUpdate] {
        guard feed == .updates else { return [] }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return MacJobs.shared.updates(workforce.store.runs).filter { update in
            switch scope {
            case .all: true
            case .topic(let topic): update.topics.contains(topic)
            case .tasks: update.kind == .task
            }
        }
        .filter { q.isEmpty || "\($0.title) \($0.source) \($0.name) \($0.text)".lowercased().contains(q) }
    }

    private func isExpanded(_ key: String) -> Bool {
        // A search shows every match; otherwise today is open and past days are closed.
        if !search.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        let openByDefault = key >= ReportPresentation.dayKey()
        return toggledDays.contains(key) ? !openByDefault : openByDefault
    }

    private var feedReports: [AgentBrowser.Report] {
        browser.reports.filter { report in
            guard Self.isForCEO(report) == (feed == .updates) else { return false }
            guard feed == .updates else { return true }
            switch scope {
            case .all: return true
            case .topic(let topic): return Self.topics(report).contains(topic)
            case .tasks: return false
            }
        }
    }

    private static func topics(_ report: AgentBrowser.Report) -> [WFTopic] {
        // Some morning briefs are known by their file name alone.
        ReportPresentation.isPinnedMorningBrief(file: report.file, title: report.displayTitle) || report.file.hasSuffix("-atlas.html")
            ? [.schedule] : report.file.hasSuffix("-oracle.html") || report.file.hasSuffix("-oracle-business.html") ? [.opportunity] : WFTopic.named(report.displayTitle)
    }

    /// A brief about one of the three topics. The other briefs (HR, AI news) are under Logs with the rest.
    static func isForCEO(_ report: AgentBrowser.Report) -> Bool {
        ReportPresentation.isUpdate(file: report.file, title: report.displayTitle) && !topics(report).isEmpty
    }

    private var filtered: [AgentBrowser.Report] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return feedReports }
        return feedReports.filter {
            [$0.displayTitle, $0.agent ?? "", $0.summary ?? "", $0.date ?? ""]
                .joined(separator: " ").lowercased().contains(q)
        }
    }

    private static let undated = "Undated"

    /// Newest day first; pages with no day come last (as text, "Undated" sorted above every date).
    private static func newerDay(_ first: String, _ second: String) -> Bool {
        if (first == undated) != (second == undated) { return second == undated }
        return first > second
    }

    /// Days newest first; each day's Morning Brief precedes its other reports.
    private var groups: [(String, [AgentBrowser.Report])] {
        var byDay: [String: [AgentBrowser.Report]] = [:]
        for report in filtered { byDay[report.day ?? Self.undated, default: []].append(report) }
        return byDay.keys.sorted(by: Self.newerDay).map { key in
            (key, (byDay[key] ?? []).sorted {
                let firstPinned = ReportPresentation.isPinnedMorningBrief(file: $0.file, title: $0.displayTitle)
                let secondPinned = ReportPresentation.isPinnedMorningBrief(file: $1.file, title: $1.displayTitle)
                if firstPinned != secondPinned { return firstPinned }
                if $0.modified != $1.modified { return ($0.modified ?? 0) > ($1.modified ?? 0) }
                return $0.file < $1.file
            })
        }
    }

    var body: some View {
        let entries = entries
        let local = Calendar.current
        let told = Dictionary(grouping: entries) { entry in
            let parts = local.dateComponents([.year, .month, .day], from: entry.at)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        let pages = Dictionary(uniqueKeysWithValues: groups.map { ($0.0, $0.1) })
        let days = Set(told.keys).union(pages.keys).sorted(by: Self.newerDay).map { ($0, pages[$0] ?? []) }
        return HStack(spacing: 0) {
          List {
            ForEach(days, id: \.0) { day, reports in
                Section {
                    if isExpanded(day) {
                        ForEach(told[day] ?? []) { entry in
                            row(entry)
                        }
                        ForEach(reports) { report in
                            row(report)
                        }
                    }
                } header: {
                    Button {
                        if toggledDays.contains(day) { toggledDays.remove(day) } else { toggledDays.insert(day) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isExpanded(day) ? "chevron.down" : "chevron.right")
                                .font(.caption2.weight(.bold))
                                .frame(width: 10)
                            Text(Self.dayLabel(day))
                            Text("\(reports.count + (told[day]?.count ?? 0))").foregroundStyle(Theme.faintText)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if feedReports.isEmpty && entries.isEmpty {
                ContentUnavailableView(
                    feed == .updates ? (scope == .all ? "No updates yet" : "Nothing here") : "No logs yet", systemImage: "doc.richtext",
                    description: Text(feed == .updates
                        ? "Opportunities, risks and important schedules your agents report, and the answers to tasks you gave. Everything else is under Workflows ▸ Agentic workflows ▸ Execution."
                        : "Everything else the agents publish: project checks, scans, watchers and monitors."))
            }
          }
          .scrollContentBackground(.hidden)
          .frame(minWidth: 320)
          if let reading {
              Divider()
              sidePanel(reading, entries: entries)
                  .frame(minWidth: 380, idealWidth: 560, maxWidth: .infinity)
                  .accessibilityIdentifier("ceoupdate.panel")
          }
        }
        .llPage(feed == .updates ? "CEO Update" : "Logs",
                subtitle: feed == .updates ? "Opportunities, risks, schedules"
                    : "\(feedReports.count) report\(feedReports.count == 1 ? "" : "s")") {
            let search = HStack(spacing: 8) {
                LLSearchField(prompt: feed == .updates ? "Search updates" : "Search logs", text: $search)
                Button { browser.reloadReports() } label: { LLIcon("rotate-cw", size: 14) }.llButton().help("Refresh").accessibilityLabel("Refresh")
            }
            if feed == .updates {
                let topics = LLSegmented(options: [(Scope.all, "All"), (.topic(.opportunity), "Opportunities"), (.topic(.risk), "Risks"), (.topic(.schedule), "Schedules"), (.tasks, "Tasks")], selection: $scope)
                // Beside the open chat panel there is no room for both on one line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { topics; search }
                    VStack(alignment: .leading, spacing: 8) { topics; search }
                }
            } else {
                search
            }
        }
        .onAppear { browser.reloadReports() }
    }

    private func row(_ entry: WFUpdate) -> some View {
        let isOpen = reading == .entry(entry.id)
        let member = workforce.store.doc.member(entry.memberId)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                reading = isOpen ? nil : .entry(entry.id)
                WFUpdate.markOpened(entry.id)
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Group {
                        if let member { WFAvatar(member: member, size: 26) } else { Image(systemName: "desktopcomputer").font(.system(size: 15)).foregroundStyle(LL.muted).frame(width: 26, height: 26) }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if entry.failed {
                                Text("Problem").font(.ll(.caption2, .bold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 1.5).background(LL.danger, in: Capsule())
                            }
                            Text(entry.title).font(.ll(.body, .semibold)).foregroundStyle(.primary).lineLimit(3).multilineTextAlignment(.leading)
                        }
                        if !entry.summary.isEmpty {
                            Text(Self.rich(entry.summary)).font(.ll(.callout)).foregroundStyle(entry.failed ? LL.danger : Theme.secondaryText).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        HStack(spacing: 8) {
                            ForEach(entry.topics, id: \.self) { LLTag($0.name) }
                            Text(member?.displayName ?? entry.name).font(.ll(.caption, .medium)).foregroundStyle(Theme.accent).fixedSize()
                            Text(entry.source.isEmpty ? entry.kind == .report ? "Scheduled report" : "Task" : entry.source).font(.ll(.caption)).foregroundStyle(Theme.secondaryText).lineLimit(1)
                            Text(entry.at.formatted(date: .omitted, time: .shortened)).font(.ll(.caption)).foregroundStyle(Theme.secondaryText).fixedSize()
                            if entry.more > 0 { Text("+\(entry.more) more").font(.ll(.caption)).foregroundStyle(Theme.faintText).fixedSize() }
                        }
                    }
                    Spacer(minLength: 6)
                    Image(systemName: isOpen ? "eye.fill" : "chevron.right").font(.caption).foregroundStyle(isOpen ? Theme.accent : Theme.faintText)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
        }
        .accessibilityIdentifier("ceoupdate.entry")
    }

    /// The panel docked beside the list: the whole answer of an entry, or a report page.
    @ViewBuilder
    private func sidePanel(_ reading: Reading, entries: [WFUpdate]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            switch reading {
            case .entry(let id):
                if let entry = entries.first(where: { $0.id == id }) ?? MacJobs.shared.updates(workforce.store.runs).first(where: { $0.id == id }) {
                    let member = workforce.store.doc.member(entry.memberId)
                    panelHead(title: entry.title,
                              detail: "\(member?.displayName ?? entry.name) · \(entry.source.isEmpty ? "" : entry.source + " · ")\(entry.at.formatted(date: .abbreviated, time: .shortened))") {
                        if let member { WFAvatar(member: member, size: 28) }
                    }
                    ScrollView {
                        Text(Self.rich(entry.text)).font(.ll(.callout)).foregroundStyle(entry.failed ? LL.danger : LL.ink).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    }
                } else {
                    panelHead(title: "This update is no longer listed", detail: "") { EmptyView() }
                    Spacer()
                }
            case .page(let file):
                let report = browser.reports.first { $0.file == file }
                panelHead(title: report?.displayTitle ?? file, detail: report?.agent ?? "") {
                    Button { NSWorkspace.shared.open(AgentBrowser.reportsURL.appendingPathComponent(file).standardizedFileURL) } label: { LLIcon("square-arrow-out-up-right", size: 14) }
                        .llButton().help("Open in Safari").accessibilityLabel("Open in Safari")
                }
                BrowserWebView(webView: pageBrowser.webView)
            }
        }
        .background(LL.panel)
    }

    private func panelHead<Lead: View>(title: String, detail: String, @ViewBuilder lead: () -> Lead) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                lead()
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.ll(.body, .semibold)).lineLimit(3)
                    if !detail.isEmpty { Text(detail).font(.ll(.caption)).foregroundStyle(Theme.secondaryText) }
                }
                Spacer(minLength: 6)
                Button { reading = nil } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)) }.llButton().help("Close").accessibilityLabel("Close the update")
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            Divider()
        }
    }

    /// The answer with its bold and links shown, line breaks kept.
    static func rich(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    private func row(_ report: AgentBrowser.Report) -> some View {
        let isOpen = reading == .page(report.file)
        return Button {
            if isOpen { reading = nil } else { pageBrowser.open(report: report); reading = .page(report.file) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(Self.emoji(for: report.agent))
                    .font(.ll(.title3))
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if ReportPresentation.isPinnedMorningBrief(file: report.file, title: report.displayTitle) {
                            Image(systemName: "pin.fill")
                                .font(.caption).foregroundStyle(Theme.accent)
                                .accessibilityLabel("Pinned Morning Brief")
                        }
                        Text(report.displayTitle)
                            .font(.ll(.body, .semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                    }
                    if let summary = report.summary, !summary.isEmpty {
                        Text(summary)
                            .font(.ll(.callout))
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    HStack(spacing: 8) {
                        if let agent = report.agent, !agent.isEmpty {
                            Text(Workforce.shared.store.doc.shownName(agent)).font(.ll(.caption, .medium)).foregroundStyle(Theme.accent)
                        }
                        if let modified = report.modified {
                            Text(Date(timeIntervalSince1970: TimeInterval(modified))
                                .formatted(date: .omitted, time: .shortened))
                                .font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
                Spacer(minLength: 6)
                if isOpen {
                    Image(systemName: "eye.fill").foregroundStyle(Theme.accent).help("Showing in the side panel")
                } else {
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.faintText)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open in the Side Panel") { pageBrowser.open(report: report); reading = .page(report.file) }
            Button("Open in Safari") {
                NSWorkspace.shared.open(AgentBrowser.reportsURL.appendingPathComponent(report.file))
            }
            if let link = report.url, !link.isEmpty, let url = URL(string: link) {
                Button("Open Published Artifact") { browser.open(url) }
            }
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([AgentBrowser.reportsURL.appendingPathComponent(report.file)])
            }
        }
    }

    private static func emoji(for agent: String?) -> String {
        switch agent?.lowercased() {
        case "atlas": return "📅"
        case "mercury": return "💼"
        case "muse": return "🎨"
        case "sage": return "📚"
        case "sentinel": return "🛡️"
        case "forge": return "🛠️"
        case "ledger": return "💰"
        case "oracle": return "🧭"
        case "nova": return "🚀"
        case "helm": return "🗂️"
        case "vesta": return "👥"
        default: return "📄"
        }
    }

    private static func dayLabel(_ iso: String) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        guard let date = f.date(from: iso) else { return iso }
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}
