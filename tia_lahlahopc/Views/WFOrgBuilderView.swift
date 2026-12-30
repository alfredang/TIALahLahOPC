import SwiftUI

/// The Mac's org chart, built by dragging, with any number of layers:
///  - drag a box onto another box: it reports to that box
///  - drag the + under a box to another box: draws the line, and that box reports to the first one
///  - drag a chip (AI agent, Human, a role, a connector) onto a box to add it there
///  - click the + under a box: the same choices as a list, for people who do not drag
/// What a drop does is `WorkforceStore.drop` (shared, tested); this file only finds the box under the pointer.
struct WFOrgBuilderView: View {
    @Environment(Workforce.self) private var workforce
    @State private var editing: WFMember?
    @State private var addingUnder: WFMember?
    @State private var deleting: WFMember?
    @State private var problem = ""
    @State private var drag: Drag?
    @State private var frames = Frames()

    struct Drag { var what: WFChartDrag; var label: String; var symbol: String; var start: CGPoint; var at: CGPoint; var over: String? }
    /// Where each box is now. Not observed: it is only read while something is dragged.
    final class Frames { var boxes: [String: CGRect] = [:]; var top = CGRect.zero; var chart = CGRect.zero }
    static let space = "workforce.org", topID = "top"

    private var store: WorkforceStore { workforce.store }
    private var doc: WorkforceDoc { store.doc }

    var body: some View {
        if doc.members.isEmpty {
            ScrollView { WFEmptyTeam().padding(18) }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Drag a box onto another to make it report there, as many layers deep as you like. Click + under a box to add someone below it, or drag the + to another box to connect them. Click a box to edit it.")
                    .font(.ll(.footnote)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                palette
                topStrip
                if !problem.isEmpty {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").font(.ll(.footnote)).foregroundStyle(LL.danger)
                        .accessibilityIdentifier("workforce.chart.problem")
                }
                // The chart always fills the scroll area. A smaller one is centred by the scroll view moving
                // its contents, and after a change the boxes are then not where clicks and drops look for them.
                GeometryReader { area in
                    ScrollView([.horizontal, .vertical]) {
                        HStack(alignment: .top, spacing: 28) {
                            ForEach(doc.roots) { WFBuilderNode(member: $0, doc: doc, over: drag?.over, chart: actions) }
                        }
                        .padding(.vertical, 12)
                        .padding(.horizontal, 24)
                        .frame(minWidth: area.size.width, minHeight: area.size.height, alignment: .top)
                    }
                    .defaultScrollAnchor(.top)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames.chart = $0 }
            }
            .padding([.top, .horizontal], 16)
            .overlay { dragged }
            .coordinateSpace(name: Self.space)
            .sheet(item: $editing) { WFMemberEditor(member: $0) }
            .wfConfirmRemoval($deleting)
            .sheet(item: $addingUnder) { manager in
                WFAddUnderSheet(manager: manager) { what in
                    addingUnder = nil
                    // The sheet closes before the editor opens.
                    Task { try? await Task.sleep(for: .milliseconds(350)); finish(what, on: manager.id) }
                }
            }
        }
    }

    // MARK: Things to drag

    private var palette: some View {
        VStack(alignment: .leading, spacing: 8) {
            WFFlow(spacing: 6) {
                Text("Drag onto a box").font(.ll(.caption, .semibold)).foregroundStyle(LL.muted).padding(.vertical, 5)
                chip("AI agent", "cpu", .newMember(.agent)) { editing = store.newMember(.agent, under: nil) }
                chip("Human", "person", .newMember(.human)) { editing = store.newMember(.human, under: nil) }
                ForEach(WFRoleTemplate.all) { chip($0.title, "cpu", .template($0.id)) }
            }
            WFFlow(spacing: 6) {
                Text("Connectors").font(.ll(.caption, .semibold)).foregroundStyle(LL.muted).padding(.vertical, 5)
                ForEach(doc.connectors) { chip($0.name.isEmpty ? "Connector" : $0.name, "powerplug", .connector($0.id)) }
                Button(doc.connectors.isEmpty ? "Add a connector…" : "Manage") { MacCommands.shared.page = .connectors }
                    .buttonStyle(.link).font(.ll(.caption, .medium)).padding(.vertical, 5)
                    .accessibilityIdentifier("workforce.chart.connectors")
            }
        }
    }

    private func chip(_ title: String, _ symbol: String, _ what: WFChartDrag, click: (() -> Void)? = nil) -> some View {
        Label(title, systemImage: symbol)
            .font(.ll(.caption, .medium)).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(LL.card, in: Capsule())
            .overlay(Capsule().strokeBorder(LL.hairlineStrong))
            .contentShape(Capsule())
            .onTapGesture { if let click { click() } else { problem = "Drag “\(title)” onto a box on the chart." } }
            .highPriorityGesture(dragging(what, title, symbol))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("workforce.chip.\(title)")
    }

