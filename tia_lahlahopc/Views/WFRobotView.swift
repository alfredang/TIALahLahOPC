import SwiftUI

/// The drawn team: one robot per agent, told apart by colour, head, antenna and eyes, and a person for a
/// human. The look comes from the member's place in the team, so an agent keeps it. The same drawing and
/// the same movement as LahLah OPC (src/workforce/Robot.tsx and the "Live team" part of its styles.css):
/// every robot bobs and blinks; a working one bobs faster and types at its desk with its antenna lit.
struct WFRobotView: View {
    var index: Int
    var state: WFLiveStatus.State
    /// A picture of the robot, not a moving one.
    var still = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    private var reduceMotion: Bool { reducesMotion || still }
    /// When the desk came out, so it slides in.
    @State private var seatedAt = Date.distantPast

    private static let colours: [UInt32] = [0xC9603A, 0x2F7F7C, 0x2F62C9, 0xB5820F, 0xA8327A, 0x5B52C8, 0x3F8A4A, 0x8A5A2B]
    private static let glow = Color(red: 0.5, green: 0.95, blue: 0.9)
    private static let dark = Color(red: 0.13, green: 0.125, blue: 0.11)
    private static let paper = Color(red: 0.98, green: 0.976, blue: 0.96)

    var body: some View {
        TimelineView(.animation(minimumInterval: state == .thinking ? 1 / 30 : 1 / 15, paused: reduceMotion)) { time in
            Canvas { context, size in
                let scale = min(size.width / 140, size.height / 150)
                context.translateBy(x: (size.width - 140 * scale) / 2, y: (size.height - 150 * scale) / 2)
                context.scaleBy(x: scale, y: scale)
                // Each robot is a little out of step with the next.
                draw(&context, reduceMotion ? nil : time.date.timeIntervalSinceReferenceDate + Double(index) * 0.7,
                     desk: reduceMotion ? 1 : min(1, max(0, time.date.timeIntervalSince(seatedAt) / 0.35)))
            }
        }
        .saturation(state == .idle && !still ? 0.6 : 1)
        .onChange(of: state == .thinking) { _, working in if working { seatedAt = Date() } }
        .accessibilityHidden(true)
    }

    /// 0 at the start and end of each period, 1 in the middle: CSS's ease-in-out there and back.
    private static func swing(_ t: Double, _ period: Double) -> Double { (1 - cos(t / period * 2 * .pi)) / 2 }
    private static func part(_ t: Double, _ period: Double) -> Double { (t / period).truncatingRemainder(dividingBy: 1) }

