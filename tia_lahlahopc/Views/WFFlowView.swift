import SwiftUI

/// How a task moved through the team (spec section 14): one column per member, one numbered line per
/// hand-over. Work goes out with a solid arrow, and every answer comes back with a dashed one to the
/// agent that asked, until the first agent answers you.
struct WFFlowView: View {
    @Environment(Workforce.self) private var workforce
    var top: WFRun
    var now: Date
    /// The step whose answer is shown elsewhere, and what a click on a line does.
    var open: String?
    var pick: ((String) -> Void)?
    @State private var width: CGFloat = 0

    private static let started = ["schedule": "Schedule", "job": "Scheduled job", "jobnow": "Scheduled job, run now", "webhook": "Webhook", "a2a": "Another A2A agent", "card": "Board card", "telegram": "You, on Telegram", "whatsapp": "You, on WhatsApp", "discord": "You, on Discord", "slack": "You, on Slack", "matrix": "You, on Matrix", "mattermost": "You, on Mattermost", "signal": "You, on Signal"]
    private var doc: WorkforceDoc { workforce.store.doc }
    private var runs: [WFRun] { workforce.store.runs }
    private var trigger: String? { Self.started[top.origin] }

    private func name(_ id: String?) -> String {
        guard let id else { return trigger ?? "You" }
        return doc.member(id)?.displayName ?? "A removed member"
    }