    private var topStrip: some View {
        let on = drag?.over == Self.topID
        return Text("Drop here to report to the CEO")
            .font(.ll(.caption)).foregroundStyle(on ? LL.emberInk : LL.muted)
            .frame(maxWidth: .infinity).padding(.vertical, 7)
            .background(on ? LL.emberSoft : .clear, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? LL.ember : LL.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames.top = $0 }
    }

    // MARK: Dragging

    private var actions: WFBuilderNode.Actions {
        .init(edit: { editing = $0 },
              remove: { problem = ""; deleting = $0 },
              add: { problem = ""; addingUnder = $0 },
              moved: { frames.boxes[$0] = $1 },
              box: { dragging(.member($0.id), $0.displayName, $0.isAgent ? "cpu" : "person") },
              line: { dragging(.line($0.id), "", "") })
    }

    private func dragging(_ what: WFChartDrag, _ label: String, _ symbol: String) -> AnyGesture<Void> {
        AnyGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.space))
            .onChanged { value in
                drag = Drag(what: what, label: label, symbol: symbol, start: value.startLocation, at: value.location, over: target(at: value.location))
            }
            .onEnded { value in
                let over = target(at: value.location)
                drag = nil
                problem = ""
                if let over { finish(what, on: over == Self.topID ? nil : over) }
            }
            .map { _ in () })
    }

    /// The box under the pointer. A box scrolled out of the chart's own area is not there to be hit.
    private func target(at point: CGPoint) -> String? {
        if frames.top.contains(point) { return Self.topID }
        guard frames.chart.contains(point) else { return nil }
        return doc.members.first { frames.boxes[$0.id]?.contains(point) == true }?.id
    }

    private func finish(_ what: WFChartDrag, on targetId: String?) {
        switch store.drop(what, on: targetId) {
        case .done: break
        case .edit(let member): editing = member
        case .problem(let text): problem = text
        }
    }

    /// What follows the pointer: the line being drawn, or the name of what is dragged.
    @ViewBuilder
    private var dragged: some View {
        if let drag {
            ZStack {
                if case .line = drag.what {
                    Path { $0.move(to: drag.start); $0.addLine(to: drag.at) }.stroke(LL.ember, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [6, 5]))
                    Circle().fill(LL.ember).frame(width: 9, height: 9).position(drag.at)
                } else {
                    Label(drag.label, systemImage: drag.symbol)
                        .font(.ll(.callout, .semibold)).foregroundStyle(LL.onEmber)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(LL.ember, in: Capsule()).shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                        .fixedSize()
                        .position(x: drag.at.x, y: drag.at.y - 20)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// A member's box, its + and its reports beneath it, joined by lines. Reports that have no reports of
/// their own stack in a column from three up, so a large team stays readable; every row of a column is a
/// box like any other: it can be dragged, dropped on, and has its own +.
private struct WFBuilderNode: View {
    struct Actions {
        var edit: (WFMember) -> Void
        var remove: (WFMember) -> Void
        var add: (WFMember) -> Void
        var moved: (String, CGRect) -> Void
        var box: (WFMember) -> AnyGesture<Void>
        var line: (WFMember) -> AnyGesture<Void>
    }
    var member: WFMember
    var doc: WorkforceDoc
    var over: String?
    var chart: Actions

    private let line = LL.hairlineStrong
    static let stackFrom = 4

    var body: some View {
        let reports = doc.reports(of: member.id)
        VStack(spacing: 0) {
            VStack(spacing: -9) {
                box(member)
                plus(member)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WFOrgBuilderView.space)) } action: { chart.moved(member.id, $0) }
            if !reports.isEmpty {
                Rectangle().fill(line).frame(width: 1.5, height: 12)
                if reports.count >= Self.stackFrom, reports.allSatisfy({ doc.reports(of: $0.id).isEmpty }) { column(reports) } else { row(reports) }
            }
        }
        .fixedSize()
    }

    private func row(_ reports: [WFMember]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(reports.enumerated()), id: \.element.id) { index, report in
                VStack(spacing: 0) {
                    Rectangle().fill(line).frame(width: 1.5, height: 15)
                    WFBuilderNode(member: report, doc: doc, over: over, chart: chart).padding(.horizontal, 8)
                }
                .overlay(alignment: .top) {
                    HStack(spacing: 0) {
                        Rectangle().fill(index == 0 ? .clear : line)
                        Rectangle().fill(index == reports.count - 1 ? .clear : line)
                    }
                    .frame(height: 1.5)
                }
            }
        }
    }

    private func column(_ reports: [WFMember]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(reports) { report in
                HStack(spacing: 4) {
                    card(report, HStack(spacing: 8) {
                        WFAvatar(member: report, size: 24)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(report.displayName).font(.ll(.footnote, .semibold)).lineLimit(1)
                            Text(report.role.isEmpty ? kind(report) : report.role).font(.ll(.caption2)).foregroundStyle(LL.muted).lineLimit(1)
                            tools(report)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 9).padding(.trailing, report.isAgent ? 44 : 9).padding(.vertical, 5).frame(width: 232))
                    plus(report)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WFOrgBuilderView.space)) } action: { chart.moved(report.id, $0) }
            }
        }
        .padding(8)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(line))
        .padding(.horizontal, 8)
    }

    private func kind(_ member: WFMember) -> String { member.isAgent ? member.modelLine : (member.department.isEmpty ? "Human" : member.department) }

    @ViewBuilder
    private func tools(_ member: WFMember) -> some View {
        let names = doc.connectors.filter { member.connectorIds.contains($0.id) }.map(\.name)
        if !names.isEmpty {
            Label(names.joined(separator: ", "), systemImage: "powerplug").font(.ll(.caption2)).foregroundStyle(LL.emberInk).lineLimit(1)
        }
    }

    private func box(_ member: WFMember) -> some View {
        let leads = doc.coordinator?.id == member.id
        return card(member, VStack(spacing: 2) {
            WFAvatar(member: member, size: 28)
            Text(member.displayName).font(.ll(.callout, .semibold)).lineLimit(1)
            if !member.role.isEmpty { Text(member.role).font(.ll(.caption)).foregroundStyle(LL.muted).lineLimit(1) }
            Text("\(kind(member))\(doc.ceo?.id == member.id ? " · CEO" : "")\(leads ? " · Coordinator" : "")\(member.enabled ? "" : " · Off")").font(.ll(.caption2)).foregroundStyle(LL.faint).lineLimit(1)
            tools(member)
        }
        .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 13).frame(minWidth: 124, maxWidth: 190))
    }

    private func card(_ member: WFMember, _ content: some View) -> some View {
        let on = over == member.id, leads = doc.coordinator?.id == member.id
        return content
            .background(on ? LL.emberSoft : LL.card, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(on || leads ? LL.ember : LL.hairlineStrong, lineWidth: on ? 2.5 : leads ? 1.5 : 1))
            .opacity(member.enabled ? 1 : 0.55)
            .contentShape(Rectangle())
            .onTapGesture { chart.edit(member) }
            .highPriorityGesture(chart.box(member))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { chart.edit(member) }
            .accessibilityIdentifier("workforce.chart.\(member.displayName)")
            // Over the box and outside its gestures, so a press on an icon neither opens nor drags it.
            .overlay(alignment: .topTrailing) {
                if member.isAgent {
                    HStack(spacing: 0) {
                        icon("pencil", "Edit", member) { chart.edit(member) }
                        icon("trash", "Delete", member) { chart.remove(member) }
                    }
                    .padding(3)
                }
            }
    }

    private func icon(_ symbol: String, _ verb: String, _ member: WFMember, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(LL.muted)
                .frame(width: 19, height: 19).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(verb) \(member.displayName)")
        .accessibilityLabel("\(verb) \(member.displayName)")
        .accessibilityIdentifier("workforce.chart.\(verb.lowercased()).\(member.displayName)")
    }

    private func plus(_ member: WFMember) -> some View {
        Image(systemName: "plus")
            .font(.system(size: 10, weight: .bold)).foregroundStyle(LL.emberInk)
            .frame(width: 20, height: 20)
            .background(LL.card, in: Circle())
            .overlay(Circle().strokeBorder(LL.ember, lineWidth: 1.2))
            .contentShape(Circle())
            .onTapGesture { chart.add(member) }
            .highPriorityGesture(chart.line(member))
            .help("Click to add someone here, or drag to a box to connect it")
            .accessibilityElement()
            .accessibilityLabel("Add someone under \(member.displayName)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { chart.add(member) }
            .accessibilityIdentifier("workforce.chart.add.\(member.displayName)")
    }
}

