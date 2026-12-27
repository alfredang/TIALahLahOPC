import SwiftUI

/// The Live team view of the Work screen: the team on a floor, laid out like the org chart, with work
/// travelling along the lines as it is handed over; then the task as numbered steps, the answer of the
/// step you pick, and what happened in order. All of it is read from the run records (`WFLive`).
struct WFLiveTeamView: View {
    @Environment(Workforce.self) private var workforce
    /// A task picked from the list; nil follows the newest one.
    @State private var picked: String?
    /// A step picked in this task; nil shows whoever is working, then the answer.
    @State private var chosen: String?
    @State private var reporting: WFRun?

    var body: some View {
        let store = workforce.store
        let tops = Array(store.topLevelRuns.prefix(12))
        let top = tops.first { $0.id == picked } ?? tops.first
        let tree = top.map { WFLive.tree($0, in: store.runs) } ?? []
        // While someone works, the durations count up.
        TimelineView(.animation(minimumInterval: 1, paused: !tree.contains { $0.status == .running })) { time in
            content(tops, top, tree, time.date)
        }
        .onChange(of: tops.first?.id) { picked = nil; chosen = nil }
        .sheet(item: $reporting) { run in
            FeedbackView(title: "Problem with an AI answer (run \(run.id8))", message: "Agent: \(run.memberName)\nWhat was wrong: ").wfSheetSize()
        }
    }

    private func name(_ id: String) -> String { workforce.store.doc.member(id)?.displayName ?? "A removed member" }

