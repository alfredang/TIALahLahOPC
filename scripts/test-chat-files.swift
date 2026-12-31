// Tests for the files attached to the assistant's chat on the Mac (docs/WORKFORCE-SPEC.md, section 57): the real disk,
// links, replacing, and reading Word, PowerPoint, Excel, PDF and pictures. In a folder of its own under the temporary folder.
// Run: xcrun swiftc -D DEBUG -parse-as-library PlannerApp/Workforce/Workforce{JSON,Models,Schedule,Providers,MCP,Store,Engine,Roster,Live,Flow,Samples,Teams,Goals,Assistant,Files,Readable}.swift tia_lahlahopc/Services/ChatFiles.swift scripts/test-chat-files.swift -o /tmp/lahlah-chat-files-tests && /tmp/lahlah-chat-files-tests   (prints "OK: N checks passed")
import AppKit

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

        // Taking off.
        files.remove(files.attached[0].id)
        check(files.attached.isEmpty && fm.fileExists(atPath: lab.path), "taking a folder off deletes nothing")
        try? fm.removeItem(at: root)
        print("OK: \(passed) checks passed")
    }
}
