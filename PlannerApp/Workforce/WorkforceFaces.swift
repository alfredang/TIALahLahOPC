import SwiftUI
import ImageIO

/// The drawn team: one robot per agent, told apart by colour, head, antenna and eyes, and a person for a
/// human. The look comes from the member's place in the team, so an agent keeps it. The same drawing and
/// the same movement as LahLah OPC (src/workforce/Robot.tsx and the "Live team" part of its styles.css):
/// every robot bobs and blinks; a working one bobs faster and types at its desk with its antenna lit.
struct WFRobotView: View {
    var index: Int
    var state: WFLiveStatus.State
    /// A picture of the robot, not a moving one.
    var still = false
    /// The head alone, for a small avatar.
    var headOnly = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    private var reduceMotion: Bool { reducesMotion || still }
    /// When the desk came out, so it slides in.
    @State private var seatedAt = Date.distantPast

    private static let colours = WFFace.robotColours
    private static let glow = Color(red: 0.5, green: 0.95, blue: 0.9)
    private static let dark = Color(red: 0.13, green: 0.125, blue: 0.11)
    private static let paper = Color(red: 0.98, green: 0.976, blue: 0.96)

    var body: some View {
        TimelineView(.animation(minimumInterval: state == .thinking ? 1 / 30 : 1 / 15, paused: reduceMotion)) { time in
            Canvas { context, size in
                if headOnly {
                    // The head with its antennas and ears sits in x 24…116, y 0…80.
                    let scale = min(size.width / 96, size.height / 84)
                    context.translateBy(x: (size.width - 96 * scale) / 2, y: (size.height - 84 * scale) / 2)
                    context.scaleBy(x: scale, y: scale)
                    context.clip(to: Path(CGRect(x: 0, y: 0, width: 96, height: 84)))
                    context.translateBy(x: -22, y: 3)
                } else {
                    let scale = min(size.width / 140, size.height / 150)
                    context.translateBy(x: (size.width - 140 * scale) / 2, y: (size.height - 150 * scale) / 2)
                    context.scaleBy(x: scale, y: scale)
                }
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

        if !headOnly { context.fill(Path(ellipseIn: CGRect(x: 34, y: 137, width: 72, height: 12)), with: .color(.black.opacity(0.14))) }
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

/// A person: one of the eight drawings, or their own photo, in a circle.
struct WFPersonView: View {
    var number = 1
    var photo: String?

    private static func colour(_ hex: UInt32) -> Color { Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }

    var body: some View {
        if let photo, let image = WFPhoto.image(photo) {
            GeometryReader { box in
                Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
                    .frame(width: min(box.size.width, box.size.height), height: min(box.size.width, box.size.height))
                    .clipShape(Circle()).overlay(Circle().stroke(.gray.opacity(0.35), lineWidth: 1))
                    .frame(width: box.size.width, height: box.size.height)
            }
            .accessibilityHidden(true)
        } else { drawing }
    }

    private var drawing: some View {
        Canvas { context, size in
            let look = WFFace.peopleColours[(max(1, min(WFFace.people, number)) - 1)]
            let skin = Self.colour(look.skin), hair = Self.colour(look.hair), long = number % 2 == 0
            let scale = min(size.width / 100, size.height / 104)
            context.translateBy(x: (size.width - 100 * scale) / 2, y: (size.height - 104 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            let disc = Path(ellipseIn: CGRect(x: 4, y: 6, width: 92, height: 92)), dark = Color(red: 0.13, green: 0.125, blue: 0.11)
            context.fill(disc, with: .color(Color(red: 0.965, green: 0.933, blue: 0.867)))
            var inside = context
            inside.clip(to: disc)
            if long { inside.fill(Path(roundedRect: CGRect(x: 27, y: 24, width: 46, height: 58), cornerRadius: 21), with: .color(hair)) }
            inside.fill(Path(ellipseIn: CGRect(x: 19, y: 66, width: 62, height: 60)), with: .color(Self.colour(look.top)))
            inside.fill(Path(roundedRect: CGRect(x: 44, y: 56, width: 12, height: 14), cornerRadius: 5), with: .color(skin))
            context.fill(Path(ellipseIn: CGRect(x: 33, y: 27, width: 34, height: 34)), with: .color(skin))
            context.fill(Path { p in
                p.move(to: CGPoint(x: 32, y: 43))
                p.addQuadCurve(to: CGPoint(x: 51, y: 22), control: CGPoint(x: 33, y: 21))
                p.addQuadCurve(to: CGPoint(x: 69, y: 42), control: CGPoint(x: 69, y: 22))
                if long {
                    p.addQuadCurve(to: CGPoint(x: 44, y: 31), control: CGPoint(x: 60, y: 37))
                    p.addQuadCurve(to: CGPoint(x: 32, y: 43), control: CGPoint(x: 37, y: 33))
                } else {
                    p.addQuadCurve(to: CGPoint(x: 52, y: 31), control: CGPoint(x: 62, y: 32))
                    p.addQuadCurve(to: CGPoint(x: 32, y: 43), control: CGPoint(x: 42, y: 37))
                }
            }, with: .color(hair))
            for x in [44.0, 56.0] { context.fill(Path(ellipseIn: CGRect(x: x - 2, y: 44, width: 4, height: 4)), with: .color(dark)) }
            context.stroke(Path { $0.move(to: CGPoint(x: 45, y: 53)); $0.addQuadCurve(to: CGPoint(x: 55, y: 53), control: CGPoint(x: 50, y: 57)) },
                           with: .color(Color(red: 0.48, green: 0.23, blue: 0.13)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            context.stroke(disc, with: .color(.gray.opacity(0.35)), lineWidth: 2)
        }
        .accessibilityHidden(true)
    }
}

/// A member as they are drawn everywhere: the robot or the person they chose.
struct WFFaceView: View {
    var face: WFFace
    var state = WFLiveStatus.State.idle
    var still = true
    /// A robot's head alone.
    var headOnly = false

    init(_ member: WFMember, in doc: WorkforceDoc, state: WFLiveStatus.State = .idle, still: Bool = true, headOnly: Bool = false) {
        (face, self.state, self.still, self.headOnly) = (doc.face(of: member), state, still, headOnly)
    }
    init(face: WFFace, headOnly: Bool = false) { (self.face, self.headOnly) = (face, headOnly) }

    var body: some View {
        switch face {
        case .robot(let index): WFRobotView(index: index, state: state, still: still, headOnly: headOnly)
        case .person(let number): WFPersonView(number: number)
        case .photo(let photo): WFPersonView(photo: photo)
        }
    }
}

/// A person's own picture: cut square, made small, and kept as a JPEG that fits in the team file.
enum WFPhoto {
    private static let cache = NSCache<NSString, CGImage>()

    static func image(_ url: String) -> CGImage? {
        if let known = cache.object(forKey: url as NSString) { return known }
        guard url.hasPrefix(WFFace.photoPrefix), let data = Data(base64Encoded: String(url.dropFirst(WFFace.photoPrefix.count))),
              let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        cache.setObject(image, forKey: url as NSString)
        return image
    }

    /// Nil when the file is not a picture.
    static func dataURL(from data: Data) -> String? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 960]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let side = min(image.width, image.height), size = WFFace.photoSide
        guard side > 0, let square = image.cropping(to: CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.draw(square, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let small = context.makeImage() else { return nil }
        for quality in [0.85, 0.75, 0.65, 0.55, 0.45, 0.35, 0.25, 0.15] {
            let out = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, small, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            if out.length <= WFFace.photoBytes { return WFFace.photoPrefix + (out as Data).base64EncodedString() }
        }
        return nil
    }
}

/// The Avatar part of the member editor.
struct WFAvatarPicker: View {
    @Binding var member: WFMember
    var doc: WorkforceDoc
    @State private var choosing = false
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if member.isAgent {
                        choice("Automatic", chosen: WFFace.number(member.avatar, "robot-", upTo: WFFace.robots) == nil) { member.avatar = "" } label: {
                            Image(systemName: "wand.and.stars").font(.system(size: 18)).foregroundStyle(Theme.secondaryText)
                        }
                        ForEach(1...WFFace.robots, id: \.self) { number in
                            choice("Robot \(number)", chosen: member.avatar == "robot-\(number)") { member.avatar = "robot-\(number)" } label: {
                                WFFaceView(face: .robot(number - 1), headOnly: true)
                            }
                        }
                    } else {
                        if !member.photo.isEmpty {
                            choice("Your photo", chosen: member.avatar == "photo") { member.avatar = "photo" } label: { WFPersonView(photo: member.photo) }
                        }
                        ForEach(1...WFFace.people, id: \.self) { number in
                            let first = number == 1 && member.avatar != "photo" && WFFace.number(member.avatar, "person-", upTo: WFFace.people) == nil
                            choice(WFFace.personName(number), chosen: member.avatar == "person-\(number)" || first) { member.avatar = "person-\(number)" } label: {
                                WFPersonView(number: number)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            if !member.isAgent {
                HStack(spacing: 12) {
                    Button("Use a photo…") { choosing = true }
                    if !member.photo.isEmpty {
                        Button("Remove photo") {
                            member.photo = ""
                            if member.avatar == "photo" { member.avatar = "" }
                        }
                    }
                }
                Text(problem.isEmpty ? "The photo is made small and kept in the team file, so it travels with an export." : problem)
                    .font(.ll(.caption)).foregroundStyle(problem.isEmpty ? Theme.secondaryText : .red)
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), let photo = WFPhoto.dataURL(from: data) else {
                problem = "That file is not a picture this app can read."
                return
            }
            (member.photo, member.avatar, problem) = (photo, "photo", "")
        }
    }

    private func choice<Label: View>(_ name: String, chosen: Bool, pick: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: pick) {
            label().frame(width: 40, height: 40)
                .padding(3)
                .overlay(Circle().stroke(chosen ? Theme.accent : .clear, lineWidth: 2.5))
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
