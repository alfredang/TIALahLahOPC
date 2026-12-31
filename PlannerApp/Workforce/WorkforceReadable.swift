import Foundation

/// The text of a file, for an agent (spec section 57): plain text, and Word, PowerPoint and Excel files, which are zip
/// files of XML. Pure; PDF files and pictures are read by the app.
enum WFReadable {
    static let damaged = "This file is damaged or protected with a password, so it could not be read."
    static let textMax = 5_000_000, entryMax = 200 << 20

    /// UTF-8, UTF-16 with its mark, or Windows-1252. A file with a zero byte in it is not text.
    static func plainText(_ data: Data) throws -> String {
        let start = [UInt8](data.prefix(3))
        if start.starts(with: [0xFF, 0xFE]) { return String(decoding: units(data.dropFirst(2), big: false), as: UTF16.self) }
        if start.starts(with: [0xFE, 0xFF]) { return String(decoding: units(data.dropFirst(2), big: true), as: UTF16.self) }
        guard !data.prefix(65_536).contains(0) else { throw WFFileProblem(WFFiles.notReadable) }
        let body = start.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        return String(data: body, encoding: .utf8) ?? String(data: body, encoding: .windowsCP1252) ?? String(data: body, encoding: .isoLatin1) ?? ""
    }

    private static func units(_ data: Data, big: Bool) -> [UInt16] {
        let bytes = [UInt8](data)
        return stride(from: 0, to: bytes.count - 1, by: 2).map { big ? UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) : UInt16(bytes[$0 + 1]) << 8 | UInt16(bytes[$0]) }
    }

    // MARK: Zip

    struct Zip {
        private struct Entry { var method: Int, packed: Int, size: Int, at: Int }
        private let bytes: [UInt8]
        private var entries: [String: Entry] = [:]
        var names: [String] { Array(entries.keys) }
        /// How long a file says it is when unpacked; nil when it is not there.
        func size(_ name: String) -> Int? { entries[name]?.size }

        init(_ data: Data) throws {
            bytes = [UInt8](data)
            var end = bytes.count - 22
            while end >= 0, number(end, 4) != 0x0605_4B50 { end -= 1 }
            guard end >= 0 else { throw WFFileProblem(damaged) }
            var at = number(end + 16, 4), left = number(end + 10, 2)
            while left > 0, number(at, 4) == 0x0201_4B50 {
                let length = number(at + 28, 2)
                guard at + 46 + length <= bytes.count else { throw WFFileProblem(damaged) }
                entries[String(decoding: bytes[(at + 46)..<(at + 46 + length)], as: UTF8.self)] =
                    Entry(method: number(at + 10, 2), packed: number(at + 20, 4), size: number(at + 24, 4), at: number(at + 42, 4))
                at += 46 + length + number(at + 30, 2) + number(at + 32, 2)
                left -= 1
            }
        }

        /// A little-endian number; 0 past the end.
        private func number(_ at: Int, _ size: Int) -> Int {
            guard at >= 0, at + size <= bytes.count else { return 0 }
            return (0..<size).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
        }

        /// One file of the zip, unpacked; nil when it is not there.
        func data(_ name: String) throws -> Data? {
            guard let entry = entries[name] else { return nil }
            let from = entry.at + 30 + number(entry.at + 26, 2) + number(entry.at + 28, 2)
            guard number(entry.at, 4) == 0x0403_4B50, from + entry.packed <= bytes.count, entry.size <= entryMax else { throw WFFileProblem(damaged) }
            let packed = Data(bytes[from..<(from + entry.packed)])
            if entry.method == 0 { return packed }
            guard entry.method == 8, let plain = try? (packed as NSData).decompressed(using: .zlib) else { throw WFFileProblem(damaged) }
            return plain as Data
        }
    }

    // MARK: XML

    private final class Reader: NSObject, XMLParserDelegate {
        var open: (String, [String: String]) -> Void = { _, _ in }
        var close: (String) -> Void = { _ in }
        var words: (String) -> Void = { _ in }
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) { open(name, attributes) }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { close(name) }
        func parser(_ parser: XMLParser, foundCharacters text: String) { words(text) }
    }

    private static func parse(_ data: Data, open: @escaping (String, [String: String]) -> Void, close: @escaping (String) -> Void = { _ in }, words: @escaping (String) -> Void = { _ in }) throws {
        let reader = Reader(), parser = XMLParser(data: data)
        (reader.open, reader.close, reader.words) = (open, close, words)
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { throw WFFileProblem(damaged) }
    }

    // MARK: Word

    /// Headings with their number signs, list items with a dash, and a table one line a row.
    static func docx(_ data: Data) throws -> String {
        guard let xml = try Zip(data).data("word/document.xml") else { throw WFFileProblem(damaged) }
        var out: [String] = [], line = "", level = 0, listed = false, inRun = 0, inText = false, skipped = 0
        var tables = 0, row: [String] = [], cell: [String] = []
        try parse(xml, open: { name, has in
            switch name {
            case "mc:Fallback": skipped += 1
            case "w:tbl": tables += 1
            case "w:tr" where tables == 1: row = []
            case "w:tc" where tables == 1: cell = []
            case "w:p": (line, level, listed) = ("", 0, false)
            case "w:pStyle": if let style = has["w:val"], style.hasPrefix("Heading"), let n = Int(style.dropFirst(7)), (1...9).contains(n) { level = n }
            case "w:numPr": listed = true
            case "w:r": inRun += 1
            case "w:t": inText = true
            case "w:tab" where inRun > 0 && skipped == 0: line += "\t"
            case "w:br" where inRun > 0 && skipped == 0, "w:cr" where inRun > 0 && skipped == 0: line += "\n"
            default: break
            }
        }, close: { name in
            switch name {
            case "mc:Fallback": skipped -= 1
            case "w:tbl": tables -= 1
            case "w:tr" where tables == 1: out.append("| \(row.joined(separator: " | ")) |")
            case "w:tc" where tables == 1: row.append(cell.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines))
            case "w:r": inRun -= 1
            case "w:t": inText = false
            case "w:p" where skipped == 0:
                let empty = line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let text = empty ? line : level > 0 ? "\(String(repeating: "#", count: level)) \(line)" : listed ? "- \(line)" : line
                if tables > 0 { cell.append(text) } else { out.append(text) }
                (line, level, listed) = ("", 0, false)
            default: break
            }
        }, words: { if inText, skipped == 0 { line += $0 } })
        return out.joined(separator: "\n").replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: PowerPoint

    static func pptx(_ data: Data) throws -> String {
        let zip = try Zip(data)
        let slides = zip.names.compactMap { name -> (name: String, at: Int)? in
            guard name.hasPrefix("ppt/slides/slide"), name.hasSuffix(".xml"), let at = Int(name.dropFirst(16).dropLast(4)) else { return nil }
            return (name, at)
        }.sorted { $0.at < $1.at }
        guard !slides.isEmpty else { throw WFFileProblem(damaged) }
        return try slides.enumerated().map { index, slide in
            var lines: [String] = [], line = "", inText = false
            try parse(zip.data(slide.name) ?? Data(), open: { name, _ in
                if name == "a:p" { line = "" } else if name == "a:t" { inText = true } else if name == "a:br" { line += "\n" }
            }, close: { name in
                if name == "a:t" { inText = false }
                guard name == "a:p" else { return }
                let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { lines.append(text) }
            }, words: { if inText { line += $0 } })
            return "## Slide \(index + 1)\n\(lines.isEmpty ? "(no text)" : lines.joined(separator: "\n"))"
        }.joined(separator: "\n\n")
    }

    // MARK: Excel

    /// Every sheet, a line a row, its cells between tabs.
    static func xlsx(_ data: Data) throws -> String {
        let zip = try Zip(data)
        guard let book = try zip.data("xl/workbook.xml") else { throw WFFileProblem(damaged) }
        var sheets: [(name: String, id: String)] = [], old = false
        try parse(book, open: { name, has in
            if name == "sheet" { sheets.append((has["name"] ?? "", has["r:id"] ?? "")) }
            if name == "workbookPr" { old = ["1", "true"].contains(has["date1904"] ?? "") }
        })
        var targets: [String: String] = [:]
        if let links = try zip.data("xl/_rels/workbook.xml.rels") {
            try parse(links, open: { name, has in if name == "Relationship", let id = has["Id"] { targets[id] = has["Target"] } })
        }
        var shared: [String] = []
        if let strings = try zip.data("xl/sharedStrings.xml") {
            var text = "", inText = false, spoken = false
            try parse(strings, open: { name, _ in
                if name == "si" { text = "" } else if name == "rPh" { spoken = true } else if name == "t" { inText = !spoken }
            }, close: { name in
                if name == "si" { shared.append(text) } else if name == "rPh" { spoken = false } else if name == "t" { inText = false }
            }, words: { if inText { text += $0 } })
        }
        var own: [Int: String] = [:], isDate: [Bool] = []
        if let styles = try zip.data("xl/styles.xml") {
            var formats: [Int] = [], inCells = false
            try parse(styles, open: { name, has in
                if name == "numFmt", let id = Int(has["numFmtId"] ?? "") { own[id] = (has["formatCode"] ?? "").replacingOccurrences(of: #""[^"]*"|\[[^\]]*\]|\\."#, with: "", options: .regularExpression) }
                if name == "cellXfs" { inCells = true }
                if name == "xf", inCells { formats.append(Int(has["numFmtId"] ?? "") ?? 0) }
            }, close: { if $0 == "cellXfs" { inCells = false } })
            isDate = formats.map { id in (14...22).contains(id) || (45...47).contains(id) || own[id]?.rangeOfCharacter(from: CharacterSet(charactersIn: "ymdhsYMDHS")) != nil }
        }
        var out = ""
        for sheet in sheets {
            guard let target = targets[sheet.id], let xml = try zip.data(target.hasPrefix("/") ? String(target.dropFirst()) : "xl/\(target)") else { continue }
            out += "\(out.isEmpty ? "" : "\n\n")## Sheet: \(sheet.name)"
            var cells: [String] = [], has: [String: String] = [:], raw = "", inline = "", inValue = false, inText = false, size = out.utf8.count
            var full = false
            try parse(xml, open: { name, attributes in
                switch name {
                case "row": cells = []
                case "c": (has, raw, inline) = (attributes, "", "")
                case "v": inValue = true
                case "t": inText = true
                default: break
                }
            }, close: { name in
                switch name {
                case "v": inValue = false
                case "t": inText = false
                case "c":
                    // Empty cells are left out of the file: the text keeps its column.
                    let column = (has["r"] ?? "").unicodeScalars.prefix { (65...90).contains($0.value) }.reduce(0) { min($0 * 26 + Int($1.value) - 64, 20_000) }
                    while column > 0, cells.count < min(column, 200) - 1 { cells.append("") }
                    let style = Int(has["s"] ?? "0") ?? 0
                    switch has["t"] {
                    case "s": cells.append(Int(raw).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? "")
                    case "inlineStr": cells.append(inline)
                    case "b": cells.append(raw == "1" ? "TRUE" : "FALSE")
                    case nil where isDate.indices.contains(style) && isDate[style], "n" where isDate.indices.contains(style) && isDate[style]:
                        cells.append(Double(raw).map { dateText($0, old: old) } ?? raw)
                    default: cells.append(raw)
                    }
                case "row" where !full && cells.contains { !$0.isEmpty }:
                    let line = "\n" + cells.map { $0.replacingOccurrences(of: #"\s*\n\s*"#, with: " ", options: .regularExpression) }.joined(separator: "\t")
                    out += line
                    size += line.utf8.count
                    full = size > textMax
                default: break
                }
            }, words: { if inValue { raw += $0 } else if inText { inline += $0 } })
            if full { return out + "\n(The rest was left out.)" }
        }
        return out
    }

    /// A date in Excel is a number of days with a date format.
    static func dateText(_ days: Double, old: Bool = false) -> String {
        guard days.isFinite, abs(days) < 3_000_000 else { return String(days) }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = days < 1 ? "HH:mm" : days.truncatingRemainder(dividingBy: 1) != 0 ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd"
        return format.string(from: Date(timeIntervalSince1970: ((days + (old ? 1_462 : 0) - 25_569) * 86_400).rounded()))
    }
}
