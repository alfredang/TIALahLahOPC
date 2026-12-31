import Foundation

// Slides, pictures and videos an agent makes (spec section 58): the tools, what they take, and what is worked out
// before anything is drawn. Pure: `WFSlides` writes the deck, and on the Mac `PageRenderer` draws pages and
// `VideoMaker` puts the film together.

enum WFOutputs {
    static let slidesMax = 40, bulletsMax = 8, htmlMax = 500_000
    static let sideMin = 200, sideMax = 2160
    static let scenesMax = 20, sceneMin = 1.0, sceneMax = 15.0, videoMax = 90.0
    static let fps = 30
    /// The last part of a scene fades into the next one.
    static let fade = 0.4
    /// A scene grows from 100% to this much more while it shows.
    static let zoom = 0.04
    static let inlineMax = 10 << 20
    static let noVideo = "This computer cannot make a video."
    static let notDrawn = "The page could not be drawn. Make it simpler."
    static let webmInstead = "This computer cannot make H.264 video, so it is a WebM file."
    static let notOpened = "The app does not open this kind of file. The CEO finds it in the attached folder."

    enum Theme: String, CaseIterable, Sendable { case ember, dark, light }
    struct Slide: Equatable, Sendable {
        var title: String
        var bullets: [String] = []
        var text = ""
        var notes = ""
        /// The name of a picture in what is attached.
        var picture = ""
    }
    struct Deck: Equatable, Sendable {
        var title: String
        var subtitle = ""
        var slides: [Slide]
        var theme = Theme.ember
    }
    struct Page: Equatable, Sendable { var html: String, width: Int, height: Int }
    struct Scene: Equatable, Sendable { var html: String, seconds: Double }
    struct Film: Equatable, Sendable { var scenes: [Scene], width: Int, height: Int }

    enum Kind: String, CaseIterable, Sendable {
        case slides, picture, video

        var ext: String { switch self { case .slides: "pptx"; case .picture: "png"; case .video: "mp4" } }
        var what: String { switch self { case .slides: "deck"; case .picture: "picture"; case .video: "video" } }
        var example: String { switch self { case .slides: "outputs/deck/kopi-kaki.pptx"; case .picture: "outputs/social/post.png"; case .video: "outputs/video/launch.mp4" } }
        var tool: WFToolSpec { switch self { case .slides: slidesTool; case .picture: pictureTool; case .video: videoTool } }
    }

    enum Output: Equatable, Sendable {
        case slides(Deck), picture(Page), video(Film)

        var kind: Kind { switch self { case .slides: .slides; case .picture: .picture; case .video: .video } }
    }

    // MARK: The tools

    private static func side(_ what: String, _ usual: Int) -> JSONValue {
        WFToolSpec.integer("\(what) in pixels, \(sideMin) to \(sideMax). Default \(usual).")
    }
    private static let html = "HTML with its CSS inline: a whole page, or a part of one. No JavaScript runs and nothing is loaded from the web. <img src> may name a picture in an attached folder. Use SVG and CSS for shapes, and the computer's own fonts."

    static let slidesTool = WFToolSpec(
        name: "slides_write",
        description: "Make a PowerPoint deck (.pptx, 16:9) and save it in an attached folder: a title slide, then one slide for each entry. At most \(slidesMax) slides, and \(bulletsMax) bullets on a slide. Replacing a file you did not make asks the CEO first.",
        schema: WFToolSpec.object([
            "path": WFToolSpec.string("Where to save it, such as outputs/deck/kopi-kaki.pptx."),
            "title": WFToolSpec.string("The deck's title, for the first slide."),
            "subtitle": WFToolSpec.string("A line under the title."),
            "slides": ["type": "array", "description": "The slides after the title slide, in order.",
                       "items": WFToolSpec.object([
                           "title": WFToolSpec.string("The slide's title."),
                           "bullets": ["type": "array", "items": ["type": "string"], "description": "Short points."],
                           "text": WFToolSpec.string("A paragraph, in place of bullets or above them."),
                           "notes": WFToolSpec.string("Speaker notes."),
                           "picture": WFToolSpec.string("A PNG or JPEG in an attached folder, such as outputs/social/post.png. It is placed on the right half."),
                       ], required: ["title"])],
            "theme": ["type": "string", "enum": .strings(Theme.allCases.map(\.rawValue)), "description": "ember: warm white with ember accents (default). dark: near black. light: white."],
        ], required: ["path", "title", "slides"]))

    static let pictureTool = WFToolSpec(
        name: "picture_write",
        description: "Make a picture (.png) from HTML and save it in an attached folder, for a social media post, a poster or a diagram. Replacing a file you did not make asks the CEO first.",
        schema: WFToolSpec.object(["path": WFToolSpec.string("Where to save it, such as outputs/social/post.png."), "html": WFToolSpec.string(html),
                                   "width": side("Width", 1080), "height": side("Height", 1080)], required: ["path", "html"]))

