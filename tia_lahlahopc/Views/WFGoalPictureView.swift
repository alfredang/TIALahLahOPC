import SwiftUI

/// The loop picture on CEO Goals (spec section 36): how agents reach a goal for the CEO. An agent recommends actions, the
/// CEO approves, the agent acts, the CEO reviews and gives the next actions, until the goal is reached. It plays an example,
/// or follows the loop of the goal that is open. What it says is in `WFGoalPicture`; this file only draws, with the same
/// two layouts as LahLah OPC (src/workforce/GoalPicture.tsx).
struct WFGoalPictureView: View {
    /// The goal that is open on the page.
    var goal: PlannerItem?

    @Environment(Workforce.self) private var workforce
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("ceoGoal.picture") private var shown = true
    /// Play and Pause as pressed; nil follows the system's reduced motion setting.
    @State private var pausedByHand: Bool?
    /// The picture's clock: what had passed when it last stopped, and since when it goes again.
    @State private var passed = 0.0
    @State private var since: Date? = Date()
    @State private var width: CGFloat = 0

    private struct Layout {
        var size: CGSize
        var stops: [CGRect]
        var say: CGRect
        var next: CGPoint
        /// Where the line from Approve to Act runs.
        var down: CGFloat
    }
    /// The ring is at the right with the way in and the way out at its left; on a narrow page they are above and below it.
    private static let wide = Layout(size: CGSize(width: 930, height: 268), stops: [
        CGRect(x: 2, y: 4, width: 166, height: 68), CGRect(x: 212, y: 4, width: 212, height: 68), CGRect(x: 716, y: 4, width: 212, height: 68),
        CGRect(x: 716, y: 196, width: 212, height: 68), CGRect(x: 212, y: 196, width: 212, height: 68), CGRect(x: 2, y: 196, width: 166, height: 68),
    ], say: CGRect(x: 440, y: 82, width: 262, height: 104), next: CGPoint(x: 318, y: 134), down: 822)
    private static let narrow = Layout(size: CGSize(width: 440, height: 462), stops: [
        CGRect(x: 2, y: 4, width: 200, height: 56), CGRect(x: 2, y: 96, width: 200, height: 68), CGRect(x: 238, y: 96, width: 200, height: 68),
        CGRect(x: 238, y: 298, width: 200, height: 68), CGRect(x: 2, y: 298, width: 200, height: 68), CGRect(x: 2, y: 402, width: 200, height: 56),
    ], say: CGRect(x: 108, y: 176, width: 280, height: 110), next: CGPoint(x: 52, y: 231), down: 400)

    private var paused: Bool { pausedByHand ?? reduceMotion }
    private var loop: WFGoalLoop? { goal.flatMap { workforce.store.doc.goalLoop(WFGoalsList.key($0)) } }