/// The + of a box: add a new or ready-made member below it, or move someone already on the team there.
private struct WFAddUnderSheet: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    var manager: WFMember
    var choose: (WFChartDrag) -> Void

    var body: some View {
        let doc = workforce.store.doc
        // Someone already above this member cannot also be below it.
        let movable = doc.members.filter { $0.managerId != manager.id && !doc.wouldLoop(memberId: $0.id, managerId: manager.id) }
        VStack(alignment: .leading, spacing: 16) {
            Text("Add under \(manager.displayName)").font(.ll(.title3, .bold))
            HStack(spacing: 10) {
                Button { choose(.newMember(.agent)) } label: { Label("New AI agent", systemImage: "cpu") }.llButton(prominent: true)
                Button { choose(.newMember(.human)) } label: { Label("New person", systemImage: "person") }.llButton()
            }
            Menu("Ready-made role…") {
                ForEach(WFRoleTemplate.all) { template in Button(template.title) { choose(.template(template.id)) } }
            }
            if !movable.isEmpty {
                // Dropping that member's box here is the same change.
                Menu("Someone already on the team…") {
                    ForEach(movable) { member in Button(member.nameAndRole) { choose(.member(member.id)) } }
                }
            }
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).llButton() }
        }
        .padding(22)
        .frame(width: 380)
    }
}

/// Lays its children out like words, on as many lines as they need.
struct WFFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { arrange(proposal.width ?? .infinity, subviews).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, arrange(bounds.width, subviews).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + row))
    }
}