    static let videoTool = WFToolSpec(
        name: "video_write",
        description: "Make a short video (.mp4, no sound) and save it in an attached folder. Each scene is a still page shown with a slow zoom, and one scene fades into the next. At most \(scenesMax) scenes and \(Int(videoMax)) seconds. Replacing a file you did not make asks the CEO first.",
        schema: WFToolSpec.object([
            "path": WFToolSpec.string("Where to save it, such as outputs/video/launch.mp4."),
            "scenes": ["type": "array", "description": "The scenes, in order.",
                       "items": WFToolSpec.object(["html": WFToolSpec.string(html),
                                                   "seconds": ["type": "number", "description": .string("How long it shows, \(Int(sceneMin)) to \(Int(sceneMax)).")]], required: ["html", "seconds"])],
            "width": side("Width", 1080), "height": side("Height", 1920),
        ], required: ["path", "scenes"]))

    static let openTool = WFToolSpec(
        name: "file_open",
        description: "Open a file that is attached, or in an attached folder, on the CEO's screen with its own app: a page in the browser, a deck in PowerPoint, a picture or a video. Use it when the CEO asks to see or open a file.",
        schema: WFToolSpec.object(["path": WFToolSpec.string("The file's name, such as outputs/website/index.html.")], required: ["path"]))

    static let makerNames = Set(Kind.allCases.map(\.tool.name))

    /// The tools of this section for a chat: the makers with a folder attached, and file_open for the agent the CEO wrote to.
    static func tools(_ attached: [WFFiles.Attached], makes: [Kind] = [], open: Bool = false) -> [WFToolSpec] {
        let folder = attached.contains { $0.kind == .folder }
        return (folder ? makes.map(\.tool) : []) + (open && !attached.isEmpty ? [openTool] : [])
    }

    static func kind(ofTool name: String) -> Kind? { Kind.allCases.first { $0.tool.name == name } }

    /// The name must end in the kind's own extension.
    static func checkName(_ kind: Kind, _ path: String) throws {
        guard WFFiles.extensionOf(path.trimmingCharacters(in: .whitespacesAndNewlines)) == kind.ext else {
            throw WFFileProblem("Give the \(kind.what) a name that ends in .\(kind.ext), such as \(kind.example).")
        }
    }

    // MARK: What a tool was given

    private static func str(_ value: JSONValue) -> String { value.stringValue ?? "" }

    /// Characters a file of XML cannot hold are taken out; a line break and a tab stay.
    static func cleanText(_ value: JSONValue, _ max: Int) -> String { cleanText(str(value), max) }
    static func cleanText(_ text: String, _ max: Int) -> String {
        let kept = String(String.UnicodeScalarView(text.unicodeScalars.filter { scalar in
            let v = scalar.value
            return !(v <= 0x08 || v == 0x0B || v == 0x0C || (0x0E...0x1F).contains(v) || v == 0xFFFE || v == 0xFFFF)
        }))
        let lines = kept.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return String(lines.trimmingCharacters(in: .whitespacesAndNewlines).prefix(max))
    }

    static func count(_ n: Int) -> String {
        var digits = String(n), out = ""
        while digits.count > 3 {
            out = ",\(digits.suffix(3))\(out)"
            digits.removeLast(3)
        }
        return digits + out
    }

    /// A number as it is said: 12, and 2.5.
    static func said(_ n: Double) -> String { n == n.rounded() ? String(Int(n)) : String(format: "%g", n) }

