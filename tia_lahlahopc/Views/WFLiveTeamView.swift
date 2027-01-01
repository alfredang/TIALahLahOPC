import SwiftUI

/// The Live team view of the Tasks page: the team on a floor, laid out like the org chart, with work
/// travelling along the lines as it is handed over and back; then the flow of the task (`WFFlowView`), the
/// answer of the step you pick, and what happened in order. All of it is read from the run records (`WFLive`).
struct WFLiveTeamView: View {
    @Environment(Workforce.self) private var workforce
    /// A task picked from the list; nil follows the newest one.
    @State private var picked: String?

    /// `show` is a task picked in History, to open on it.
    /// `only`: the page is about that one task (a task's own page), so there is no choice of another.
    init(show: String? = nil, only: Bool = false) {
        _picked = State(initialValue: show)
        self.only = only
    }
    private var only = false

    /// A step picked in this task; nil shows whoever is working, then the answer.
    @State private var chosen: String?
    @State private var reporting: WFRun?
    @State private var width: CGFloat = 0

    var body: some View {
        let store = workforce.store
        let tops = store.topLevelRuns.enumerated().filter { $0.offset < 12 || $0.element.id == picked }.map(\.element)
        let top = tops.first { $0.id == picked } ?? tops.first
        let tree = top.map { WFLive.tree($0, in: store.runs) } ?? []
        // While someone works, the durations count up.
        TimelineView(.animation(minimumInterval: 1, paused: !tree.contains { $0.status == .running })) { time in
            content(tops, top, tree, time.date)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: tops.first?.id) { if !only { picked = nil; chosen = nil } }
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
                WFLiveDot(on: !live.isEmpty)
                Text(headline(top, tree, live, now)).font(.ll(.callout, .semibold)).accessibilityIdentifier("workforce.live.headline")
                Spacer(minLength: 12)
                if !only, tops.count > 1, let top {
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
            if WFLive.shape(of: top, in: workforce.store.doc).shape == .board {
                WFBoardView(team: top?.teamId)
            } else {
                WFLiveFloor(tree: tree, top: top) { chosen = $0 }
            }
            if let top, let open {
                WFFlowView(top: top, now: now, open: open.id) { chosen = $0 }
                if width < 640 {
                    answer(open, top, tree)
                    log(top)
                } else {
                    // Three parts answer, two parts activity.
                    HStack(alignment: .top, spacing: 12) {
                        answer(open, top, tree)
                        log(top).frame(width: (width - 12) * 0.4)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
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
        ["schedule": "A schedule started it", "job": "A scheduled job started it", "jobnow": "You ran a scheduled job", "webhook": "A webhook started it", "a2a": "Another A2A agent started it", "card": "From the board",
         "telegram": "You asked on Telegram", "whatsapp": "You asked on WhatsApp", "discord": "You asked on Discord", "slack": "You asked on Slack", "matrix": "You asked on Matrix", "mattermost": "You asked on Mattermost", "signal": "You asked on Signal", "review": "Looking back at a task to learn from it"][run.origin]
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
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
    }

    private func answer(_ run: WFRun, _ top: WFRun, _ tree: [WFRun]) -> some View {
        panel("\(name(run.memberId))\(run.id == top.id && top.status == .succeeded ? ": the answer" : "")") {
            Text(Self.short(run.input, 400)).font(.ll(.caption)).foregroundStyle(LL.muted)
            if run.status == .running {
                let parts = tree.filter { $0.parentRunId == run.id }
                Text(parts.contains { $0.status == .running } ? "Waiting for the team…" : parts.isEmpty ? "Working…" : "Checking the answers and putting them together…").font(.ll(.callout)).foregroundStyle(LL.emberInk)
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
        case .done:
            if let from = item.fromId { return Text("\(who) reported back to \(Text(name(from)).bold())") }
            return Text(Self.started(top) == nil ? "\(who) gave you the answer" : "\(who) finished")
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
    /// `back`: the arrow points from `to` to `from`.
    private struct Wire {
        enum State { case quiet, on, back, bad }
        var from: String
        var to: String
        var state = State.quiet
        var back = false
    }

    /// The narrowest slot, a layer, the space above the first, and the middle of a figure.
    static let slot: CGFloat = 88, row: CGFloat = 138, head: CGFloat = 30, mid: CGFloat = 33

    var body: some View {
        let doc = workforce.store.doc, runs = workforce.store.runs
        let (shape, team) = WFLive.shape(of: top, in: doc)
        let plan = shape == .chart ? WFLive.floorPlan(doc.members, shown: WFLive.onFloor(doc, involved: Set(tree.map(\.memberId)))) : WFFloorPlan()
        // A ring or a circle: the team's members, and whoever else took part.
        var seenIDs = Set<String>()
        let circled = shape == .chart ? [] : (team.memberIds + tree.map(\.memberId)).filter { doc.member($0) != nil && seenIDs.insert($0).inserted }
        let lead: String? = if case .ring(let id) = shape { id } else { nil }
        let unit = WFLive.ring(circled, lead: lead)
        let radius = max(150, min(300, CGFloat(circled.count) * 96 / (2 * .pi)))
        let slot = shape == .chart ? max(Self.slot, min(230, width / CGFloat(max(1, plan.slots)))) : 132
        let inner = shape == .chart ? max(width, slot * CGFloat(plan.slots)) : max(width, 2 * radius + 300)
        let left = (inner - slot * CGFloat(plan.slots)) / 2
        let height = shape == .chart ? Self.head + CGFloat(plan.layers) * Self.row : 2 * radius + Self.row + Self.head
        let at: [String: CGPoint] = shape == .chart
            ? Dictionary(uniqueKeysWithValues: plan.spots.map { ($0.memberId, CGPoint(x: left + $0.x * slot, y: Self.head + CGFloat($0.layer) * Self.row)) })
            : unit.mapValues { CGPoint(x: inner / 2 + $0.x * radius, y: Self.head + radius + $0.y * radius) }
        let quiet: [(String, String)] = shape == .chart ? plan.spots.compactMap { spot in spot.managerId.map { ($0, spot.memberId) } }
            : lead.map { lead in circled.filter { $0 != lead }.map { (lead, $0) } } ?? []
        let standing = shape == .chart ? plan.spots.map(\.memberId) : circled
        ScrollView(.horizontal) {
            ZStack(alignment: .topLeading) {
                if shape == .circle {
                    Circle().strokeBorder(LL.hairlineStrong, style: StrokeStyle(lineWidth: 2, dash: [4, 6]))
                        .frame(width: 2 * radius, height: 2 * radius).position(x: inner / 2, y: Self.head + radius + Self.mid)
                }
                wires(quiet, at, chart: shape == .chart)
                ForEach(standing, id: \.self) { id in
                    if let member = doc.member(id), let point = at[id] {
                        figure(member, WFLive.status(of: member.id, tree: tree, runs: runs), doc)
                            .frame(width: min(slot - 4, 150))
                            .overlay(alignment: .top) { bubble(member, runs, beside: point.x + 220 < inner) }
                            .position(x: point.x, y: point.y + 55)
                            // What an agent says lies over its neighbours.
                            .zIndex(tree.contains { $0.memberId == member.id && $0.status == .running } ? 1 : 0)
                    }
                }
                ForEach(packets) { packet in
                    if let from = at[packet.from], let to = at[packet.to] {
                        WFFlyingNote(label: packet.label, bad: packet.bad, from: CGPoint(x: from.x, y: from.y + Self.mid), to: CGPoint(x: to.x, y: to.y + Self.mid)) {
                            packets.removeAll { $0.id == packet.id }
                        }
                        .zIndex(2)
                    }
                }
            }
            .frame(width: inner, height: height)
        }
        .defaultScrollAnchor(.center)
        .frame(height: height)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
        .onChange(of: tree.map { "\($0.id)\($0.status.rawValue)" }, initial: true) { launch(doc) }
        .accessibilityIdentifier("workforce.live.floor")
    }

    /// The org chart's lines, plus any two members who talked without being next to each other on it.
    private func wires(_ quiet: [(String, String)], _ at: [String: CGPoint], chart: Bool) -> some View {
        var lines: [String: Wire] = [:]
        for (from, to) in quiet { lines["\(from)>\(to)"] = Wire(from: from, to: to) }
        for run in tree {
            guard let from = tree.first(where: { $0.id == run.parentRunId })?.memberId, from != run.memberId, at[from] != nil, at[run.memberId] != nil else { continue }
            let back = "\(run.memberId)>\(from)", key = lines[back] == nil ? "\(from)>\(run.memberId)" : back
            var wire = lines[key] ?? Wire(from: from, to: run.memberId)
            // Work going out runs towards the member; once it has answered, the line points back to whoever asked.
            if wire.state != .on {
                wire.state = run.status == .running ? .on : run.status == .failed ? .bad : .back
                wire.back = (run.status == .running) == (wire.from != from)
            }
            lines[key] = wire
        }
        func rank(_ wire: Wire) -> Int { wire.state == .quiet ? 0 : wire.state == .on ? 2 : 1 }
        let all = lines.values.sorted { rank($0) < rank($1) }
        // Work flows along the line it was handed over on.
        return TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !all.contains { $0.state == .on })) { time in
            let phase = reduceMotion ? 0 : -16 * (time.date.timeIntervalSinceReferenceDate / 0.6).truncatingRemainder(dividingBy: 1)
            Canvas { context, _ in
                for wire in all {
                    guard let a = at[wire.back ? wire.to : wire.from], let b = at[wire.back ? wire.from : wire.to] else { continue }
                    let start = CGPoint(x: a.x, y: a.y + Self.mid), end = CGPoint(x: b.x, y: b.y + Self.mid)
                    let tint = switch wire.state {
                    case .quiet: LL.hairlineStrong
                    case .on: LL.ember
                    case .back: WFMark.good
                    case .bad: LL.danger
                    }
                    context.stroke(Path { $0.move(to: start); $0.addLine(to: end) }, with: .color(tint),
                                   style: wire.state == .quiet ? StrokeStyle(lineWidth: 2, dash: [4, 6]) : StrokeStyle(lineWidth: 3, dash: wire.state == .on ? [8, 8] : [], dashPhase: phase))
                    guard wire.state != .quiet else { continue }
                    // An arrowhead pointing where the work or the answer goes, just under the upper one's name.
                    let drop = abs(end.y - start.y), below = !chart || drop < Self.row / 2 ? 0.5 : (Self.row - Self.mid - 10) / drop
                    let part = start.y <= end.y ? below : 1 - below
                    var head = context
                    head.translateBy(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part)
                    head.rotate(by: .radians(atan2(end.y - start.y, end.x - start.x)))
                    head.fill(Path { $0.move(to: CGPoint(x: 9, y: 0)); $0.addLine(to: CGPoint(x: -6, y: -8)); $0.addLine(to: CGPoint(x: -6, y: 8)); $0.closeSubpath() }, with: .color(tint))
                }
            }
        }
    }

    /// What a working agent is doing, in a speech bubble beside its head.
    @ViewBuilder
    private func bubble(_ member: WFMember, _ runs: [WFRun], beside: Bool) -> some View {
        let status = WFLive.status(of: member.id, tree: tree, runs: runs)
        if status.state == .thinking, let run = tree.first(where: { $0.id == status.runId }) ?? workforce.store.run(status.runId) {
            let shape = UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: beside ? 2 : 10, bottomTrailingRadius: beside ? 10 : 2, topTrailingRadius: 10)
            // After a hand-off the answer is back, and the one who asked reads it.
            let answered = run.steps.last?.kind == .handoff ? tree.last { $0.parentRunId == run.id && $0.status != .running } : nil
            Text(answered.map { WFLiveTeamView.short("checking \(workforce.store.doc.member($0.memberId)?.displayName ?? "the")'s answer", 30) }
                 ?? WFLiveTeamView.short(run.steps.last.map { WFLiveTeamView.tools[$0.title] ?? $0.title } ?? run.input, 26))
                .font(.ll(.caption2, .medium)).lineLimit(1).fixedSize()
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(LL.panel, in: shape).overlay(shape.strokeBorder(LL.hairlineStrong))
                .shadow(color: .black.opacity(0.12), radius: 7, y: 4)
                .frame(width: 0, alignment: beside ? .leading : .trailing)
                .offset(x: beside ? 26 : -26, y: -12)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    private func figure(_ member: WFMember, _ status: WFLiveStatus, _ doc: WorkforceDoc) -> some View {
        let mine = tree.first { $0.id == status.runId }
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
                    WFFaceView(member, in: doc, state: status.state, still: false)
                }
                .frame(width: 66, height: 66)
                .overlay(alignment: .bottomTrailing) {
                    if status.state == .done || status.state == .failed {
                        Image(systemName: status.state == .done ? "checkmark" : "exclamationmark").font(.system(size: 11, weight: .black)).foregroundStyle(.white)
                            .frame(width: 21, height: 21).background(status.state == .done ? WFMark.good : WFMark.bad, in: Circle())
                            .padding(.bottom, 4)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? nil : .spring(duration: 0.35), value: status.state)
                VStack(spacing: 1) {
                    Text(member.displayName).font(.ll(.footnote, .semibold)).lineLimit(1)
                    Text(member.role.isEmpty ? (member.isAgent ? "AI agent" : "Human") : member.role).font(.ll(.caption2)).foregroundStyle(LL.muted).lineLimit(1)
                    Text(chip).font(.ll(.caption2, .bold)).foregroundStyle(status.state == .thinking ? LL.onEmber : tint).lineLimit(1)
                        .padding(.horizontal, 8).padding(.vertical, 1.5)
                        .background(status.state == .thinking ? LL.ember : status.state == .waiting ? LL.emberSoft : .clear, in: Capsule())
                        .overlay(Capsule().strokeBorder(status.state == .idle ? LL.hairlineStrong : status.state == .thinking || status.state == .waiting ? LL.ember : tint))
                        .padding(.top, 1)
                }
                // The lines between the figures pass behind the names.
                .padding(.horizontal, 4)
                .background(LL.panel)
            }
            .frame(height: 118, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
        let boss = top.flatMap { WFLive.boss(of: $0, in: doc) }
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

/// A note on its way from one member to another: it fades in, travels and fades out.
private struct WFFlyingNote: View {
    var label: String
    var bad: Bool
    var from: CGPoint
    var to: CGPoint
    var landed: () -> Void
    /// An answer goes slower, so its way back is seen.
    private var seconds: Double { label == "Task" ? 1.1 : 1.7 }
    @State private var arrived = false
    @State private var shown = false

    var body: some View {
        Text(label)
            .font(.ll(.caption2, .bold)).foregroundStyle(LL.ink)
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background(LL.panel, in: Capsule())
            .overlay(Capsule().strokeBorder(bad ? LL.danger : label == "Answer" ? WFMark.good : LL.ember, lineWidth: 2))
            .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
            .opacity(shown ? 1 : 0)
            .position(arrived ? to : from)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(.linear(duration: 0.13)) { shown = true }
                withAnimation(.easeInOut(duration: seconds)) { arrived = true } completion: { landed() }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(Int(seconds * 1000) - 130))
                withAnimation(.linear(duration: 0.13)) { shown = false }
            }
    }
}

enum WFMark {
    static let good = Color(red: 0.18, green: 0.49, blue: 0.31), bad = Color(red: 0.70, green: 0.15, blue: 0.12)
}

/// The dot before the headline: a green pulse while the team works.
private struct WFLiveDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var on: Bool
    private static let green = Color(red: 0.18, green: 0.545, blue: 0.34)

    var body: some View {
        Circle().fill(on ? Self.green : LL.hairlineStrong).frame(width: 9, height: 9)
            .background {
                if on, !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { time in
                        let part = min(1, (time.date.timeIntervalSinceReferenceDate / 1.8).truncatingRemainder(dividingBy: 1) / 0.7)
                        Circle().fill(Self.green.opacity(0.6 * (1 - part))).frame(width: 9 + 16 * part, height: 9 + 16 * part)
                    }
                }
            }
            .accessibilityHidden(true)
    }
}
