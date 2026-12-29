import SwiftUI

/// The Execution tab of a job that a program does alone (spec section 27): every run, the newest first.
struct WFProgramRunsView: View {
    var runs: [WFProgramRun]
    var running = false
    var stop: (() -> Void)?

    private enum Show { case all, completed, failed }
    @State private var show = Show.all
    @State private var query = ""
    @State private var opened: String?
    @State private var count = 50

    private func when(_ run: WFProgramRun) -> String { run.at.formatted(.dateTime.weekday().day().month().year().hour().minute()) }
    private var shown: [WFProgramRun] {
        let word = query.trimmingCharacters(in: .whitespaces).lowercased()
        return runs.filter { run in
            (show == .all || run.failed == (show == .failed)) && (word.isEmpty || "\(when(run)) \(run.text)".lowercased().contains(word))
        }
    }

    var body: some View {
        let shown = shown, failed = runs.filter(\.failed).count
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                LLSegmented(options: [(Show.all, "All \(runs.count)"), (.completed, "Completed \(runs.count - failed)"), (.failed, "Failed \(failed)")], selection: $show)
                HStack(spacing: 6) {
                    LLIcon("search", size: 13).foregroundStyle(LL.muted)
                    TextField("Search by date or result", text: $query).textFieldStyle(.plain).font(.ll(size: 13))
                }
                .padding(.horizontal, 10).frame(width: 240, height: 30)
                .background(LL.panel, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(LL.hairline))
                Spacer(minLength: 0)
                if running {
                    Text("Processing now").font(.ll(size: 13)).foregroundStyle(LL.muted)
                    if let stop { Button("Stop", action: stop).llButton() }
                }
            }
            if runs.isEmpty {
                Text("No run is recorded yet. Run now starts it.").font(.ll(.callout)).foregroundStyle(LL.muted).padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    columns("Status", "Execution", "Started", "Ended", "Duration", "Result")
                        .font(.ll(.caption, .semibold)).foregroundStyle(LL.muted).padding(.horizontal, 14).frame(height: 30)
                    if shown.isEmpty { Text("Nothing matches.").font(.ll(.callout)).foregroundStyle(LL.muted).padding(14) }
                    ForEach(shown.prefix(count)) { run in
                        Divider().overlay(LL.hairline)
                        row(run)
                    }
                }
                .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
                if shown.count > count { Button("Show more") { count += 50 }.llButton() }
            }
        }
        .accessibilityIdentifier("workflow.program.runs")
    }

    private func columns(_ status: String, _ name: String, _ start: String, _ end: String, _ took: String, _ result: String) -> some View {
        HStack(spacing: 12) {
            Text(status).frame(width: 92, alignment: .leading)
            Text(name).frame(width: 230, alignment: .leading)
            Text(start).frame(width: 60, alignment: .leading)
            Text(end).frame(width: 60, alignment: .leading)
            Text(took).frame(width: 70, alignment: .leading)
            Text(result).frame(maxWidth: .infinity, alignment: .leading)
        }
        .lineLimit(1)
    }

    private func row(_ run: WFProgramRun) -> some View {
        let clock = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        let open = opened == run.id, tint = run.failed ? LL.danger : LL.ok
        return VStack(alignment: .leading, spacing: 0) {
            Button { opened = open ? nil : run.id } label: {
                HStack(spacing: 12) {
                    Text(run.failed ? "Failed" : "Completed").font(.ll(.caption, .bold)).foregroundStyle(tint)
                        .padding(.horizontal, 9).padding(.vertical, 3).background(tint.opacity(0.14), in: Capsule())
                        .frame(width: 92, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(when(run)).font(.ll(size: 13, weight: .semibold)).foregroundStyle(LL.ink)
                        Text("Started by: \(run.byHand == true ? "Run now" : "Schedule")").font(.ll(.caption)).foregroundStyle(LL.muted)
                    }
                    .frame(width: 230, alignment: .leading)
                    Text(run.at.formatted(clock)).frame(width: 60, alignment: .leading)
                    Text(run.ended.formatted(clock)).frame(width: 60, alignment: .leading)
                    Text(WFLive.duration(Double(run.seconds))).frame(width: 70, alignment: .leading)
                    Text(run.text.isEmpty ? "Nothing to report" : WFUpdate.short(run.text, 120))
                        .foregroundStyle(run.failed ? LL.danger : run.text.isEmpty ? LL.muted : LL.ink).frame(maxWidth: .infinity, alignment: .leading)
                }
                .lineLimit(1).font(.ll(size: 13)).foregroundStyle(LL.muted)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(open ? LL.select : .clear).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!run.text.isEmpty)
            if open {
                Text(run.text).font(.ll(size: 13)).foregroundStyle(run.failed ? LL.danger : LL.ink).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
        }
    }
}
