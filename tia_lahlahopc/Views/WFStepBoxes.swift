import SwiftUI

/// How a step of an execution looks (spec section 40): its word, its colour and its mark.
struct WFStepLook {
    var label: String
    var tint: Color
    /// The mark in the round disc of the table.
    var mark: String

    static let blue = Theme.dynamic(0x1F5FBF, 0x8FB8FF)
    static let amber = Theme.dynamic(0x7A4E00, 0xF2C36B)

    /// A step of a task that runs is Running (section 22); a workflow's is Processing.
    static func of(_ state: WFExecStep.State, task: Bool = false) -> WFStepLook {
        switch state {
        case .completed: .init(label: "Completed", tint: LL.ok, mark: "checkmark")
        case .running: .init(label: task ? "Running" : "Processing", tint: blue, mark: "ellipsis")
        case .failed: .init(label: "Failed", tint: LL.danger, mark: "xmark")
        case .stopped: .init(label: "Stopped", tint: amber, mark: "stop.fill")
        case .skipped: .init(label: "Not needed", tint: LL.muted, mark: "minus")
        case .notReported: .init(label: "Not reported", tint: LL.muted, mark: "questionmark")
        case .notReached: .init(label: "Not reached", tint: LL.muted, mark: "")
        }
    }
}

/// The round mark of one step.
struct WFStepDisc: View {
    var state: WFExecStep.State
    var size: CGFloat = 18
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let look = WFStepLook.of(state)
        let disc = ZStack {
            if state == .notReached {
                Circle().strokeBorder(LL.hairlineStrong, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
            } else {
                Circle().fill(look.tint.opacity(state == .skipped || state == .notReported ? 0.16 : 1))
                Image(systemName: look.mark).font(.system(size: size * 0.46, weight: .bold))
                    .foregroundStyle(state == .skipped || state == .notReported ? look.tint : LL.panel)
            }
        }
        .frame(width: size, height: size)
        if state == .running { WFPulse(still: still) { disc } } else { disc }
    }
}

/// The steps of an execution as numbered boxes, at most four beside each other, joined by arrows. A box opens what
/// was asked and answered there.
struct WFStepBoxes: View {
    @Environment(Workforce.self) private var workforce
    var steps: [WFExecStep]
    /// The steps of a task and not of a workflow.
    var task = false
    @State private var picked: String?
    @State private var width: CGFloat = 900

    var body: some View {
        let across = min(4, max(1, Int(width / 215)))
        let lines = stride(from: 0, to: steps.count, by: across).map { Array($0..<min($0 + across, steps.count)) }
        VStack(alignment: .leading, spacing: 10) {
            ForEach(lines, id: \.first) { line in
                HStack(spacing: 0) {
                    ForEach(0..<across, id: \.self) { place in
                        if place < line.count {
                            let index = line[place], step = steps[index]
                            Button { picked = picked == step.id ? nil : step.id } label: { box(index + 1, step) }.buttonStyle(.plain)
                                .help("Show what was asked and answered at this step")
                            Image(systemName: "arrow.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(LL.muted)
                                .frame(width: 26).opacity(index + 1 < steps.count ? 1 : 0).accessibilityHidden(true)
                        } else {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                            Color.clear.frame(width: 26, height: 1)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if let step = steps.first(where: { $0.id == picked }) {
                VStack(alignment: .leading, spacing: 8) {
                    if !step.asked.isEmpty { said("Asked", step.asked) }
                    if !step.answered.isEmpty { said("Answered", step.answered) }
                    if step.state == .failed, !step.detail.isEmpty { said("Problem", step.detail) }
                    else if step.asked.isEmpty, step.answered.isEmpty { said(step.title, step.detail.isEmpty ? "No more details." : step.detail) }
                }
                .padding(12).background(LL.panel, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 - 28 }
        .background(LL.select.opacity(0.45))
    }

    private func said(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.ll(.caption, .bold)).foregroundStyle(title == "Problem" ? LL.danger : LL.muted)
            Text(MacUpdatesPane.rich(String(text.prefix(4_000)))).font(.ll(size: 13)).foregroundStyle(title == "Problem" ? LL.danger : LL.ink).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func box(_ number: Int, _ step: WFExecStep) -> some View {
        let look = WFStepLook.of(step.state, task: task), member = workforce.store.doc.member(step.memberId), empty = step.state == .notReached, chosen = picked == step.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("\(number)").font(.ll(.caption, .bold)).foregroundStyle(LL.muted)
                    .frame(minWidth: 18, minHeight: 18).background(LL.select, in: Circle())
                Spacer(minLength: 0)
                WFStepDisc(state: step.state, size: 16)
                Text(look.label).font(.ll(.caption, .bold)).foregroundStyle(look.tint).lineLimit(1)
            }
            Text(step.title).font(.ll(size: 13, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(3).multilineTextAlignment(.leading)
            if let member {
                HStack(spacing: 5) {
                    WFAvatar(member: member, size: 18)
                    Text(member.displayName).font(.ll(.caption)).foregroundStyle(LL.muted).lineLimit(1)
                }
            }
            if let at = step.at {
                Text(WFLive.clock(at)).font(.ll(.caption)).monospacedDigit().foregroundStyle(LL.muted)
            }
            if !step.detail.isEmpty {
                Text(step.detail).font(.ll(.caption)).foregroundStyle(step.state == .failed ? LL.danger : LL.muted).lineLimit(3).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 96, maxHeight: .infinity, alignment: .topLeading)
        .background(empty ? Color.clear : LL.panel, in: RoundedRectangle(cornerRadius: 10))
        .background(empty ? Color.clear : look.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(empty ? LL.hairlineStrong : look.tint.opacity(chosen ? 1 : 0.6),
                                                                 style: StrokeStyle(lineWidth: chosen ? 2.5 : 1.5, dash: empty ? [4, 3] : [])))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
