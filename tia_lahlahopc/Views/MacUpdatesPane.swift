import SwiftUI
import AppKit

/// Sidebar ▸ Updates / Logs: the report pages the agents have published (the `reports/` folder and
/// its `index.json`, plus the Mac-only HR pages), newest first, grouped by day. Updates holds only the
/// briefs and weekly updates (`ReportPresentation.isUpdate`); Logs holds everything else, so checks,
/// scans and monitors don't bury the briefs. Clicking one opens it in Planner's page window.
struct MacUpdatesPane: View {
    enum Feed { case updates, logs }
    var feed: Feed = .updates

    @ObservedObject private var browser = AgentBrowser.shared
    @State private var search = ""
    /// Past days start collapsed; the user's opens/closes are remembered for this session.
    @State private var toggledDays: Set<String> = []
    @Environment(Workforce.self) private var workforce
    enum Scope: String { case all, reports, tasks, problems }
    @State private var scope = Scope.all
    /// The agents' entries that are open, to read the whole answer.
    @State private var openEntries: Set<String> = []

    /// What the agents told the CEO at the end of a task or a scheduled run (spec section 23).
    private var entries: [WFUpdate] {
        guard feed == .updates else { return [] }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return (WFUpdate.all(workforce.store.runs) + MacJobs.shared.updates).filter { update in
            switch scope {
            case .all: true
            case .reports: update.kind == .report
            case .tasks: update.kind == .task
            case .problems: update.failed
            }
        }
        .filter { q.isEmpty || "\($0.title) \($0.name) \($0.text)".lowercased().contains(q) }
        .sorted { $0.at > $1.at }
    }


    private func isExpanded(_ key: String) -> Bool {
        // A search shows every match; otherwise today is open and past days are closed.
        if !search.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        let openByDefault = key >= ReportPresentation.dayKey()
        return toggledDays.contains(key) ? !openByDefault : openByDefault
    }

    private var feedReports: [AgentBrowser.Report] {
        // The report pages are reports; a task or a problem is never one of them.
        if feed == .updates, scope == .tasks || scope == .problems { return [] }
        return browser.reports.filter {
            ReportPresentation.isUpdate(file: $0.file, title: $0.displayTitle) == (feed == .updates)
        }
    }

    private var filtered: [AgentBrowser.Report] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return feedReports }
        return feedReports.filter {
            [$0.displayTitle, $0.agent ?? "", $0.summary ?? "", $0.date ?? ""]
                .joined(separator: " ").lowercased().contains(q)
        }
    }

    /// Days newest first; each day's Morning Brief precedes its other reports.
    private var groups: [(String, [AgentBrowser.Report])] {
        var byDay: [String: [AgentBrowser.Report]] = [:]
        for report in filtered { byDay[report.date ?? "Undated", default: []].append(report) }
        return byDay.keys.sorted(by: >).map { key in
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
        let days = Set(told.keys).union(pages.keys).sorted(by: >).map { ($0, pages[$0] ?? []) }
        return List {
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
                        ? "What your agents report to you appears here: the answer when a task is done, the report of every scheduled job, and the briefs and weekly updates they publish."
                        : "Everything else the agents publish: project checks, scans, watchers and monitors."))
            }
        }
        .scrollContentBackground(.hidden)
        .llPage(feed == .updates ? "CEO Update" : "Logs",
                subtitle: feed == .updates ? "What your agents report to you: \(entries.count) from tasks and jobs, \(feedReports.count) report page\(feedReports.count == 1 ? "" : "s")"
                    : "\(feedReports.count) report\(feedReports.count == 1 ? "" : "s")") {
            if feed == .updates {
                LLSegmented(options: [(Scope.all, "All"), (.reports, "Reports"), (.tasks, "Tasks"), (.problems, "Problems")], selection: $scope)
            }
            LLSearchField(prompt: feed == .updates ? "Search updates" : "Search logs", text: $search)
            Button { browser.reloadReports() } label: { LLIcon("rotate-cw", size: 14) }.llButton().help("Refresh").accessibilityLabel("Refresh")
        }
        .onAppear { browser.reloadReports() }
    }

    private func row(_ entry: WFUpdate) -> some View {
        let isOpen = openEntries.contains(entry.id)
        let member = workforce.store.doc.member(entry.memberId)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if !openEntries.insert(entry.id).inserted { openEntries.remove(entry.id) }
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
                            Text(entry.title).font(.ll(.body, .semibold)).foregroundStyle(.primary).multilineTextAlignment(.leading)
                        }
                        if !isOpen {
                            Text(entry.summary).font(.ll(.callout)).foregroundStyle(entry.failed ? LL.danger : Theme.secondaryText).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        HStack(spacing: 8) {
                            Text(member?.displayName ?? entry.name).font(.ll(.caption, .medium)).foregroundStyle(Theme.accent)
                            Text(entry.kind == .report ? "Scheduled report" : "Task").font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                            Text(entry.at.formatted(date: .omitted, time: .shortened)).font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                        }
                    }
                    Spacer(minLength: 6)
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.caption).foregroundStyle(Theme.faintText)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                Text(Self.rich(entry.text)).font(.ll(.callout)).foregroundStyle(entry.failed ? LL.danger : LL.ink).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 36).padding(.bottom, 6)
            }
        }
        .accessibilityIdentifier("ceoupdate.entry")
    }

    /// The answer with its bold and links shown, line breaks kept.
    private static func rich(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    private func row(_ report: AgentBrowser.Report) -> some View {
        let isOpen = browser.webView.url?.lastPathComponent == report.file
        return Button {
            browser.open(report: report)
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
                            Text(agent).font(.ll(.caption, .medium)).foregroundStyle(Theme.accent)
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
                    Image(systemName: "eye.fill").foregroundStyle(Theme.accent).help("Showing in the page window")
                } else {
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.faintText)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open in Page Window") { browser.open(report: report) }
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