    /// `t` is nil when nothing should move.
    private func draw(_ context: inout GraphicsContext, _ t: Double?, desk: Double) {
        let working = state == .thinking
        let hex = Self.colours[index % Self.colours.count]
        let colour = GraphicsContext.Shading.color(Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255))
        let dark = GraphicsContext.Shading.color(Self.dark), glow = GraphicsContext.Shading.color(Self.glow)
        let edge = GraphicsContext.Shading.color(Self.dark.opacity(0.45))
        func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> Path { Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r) }
        func dot(_ x: Double, _ y: Double, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
        func body(_ context: GraphicsContext, _ path: Path) { context.fill(path, with: colour); context.stroke(path, with: edge, lineWidth: 2) }
        func line(_ context: GraphicsContext, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
            context.stroke(Path { $0.move(to: CGPoint(x: x1, y: y1)); $0.addLine(to: CGPoint(x: x2, y: y2)) }, with: dark, lineWidth: 3)
        }

        context.fill(Path(ellipseIn: CGRect(x: 34, y: 137, width: 72, height: 12)), with: .color(.black.opacity(0.14)))
        var robot = context
        robot.translateBy(x: 0, y: t.map { -4 * Self.swing($0, working ? 1.1 : 3.2) } ?? 0)
        robot.fill(rect(58, 122, 9, 16, 4), with: dark)
        robot.fill(rect(73, 122, 9, 16, 4), with: dark)
        body(robot, rect(40, 78, 60, 48, 15))
        robot.fill(rect(53, 90, 34, 22, 6), with: .color(Self.paper.opacity(0.9)))
        robot.fill(dot(62, 101, 3.5), with: .color(state == .failed ? .red : Color(red: 0.18, green: 0.44, blue: 0.43)))
        robot.fill(rect(68, 98, 13, 2.5, 1), with: .color(.gray.opacity(0.5)))
        robot.fill(rect(68, 103, 9, 2.5, 1), with: .color(.gray.opacity(0.5)))
        for left in [true, false] {
            var arm = robot
            let shoulder = CGPoint(x: left ? 31.5 : 108.5, y: 86)
            arm.translateBy(x: shoulder.x, y: shoulder.y)
            if working {
                let beat = t.map { Self.swing($0 + (left ? 0 : 0.12), 0.24) } ?? 0.5
                arm.rotate(by: .degrees(left ? -48 + 10 * beat : 40 + 12 * beat))
            }
            arm.translateBy(x: -shoulder.x, y: -shoulder.y)
            body(arm, rect(left ? 24 : 101, 82, 15, 32, 7.5))
            arm.fill(dot(shoulder.x, 116, 6), with: dark)
        }
        // The antenna lights up while the agent works.
        func tip(_ x: Double, _ y: Double) {
            guard working else { return body(robot, dot(x, y, 5)) }
            let light = t.map { Self.swing($0, 0.9) } ?? 0
            robot.fill(dot(x, y, 5), with: .color(Color(red: 1, green: 0.82 + 0.18 * light, blue: 0.4 + 0.6 * light)))
            robot.stroke(dot(x, y, 5), with: edge, lineWidth: 2)
        }
        if index % 3 == 1 {
            line(robot, 58, 22, 50, 5); line(robot, 82, 22, 90, 5)
            tip(50, 5); tip(90, 5)
        } else {
            line(robot, 70, 18, 70, 6)
            tip(70, 6)
        }
        robot.fill(rect(29, 38, 8, 16, 3), with: dark)
        robot.fill(rect(103, 38, 8, 16, 3), with: dark)
        switch index % 5 {
        case 0: body(robot, Path(ellipseIn: CGRect(x: 35, y: 16, width: 70, height: 60)))
        case 1: body(robot, rect(36, 18, 68, 56, 14))
        case 2: body(robot, Path(roundedRect: CGRect(x: 34, y: 12, width: 72, height: 60), cornerRadii: .init(topLeading: 34, bottomLeading: 2, bottomTrailing: 2, topTrailing: 34)))
        case 3: body(robot, Path { p in p.addLines([(70, 14), (102, 30), (102, 62), (70, 78), (38, 62), (38, 30)].map { CGPoint(x: $0.0, y: $0.1) }); p.closeSubpath() })
        default: body(robot, rect(42, 12, 56, 62, 24))
        }
        robot.fill(rect(45, 31, 50, 30, 13), with: dark)
        if state == .done {
            for x in [54.0, 74.0] {
                robot.stroke(Path { $0.move(to: CGPoint(x: x, y: 47)); $0.addQuadCurve(to: CGPoint(x: x + 12, y: 47), control: CGPoint(x: x + 6, y: 39)) },
                             with: glow, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        } else {
            // A blink in the last part of every 4.6 seconds.
            var eyes = robot
            let blink = t.map { Self.part($0, 4.6) } ?? 0
            let open = blink < 0.92 ? 1 : blink < 0.95 ? 1 - 0.9 * (blink - 0.92) / 0.03 : 0.1 + 0.9 * (blink - 0.95) / 0.05
            eyes.translateBy(x: 0, y: 45 * (1 - open))
            eyes.scaleBy(x: 1, y: open)
            switch index % 4 {
            case 0: eyes.fill(dot(59, 45, 6.5), with: glow); eyes.fill(dot(81, 45, 6.5), with: glow)
            case 1: eyes.fill(rect(51, 41, 38, 9, 4.5), with: glow)
            case 2: eyes.fill(rect(55, 40, 9, 9, 2), with: glow); eyes.fill(rect(76, 40, 9, 9, 2), with: glow)
            default: eyes.fill(dot(70, 45, 9), with: glow)
            }
        }
        guard working else { return }
        var table = context
        table.opacity = desk
        table.translateBy(x: 0, y: 10 * (1 - desk))
        table.fill(Path { p in p.addLines([(30, 130), (110, 130), (116, 140), (24, 140)].map { CGPoint(x: $0.0, y: $0.1) }); p.closeSubpath() }, with: .color(Color(white: 0.36)))
        table.fill(rect(42, 104, 56, 27, 3), with: dark)
        // The screen flickers and its lines are typed.
        let flicker = t.map { Self.part($0, 0.5) } ?? 0
        table.fill(rect(45, 107, 50, 21, 2), with: dark)
        table.fill(rect(45, 107, 50, 21, 2), with: .color(Self.glow.opacity(flicker < 0.3 ? 1 : flicker < 0.6 ? 0.75 : flicker < 0.85 ? 0.85 : 1)))
        for (row, width) in [22.0, 34.0, 16.0].enumerated() {
            let grown = t.map { width * (0.35 + 0.65 * abs(sin($0 * 1.7 + Double(row)))) } ?? width
            table.fill(rect(49, 111 + Double(row) * 5, grown, 2.5, 1), with: .color(Self.dark.opacity(0.55)))
        }
    }
}

struct WFPersonView: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 100, size.height / 107)
            context.translateBy(x: (size.width - 100 * scale) / 2, y: (size.height - 107 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            let disc = Path(ellipseIn: CGRect(x: 4, y: 6, width: 92, height: 92)), dark = Color(red: 0.13, green: 0.125, blue: 0.11)
            context.fill(disc, with: .color(Color(red: 0.965, green: 0.933, blue: 0.867)))
            var inside = context
            inside.clip(to: disc)
            inside.fill(Path(ellipseIn: CGRect(x: 19, y: 66, width: 62, height: 60)), with: .color(Color(red: 0.18, green: 0.44, blue: 0.43)))
            context.fill(Path(ellipseIn: CGRect(x: 33, y: 27, width: 34, height: 34)), with: .color(Color(red: 0.91, green: 0.725, blue: 0.56)))
            context.fill(Path { p in
                p.move(to: CGPoint(x: 33, y: 42))
                p.addQuadCurve(to: CGPoint(x: 51, y: 23), control: CGPoint(x: 35, y: 22))
                p.addQuadCurve(to: CGPoint(x: 68, y: 40), control: CGPoint(x: 67, y: 23))
                p.addQuadCurve(to: CGPoint(x: 52, y: 31), control: CGPoint(x: 62, y: 32))
                p.addQuadCurve(to: CGPoint(x: 33, y: 42), control: CGPoint(x: 42, y: 37))
            }, with: .color(dark))
            for x in [44.0, 56.0] { context.fill(Path(ellipseIn: CGRect(x: x - 2, y: 44, width: 4, height: 4)), with: .color(dark)) }
            context.stroke(Path { $0.move(to: CGPoint(x: 45, y: 53)); $0.addQuadCurve(to: CGPoint(x: 55, y: 53), control: CGPoint(x: 50, y: 57)) },
                           with: .color(Color(red: 0.48, green: 0.23, blue: 0.13)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            context.stroke(disc, with: .color(.gray.opacity(0.35)), lineWidth: 2)
        }
        .accessibilityHidden(true)
    }
}
