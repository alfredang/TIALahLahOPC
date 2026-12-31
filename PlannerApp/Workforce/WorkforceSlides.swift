import Foundation

// A PowerPoint deck from what an agent wrote (spec section 58). Text boxes, plain rectangles and pictures only: no
// chart, table, link or animation, and the parts are written in the order PowerPoint wants, so it opens the file
// without a Repair question. Pure: the file is put together here, byte for byte, with no library.

/// A zip file as Office wants one: deflated parts, no folders of its own.
struct WFZipWriter {
    private var parts: [(name: String, data: Data)] = []
    mutating func add(_ name: String, _ data: Data) { parts.append((name, data)) }
    mutating func add(_ name: String, _ text: String) { add(name, Data(text.utf8)) }

    private static let table: [UInt32] = (0..<256).map { n in
        (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }
    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for byte in data { c = table[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }

    func data() -> Data {
        var out = Data(), directory = Data()
        func le(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        for part in parts {
            let name = Array(part.name.utf8), crc = Int(Self.crc32(part.data))
            // A part that does not get smaller (a PNG) is stored as it is.
            let deflated = part.data.isEmpty ? nil : try? (part.data as NSData).compressed(using: .zlib) as Data
            let packed = deflated.flatMap { $0.count < part.data.count ? $0 : nil }
            let body = packed ?? part.data, method = packed == nil ? 0 : 8, at = out.count
            // 1 Jan 2026, 00:00: the same bytes for the same deck.
            let stamp = le(0, 2) + le((2026 - 1980) << 9 | 1 << 5 | 1, 2)
            let shared = le(20, 2) + le(0x0800, 2) + le(method, 2) + stamp + le(crc, 4) + le(body.count, 4) + le(part.data.count, 4) + le(name.count, 2) + le(0, 2)
            out.append(contentsOf: le(0x0403_4B50, 4) + shared + name)
            out.append(body)
            directory.append(contentsOf: le(0x0201_4B50, 4) + le(20, 2) + shared + le(0, 2) + le(0, 2) + le(0, 2) + le(0, 4) + le(at, 4) + name)
        }
        let start = out.count
        out.append(directory)
        out.append(contentsOf: le(0x0605_4B50, 4) + le(0, 2) + le(0, 2) + le(parts.count, 2) + le(parts.count, 2) + le(directory.count, 4) + le(start, 4) + le(0, 2))
        return out
    }
}

enum WFSlides {
    /// A slide's picture, as the app read it from an attached folder.
    struct Picture: Equatable, Sendable {
        var data: Data
        /// "png" or "jpeg".
        var type: String
        var width: Int, height: Int
    }

    static let font = "Arial"
    /// 16:9 in inches.
    static let w = 13.333, h = 7.5, edge = 0.75
    struct Look: Equatable, Sendable { var bg: String, accent: String, ink: String, muted: String }
    static func look(_ theme: WFOutputs.Theme) -> Look {
        switch theme {
        case .ember: Look(bg: "FFFBF5", accent: "E8743B", ink: "2B2622", muted: "6F655D")
        case .dark: Look(bg: "17171A", accent: "E8743B", ink: "F4F1EC", muted: "A8A29A")
        case .light: Look(bg: "FFFFFF", accent: "1D4ED8", ink: "111827", muted: "6B7280")
        }
    }

    /// Every slide comes in with a plain fade, on a click. It goes after the colour map, where the format wants it.
    static let fade = "<p:transition spd=\"fast\" advClick=\"1\"><p:fade/></p:transition>"

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: Shapes

    private static func emu(_ inches: Double) -> Int { Int((inches * 914_400).rounded()) }
    private static func frame(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> String {
        "<a:xfrm><a:off x=\"\(emu(x))\" y=\"\(emu(y))\"/><a:ext cx=\"\(max(0, emu(w)))\" cy=\"\(max(0, emu(h)))\"/></a:xfrm>"
    }

    private struct Para { var text: String, bullet = false, after = 0 }

    /// The shapes of one slide, each with its own number.
    private struct Canvas {
        var shapes = "", next = 2

        mutating func bar(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ colour: String) {
            shapes += "<p:sp><p:nvSpPr><p:cNvPr id=\"\(next)\" name=\"Shape \(next)\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr>\(frame(x, y, w, h))<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>"
                + "<a:solidFill><a:srgbClr val=\"\(colour)\"/></a:solidFill><a:ln><a:noFill/></a:ln></p:spPr></p:sp>"
            next += 1
        }

        mutating func text(_ paras: [Para], _ x: Double, _ y: Double, _ w: Double, _ h: Double, size: Int, bold: Bool = false, colour: String, anchor: String = "t", align: String = "l", shrink: Bool = false) {
            let run = "sz=\"\(size * 100)\"\(bold ? " b=\"1\"" : "") dirty=\"0\"><a:solidFill><a:srgbClr val=\"\(colour)\"/></a:solidFill><a:latin typeface=\"\(font)\"/><a:ea typeface=\"\(font)\"/><a:cs typeface=\"\(font)\"/>"
            let body = paras.map { para -> String in
                let space = para.after > 0 ? "<a:spcAft><a:spcPts val=\"\(para.after * 100)\"/></a:spcAft>" : ""
                let how = para.bullet ? "<a:pPr marL=\"228600\" indent=\"-228600\" algn=\"\(align)\">\(space)<a:buFont typeface=\"\(font)\"/><a:buChar char=\"&#x2022;\"/></a:pPr>"
                    : "<a:pPr marL=\"0\" indent=\"0\" algn=\"\(align)\">\(space)<a:buNone/></a:pPr>"
                return "<a:p>\(how)<a:r><a:rPr lang=\"en-US\" \(run)</a:rPr><a:t>\(WFSlides.escaped(para.text))</a:t></a:r><a:endParaRPr lang=\"en-US\" \(run)</a:endParaRPr></a:p>"
            }.joined()
            shapes += "<p:sp><p:nvSpPr><p:cNvPr id=\"\(next)\" name=\"Text \(next)\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr>\(frame(x, y, w, h))<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:noFill/></p:spPr>"
                + "<p:txBody><a:bodyPr wrap=\"square\" lIns=\"0\" tIns=\"0\" rIns=\"0\" bIns=\"0\" rtlCol=\"0\" anchor=\"\(anchor)\">\(shrink ? "<a:normAutofit/>" : "<a:noAutofit/>")</a:bodyPr><a:lstStyle/>\(body)</p:txBody></p:sp>"
            next += 1
        }

        mutating func picture(_ rel: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double) {
            shapes += "<p:pic><p:nvPicPr><p:cNvPr id=\"\(next)\" name=\"Picture \(next)\"/><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr/></p:nvPicPr>"
                + "<p:blipFill><a:blip r:embed=\"\(rel)\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>\(frame(x, y, w, h))<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>"
            next += 1
        }
    }

    private static let names = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\""
    private static let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
    private static let group = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"
    private static let relType = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
    private static func rels(_ list: [(id: String, type: String, target: String)]) -> String {
        head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + list.map { "<Relationship Id=\"\($0.id)\" Type=\"\($0.type.hasPrefix("http") ? $0.type : relType + $0.type)\" Target=\"\($0.target)\"/>" }.joined() + "</Relationships>"
    }

    /// One slide's XML: the background, the shapes, the colour map, then the fade.
    static func slideXML(shapes: String, bg: String) -> String {
        head + "<p:sld \(names)><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val=\"\(bg)\"/></a:solidFill><a:effectLst/></p:bgPr></p:bg><p:spTree>\(group)\(shapes)</p:spTree></p:cSld>"
            + "<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>\(fade)</p:sld>"
    }

    /// More words on the slide: smaller letters, so that they stay on it.
    static func bodySize(_ slide: WFOutputs.Slide, picture: Bool) -> Int {
        let load = Double(slide.text.utf16.count) / 90 + Double(slide.bullets.count) + (picture ? 2 : 0)
        return load <= 5 ? 22 : load <= 8 ? 19 : 16
    }

    // MARK: The file

    /// The file's bytes. `pictures` are by the slide's place in `deck.slides`.
    static func make(_ deck: WFOutputs.Deck, pictures: [Int: Picture] = [:], now: Date = Date()) -> Data {
        let look = look(deck.theme), count = deck.slides.count + 1
        var zip = WFZipWriter(), slides: [(xml: String, rels: [(id: String, type: String, target: String)])] = []
        var media: [(name: String, data: Data)] = [], notes: [Int: String] = [:]

        var first = Canvas()
        first.bar(0, 0, 0.35, h, look.accent)
        first.text([Para(text: deck.title)], edge + 0.35, 2.1, w - 2 * edge - 0.35, 1.9, size: 44, bold: true, colour: look.ink, anchor: "b", shrink: true)
        first.bar(edge + 0.35, 4.2, 1.2, 0.08, look.accent)
        if !deck.subtitle.isEmpty { first.text([Para(text: deck.subtitle)], edge + 0.35, 4.5, w - 2 * edge - 0.35, 1.2, size: 22, colour: look.muted) }
        slides.append((slideXML(shapes: first.shapes, bg: look.bg), [("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml")]))

        for (i, one) in deck.slides.enumerated() {
            var canvas = Canvas(), links = [(id: "rId1", type: "slideLayout", target: "../slideLayouts/slideLayout1.xml")]
            let picture = pictures[i], wide = w - 2 * edge, words = picture == nil ? wide : 5.7, tall = h - 1.95 - 0.9
            canvas.text([Para(text: one.title)], edge, 0.5, wide, 1, size: 30, bold: true, colour: look.ink, anchor: "b", shrink: true)
            canvas.bar(edge, 1.62, 0.9, 0.07, look.accent)
            let lines = one.text.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { Para(text: $0, after: 10) }
                + one.bullets.map { Para(text: $0, bullet: true, after: 8) }
            if !lines.isEmpty { canvas.text(lines, edge, 1.95, words, tall, size: bodySize(one, picture: picture != nil), colour: look.ink, shrink: true) }
            if let picture {
                let name = "image\(media.count + 1).\(picture.type == "png" ? "png" : "jpeg")"
                media.append((name, picture.data))
                links.append(("rId\(links.count + 1)", "image", "../media/\(name)"))
                let box = (x: edge + words + 0.4, y: 1.95, w: wide - words - 0.4, h: tall), fit = WFOutputs.fitBox(Double(picture.width), Double(picture.height), box.w, box.h)
                canvas.picture(links.last!.id, box.x + (box.w - fit.w) / 2, box.y + (box.h - fit.h) / 2, fit.w, fit.h)
            }
            canvas.text([Para(text: String(i + 2))], w - edge - 1, h - 0.65, 1, 0.35, size: 11, colour: look.muted, align: "r")
            if !one.notes.isEmpty {
                notes[i + 2] = one.notes
                links.append(("rId\(links.count + 1)", "notesSlide", "../notesSlides/notesSlide\(i + 2).xml"))
            }
            slides.append((slideXML(shapes: canvas.shapes, bg: look.bg), links))
        }

        // The parts, the list of them first.
        let kinds = Set(media.map { ($0.name as NSString).pathExtension })
        var types = head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        if kinds.contains("png") { types += "<Default Extension=\"png\" ContentType=\"image/png\"/>" }
        if kinds.contains("jpeg") { types += "<Default Extension=\"jpeg\" ContentType=\"image/jpeg\"/>" }
        let office = "application/vnd.openxmlformats-officedocument."
        func part(_ name: String, _ type: String) -> String { "<Override PartName=\"/\(name)\" ContentType=\"\(type)\"/>" }
        types += part("ppt/presentation.xml", office + "presentationml.presentation.main+xml")
            + part("ppt/slideMasters/slideMaster1.xml", office + "presentationml.slideMaster+xml")
            + part("ppt/slideLayouts/slideLayout1.xml", office + "presentationml.slideLayout+xml")
            + (1...count).map { part("ppt/slides/slide\($0).xml", office + "presentationml.slide+xml") }.joined()
            + part("ppt/notesMasters/notesMaster1.xml", office + "presentationml.notesMaster+xml")
            + notes.keys.sorted().map { part("ppt/notesSlides/notesSlide\($0).xml", office + "presentationml.notesSlide+xml") }.joined()
            + part("ppt/presProps.xml", office + "presentationml.presProps+xml") + part("ppt/viewProps.xml", office + "presentationml.viewProps+xml")
            + part("ppt/theme/theme1.xml", office + "theme+xml") + part("ppt/theme/theme2.xml", office + "theme+xml")
            + part("ppt/tableStyles.xml", office + "presentationml.tableStyles+xml")
            + part("docProps/core.xml", "application/vnd.openxmlformats-package.core-properties+xml") + part("docProps/app.xml", office + "extended-properties+xml") + "</Types>"
        zip.add("[Content_Types].xml", types)
        zip.add("_rels/.rels", rels([("rId1", "officeDocument", "ppt/presentation.xml"),
                                     ("rId2", "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties", "docProps/core.xml"),
                                     ("rId3", "extended-properties", "docProps/app.xml")]))
        let stamp = WFTime.string(now)
        zip.add("docProps/core.xml", head + "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\" xmlns:dcmitype=\"http://purl.org/dc/dcmitype/\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">"
            + "<dc:title>\(escaped(deck.title))</dc:title><dc:creator>LahLah OPC</dc:creator><cp:lastModifiedBy>LahLah OPC</cp:lastModifiedBy><cp:revision>1</cp:revision>"
            + "<dcterms:created xsi:type=\"dcterms:W3CDTF\">\(stamp)</dcterms:created><dcterms:modified xsi:type=\"dcterms:W3CDTF\">\(stamp)</dcterms:modified></cp:coreProperties>")
        zip.add("docProps/app.xml", head + "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\" xmlns:vt=\"http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes\">"
            + "<TotalTime>0</TotalTime><Words>0</Words><Application>Microsoft Office PowerPoint</Application><PresentationFormat>Widescreen</PresentationFormat><Paragraphs>0</Paragraphs><Slides>\(count)</Slides><Notes>\(notes.count)</Notes><HiddenSlides>0</HiddenSlides><MMClips>0</MMClips><ScaleCrop>false</ScaleCrop><Company>LahLah OPC</Company><LinksUpToDate>false</LinksUpToDate><SharedDoc>false</SharedDoc><HyperlinksChanged>false</HyperlinksChanged><AppVersion>16.0000</AppVersion></Properties>")

        // The list of notes masters is right after the slide masters, before the slides.
        let slideIds = (1...count).map { "<p:sldId id=\"\(255 + $0)\" r:id=\"rId\($0 + 1)\"/>" }.joined()
        zip.add("ppt/presentation.xml", head + "<p:presentation \(names) saveSubsetFonts=\"1\"><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rId1\"/></p:sldMasterIdLst>"
            + "<p:notesMasterIdLst><p:notesMasterId r:id=\"rId\(count + 2)\"/></p:notesMasterIdLst><p:sldIdLst>\(slideIds)</p:sldIdLst>"
            + "<p:sldSz cx=\"12192000\" cy=\"6858000\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>")
        zip.add("ppt/_rels/presentation.xml.rels", rels([("rId1", "slideMaster", "slideMasters/slideMaster1.xml")]
            + (1...count).map { ("rId\($0 + 1)", "slide", "slides/slide\($0).xml") }
            + [("rId\(count + 2)", "notesMaster", "notesMasters/notesMaster1.xml"), ("rId\(count + 3)", "presProps", "presProps.xml"), ("rId\(count + 4)", "viewProps", "viewProps.xml"),
               ("rId\(count + 5)", "theme", "theme/theme1.xml"), ("rId\(count + 6)", "tableStyles", "tableStyles.xml")]))
        zip.add("ppt/presProps.xml", head + "<p:presentationPr \(names)/>")
        zip.add("ppt/viewProps.xml", head + "<p:viewPr \(names)><p:normalViewPr><p:restoredLeft sz=\"15620\"/><p:restoredTop sz=\"94660\"/></p:normalViewPr><p:slideViewPr><p:cSldViewPr><p:cViewPr varScale=\"1\"><p:scale><a:sx n=\"64\" d=\"100\"/><a:sy n=\"64\" d=\"100\"/></p:scale><p:origin x=\"0\" y=\"0\"/></p:cViewPr><p:guideLst/></p:cSldViewPr></p:slideViewPr><p:notesTextViewPr><p:cViewPr><p:scale><a:sx n=\"1\" d=\"1\"/><a:sy n=\"1\" d=\"1\"/></p:scale><p:origin x=\"0\" y=\"0\"/></p:cViewPr></p:notesTextViewPr><p:gridSpacing cx=\"76200\" cy=\"76200\"/></p:viewPr>")
        zip.add("ppt/tableStyles.xml", head + "<a:tblStyleLst xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" def=\"{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}\"/>")
        // Two masters cannot share one theme: the notes master has a copy.
        zip.add("ppt/theme/theme1.xml", theme("Office Theme"))
        zip.add("ppt/theme/theme2.xml", theme("Office Theme"))

        let map = "<p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/>"
        func level(_ size: Int) -> String {
            "<a:lvl1pPr marL=\"0\" indent=\"0\" algn=\"l\" defTabSz=\"914400\" rtl=\"0\" eaLnBrk=\"1\" latinLnBrk=\"0\" hangingPunct=\"1\"><a:buNone/><a:defRPr sz=\"\(size)\" kern=\"1200\"><a:solidFill><a:schemeClr val=\"tx1\"/></a:solidFill><a:latin typeface=\"+mn-lt\"/><a:ea typeface=\"+mn-ea\"/><a:cs typeface=\"+mn-cs\"/></a:defRPr></a:lvl1pPr>"
        }
        zip.add("ppt/slideMasters/slideMaster1.xml", head + "<p:sldMaster \(names)><p:cSld><p:bg><p:bgRef idx=\"1001\"><a:schemeClr val=\"bg1\"/></p:bgRef></p:bg><p:spTree>\(group)</p:spTree></p:cSld>\(map)"
            + "<p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"rId1\"/></p:sldLayoutIdLst><p:txStyles><p:titleStyle>\(level(4400))</p:titleStyle><p:bodyStyle>\(level(1800))</p:bodyStyle><p:otherStyle>\(level(1800))</p:otherStyle></p:txStyles></p:sldMaster>")
        zip.add("ppt/slideMasters/_rels/slideMaster1.xml.rels", rels([("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml"), ("rId2", "theme", "../theme/theme1.xml")]))
        zip.add("ppt/slideLayouts/slideLayout1.xml", head + "<p:sldLayout \(names) type=\"blank\" preserve=\"1\"><p:cSld name=\"Blank\"><p:spTree>\(group)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>")
        zip.add("ppt/slideLayouts/_rels/slideLayout1.xml.rels", rels([("rId1", "slideMaster", "../slideMasters/slideMaster1.xml")]))

        func holder(_ id: Int, _ name: String, _ ph: String, _ locks: String, _ rest: String) -> String {
            "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(name)\"/><p:cNvSpPr><a:spLocks \(locks)/></p:cNvSpPr><p:nvPr><p:ph \(ph)/></p:nvPr></p:nvSpPr>\(rest)</p:sp>"
        }
        let image = "noGrp=\"1\" noRot=\"1\" noChangeAspect=\"1\""
        zip.add("ppt/notesMasters/notesMaster1.xml", head + "<p:notesMaster \(names)><p:cSld><p:bg><p:bgRef idx=\"1001\"><a:schemeClr val=\"bg1\"/></p:bgRef></p:bg><p:spTree>\(group)"
            + holder(2, "Slide Image Placeholder 1", "type=\"sldImg\" idx=\"2\"", image, "<p:spPr><a:xfrm><a:off x=\"685800\" y=\"1143000\"/><a:ext cx=\"5486400\" cy=\"3086100\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:noFill/><a:ln w=\"12700\"><a:solidFill><a:prstClr val=\"black\"/></a:solidFill></a:ln></p:spPr>")
            + holder(3, "Notes Placeholder 2", "type=\"body\" sz=\"quarter\" idx=\"3\"", "noGrp=\"1\"", "<p:spPr><a:xfrm><a:off x=\"685800\" y=\"4400550\"/><a:ext cx=\"5486400\" cy=\"3600450\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr vert=\"horz\" lIns=\"91440\" tIns=\"45720\" rIns=\"91440\" bIns=\"45720\" rtlCol=\"0\"/><a:lstStyle/><a:p><a:pPr lvl=\"0\"/><a:r><a:rPr lang=\"en-US\"/><a:t>Notes</a:t></a:r></a:p></p:txBody>")
            + "</p:spTree></p:cSld>\(map)<p:notesStyle>\(level(1200))</p:notesStyle></p:notesMaster>")
        zip.add("ppt/notesMasters/_rels/notesMaster1.xml.rels", rels([("rId1", "theme", "../theme/theme2.xml")]))

        for (n, slide) in slides.enumerated() {
            zip.add("ppt/slides/slide\(n + 1).xml", slide.xml)
            zip.add("ppt/slides/_rels/slide\(n + 1).xml.rels", rels(slide.rels))
        }
        for n in notes.keys.sorted() {
            let paras = (notes[n] ?? "").split(separator: "\n", omittingEmptySubsequences: false).map { "<a:p><a:r><a:rPr lang=\"en-US\" dirty=\"0\"/><a:t>\(escaped(String($0)))</a:t></a:r></a:p>" }.joined()
            zip.add("ppt/notesSlides/notesSlide\(n).xml", head + "<p:notes \(names)><p:cSld><p:spTree>\(group)"
                + holder(2, "Slide Image Placeholder 1", "type=\"sldImg\"", image, "<p:spPr/>")
                + holder(3, "Notes Placeholder 2", "type=\"body\" idx=\"1\"", "noGrp=\"1\"", "<p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/>\(paras)</p:txBody>")
                + "</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:notes>")
            zip.add("ppt/notesSlides/_rels/notesSlide\(n).xml.rels", rels([("rId1", "notesMaster", "../notesMasters/notesMaster1.xml"), ("rId2", "slide", "../slides/slide\(n).xml")]))
        }
        for file in media { zip.add("ppt/media/\(file.name)", file.data) }
        return zip.data()
    }

    private static func theme(_ name: String) -> String {
        let fill = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>"
        let line = "<a:ln w=\"6350\" cap=\"flat\" cmpd=\"sng\" algn=\"ctr\">\(fill)<a:prstDash val=\"solid\"/><a:miter lim=\"800000\"/></a:ln>"
        let fonts = "<a:latin typeface=\"\(font)\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/>"
        func colour(_ tag: String, _ value: String) -> String { "<a:\(tag)><a:srgbClr val=\"\(value)\"/></a:\(tag)>" }
        return head + "<a:theme xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" name=\"\(name)\"><a:themeElements><a:clrScheme name=\"Office\">"
            + "<a:dk1><a:sysClr val=\"windowText\" lastClr=\"000000\"/></a:dk1><a:lt1><a:sysClr val=\"window\" lastClr=\"FFFFFF\"/></a:lt1>"
            + colour("dk2", "44546A") + colour("lt2", "E7E6E6") + colour("accent1", "E8743B") + colour("accent2", "1D4ED8") + colour("accent3", "A5A5A5") + colour("accent4", "FFC000")
            + colour("accent5", "5B9BD5") + colour("accent6", "70AD47") + colour("hlink", "0563C1") + colour("folHlink", "954F72")
            + "</a:clrScheme><a:fontScheme name=\"Office\"><a:majorFont>\(fonts)</a:majorFont><a:minorFont>\(fonts)</a:minorFont></a:fontScheme>"
            + "<a:fmtScheme name=\"Office\"><a:fillStyleLst>\(fill)\(fill)\(fill)</a:fillStyleLst><a:lnStyleLst>\(line)\(line)\(line)</a:lnStyleLst>"
            + "<a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>"
            + "<a:bgFillStyleLst>\(fill)\(fill)\(fill)</a:bgFillStyleLst></a:fmtScheme></a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>"
    }
}
