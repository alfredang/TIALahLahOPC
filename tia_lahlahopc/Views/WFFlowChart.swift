import SwiftUI

/// The Workflow tab of a job (spec section 40): its flow from top to bottom, with the other ways it can go at the
/// right. What is drawn is worked out by `WFWorkflow.chart`; this only draws.
struct WFFlowChart: View {
    @Environment(Workforce.self) private var workforce
    var nodes: [WFFlowNode]

    private static let flow: CGFloat = 560, gap: CGFloat = 60, diamond = CGSize(width: 290, height: 132)

    var body: some View {
        ViewThatFits(in: .horizontal) {
            chart(wide: true)
            chart(wide: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workflow.flow")
    }

    private func chart(wide: Bool) -> some View {
        let alerts = nodes.filter { $0.branch?.isAlert == true }.map(\.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Self.gap) {
                Text("AUTOMATIC FLOW").foregroundStyle(LL.ok).frame(width: wide ? Self.flow : nil, alignment: .leading)
                if wide { Text("ALERTS AND OTHER WAYS").foregroundStyle(LL.danger).frame(minWidth: 250, idealWidth: 250, maxWidth: 400, alignment: .leading) }
            }
            .font(.ll(.caption, .bold)).padding(.bottom, 12)
            ForEach(nodes) { node in
                if node.id > 0 { joint(after: nodes[node.id - 1]) .frame(width: wide ? Self.flow : nil).frame(maxWidth: wide ? nil : Self.flow) }
                let number = alerts.firstIndex(of: node.id).map { $0 + 1 }
                if let branch = node.branch {
                    decision(node, branch, number, wide: wide)
                } else {
                    box(node).frame(width: wide ? Self.flow : nil).frame(maxWidth: wide ? nil : Self.flow)
                }
            }
        }
    }

    // MARK: The lines

    private static func past(_ node: WFFlowNode) -> Bool { node.mark == .done || node.mark == .now }

    /// The line from a box to the next one, with the answer beside it after a decision.
    private func joint(after node: WFFlowNode) -> some View {
        WFFlowLine(moves: Self.past(node) && node.mark == .done, dot: true)
            .frame(width: 12, height: node.branch == nil ? 34 : 30)
            .overlay(alignment: .leading) {
                if let answer = node.onward {
                    Text(answer.uppercased()).font(.ll(.caption, .bold)).foregroundStyle(LL.ok).fixedSize().offset(x: 16)
                }
            }
            .frame(maxWidth: .infinity)
    }

    // MARK: Decisions

    @ViewBuilder private func decision(_ node: WFFlowNode, _ branch: WFFlowNode.Branch, _ number: Int?, wide: Bool) -> some View {
        let tint = branch.isAlert ? LL.danger : branch.taken ? LL.ink : LL.muted
        if wide {
            HStack(spacing: 0) {
                // The card can be higher than the diamond; the line goes on above and under it.
                VStack(spacing: 0) {
                    WFFlowLine(moves: node.mark == .done).frame(width: 12).frame(maxHeight: .infinity)
                    diamond(node)
                    WFFlowLine(moves: node.mark == .done).frame(width: 12).frame(maxHeight: .infinity)
                }
                .frame(width: Self.diamond.width)
                .padding(.leading, (Self.flow - Self.diamond.width) / 2)
                HStack(spacing: 0) {
                    Rectangle().fill(tint).frame(height: branch.taken ? 2.5 : 1.5)
                    Image(systemName: "arrowtriangle.right.fill").font(.system(size: 9)).foregroundStyle(tint)
                }
                .overlay(alignment: .top) { Text(branch.label.uppercased()).font(.ll(.caption, .bold)).foregroundStyle(tint).fixedSize().offset(y: -17) }
                .frame(width: (Self.flow - Self.diamond.width) / 2 + Self.gap)
                .accessibilityHidden(true)
                card(branch, number, tint).frame(minWidth: 250, idealWidth: 250, maxWidth: 400, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            // On a narrow page the way out goes down from the right corner to a card beside the main line.
            VStack(spacing: 0) {
                diamond(node).overlay(alignment: .bottomTrailing) {
                    VStack(spacing: 0) {
                        Rectangle().fill(tint).frame(width: branch.taken ? 2.5 : 1.5)
                        Image(systemName: "arrowtriangle.down.fill").font(.system(size: 9)).foregroundStyle(tint)
                    }
                    .overlay(alignment: .topLeading) { Text(branch.label.uppercased()).font(.ll(.caption, .bold)).foregroundStyle(tint).fixedSize().offset(x: 13, y: 8) }
                    .frame(width: 10, height: Self.diamond.height / 2 + 8)
                    .offset(x: 4, y: 8)
                    .accessibilityHidden(true)
                }
                HStack(alignment: .top, spacing: 0) {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    WFFlowLine(moves: node.mark == .done).frame(width: 12)
                    card(branch, number, tint).padding(.leading, 12).padding(.top, 9).frame(maxWidth: .infinity)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: Self.flow)
        }
    }

    private func diamond(_ node: WFFlowNode) -> some View {
        let tint = node.mark == .none ? LL.hairlineStrong : WFFlowBox.tint(node.mark)
        return Text(node.title)
            .font(.ll(size: 13.5, weight: .semibold)).foregroundStyle(LL.ink)
            .multilineTextAlignment(.center).lineLimit(4).minimumScaleFactor(0.8)
            .frame(width: Self.diamond.width * 0.56, height: Self.diamond.height * 0.62)
            .frame(width: Self.diamond.width, height: Self.diamond.height)
            .background(LL.panel, in: WFDiamond())
            .overlay(WFDiamond().stroke(tint, lineWidth: node.mark == .none ? 1.5 : 2).padding(1))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Decision: \(node.title)")
    }

    private func card(_ branch: WFFlowNode.Branch, _ number: Int?, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if let number {
                    Text("E\(number)").font(.ll(.caption, .bold)).foregroundStyle(Theme.dynamic(0xFFFFFF, 0x2A0F0C))
                        .padding(.horizontal, 6).padding(.vertical, 2).background(LL.danger, in: RoundedRectangle(cornerRadius: 5))
                }
                Text(branch.title).font(.ll(size: 13.5, weight: .semibold)).foregroundStyle(branch.isAlert ? LL.danger : LL.ink).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(branch.lines, id: \.self) { line in
                Text(line).font(.ll(size: 12.5)).foregroundStyle(branch.isAlert ? LL.ink : LL.muted).fixedSize(horizontal: false, vertical: true)
            }
            if branch.taken { Text("The last run went this way").font(.ll(.caption, .bold)).foregroundStyle(tint) }
        }
        .padding(.leading, 15).padding(.trailing, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(branch.isAlert ? LL.dangerSoft : LL.panel)
        .overlay(alignment: .leading) { Rectangle().fill(tint).frame(width: 4) }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(branch.taken ? tint : tint.opacity(0.35), lineWidth: branch.taken ? 2 : 1))
        .accessibilityElement(children: .combine)
    }

    // MARK: Boxes

    private func box(_ node: WFFlowNode) -> some View {
        let member = node.memberId.flatMap { workforce.store.doc.member($0) }, tint = WFFlowBox.tint(node.mark)
        return HStack(alignment: .top, spacing: 12) {
            if node.kind == .trigger, node.mark == .none {
                LLIcon("calendar-clock", size: 18).foregroundStyle(LL.muted).frame(width: 22, height: 22)
            } else {
                WFFlowBadge(mark: node.mark)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(node.title).font(.ll(size: 14.5, weight: .semibold)).foregroundStyle(LL.ink).fixedSize(horizontal: false, vertical: true)
                WFFlowPoints(points: node.points)
            }
            Spacer(minLength: 8)
            WFFlowTag(text: node.tag, member: member)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(node.mark == .none ? LL.hairlineStrong : tint,
                                                                 style: StrokeStyle(lineWidth: node.mark == .none ? 1 : 2, dash: node.kind == .trigger ? [6, 4] : [])))
    }
}

/// The round mark of a box: how the last run did there.
struct WFFlowBadge: View {
    var mark: WFFlowMark
    /// Shown when there is no mark.
    var number: Int?

    var body: some View {
        let tint = WFFlowBox.tint(mark)
        ZStack {
            Circle().fill(mark == .none ? Color.clear : tint)
            Circle().strokeBorder(tint, lineWidth: 1.5)
            Group {
                switch mark {
                case .done: Image(systemName: "checkmark")
                case .failed: Image(systemName: "xmark")
                case .now: Image(systemName: "ellipsis")
                case .none: if let number { Text("\(number)").font(.ll(.caption, .bold)).foregroundStyle(LL.muted) }
                }
            }
            .font(.system(size: 11, weight: .bold)).foregroundStyle(mark == .none ? LL.muted : LL.panel)
        }
        .frame(width: 22, height: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mark == .done ? "Done in the last run" : mark == .failed ? "Stopped here in the last run" : mark == .now ? "Running now" : number.map { "Step \($0)" } ?? "Not run yet")
    }
}

struct WFFlowPoints: View {
    var points: [String]

    var body: some View {
        ForEach(points, id: \.self) { point in
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").foregroundStyle(LL.muted)
                Text(point).font(.ll(size: 13)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Who or what does a box.
struct WFFlowTag: View {
    var text: String
    var member: WFMember?

    var body: some View {
        HStack(spacing: 5) {
            if let member { WFAvatar(member: member, size: 18) }
            Text(text).font(.ll(.caption, .bold)).foregroundStyle(member == nil ? LL.muted : LL.emberInk)
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(member == nil ? LL.select : LL.emberSoft, in: Capsule())
        .fixedSize()
    }
}

struct WFDiamond: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addLines([CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY), CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.midY)])
            path.closeSubpath()
        }
    }
}

/// A line that goes down. Where the last run went, it is dashed and moves, with a dot that travels along it.
struct WFFlowLine: View {
    var moves = false
    var dot = false
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var on = false

    private struct Down: Shape {
        func path(in rect: CGRect) -> Path { Path { $0.move(to: CGPoint(x: rect.midX, y: 0)); $0.addLine(to: CGPoint(x: rect.midX, y: rect.maxY)) } }
    }

    var body: some View {
        GeometryReader { space in
            if moves {
                Down().stroke(LL.ok, style: StrokeStyle(lineWidth: 2, dash: [5, 4], dashPhase: on ? -9 : 0))
                    .animation(still ? nil : .linear(duration: 0.7).repeatForever(autoreverses: false), value: on)
                if dot {
                    Circle().fill(LL.ok).frame(width: 7, height: 7)
                        .position(x: space.size.width / 2, y: still ? space.size.height / 2 : on ? space.size.height : 0)
                        .animation(still ? nil : .linear(duration: 1.6).repeatForever(autoreverses: false), value: on)
                }
            } else {
                Down().stroke(LL.hairlineStrong, lineWidth: 1.5)
            }
        }
        .onAppear { on = !still }
        .accessibilityHidden(true)
    }
}
