// Tests for the files attached to the assistant's chat on the Mac (docs/WORKFORCE-SPEC.md, sections 57 and 58): the real
// disk, links, replacing, reading Word, PowerPoint, Excel, PDF and pictures, and the deck, picture and video an agent makes
// (a page is really drawn and a film really encoded; nothing is opened on screen). In a folder of its own under the
// temporary folder.
// Run: xcrun swiftc -D DEBUG -parse-as-library PlannerApp/Workforce/Workforce{JSON,Models,Schedule,Providers,MCP,Store,Engine,Roster,Live,Flow,Samples,Teams,Goals,Assistant,Files,Readable,Outputs,Slides,SkillShop,MemoryFile}.swift tia_lahlahopc/Services/{ChatFiles,PageRenderer}.swift scripts/test-chat-files.swift -o /tmp/lahlah-chat-files-tests && /tmp/lahlah-chat-files-tests   (prints "OK: N checks passed")
import AppKit
import AVFoundation
import Network

// The parts of the app that ChatFiles calls.
enum HermesBridge { static let isSampleRun = true }
enum AgentTerminalView { static func pastedFiles(from: NSPasteboard) -> [URL]? { nil } }
struct OwnerAsk {
    enum Answer { case no, once, always, late, stopped }
    struct Detail { var name: String; var value: String }
    var agent: String, connector: String, message: String, details: [Detail], canRemember: Bool
}
@MainActor final class OwnerAsks {
    static let shared = OwnerAsks()
    var answer = OwnerAsk.Answer.once, asked: [String] = []
    func begin(_: String) {}
    func end(_: String) {}
    func put(_ ask: OwnerAsk, from: String) async -> OwnerAsk.Answer { asked.append(ask.message); return answer }
}