    var body: some View {
        let steps = WFLive.flow(top, in: runs, boss: WFLive.boss(of: top, in: doc))
        var lanes: [String?] = []
        for id in steps.flatMap({ [$0.from, $0.to] }) where !lanes.contains(id) { lanes.append(id) }
        let text = min(300, max(210, width * 0.32))
        let wide = max(CGFloat(lanes.count) * 96, width - text - 24)
        return ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .bottom, spacing: 0) {
                    HStack(spacing: 6) {
                        WFFlowArrow(back: false, tint: LL.ember).frame(width: 26, height: 10)
                        Text("task").padding(.trailing, 8)
                        WFFlowArrow(back: false, tint: WFMark.good, dashed: true).frame(width: 26, height: 10)
                        Text("answer back")
                    }
                    .font(.ll(.caption)).foregroundStyle(LL.muted)
                    .frame(width: text, alignment: .leading)
                    heads(lanes).frame(width: wide)
                }
                .padding(.bottom, 4)
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    row(index + 1, step, lanes, text: text, wide: wide)
                }
            }
            .padding(12)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
        .accessibilityIdentifier("workforce.live.steps")
    }

    private func heads(_ lanes: [String?]) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(lanes.enumerated()), id: \.offset) { _, id in
                VStack(spacing: 2) {
                    Group {
                        if let member = doc.member(id) { WFFaceView(member, in: doc) } else { WFPersonView() }
                    }
                    .frame(width: 34, height: 34)
                    Text(name(id)).font(.ll(.caption, .bold)).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private func row(_ number: Int, _ step: WFFlowStep, _ lanes: [String?], text: CGFloat, wide: CGFloat) -> some View {
        let (title, note) = words(step)
        let chosen = pick != nil && open == step.run.id && (step.kind == .back || step.kind == .answer)
        return Button { pick?(step.run.id) } label: {
            HStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: symbol(step)).font(.system(size: 11, weight: .bold)).foregroundStyle(step.state == .running ? LL.onEmber : .white)
                        .frame(width: 22, height: 22)
                        .background(step.state == .failed ? WFMark.bad : step.state == .running ? LL.ember : outward(step) ? Color(red: 0.69, green: 0.31, blue: 0.1) : WFMark.good, in: Circle())
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(number). \(title)").font(.ll(.footnote, .semibold)).foregroundStyle(LL.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Text(note).font(.ll(.caption)).foregroundStyle(step.state == .failed ? LL.danger : LL.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.trailing, 8)
                .frame(width: text)
                arrow(step, lanes, wide)
            }
            .frame(minHeight: 46)
            .background(chosen ? LL.select : step.state == .running ? LL.emberSoft : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(pick != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(number). \(title). \(note)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// The members' lifelines, and the hand-over between two of them.
    private func arrow(_ step: WFFlowStep, _ lanes: [String?], _ wide: CGFloat) -> some View {
        let slot = wide / CGFloat(max(1, lanes.count))
        let from = lanes.firstIndex(of: step.from) ?? 0, to = lanes.firstIndex(of: step.to) ?? 0
        let tint = step.state == .failed ? LL.danger : outward(step) ? LL.ember : step.state == .running ? LL.hairlineStrong : WFMark.good
        return ZStack(alignment: .leading) {
            ForEach(lanes.indices, id: \.self) { lane in
                Rectangle().fill(LL.hairline).frame(width: 1.5).offset(x: slot * (CGFloat(lane) + 0.5) - 0.75)
            }
            if from != to {
                let length = slot * CGFloat(abs(from - to)) - 6
                WFFlowArrow(back: to < from, tint: tint, dashed: !outward(step))
                    .frame(width: length, height: 14)
                    .overlay {
                        Text(outward(step) ? "Task" : step.state == .failed ? "Problem" : step.state == .running ? "…" : "Answer")
                            .font(.ll(.caption2, .bold)).foregroundStyle(LL.ink)
                            .padding(.horizontal, 8).padding(.vertical, 1.5)
                            .background(LL.panel, in: Capsule()).overlay(Capsule().strokeBorder(tint, lineWidth: 1.5))
                    }
                    .offset(x: slot * (CGFloat(min(from, to)) + 0.5) + 3)
            }
        }
        .frame(width: wide, alignment: .leading)
        .accessibilityHidden(true)
    }

    private func outward(_ step: WFFlowStep) -> Bool { step.kind == .task || step.kind == .ask }
    private func waits(_ run: WFRun) -> Bool { runs.contains { $0.parentRunId == run.id && $0.status == .running } }

    private func symbol(_ step: WFFlowStep) -> String {
        switch step.state {
        case .failed: "exclamationmark"
        case .running: waits(step.run) ? "hourglass" : "ellipsis"
        case .done: outward(step) ? "arrow.turn.down.right" : step.kind == .answer ? "checkmark" : "arrow.turn.down.left"
        }
    }

    private func words(_ step: WFFlowStep) -> (String, String) {
        let from = name(step.from), to = name(step.to), you = to == "You" ? "you" : to
        let took = "\(step.state == .failed ? "Problem" : "Completed") · \(WFLive.duration((step.run.endedAt ?? now).timeIntervalSince(step.run.startedAt)))"
        switch step.kind {
        case .task:
            return (trigger.map { "\($0) starts \(to)" } ?? "\(from) \(from == "You" ? "give" : "gives") \(to) the task", WFLiveTeamView.short(top.input, 80))
        case .ask:
            return ("\(from) asks \(to)", WFLiveTeamView.short(step.run.input, 80))
        case .back:
            switch step.state {
            case .running: return ("\(from) \(waits(step.run) ? "waits for the team" : "is working")", "Then the answer goes back to \(to)")
            case .failed: return ("\(from) could not finish, and tells \(to)", took)
            case .done: return ("\(from) reports back to \(to)", took)
            }
        case .answer:
            switch step.state {
            case .running:
                let checking = runs.contains { $0.parentRunId == step.run.id }
                return ("\(from) \(waits(step.run) ? "waits for the team" : checking ? "checks the answers and puts them together" : "is working")",
                        "Then \(from) answers\(trigger == nil ? " \(you)" : "")")
            case .failed: return ("\(from) could not finish", took)
            case .done: return (trigger == nil ? "\(from) gives \(you) the answer" : "\(from) finishes", took)
            }
        }
    }
}

/// A straight arrow: solid for work going out, dashed for an answer coming back.
struct WFFlowArrow: View {
    var back: Bool
    var tint: Color
    var dashed = false

    var body: some View {
        Canvas { context, size in
            let y = size.height / 2, tip = back ? 0 : size.width, tail = back ? size.width : 0, inward: CGFloat = back ? 8 : -8
            context.stroke(Path { $0.move(to: CGPoint(x: tail, y: y)); $0.addLine(to: CGPoint(x: tip + inward, y: y)) }, with: .color(tint),
                           style: StrokeStyle(lineWidth: 2.5, dash: dashed ? [6, 4] : []))
            context.fill(Path { $0.move(to: CGPoint(x: tip, y: y)); $0.addLine(to: CGPoint(x: tip + inward, y: y - 5)); $0.addLine(to: CGPoint(x: tip + inward, y: y + 5)); $0.closeSubpath() },
                         with: .color(tint))
        }
    }
}