    static func readDeck(_ input: JSONValue) throws -> Deck {
        let title = cleanText(input["title"], 200)
        guard !title.isEmpty else { throw WFFileProblem("A deck needs a title.") }
        let given = input["slides"].arrayValue ?? []
        guard !given.isEmpty else { throw WFFileProblem("A deck needs at least one slide.") }
        guard given.count <= slidesMax else { throw WFFileProblem("A deck has at most \(slidesMax) slides: this one has \(given.count). Make two decks.") }
        let named = str(input["theme"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let theme = Theme(rawValue: named.isEmpty ? "ember" : named) else { throw WFFileProblem("The theme is ember, dark or light.") }
        var slides: [Slide] = []
        for (i, one) in given.enumerated() {
            let slide = Slide(title: cleanText(one["title"], 200), bullets: (one["bullets"].arrayValue ?? []).map { cleanText($0, 400) }.filter { !$0.isEmpty },
                              text: cleanText(one["text"], 2000), notes: cleanText(one["notes"], 6000), picture: str(one["picture"]).trimmingCharacters(in: .whitespacesAndNewlines))
            guard !slide.title.isEmpty else { throw WFFileProblem("Slide \(i + 1) needs a title.") }
            guard slide.bullets.count <= bulletsMax else { throw WFFileProblem("Slide \(i + 1) has \(slide.bullets.count) bullets. At most \(bulletsMax) fit: make two slides of it.") }
            slides.append(slide)
        }
        return Deck(title: title, subtitle: cleanText(input["subtitle"], 300), slides: slides, theme: theme)
    }

    /// A number a model gave, also as text; nil for anything else.
    private static func number(_ value: JSONValue) -> Double? {
        switch value {
        case .number(let n): n
        case .string(let s): Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
        case .bool(let b): b ? 1 : 0
        default: nil
        }
    }

    private static func readSide(_ value: JSONValue, _ usual: Int) throws -> Int {
        if value.isNull || value.stringValue == "" { return usual }
        guard let n = number(value), n.isFinite, case let side = (n + 0.5).rounded(.down), side >= Double(sideMin), side <= Double(sideMax) else {
            throw WFFileProblem("The width and the height are from \(sideMin) to \(sideMax) pixels.")
        }
        return Int(side)
    }

    private static func readHtml(_ value: JSONValue, missing: String) throws -> String {
        let html = str(value)
        guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw WFFileProblem(missing) }
        guard html.utf16.count <= htmlMax else { throw WFFileProblem("The page is too long: at most \(count(htmlMax)) characters.") }
        return html
    }

    static func readPage(_ input: JSONValue) throws -> Page {
        Page(html: try readHtml(input["html"], missing: "Give the page as html."), width: try readSide(input["width"], 1080), height: try readSide(input["height"], 1080))
    }

    static func readFilm(_ input: JSONValue) throws -> Film {
        let given = input["scenes"].arrayValue ?? []
        guard !given.isEmpty else { throw WFFileProblem("A video needs at least one scene.") }
        guard given.count <= scenesMax else { throw WFFileProblem("A video has at most \(scenesMax) scenes: this one has \(given.count).") }
        var scenes: [Scene] = []
        for (i, one) in given.enumerated() {
            let html = try readHtml(one["html"], missing: "Scene \(i + 1) needs its html.")
            let seconds = ((number(one["seconds"]) ?? .nan) * 10 + 0.5).rounded(.down) / 10
            guard seconds.isFinite, seconds >= sceneMin, seconds <= sceneMax else { throw WFFileProblem("Scene \(i + 1): a scene lasts from \(Int(sceneMin)) to \(Int(sceneMax)) seconds.") }
            scenes.append(Scene(html: html, seconds: seconds))
        }
        let total = filmSeconds(scenes.map(\.seconds))
        guard total <= videoMax else { throw WFFileProblem("A video is at most \(Int(videoMax)) seconds long: these scenes add up to \(said(total)).") }
        // H.264 takes even sides only.
        func even(_ n: Int) -> Int { n - n % 2 }
        return Film(scenes: scenes, width: even(try readSide(input["width"], 1080)), height: even(try readSide(input["height"], 1920)))
    }

    static func filmSeconds(_ seconds: [Double]) -> Double { (seconds.reduce(0, +) * 10).rounded() / 10 }

    /// What the CEO is shown before a file is replaced, and what the answer says of the new one.
    static func about(_ what: Output) -> (ask: String, said: String) {
        switch what {
        case .slides(let deck):
            let n = deck.slides.count + 1
            return ("A deck of \(n) slides: \(deck.title)", "\(n) slides")
        case .picture(let page):
            return ("A picture of \(page.width) × \(page.height) pixels", "\(page.width) × \(page.height)")
        case .video(let film):
            let seconds = said(filmSeconds(film.scenes.map(\.seconds)))
            return ("A video of \(seconds) seconds, \(film.width) × \(film.height) pixels", "\(film.width) × \(film.height), \(seconds) seconds")
        }
    }

    // MARK: A page

    private static func found(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A part of a page is put in a page without margins; a whole page is left as it is.
    static func pageOf(_ html: String, width: Int, height: Int) -> String {
        if found(#"<!doctype|<html[\s>]"#, in: html) { return html }
        return "<!doctype html><html><head><meta charset=\"utf-8\"><style>html, body { margin: 0; width: \(width)px; height: \(height)px; overflow: hidden; }</style></head><body>\(html)</body></html>"
    }

    private static let img = try! NSRegularExpression(pattern: #"<img\b[^>]*?\ssrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#, options: [.caseInsensitive])
    private static func decoded(_ value: String) -> String {
        value.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Each `src` of the page: where its value is (with its quotes, when it has them), and the value.
    private static func sources(_ html: String) -> [(range: NSRange, value: String)] {
        let text = html as NSString
        return img.matches(in: html, range: NSRange(location: 0, length: text.length)).compactMap { match in
            for group in 1...3 where match.range(at: group).location != NSNotFound {
                let inner = match.range(at: group)
                return (group == 3 ? inner : NSRange(location: inner.location - 1, length: inner.length + 2), text.substring(with: inner))
            }
            return nil
        }
    }

    /// The pictures a page names, each once. One from the web is refused here, before anything is drawn.
    static func picturesIn(_ html: String) throws -> [String] {
        var names: [String] = []
        for source in sources(html) {
            let src = decoded(source.value)
            if src.isEmpty || found("^data:", in: src) { continue }
            if (found("^[a-z][a-z0-9+.-]*:", in: src) && !found(#"^[a-z]:[\\/]"#, in: src)) || src.hasPrefix("//") {
                throw WFFileProblem("A page cannot load anything from the web: \"\(src.prefix(200))\". Use a picture from an attached folder, or draw it with CSS or SVG.")
            }
            if !names.contains(src) { names.append(src) }
        }
        return names
    }

    /// The page with each named picture in it, as the app read it.
    static func withPictures(_ html: String, _ data: [String: String]) -> String {
        let out = NSMutableString(string: html)
        for source in sources(html).reversed() {
            if let uri = data[decoded(source.value)] { out.replaceCharacters(in: source.range, with: "\"\(uri)\"") }
        }
        return out as String
    }

    static let pictureTypes = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp", "svg": "image/svg+xml"]

    struct PictureSize: Equatable, Sendable { var width: Int, height: Int, type: String }

    /// The size of a PNG or JPEG from its first bytes; nil for anything else.
    static func pictureSize(_ data: Data) -> PictureSize? {
        let bytes = [UInt8](data.prefix(1 << 20))
        func at(_ i: Int) -> Int { i < bytes.count ? Int(bytes[i]) : 0 }
        func be16(_ i: Int) -> Int { at(i) << 8 | at(i + 1) }
        func be32(_ i: Int) -> Int { be16(i) * 65_536 + be16(i + 2) }
        if be32(0) == 0x8950_4E47, be32(12) == 0x4948_4452 { return PictureSize(width: be32(16), height: be32(20), type: "png") }
        guard at(0) == 0xFF, at(1) == 0xD8 else { return nil }
        var i = 2
        while i + 9 < bytes.count {
            guard at(i) == 0xFF else { return nil }
            let mark = at(i + 1)
            if mark == 0xFF { i += 1; continue }
            // A start of frame holds the size; C4, C8 and CC are tables.
            if (0xC0...0xCF).contains(mark), mark != 0xC4, mark != 0xC8, mark != 0xCC { return PictureSize(width: be16(i + 7), height: be16(i + 5), type: "jpeg") }
            i += 2 + be16(i + 2)
        }
        return nil
    }

    /// A picture as large as fits a box, keeping its shape.
    static func fitBox(_ width: Double, _ height: Double, _ boxW: Double, _ boxH: Double) -> (w: Double, h: Double) {
        let ratio = width / height
        return ratio > boxW / boxH ? (boxW, boxW / ratio) : (boxH * ratio, boxH)
    }

    // MARK: A video

    static func frameCount(_ seconds: [Double]) -> Int { Int((filmSeconds(seconds) * Double(fps)).rounded()) }

    /// What one picture of the film shows: scene `a` at its zoom, and scene `b` over it at `mix` while one fades into the next.
    struct Frame: Equatable, Sendable {
        var a: Int, zoomA: Double
        var b: Int?
        var zoomB: Double, mix: Double
    }

    static func frameAt(_ seconds: [Double], _ frame: Int) -> Frame {
        let t = Double(frame) / Double(fps)
        var starts: [Double] = [], at = 0.0
        for length in seconds { starts.append(at); at += length }
        /// A scene shows from where it starts to fade in to its own end.
        func zoomOf(_ k: Int) -> Double {
            let from = k > 0 ? starts[k] - fade : 0, to = starts[k] + seconds[k]
            return 1 + zoom * min(1, max(0, (t - from) / (to - from)))
        }
        var a = seconds.count - 1
        while a > 0, t < starts[a] { a -= 1 }
        let fadeFrom = starts[a] + seconds[a] - fade
        let fading = a < seconds.count - 1 && t >= fadeFrom - 1e-9
        return Frame(a: a, zoomA: zoomOf(a), b: fading ? a + 1 : nil, zoomB: fading ? zoomOf(a + 1) : 1, mix: fading ? min(1, max(0, (t - fadeFrom) / fade)) : 0)
    }

    /// About two bits for each pixel in a second: 4 Mbit/s at 1080 × 1920.
    static func videoBitrate(_ width: Int, _ height: Int) -> Int { max(1_000_000, width * height * 2) }
}