@main
struct ChatFilesTests {
    static var passed = 0
    static func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { print("FAIL: \(what)"); exit(1) } }
    static func equal<T: Equatable>(_ a: T, _ b: T, _ what: String) { check(a == b, "\(what)\n  got  \(a)\n  want \(b)") }

    @MainActor static func main() async throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("chat-files-" + UUID().uuidString)
        let lab = root.appendingPathComponent("lab")
        func put(_ name: String, _ text: String, in folder: URL) throws {
            let file = folder.appendingPathComponent(name)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        func text(_ name: String) -> String { (try? String(contentsOf: lab.appendingPathComponent(name), encoding: .utf8)) ?? "(none)" }
        try put("menu.csv", "item,price\nKopi,2.20", in: lab)
        try put("notes/plan.md", "Plan", in: lab)
        try put(".env", "SECRET", in: lab)
        try put("node_modules/x.js", "x", in: lab)
        try put("secret.txt", "PRIVATE", in: root.appendingPathComponent("private"))
        try fm.createSymbolicLink(at: lab.appendingPathComponent("out.txt"), withDestinationURL: root.appendingPathComponent("private/secret.txt"))
        try fm.createSymbolicLink(at: lab.appendingPathComponent("way-out"), withDestinationURL: root.appendingPathComponent("private"))
        try fm.createSymbolicLink(at: lab.appendingPathComponent("env.txt"), withDestinationURL: lab.appendingPathComponent(".env"))
        try fm.createSymbolicLink(at: lab.appendingPathComponent("circle"), withDestinationURL: lab)

        let files = ChatFiles(defaults: nil)
        func read(_ name: String, from: Int = 1) async -> String { do { return try await files.read(name, from: from).text } catch { return WorkforceEngine.text(of: error) } }
        func write(_ name: String, _ body: String) async -> String {
            do {
                switch try await files.write(name, text: body, replace: { await files.ask(agent: "Mia", name: $0, text: body, run: "r") }) {
                case .saved(_, let line): return line
                case .refused(let why): return "\(why)"
                }
            } catch { return WorkforceEngine.text(of: error) }
        }

        // Attaching.
        files.add([fm.homeDirectoryForCurrentUser])
        equal(files.problem, WFFiles.tooWide, "the home folder is refused")
        files.add([URL(fileURLWithPath: "/")])
        equal(files.problem, WFFiles.tooWide, "a whole disk is refused")
        files.add([root.appendingPathComponent("nothing")])
        check(files.problem != nil && files.attached.isEmpty, "a file that is not there is refused")
        files.add([lab, lab])
        check(files.problem == nil && files.attached.map(\.name) == ["lab"], "a folder attached twice is there once")

        // Listing.
        equal(try await files.list(""), "lab/\nlab/circle/\nlab/env.txt (6 B)\nlab/menu.csv (20 B)\nlab/notes/\nlab/notes/plan.md (4 B)", "the list, without dot files, node_modules and links that lead out")
        equal(try await files.list("lab/notes"), "lab/notes/plan.md (4 B)", "a folder in it")

        // Reading.
        equal(await read("menu.csv"), "item,price\nKopi,2.20", "a file by its name")
        equal(await read("LAB\\notes\\plan.md"), "Plan", "a Windows path, without case")
        check(await read("out.txt").contains("is a link to something that is not attached"), "a link out is not read")
        check(await read("way-out/secret.txt").contains("is a link to something that is not attached"), "nor through a folder")
        equal(await read("env.txt"), WFFiles.dotted, "nor a dot file through a link")
        equal(await read("nope.md"), "There is no \"nope.md\". Use files_list to see what is there.", "a file that is not there")
        equal(await read("notes"), "lab/notes is a folder. See what is in it with files_list.", "a folder is not read")
        try Data([0, 1, 2]).write(to: lab.appendingPathComponent("a.bin"))
        equal(await read("a.bin"), WFFiles.notReadable, "a program is not text")
        equal(await read("old.doc"), "There is no \"old.doc\". Use files_list to see what is there.", "an old document that is not there")
        try put("old.doc", "x", in: lab)
        equal(await read("old.doc"), WFFiles.oldOffice, "an old document")

        // Writing.
        equal(await write("outputs/website/index.html", "<p>1</p>"), "Saved lab/outputs/website/index.html (8 B).", "a new file, with its folders")
        equal(await write("outputs/website/index.html", "<p>22</p>"), "Replaced lab/outputs/website/index.html (9 B).", "its own file again")
        check(OwnerAsks.shared.asked.isEmpty, "and that asks nothing")
        OwnerAsks.shared.answer = .no
        equal(await write("menu.csv", "x"), "no", "the owner's file: no is no")
        check(text("menu.csv").hasPrefix("item") && OwnerAsks.shared.asked.count == 1, "and it is as it was")
        OwnerAsks.shared.answer = .once
        equal(await write("menu.csv", "x"), "Replaced lab/menu.csv (1 B).", "with a yes it is replaced")
        try put("outputs/website/index.html", "mine now", in: lab)
        OwnerAsks.shared.answer = .late
        equal(await write("outputs/website/index.html", "<p>"), "late", "a file changed since asks again")
        equal(text("outputs/website/index.html"), "mine now", "and keeps the change")
        check(await write("way-out/new.txt", "x").contains("is a link to something that is not attached"), "nothing is written through a link")
        check(!fm.fileExists(atPath: root.appendingPathComponent("private/new.txt").path), "really nothing")
        check(await write("../new.txt", "x").hasPrefix("That is not attached"), "nor above the folder")
        equal(await write("menu.csv/a.md", "x"), "A part of \"menu.csv/a.md\" is a file, not a folder.", "a file is not a folder")
        equal(await write("notes", "x"), "lab/notes is a folder. Give the file another name.", "a folder is not replaced")
        check(try fm.contentsOfDirectory(atPath: lab.path).allSatisfy { !$0.hasSuffix(".tmp") }, "no half-written file is left")

        // Documents.
        func run(_ tool: String, _ arguments: [String], in folder: URL) throws {
            let p = Process()
            (p.executableURL, p.arguments, p.currentDirectoryURL) = (URL(fileURLWithPath: tool), arguments, folder)
            p.standardOutput = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
        }
        let d = root.appendingPathComponent("d")
        try put("word/document.xml", """
            <w:document xmlns:w="w" xmlns:mc="mc"><w:body><w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Kopi &amp; Kaki</w:t></w:r></w:p><w:p w:rsidR="1"/>
            <w:p><w:pPr><w:tabs><w:tab w:val="left"/></w:tabs></w:pPr><w:r><w:t xml:space="preserve">Opens </w:t></w:r><w:r><w:t>1 Feb</w:t><w:tab/><w:t>2027</w:t></w:r></w:p>
            <w:p><w:pPr><w:numPr/></w:pPr><w:r><w:t>First</w:t></w:r></w:p>
            <w:tbl><w:tr><w:tc><w:p><w:r><w:t>Kopi O</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>2.20</w:t></w:r></w:p></w:tc></w:tr></w:tbl></w:body></w:document>
            """, in: d)
        try run("/usr/bin/zip", ["-qr", lab.path + "/brief.docx", "."], in: d)
        equal(await read("brief.docx"), "# Kopi & Kaki\n\nOpens 1 Feb\t2027\n- First\n| Kopi O | 2.20 |", "a Word document: a heading, a tab, a list and a table")
        let x = root.appendingPathComponent("x"), p = root.appendingPathComponent("p")
        try put("xl/workbook.xml", #"<workbook xmlns:r="r"><sheets><sheet name="Menu" sheetId="1" r:id="rId1"/></sheets></workbook>"#, in: x)
        try put("xl/_rels/workbook.xml.rels", #"<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>"#, in: x)
        try put("xl/sharedStrings.xml", "<sst><si><t>Kopi &amp; toast</t></si></sst>", in: x)
        try put("xl/styles.xml", #"<styleSheet><cellXfs><xf numFmtId="0"/><xf numFmtId="14"/></cellXfs></styleSheet>"#, in: x)
        try put("xl/worksheets/sheet1.xml", #"<worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1"><v>5.5</v></c><c r="D1" s="1"><v>46419</v></c><c r="E1" t="b"><v>1</v></c></row></sheetData></worksheet>"#, in: x)
        try run("/usr/bin/zip", ["-qr", lab.path + "/menu.xlsx", "."], in: x)
        equal(await read("menu.xlsx"), "## Sheet: Menu\nKopi & toast\t\t5.5\t2027-02-01\tTRUE", "an Excel file: empty cells, dates and yes or no")
        for n in [1, 2, 10] { try put("ppt/slides/slide\(n).xml", "<p:sld xmlns:p=\"p\" xmlns:a=\"a\"><a:p><a:r><a:t>Slide </a:t></a:r><a:r><a:t>no \(n)</a:t></a:r></a:p></p:sld>", in: p) }
        try run("/usr/bin/zip", ["-qr", lab.path + "/deck.pptx", "."], in: p)
        equal(await read("deck.pptx"), "## Slide 1\nSlide no 1\n\n## Slide 2\nSlide no 2\n\n## Slide 3\nSlide no 10", "a PowerPoint file, in the order of its slides")
        try put("bad.docx", "not a zip", in: lab)
        equal(await read("bad.docx"), WFReadable.damaged, "a damaged document")
        let pdf = NSMutableData(), box = CGRect(x: 0, y: 0, width: 300, height: 200)
        var media = box
        let page = CGContext(consumer: CGDataConsumer(data: pdf)!, mediaBox: &media, nil)!
        page.beginPDFPage(nil)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: page, flipped: false)
        ("Cold brew 6.80" as NSString).draw(at: NSPoint(x: 20, y: 100), withAttributes: [.font: NSFont.systemFont(ofSize: 14)])
        page.endPDFPage()
        page.closePDF()
        try (pdf as Data).write(to: lab.appendingPathComponent("card.pdf"))
        equal(await read("card.pdf"), "## Page 1\nCold brew 6.80", "a PDF")
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3_000, pixelsHigh: 1_500, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        try bitmap.representation(using: .png, properties: [:])!.write(to: lab.appendingPathComponent("logo.png"))
        let logo = try await files.read("logo.png", from: 1)
        check(logo.text == "The picture lab/logo.png (1568 × 784)." && logo.picture?.mime == "image/png" && Data(base64Encoded: logo.picture?.data ?? "") != nil, "a picture is made to fit: \(logo.text)")


        // MARK: Slides, pictures and videos (spec section 58)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        func make(_ name: String, _ what: WFOutputs.Output) async -> String {
            do {
                switch try await files.make(name, what, replace: { await files.ask(agent: "Mia", name: $0, making: WFOutputs.about(what).ask, run: "r") }) {
                case .saved(_, let line): return line
                case .refused(let why): return "\(why)"
                }
            } catch { return WorkforceEngine.text(of: error) }
        }
        func matches(_ line: String, _ pattern: String) -> Bool { line.range(of: "^" + pattern + "$", options: .regularExpression) != nil }
        func bytes(_ name: String) -> Data { (try? Data(contentsOf: lab.appendingPathComponent(name))) ?? Data() }
        equal(files.makes, WFOutputs.Kind.allCases, "this Mac makes a deck, a picture and a video")
        OwnerAsks.shared.answer = .once
        let asksBefore = OwnerAsks.shared.asked.count

        // A deck, with a picture from the attached folder.
        let deck = try WFOutputs.readDeck(["title": "Kopi Kaki", "theme": "dark", "slides": [["title": "Why now", "bullets": ["Pre-orders", "A code"], "notes": "Say the dates.", "picture": "logo.png"], ["title": "Ask", "text": "Fund it."]]])
        var line = await make("outputs/deck/kopi-kaki.pptx", .slides(deck))
        check(matches(line, #"Saved lab/outputs/deck/kopi-kaki\.pptx \(3 slides, \d+(\.\d+)? KB\)\."#), "a deck is saved: \(line)")
        equal(await read("outputs/deck/kopi-kaki.pptx"), "## Slide 1\nKopi Kaki\n\n## Slide 2\nWhy now\nPre-orders\nA code\n2\n\n## Slide 3\nAsk\nFund it.\n3", "and reads back as its slides")
        let zip = try WFReadable.Zip(bytes("outputs/deck/kopi-kaki.pptx"))
        check(zip.names.contains("ppt/media/image1.png") && zip.names.contains("ppt/notesSlides/notesSlide2.xml"), "with its picture and its notes in it")
        var bad = deck
        bad.slides[0].picture = "menu.csv"
        equal(await make("outputs/deck/bad.pptx", .slides(bad)), "Slide 1: lab/menu.csv is not a PNG or JPEG picture.", "a slide's picture must be a picture")
        check(!fm.fileExists(atPath: lab.appendingPathComponent("outputs/deck/bad.pptx").path), "and no deck is left")
        equal(await make("outputs/deck/kopi-kaki.ppt", .slides(deck)), "Give the deck a name that ends in .pptx, such as outputs/deck/kopi-kaki.pptx.", "a deck's name ends in .pptx")

        // A picture: exactly the pixels asked for, drawn with JavaScript off and nothing fetched.
        var calls = 0
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { connection in DispatchQueue.main.async { calls += 1 }; connection.cancel() }
        listener.start(queue: .global())
        for _ in 0..<100 where listener.port == nil { try await Task.sleep(for: .milliseconds(20)) }
        let port = listener.port?.rawValue ?? 9
        let red = try NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for x in 0..<40 { for y in 0..<40 { red.setColor(NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1), atX: x, y: y) } }
        try red.representation(using: .png, properties: [:])!.write(to: lab.appendingPathComponent("red.png"))
        let html = """
            <link rel="stylesheet" href="http://127.0.0.1:\(port)/a.css"><style>@import url("http://127.0.0.1:\(port)/b.css"); body { background: #0000ff url("http://127.0.0.1:\(port)/c.png"); }</style>
            <img src="red.png" style="position:absolute;left:0;top:0;width:320px;height:360px"><iframe src="http://127.0.0.1:\(port)/d.html"></iframe>
            <script>document.body.style.background = "#00ff00"; fetch("http://127.0.0.1:\(port)/e")</script>
            """
        line = await make("outputs/social/post.png", .picture(try WFOutputs.readPage(["html": .string(html), "width": 640, "height": 360])))
        check(matches(line, #"Saved lab/outputs/social/post\.png \(640 × 360, \d+(\.\d+)? (B|KB)\)\."#), "a picture is saved: \(line)")
        let drawn = NSBitmapImageRep(data: bytes("outputs/social/post.png"))
        equal(WFOutputs.pictureSize(bytes("outputs/social/post.png")), WFOutputs.PictureSize(width: 640, height: 360, type: "png"), "of exactly the pixels asked for")
        func colour(_ x: Int, _ y: Int) -> String {
            guard let c = drawn?.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return "none" }
            return [c.redComponent, c.greenComponent, c.blueComponent].map { $0 > 0.8 ? "1" : $0 < 0.2 ? "0" : "?" }.joined()
        }
        equal(colour(100, 180), "100", "the attached picture is in the page")
        equal(colour(500, 300), "001", "the page's own colour is drawn, and its script did not run")
        try await Task.sleep(for: .milliseconds(300))
        equal(calls, 0, "the page fetched nothing: no style sheet, picture, frame or script reached the network")
        listener.cancel()
        let asked = OwnerAsks.shared.asked.count
        check(await make("outputs/social/web.png", .picture(try WFOutputs.readPage(["html": "<img src=\"https://example.com/a.png\">"]))).hasPrefix("A page cannot load anything from the web"), "a picture from the web is refused")
        check((await make("outputs/social/none.png", .picture(try WFOutputs.readPage(["html": "<img src=\"nope.png\">"])))).hasPrefix("There is no \"nope.png\""), "and one that is not attached")
        check((await make("outputs/social/csv.png", .picture(try WFOutputs.readPage(["html": "<img src=\"menu.csv\">"])))).contains("is not a picture a page can show"), "and a file that is no picture")
        equal(await make("outputs/social/post.jpg", .picture(try WFOutputs.readPage(["html": "<p>x</p>"]))), "Give the picture a name that ends in .png, such as outputs/social/post.png.", "a picture's name ends in .png")

        // Replacing: its own file without a question, the owner's file only after a yes, asked before anything is drawn.
        line = await make("outputs/social/post.png", .picture(try WFOutputs.readPage(["html": "<p>Again</p>", "width": 200, "height": 200])))
        check(line.hasPrefix("Replaced lab/outputs/social/post.png (200 × 200, ") && OwnerAsks.shared.asked.count == asked, "its own picture is replaced without a question: \(line)")
        final class Counting: ChatRendering {
            var drawn = 0
            func picture(_ html: String, width: Int, height: Int) async throws -> Data { drawn += 1; return try await PageRenderer.shared.picture(html, width: width, height: height) }
            func video(_ stills: [Data], seconds: [Double], width: Int, height: Int) async throws -> Data { try await PageRenderer.shared.video(stills, seconds: seconds, width: width, height: height) }
        }
        let counting = Counting()
        files.render = counting
        OwnerAsks.shared.answer = .no
        equal(await make("red.png", .picture(try WFOutputs.readPage(["html": "<p>x</p>", "width": 200, "height": 200]))), "no", "the owner's picture: no is no")
        check(counting.drawn == 0 && WFOutputs.pictureSize(bytes("red.png"))?.width == 40, "and nothing was drawn or changed")
        equal(OwnerAsks.shared.asked.last, "Mia wants to replace lab/red.png with the new file below. The file as it is now is lost.", "the question says what is lost")
        check(await make("outputs/social/web.png", .picture(try WFOutputs.readPage(["html": "<img src=\"//example.com/a.png\">"]))).hasPrefix("A page cannot load") && OwnerAsks.shared.asked.count == asked + 1, "what is refused is refused before any question")
        OwnerAsks.shared.answer = .once

        // A video: H.264 in an MP4, of the size and length asked for.
        let film = try WFOutputs.readFilm(["scenes": [["html": "<body style=\"background:#E8743B\"><h1>Kopi Kaki</h1>", "seconds": 1], ["html": "<img src=\"red.png\" style=\"width:100%\">", "seconds": 1]], "width": 320, "height": 568])
        line = await make("outputs/video/launch.mp4", .video(film))
        check(matches(line, #"Saved lab/outputs/video/launch\.mp4 \(320 × 568, 2 seconds, \d+(\.\d+)? (B|KB|MB)\)\."#), "a video is saved: \(line)")
        equal(counting.drawn, 2, "each scene was drawn once")
        let asset = AVURLAsset(url: lab.appendingPathComponent("outputs/video/launch.mp4"))
        let tracks = try await asset.loadTracks(withMediaType: .video), length = try await asset.load(.duration).seconds
        let size = try await tracks.first?.load(.naturalSize), rate = try await tracks.first?.load(.nominalFrameRate), formats = try await tracks.first?.load(.formatDescriptions)
        check(tracks.count == 1 && size == CGSize(width: 320, height: 568) && abs(length - 2) < 0.05 && abs((rate ?? 0) - 30) < 0.5, "an MP4 of 320 × 568, 2 seconds, 30 pictures a second: \(String(describing: size)) \(length) \(String(describing: rate))")
        check(formats?.first.map { CMFormatDescriptionGetMediaSubType($0) } == kCMVideoCodecType_H264, "in H.264")
        check(try await asset.loadTracks(withMediaType: .audio).isEmpty, "a film without sound has no sound track")
        equal(await make("outputs/video/launch.mov", .video(film)), "Give the video a name that ends in .mp4, such as outputs/video/launch.mp4.", "a video's name ends in .mp4")
        // The film maker takes a sound track, for the spoken lines and music to come.
        let tone = (0..<88_200).flatMap { n -> [Float] in let v = Float(sin(Double(n) * 2 * .pi * 440 / 44_100) * 0.2); return [v, v] }
        let withSound = try await VideoMaker.make([bytes("red.png")], seconds: [1], width: 320, height: 568, sound: VideoSound(samples: tone))
        try withSound.write(to: root.appendingPathComponent("sound.mp4"))
        let heard = AVURLAsset(url: root.appendingPathComponent("sound.mp4"))
        let voice = try await heard.loadTracks(withMediaType: .audio), heardFor = try await heard.load(.duration).seconds
        check(voice.count == 1 && abs(heardFor - 1) < 0.1, "with sound it has a sound track, cut to the film's length: \(heardFor)")

        // A Mac without a renderer makes a deck only.
        files.render = nil
        equal(files.makes, [.slides], "without a renderer, a deck only")
        equal(await make("outputs/social/no.png", .picture(try WFOutputs.readPage(["html": "<p>x</p>"]))), "This computer cannot make a picture.", "and says so")
        files.render = PageRenderer.shared

        // Opening: with the file's own app; this run only notes it.
        func open(_ name: String) async -> String { do { return try await files.open(name) } catch { return WorkforceEngine.text(of: error) } }
        check(files.opens, "this Mac opens files")
        equal(await open("outputs/deck/kopi-kaki.pptx"), "lab/outputs/deck/kopi-kaki.pptx", "a deck is opened")
        equal(await open("outputs/video/launch.mp4"), "lab/outputs/video/launch.mp4", "and a video")
        check(files.noted.count == 2 && files.noted[0].hasSuffix("/lab/outputs/deck/kopi-kaki.pptx"), "a run that stays out of sight notes the file and opens nothing")
        equal(await open("a.bin"), WFOutputs.notOpened, "a program is not opened")
        equal(await open("notes"), "lab/notes is a folder. Name a file in it.", "nor a folder")
        equal(await open("nope.md"), "There is no \"nope.md\". Use files_list to see what is there.", "nor a file that is not there")
        check(await open("out.txt").contains("is a link to something that is not attached"), "nor a link out")
        check(files.location("outputs/social/post.png")?.path.hasSuffix("/lab/outputs/social/post.png") == true && files.location("nope.png") == nil, "where a saved picture is, for the chat to show it")
        check(OwnerAsks.shared.asked.count == asked + 1 && asksBefore <= asked, "nothing else was asked")

        // Taking off.
        files.remove(files.attached[0].id)
        check(files.attached.isEmpty && fm.fileExists(atPath: lab.path), "taking a folder off deletes nothing")
        try? fm.removeItem(at: root)
        print("OK: \(passed) checks passed")
    }
}