    @ViewBuilder
    private func content(_ tops: [WFRun], _ top: WFRun?, _ tree: [WFRun], _ now: Date) -> some View {
        let live = tree.filter { $0.status == .running }
        let open = tree.first { $0.id == chosen } ?? (top?.status == .running ? live.last : top)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Circle().fill(live.isEmpty ? LL.faint.opacity(0.5) : LL.ember).frame(width: 9, height: 9)
                Text(headline(top, tree, live, now)).font(.ll(.callout, .semibold)).accessibilityIdentifier("workforce.live.headline")
                Spacer(minLength: 12)
                if tops.count > 1, let top {
                    Picker("Task shown", selection: Binding(get: { top.id }, set: { picked = $0; chosen = nil })) {
                        ForEach(tops) { Text("\($0.startedAt.formatted(date: .omitted, time: .shortened)) · \(Self.short($0.input, 48))").tag($0.id) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 340)
                }
                if let top, top.status == .running, workforce.engine.isActive(top.id) {
                    Button { workforce.engine.stop(top.id) } label: { Label("Stop", systemImage: "stop.fill") }.llButton()
                }
            }
            WFLiveFloor(tree: tree, top: top) { chosen = $0 }
            if let top, let open {
                steps(tree, top, open.id, now)
                HStack(alignment: .top, spacing: 14) {
                    answer(open, top, live)
                    log(top)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func headline(_ top: WFRun?, _ tree: [WFRun], _ live: [WFRun], _ now: Date) -> String {
        guard let top else { return "Ready. Give the team a task." }
        switch top.status {
        case .failed: return "This task could not be finished"
        case .succeeded: return "Finished in \(took(top, now))"
        case .running:
            var working: [String] = []
            for run in live where !live.contains(where: { $0.parentRunId == run.id }) && !working.contains(name(run.memberId)) { working.append(name(run.memberId)) }
            return "\(working.joined(separator: " and ")) \(working.count > 1 ? "are" : "is") working"
        }
    }

    private func took(_ run: WFRun, _ now: Date) -> String { WFLive.duration((run.endedAt ?? now).timeIntervalSince(run.startedAt)) }

    static func short(_ text: String, _ limit: Int) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > limit ? "\(line.prefix(limit - 1))…" : line
    }

    private static func started(_ run: WFRun) -> String? {
        ["schedule": "A schedule started it", "webhook": "A webhook started it", "card": "From the board"][run.origin]
    }

    // MARK: Steps

    private func steps(_ tree: [WFRun], _ top: WFRun, _ open: String, _ now: Date) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 10)], spacing: 10) {
            card(nil, open: open, "1. \(name(top.memberId)) got the task",
                 "\(Self.started(top) ?? "You sent it") · \(top.startedAt.formatted(date: .omitted, time: .shortened))", Self.short(top.input, 90), .succeeded, waiting: false)
            ForEach(Array(tree.dropFirst().enumerated()), id: \.element.id) { index, run in
                step(run, "\(index + 2). \(name(run.memberId))", Self.short(run.input, 90), tree, open, now)
            }
            step(top, "\(tree.count + 1). \(tree.count > 1 ? "\(name(top.memberId)) puts it together" : "\(name(top.memberId)) answers")",
                 top.output.isEmpty ? "The answer" : Self.short(top.output, 90), tree, open, now)
        }
        .accessibilityIdentifier("workforce.live.steps")
    }

    private func step(_ run: WFRun, _ title: String, _ note: String, _ tree: [WFRun], _ open: String, _ now: Date) -> some View {
        let waiting = tree.contains { $0.parentRunId == run.id && $0.status == .running }
        let label = switch run.status {
        case .running: waiting ? "Waiting for the team" : "Working · \(took(run, now))"
        case .failed: "Problem · \(took(run, now))"
        case .succeeded: "Completed · \(took(run, now))"
        }
        return card(run.id, open: open, title, label, note, run.status, waiting: waiting)
    }

    private func card(_ id: String?, open: String, _ title: String, _ label: String, _ note: String, _ status: WFRun.Status, waiting: Bool) -> some View {
        let tint = status == .failed ? LL.danger : status == .succeeded ? LL.ok : LL.emberInk
        let symbol = status == .failed ? "exclamationmark" : status == .succeeded ? "checkmark" : waiting ? "hourglass" : "ellipsis"
        let shape = RoundedRectangle(cornerRadius: 12)
        return Button { if let id { chosen = id } } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(tint)
                    .frame(width: 28, height: 28).background(tint.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.ll(.callout, .semibold)).lineLimit(1)
                    Text(label).font(.ll(.caption, .medium)).foregroundStyle(tint)
                    Text(note).font(.ll(.caption)).foregroundStyle(LL.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(LL.card, in: shape)
            .overlay(shape.strokeBorder(id != nil && open == id ? LL.ember : LL.hairline, lineWidth: id != nil && open == id ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(id != nil)
    }

    // MARK: Answer and activity

    private func panel<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.ll(.callout, .bold))
            content()
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LL.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
    }

    private func answer(_ run: WFRun, _ top: WFRun, _ live: [WFRun]) -> some View {
        panel("\(name(run.memberId))\(run.id == top.id && top.status == .succeeded ? ": the answer" : "")") {
            Text(Self.short(run.input, 400)).font(.ll(.caption)).foregroundStyle(LL.muted)
            if run.status == .running {
                Text(live.contains { $0.parentRunId == run.id } ? "Waiting for the team…" : "Working…").font(.ll(.callout)).foregroundStyle(LL.emberInk)
            }
            if !run.error.isEmpty { Text(run.error).font(.ll(.callout)).foregroundStyle(LL.danger).textSelection(.enabled) }
            if !run.output.isEmpty {
                ScrollView { Text(run.output).font(.ll(.callout)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(minHeight: 90, maxHeight: 260)
                Button { reporting = run } label: { Label("Report a problem with this answer", systemImage: "flag") }
                    .buttonStyle(.link).font(.ll(.caption))
            }
        }
        .accessibilityIdentifier("workforce.live.answer")
    }

    private func log(_ top: WFRun) -> some View {
        let items = WFLive.activity(top, in: workforce.store.runs)
        return panel("Live activity") {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(items) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(item.at.formatted(date: .omitted, time: .standard)).font(.ll(.caption2).monospacedDigit()).foregroundStyle(LL.faint)
                                .frame(width: 78, alignment: .leading)
                            line(item, top).font(.ll(.caption)).foregroundStyle(item.kind == .failed ? LL.danger : LL.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .frame(minHeight: 130, maxHeight: 300)
        }
        .accessibilityIdentifier("workforce.live.log")
    }

    private func line(_ item: WFActivity, _ top: WFRun) -> Text {
        let who = Text(name(item.memberId)).bold()
        switch item.kind {
        case .start:
            guard let from = item.fromId else { return Text("\(Self.started(top) == nil ? "You gave the task to" : "The task went to") \(who)") }
            return Text("\(Text(name(from)).bold()) asked \(who): \(Self.short(item.detail, 110))")
        case .done: return Text("\(who) finished")
        case .failed: return Text("\(who) could not finish: \(Self.short(item.detail, 160))")
        case .step: return WFLiveTeamView.tools[item.text].map { Text("\(who) \($0)") } ?? Text("\(who): \(item.text)")
        }
    }

    /// The app's own tools in plain words. A connector's tool keeps its name.
    static let tools = ["planner_list": "read the planner", "planner_add": "added to the planner", "board_list": "read the board", "board_add": "added a card to the board",
                        "board_update": "updated a card", "Saved to memory": "saved a note to memory", "delegate_task": "got the answer back", "send_message": "got the reply back",
                        "remember": "wrote it down"]
}

// MARK: The floor

private struct WFLiveFloor: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var tree: [WFRun]
    var top: WFRun?
    var pick: (String) -> Void
    @State private var width: CGFloat = 0
    @State private var packets: [Packet] = []
    /// What was on the floor at the last change, so only what happens while you watch flies.
    @State private var seen: (top: String?, status: [String: WFRun.Status]) = (nil, [:])

    struct Packet: Identifiable, Equatable { var id: String; var from: String; var to: String; var label: String; var bad = false }
    private struct Wire { var from: String; var to: String; var on = false }

    /// The narrowest slot, a layer, the space above the first, and the middle of a figure.
    static let slot: CGFloat = 128, row: CGFloat = 138, head: CGFloat = 30, mid: CGFloat = 33

    var body: some View {
        let doc = workforce.store.doc, runs = workforce.store.runs
        let plan = WFLive.floorPlan(doc.members, shown: WFLive.onFloor(doc, involved: Set(tree.map(\.memberId))))
        let slot = max(Self.slot, min(230, width / CGFloat(max(1, plan.slots))))
        let inner = max(width, slot * CGFloat(plan.slots)), left = (inner - slot * CGFloat(plan.slots)) / 2
        let height = Self.head + CGFloat(plan.layers) * Self.row
        let at = Dictionary(uniqueKeysWithValues: plan.spots.map { ($0.memberId, CGPoint(x: left + $0.x * slot, y: Self.head + CGFloat($0.layer) * Self.row)) })
        ScrollView(.horizontal) {
            ZStack(alignment: .topLeading) {
                wires(plan, at)
                ForEach(plan.spots, id: \.memberId) { spot in
                    if let member = doc.member(spot.memberId), let point = at[spot.memberId] {
                        figure(member, WFLive.status(of: member.id, tree: tree, runs: runs), doc)
                            .frame(width: min(slot, 150))
                            .position(x: point.x, y: point.y + 55)
                    }
                }
                ForEach(packets) { packet in
                    if let from = at[packet.from], let to = at[packet.to] {
                        WFFlyingNote(label: packet.label, bad: packet.bad, from: CGPoint(x: from.x, y: from.y + Self.mid), to: CGPoint(x: to.x, y: to.y + Self.mid)) {
                            packets.removeAll { $0.id == packet.id }
                        }
                    }
                }
            }
            .frame(width: inner, height: height)
        }
        .defaultScrollAnchor(.center)
        .frame(height: height)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(LL.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(LL.hairline))
        .onChange(of: tree.map { "\($0.id)\($0.status.rawValue)" }, initial: true) { launch(doc) }
        .accessibilityIdentifier("workforce.live.floor")
    }

    /// The org chart's lines, plus any two members who talked without being next to each other on it.
    private func wires(_ plan: WFFloorPlan, _ at: [String: CGPoint]) -> some View {
        var lines: [String: Wire] = [:]
        for spot in plan.spots { if let manager = spot.managerId { lines["\(manager)>\(spot.memberId)"] = Wire(from: manager, to: spot.memberId) } }
        for run in tree {
            guard let from = tree.first(where: { $0.id == run.parentRunId })?.memberId, from != run.memberId, at[from] != nil, at[run.memberId] != nil else { continue }
            let back = "\(run.memberId)>\(from)", key = lines[back] == nil ? "\(from)>\(run.memberId)" : back
            var wire = lines[key] ?? Wire(from: from, to: run.memberId)
            wire.on = wire.on || run.status == .running
            lines[key] = wire
        }
        return Canvas { context, _ in
            for wire in lines.values.sorted(by: { !$0.on && $1.on }) {
                guard let a = at[wire.from], let b = at[wire.to] else { continue }
                context.stroke(Path { $0.move(to: CGPoint(x: a.x, y: a.y + Self.mid)); $0.addLine(to: CGPoint(x: b.x, y: b.y + Self.mid)) },
                               with: .color(wire.on ? LL.ember : LL.hairlineStrong), style: StrokeStyle(lineWidth: wire.on ? 3 : 1.5, dash: wire.on ? [7, 5] : []))
            }
        }
    }

    private func figure(_ member: WFMember, _ status: WFLiveStatus, _ doc: WorkforceDoc) -> some View {
        let mine = tree.first { $0.id == status.runId }
        let run = mine ?? workforce.store.run(status.runId)
        let tint = status.state == .failed ? LL.danger : status.state == .done ? LL.ok : status.state == .idle ? LL.muted : LL.emberInk
        let chip = switch status.state {
        case .idle: member.isAgent ? "Idle" : "Human"
        case .thinking: "Working…"
        case .waiting: "Waiting for \(doc.member(status.waitingFor)?.displayName ?? "the team")"
        case .done: "Done"
        case .failed: "Problem"
        }
        return Button { if let mine { pick(mine.id) } } label: {
            VStack(spacing: 1) {
                Group {
                    if member.isAgent { WFRobotView(index: doc.members.firstIndex { $0.id == member.id } ?? 0, state: status.state) } else { WFPersonView() }
                }
                .frame(width: 66, height: 66)
                .overlay(alignment: .topTrailing) {
                    if status.state == .done || status.state == .failed {
                        Image(systemName: status.state == .done ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 17)).foregroundStyle(.white, status.state == .done ? .green : .red)
                    }
                }
                VStack(spacing: 1) {
                    Text(member.displayName).font(.ll(.footnote, .semibold)).lineLimit(1)
                    Text(member.role.isEmpty ? (member.isAgent ? "AI agent" : "Human") : member.role).font(.ll(.caption2)).foregroundStyle(LL.muted).lineLimit(1)
                    Text(chip).font(.ll(.caption2, .medium)).foregroundStyle(tint).lineLimit(1)
                        .padding(.horizontal, 7).padding(.vertical, 1).background(tint.opacity(0.13), in: Capsule())
                }
                // The lines between the figures pass behind the names.
                .padding(.horizontal, 4)
                .background(LL.card)
            }
            .frame(height: 118, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) {
            if status.state == .thinking, let run {
                Text(WFLiveTeamView.short(run.steps.last.map { WFLiveTeamView.tools[$0.title] ?? $0.title } ?? run.input, 26))
                    .font(.ll(.caption2, .medium)).lineLimit(1).fixedSize()
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(LL.card, in: Capsule()).overlay(Capsule().strokeBorder(LL.ember))
                    .offset(y: -22)
            }
        }
        .help(mine == nil ? member.role : "See what \(member.displayName) did")
        .accessibilityLabel("\(member.displayName), \(chip)")
    }

    /// A note flies when a run starts (the task, down) and when it ends (the answer, back). Only for changes seen live.
    private func launch(_ doc: WorkforceDoc) {
        let before = seen
        seen = (top?.id, Dictionary(tree.map { ($0.id, $0.status) }, uniquingKeysWith: { _, last in last }))
        // A task picked from the past, or already finished when first seen, has nothing to fly.
        let fresh = before.top != top?.id
        guard !reduceMotion, !(fresh && top?.status != .running) else { return }
        // The task itself comes from the person the first agent reports to, when there is one.
        let boss = doc.member(doc.member(top?.memberId)?.managerId).flatMap { $0.isAgent ? nil : $0.id }
        for run in tree {
            guard let from = run.id == top?.id ? boss : tree.first(where: { $0.id == run.parentRunId })?.memberId else { continue }
            let was = fresh ? nil : before.status[run.id]
            if was == nil { add(Packet(id: "\(run.id):task", from: from, to: run.memberId, label: "Task")) }
            if was == .running, run.status != .running {
                add(Packet(id: "\(run.id):answer", from: run.memberId, to: from, label: run.status == .failed ? "Problem" : "Answer", bad: run.status == .failed))
            }
        }
    }

    private func add(_ packet: Packet) { if !packets.contains(where: { $0.id == packet.id }) { packets.append(packet) } }
}

private struct WFFlyingNote: View {
    var label: String
    var bad: Bool
    var from: CGPoint
    var to: CGPoint
    var landed: () -> Void
    @State private var arrived = false

    var body: some View {
        Text(label)
            .font(.ll(.caption2, .bold)).foregroundStyle(bad ? .white : LL.onEmber)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(bad ? Color.red : LL.ember, in: Capsule())
            .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
            .position(arrived ? to : from)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { withAnimation(.easeInOut(duration: 1.1)) { arrived = true } completion: { landed() } }
    }
}