    var body: some View {
        let live = WFGoalPicture.live(loop)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("How agents reach a goal").font(.ll(size: 14, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1).fixedSize()
                if shown {
                    Text(live == nil ? "Example" : goal?.title ?? "").font(.ll(size: 12, weight: .semibold)).foregroundStyle(LL.ink).lineLimit(1)
                        .padding(.horizontal, 8).padding(.vertical, 2).background(LL.select, in: Capsule())
                }
                Spacer(minLength: 8)
                if shown {
                    Button(action: { setPaused(!paused) }) { Label(paused ? "Play" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") }
                        .llButton().accessibilityIdentifier("ceoGoal.picture.pause")
                }
                Button(action: { shown.toggle() }) { Label(shown ? "Hide" : "Show", systemImage: shown ? "eye.slash" : "eye") }
                    .llButton().accessibilityIdentifier("ceoGoal.picture.show")
            }
            if shown { stage(live) }
        }
        .padding(14)
        .background(LL.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
        .onAppear { if paused { since = nil } }
        .onChange(of: reduceMotion) { if pausedByHand == nil { run(!paused) } }
    }

    private func setPaused(_ on: Bool) { pausedByHand = on; run(!on) }
    private func run(_ on: Bool) {
        if let since { passed += Date().timeIntervalSince(since) }
        since = on ? Date() : nil
    }

    private func stage(_ live: WFGoalPicture?) -> some View {
        let layout = width > 0 && width < 760 ? Self.narrow : Self.wide
        let scale = width > 0 ? min(1, width / layout.size.width) : 1
        // The clear box takes the column's width and is what is measured: the drawing lies over it and never widens the page.
        return Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: layout.size.height * scale)
            .background(GeometryReader { box in
                Color.clear.onAppear { width = box.size.width }.onChange(of: box.size.width) { _, now in width = now }
            })
            .overlay(alignment: .top) {
                // With reduced motion the example only steps from beat to beat.
                TimelineView(.animation(minimumInterval: reduceMotion ? 0.5 : 1 / 30, paused: paused || (reduceMotion && live != nil))) { time in
                    let clock = passed + (since.map { max(0, time.date.timeIntervalSince($0)) } ?? 0)
                    drawing(layout, live, clock)
                }
                .frame(width: layout.size.width, height: layout.size.height)
                .scaleEffect(scale, anchor: .top)
                .frame(width: layout.size.width * scale, height: layout.size.height * scale, alignment: .top)
            }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A loop. The CEO sets a goal. An agent evaluates it and recommends actions, the CEO approves, the agent takes the actions, and the CEO reviews the results and gives the next actions. The loop goes round until the goal is reached.")
        .accessibilityIdentifier("ceoGoal.picture")
    }

    private func drawing(_ layout: Layout, _ live: WFGoalPicture?, _ clock: Double) -> some View {
        let beats = WFGoalPicture.example, beat = Int(clock / WFGoalPicture.beatSeconds) % beats.count
        let now = live ?? beats[beat]
        let inBeat = clock.truncatingRemainder(dividingBy: WFGoalPicture.beatSeconds)
        // The line the dot runs along leads to the present stop. A loop is followed along it only while its agent works.
        let from: Int? = live == nil ? (beat > 0 ? beats[beat - 1].stop : nil) : live?.mark == .working ? now.stop - 1 : nil
        let active = from.flatMap { start in WFGoalPicture.lines.first { $0 == .init(from: start, to: now.stop) } }
        let part = reduceMotion ? 1 : live == nil ? min(1, inBeat / 0.9) : clock.truncatingRemainder(dividingBy: 1.8) / 1.8
        let run = (1 - cos(part * .pi)) / 2
        // The stop lights up, and the words appear, as the dot arrives.
        let arrived = live != nil || reduceMotion || active == nil || inBeat > 0.7
        let lit = arrived ? now.stop : from ?? now.stop
        let said = live != nil || reduceMotion ? 1 : min(1, max(0, (inBeat - (active == nil ? 0 : 0.65)) / 0.35))
        let pulse = live?.mark == .waiting && !reduceMotion ? (1 - cos(clock / 1.8 * 2 * .pi)) / 2 : 0
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for line in WFGoalPicture.lines {
                    let (a, b) = ends(layout, line)
                    context.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(LL.hairlineStrong), lineWidth: 2)
                    context.fill(tip(a, b), with: .color(line == active ? LL.ember : LL.hairlineStrong))
                }
                guard let active else { return }
                let (a, b) = ends(layout, active)
                let dot = CGPoint(x: a.x + (b.x - a.x) * run, y: a.y + (b.y - a.y) * run)
                context.stroke(Path { $0.move(to: a); $0.addLine(to: dot) }, with: .color(LL.ember), lineWidth: 3)
                if part < 1, !reduceMotion {
                    let circle = Path(ellipseIn: CGRect(x: dot.x - 8, y: dot.y - 8, width: 16, height: 16))
                    context.fill(circle, with: .color(LL.ember))
                    context.stroke(circle, with: .color(LL.card), lineWidth: 2.5)
                }
            }
            nextActions(lit: active == .init(from: 4, to: 1)).position(layout.next)
            ForEach(Array(WFGoalPicture.stops.enumerated()), id: \.offset) { index, stop in
                let box = layout.stops[index]
                stopView(stop, mark: index == lit ? live?.mark ?? (index == 5 ? .reached : .working) : nil, pulse: index == lit ? pulse : 0)
                    .frame(width: box.width, height: box.height).position(x: box.midX, y: box.midY)
            }
            VStack(spacing: 5) {
                Text("\(now.agentSpeaks ? agent?.displayName ?? "Agent" : "You, the CEO") · Round \(now.round)").font(.ll(size: 12, weight: .bold)).foregroundStyle(LL.emberInk)
                Text(now.text).font(.ll(size: 15, weight: .semibold)).foregroundStyle(LL.ink).multilineTextAlignment(.center)
            }
            .opacity(said).offset(y: 6 * (1 - said))
            .frame(width: layout.say.width, height: layout.say.height).position(x: layout.say.midX, y: layout.say.midY)
        }
    }

    private func nextActions(lit: Bool) -> some View {
        Text(WFGoalPicture.nextActions).font(.ll(size: 12, weight: .semibold)).foregroundStyle(LL.ink).fixedSize()
            .padding(.horizontal, 10).frame(height: 26)
            .background { Capsule().fill(LL.card); if lit { Capsule().fill(LL.emberSoft) } }
            .overlay(Capsule().strokeBorder(lit ? LL.ember : LL.hairlineStrong))
    }

    private func stopView(_ stop: WFGoalPicture.Stop, mark: WFGoalPicture.Mark?, pulse: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        let colour = mark == .failed ? LL.danger : mark == .reached ? LL.ok : LL.ember
        return HStack(spacing: 9) {
            face(agent: stop.isAgent)
            VStack(alignment: .leading, spacing: 1) {
                Text(stop.title).font(.ll(size: 13.5, weight: .bold)).foregroundStyle(LL.ink)
                Text(stop.line).font(.ll(size: 12)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background { shape.fill(LL.card); if mark != nil { shape.fill(colour.opacity(0.14)) } }
        .overlay(shape.strokeBorder(mark == nil ? LL.hairlineStrong : colour, lineWidth: mark == nil ? 1.5 : 3))
        .overlay(shape.inset(by: -5 * pulse).stroke(LL.ember.opacity(pulse * 0.45), lineWidth: 4))
    }

    @ViewBuilder private func face(agent isAgent: Bool) -> some View {
        if isAgent {
            if let agent { WFAvatar(member: agent, size: 36) } else { WFFaceView(face: .robot(0), headOnly: true).frame(width: 36, height: 36) }
        } else if let ceo = workforce.store.doc.ceo { WFAvatar(member: ceo, size: 36) } else { WFPersonView().frame(width: 36, height: 36) }
    }

    /// The loop's own agent, else the coordinator, else the first agent.
    private var agent: WFMember? {
        let doc = workforce.store.doc
        return loop.flatMap { doc.member($0.agent) } ?? doc.coordinator ?? doc.members.first(where: \.isAgent)
    }

    /// The straight line between two stops, edge to edge.
    private func ends(_ layout: Layout, _ line: WFGoalPicture.Line) -> (CGPoint, CGPoint) {
        let a = layout.stops[line.from], b = layout.stops[line.to]
        if a.minY == b.minY {
            let right = b.minX > a.minX
            return (CGPoint(x: right ? a.maxX : a.minX, y: a.midY), CGPoint(x: right ? b.minX : b.maxX, y: a.midY))
        }
        let down = b.minY > a.minY
        let x = line == .init(from: 4, to: 1) ? layout.next.x : line == .init(from: 2, to: 3) ? layout.down : a.midX
        return (CGPoint(x: x, y: down ? a.maxY : a.minY), CGPoint(x: x, y: down ? b.minY : b.maxY))
    }

    private func tip(_ a: CGPoint, _ b: CGPoint) -> Path {
        let dx: CGFloat = b.x == a.x ? 0 : b.x > a.x ? 1 : -1, dy: CGFloat = b.y == a.y ? 0 : b.y > a.y ? 1 : -1
        let back = CGPoint(x: b.x - dx * 9, y: b.y - dy * 9)
        return Path { p in
            p.move(to: b)
            p.addLine(to: CGPoint(x: back.x - dy * 5, y: back.y - dx * 5))
            p.addLine(to: CGPoint(x: back.x + dy * 5, y: back.y + dx * 5))
            p.closeSubpath()
        }
    }
}
