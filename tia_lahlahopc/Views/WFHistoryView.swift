import SwiftUI

/// History, a view of the Tasks page: every task on this Mac with its flow through the team, the
/// answer, and each step in detail.
struct WFHistoryView: View {
    @Environment(Workforce.self) private var workforce
    /// Shows a task on the live team.
    var show: (String) -> Void
    /// Shows the log of a task.
    var showLog: (String) -> Void
    /// Opened and closed by hand; the newest task starts open.
    @State private var toggled: Set<String> = []
    @State private var confirmingClear = false
    @State private var reporting: WFRun?

    var body: some View {
        let runs = workforce.store.topLevelRuns
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(runs.isEmpty ? "Nothing has run yet. Give the team a task above, and every hand-off and answer will show here."
                     : "The last \(runs.count == 1 ? "task" : "\(runs.count) tasks") on this Mac. History stays on this Mac.")
                    .font(.ll(.callout)).foregroundStyle(LL.muted)
                Spacer(minLength: 12)
                if !runs.isEmpty { Button("Clear history") { confirmingClear = true }.llButton() }
            }
            LazyVStack(spacing: 10) {
                ForEach(runs) { run in item(run, open: (run.id == runs.first?.id) != toggled.contains(run.id)) }
            }
        }
        .confirmationDialog("Clear the run history on this Mac?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear history", role: .destructive) { workforce.store.clearRuns() }
        }
        .sheet(item: $reporting) { run in
            FeedbackView(title: "Problem with an AI answer (run \(run.id8))", message: "Agent: \(run.memberName)\nWhat was wrong: ").wfSheetSize()
        }
        .accessibilityIdentifier("workforce.history")
    }

    private func item(_ run: WFRun, open: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { if !toggled.insert(run.id).inserted { toggled.remove(run.id) } } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(LL.faint).rotationEffect(.degrees(open ? 90 : 0))
                    badge(run)
                    Text(workforce.store.doc.member(run.memberId)?.displayName ?? run.memberName).font(.ll(.callout, .bold)).fixedSize()
                    Text(WFLiveTeamView.short(run.input, 160)).font(.ll(.callout)).foregroundStyle(LL.muted).lineLimit(1)
                    Spacer(minLength: 8)
                    Text("\(WFExecutionView.given(run, in: workforce.store.doc)) · \(WFExecutionView.times(run))").font(.ll(.caption)).foregroundStyle(LL.faint).fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Open" : "Closed")
            if open {
                TimelineView(.animation(minimumInterval: 1, paused: run.status != .running)) { WFFlowView(top: run, now: $0.date) }
                if !run.error.isEmpty { Text(run.error).font(.ll(.callout)).foregroundStyle(LL.danger).textSelection(.enabled) }
                if !run.output.isEmpty {
                    Text(run.output).font(.ll(.callout)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .background(LL.select, in: RoundedRectangle(cornerRadius: 9))
                }
                HStack(spacing: 14) {
                    Button { show(run.id) } label: { Label("Show on the live team", systemImage: "play.fill") }.llButton()
                    Button { showLog(run.id) } label: { Label("Show its log", systemImage: "list.bullet.rectangle") }.llButton()
                    if run.status == .running, workforce.engine.isActive(run.id) {
                        Button { workforce.engine.stop(run.id) } label: { Label("Stop", systemImage: "stop.fill") }.llButton()
                    }
                    if !run.output.isEmpty {
                        Button { reporting = run } label: { Label("Report a problem with this answer", systemImage: "flag") }.buttonStyle(.link).font(.ll(.caption))
                    }
                }
                DisclosureGroup("Every step in detail") { WFRunBody(run: run, depth: 0) }.font(.ll(.footnote, .medium))
            }
        }
        .padding(14)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
    }

    private func badge(_ run: WFRun) -> some View {
        let (title, tint) = switch run.status {
        case .running: ("Running", LL.emberInk)
        case .succeeded: ("Done", LL.ok)
        case .failed: ("Failed", LL.danger)
        }
        return Text(title).font(.ll(.caption2, .bold)).foregroundStyle(tint).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(tint))
    }
}
